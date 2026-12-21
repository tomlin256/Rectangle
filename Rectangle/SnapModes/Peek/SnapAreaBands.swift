/// SnapAreaBands.swift

import Cocoa

/// A stretch of a screen's perimeter where a drag snaps to one thing. It lies along one edge, or runs
/// round corners onto the next.
struct SnapAreaBand<Key: Equatable>: Equatable {
    enum Edge: Equatable {
        case top, right, bottom, left
    }

    /// A piece of the band on one edge. `from` and `to` are distances along the edge in the direction the
    /// perimeter is walked: clockwise, so left to right along the top and bottom to top along the left.
    struct Segment: Equatable {
        let edge: Edge
        let from: CGFloat
        let to: CGFloat
    }

    let key: Key
    var segments: [Segment]

    /// A strip `depth` deep for each segment, inside `frame` along its edge.
    func rects(in frame: CGRect, depth: CGFloat) -> [CGRect] {
        segments.map { segment in
            let length = segment.to - segment.from
            switch segment.edge {
            case .top: return CGRect(x: frame.minX + segment.from, y: frame.maxY - depth, width: length, height: depth)
            case .right: return CGRect(x: frame.maxX - depth, y: frame.maxY - segment.to, width: depth, height: length)
            case .bottom: return CGRect(x: frame.maxX - segment.to, y: frame.minY, width: length, height: depth)
            case .left: return CGRect(x: frame.minX, y: frame.minY + segment.from, width: depth, height: length)
            }
        }
    }
}

enum SnapAreaBands {
    /// The bands round the perimeter of `frame`, found by asking `areaAt` for the key at a point every
    /// `step` along each edge, 1 pt inside it. Neighbouring points with the same key are one band, also
    /// across a corner; points with no key leave a gap. The bands are in clockwise order from the top left.
    static func bands<Key: Equatable>(perimeterOf frame: CGRect, step: CGFloat,
                                      areaAt: (CGPoint) -> Key?) -> [SnapAreaBand<Key>] {
        typealias Band = SnapAreaBand<Key>
        guard step > 0, frame.width > 2, frame.height > 2 else { return [] }
        let inner = frame.insetBy(dx: 1, dy: 1)
        let edges: [(edge: Band.Edge, length: CGFloat, point: (CGFloat) -> CGPoint)] = [
            (.top, frame.width, { CGPoint(x: min(max(frame.minX + $0, inner.minX), inner.maxX), y: inner.maxY) }),
            (.right, frame.height, { CGPoint(x: inner.maxX, y: min(max(frame.maxY - $0, inner.minY), inner.maxY)) }),
            (.bottom, frame.width, { CGPoint(x: min(max(frame.maxX - $0, inner.minX), inner.maxX), y: inner.minY) }),
            (.left, frame.height, { CGPoint(x: inner.minX, y: min(max(frame.minY + $0, inner.minY), inner.maxY)) }),
        ]
        var bands: [Band] = []
        /// Whether the last band reaches the end of the edge before the one being walked.
        var reachesCorner = false
        for (edge, length, point) in edges {
            var distances = Array(stride(from: CGFloat(0), to: length, by: step))
            distances.append(length)
            var run: (key: Key, from: CGFloat, to: CGFloat)?
            func close() {
                guard let closing = run else { return }
                let segment = Band.Segment(edge: edge, from: max(0, closing.from - step / 2),
                                           to: min(length, closing.to + step / 2))
                if segment.from == 0, reachesCorner, bands.last?.key == closing.key {
                    bands[bands.count - 1].segments.append(segment)
                } else {
                    bands.append(Band(key: closing.key, segments: [segment]))
                }
                reachesCorner = segment.to == length
                run = nil
            }
            for distance in distances {
                let key = areaAt(point(distance))
                if let open = run, open.key == key {
                    run?.to = distance
                    continue
                }
                close()
                if let key {
                    run = (key, distance, distance)
                } else {
                    reachesCorner = false
                }
            }
            close()
        }
        // The walk ends where it began: a band at the end of the left edge and one at the start of the top
        // edge are one band when their keys match.
        if bands.count > 1, reachesCorner, let first = bands.first, let last = bands.last, first.key == last.key,
           first.segments.first?.edge == .top, first.segments.first?.from == 0 {
            bands[0].segments = last.segments + first.segments
            bands.removeLast()
        }
        return bands
    }

    /// The index of the band whose strips come nearest to `point`; nil when there are no bands.
    static func nearest<Key>(to point: CGPoint, among bands: [SnapAreaBand<Key>], in frame: CGRect, depth: CGFloat) -> Int? {
        func distance(_ rect: CGRect) -> CGFloat {
            let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
            let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
            return (dx * dx + dy * dy).squareRoot()
        }
        return bands.indices.min { first, second in
            let nearFirst = bands[first].rects(in: frame, depth: depth).map(distance).min() ?? .infinity
            let nearSecond = bands[second].rects(in: frame, depth: depth).map(distance).min() ?? .infinity
            return nearFirst < nearSecond
        }
    }

    /// Where the label of a band goes: beside the middle of its longest strip, toward the middle of `frame`.
    static func labelFrame<Key>(of band: SnapAreaBand<Key>, in frame: CGRect, depth: CGFloat, size: CGSize) -> CGRect? {
        guard let longest = band.rects(in: frame, depth: depth).max(by: { max($0.width, $0.height) < max($1.width, $1.height) })
        else { return nil }
        let towardMiddle = CGVector(dx: frame.midX - longest.midX, dy: frame.midY - longest.midY)
        var center = CGPoint(x: longest.midX, y: longest.midY)
        if longest.width >= longest.height {
            center.y += (towardMiddle.dy >= 0 ? 1 : -1) * (depth / 2 + size.height / 2 + 8)
        } else {
            center.x += (towardMiddle.dx >= 0 ? 1 : -1) * (depth / 2 + size.width / 2 + 8)
        }
        let bounds = frame.insetBy(dx: 4, dy: 4)
        let x = min(max(center.x - size.width / 2, bounds.minX), bounds.maxX - size.width)
        let y = min(max(center.y - size.height / 2, bounds.minY), bounds.maxY - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// The peek content for `bands`: a strip for each piece of each band with a label beside it, and the
    /// landing rect of the band at `nearest`.
    static func content<Key>(bands: [SnapAreaBand<Key>], in frame: CGRect, depth: CGFloat, nearest: Int?,
                             landing: CGRect?, describe: (Key) -> (title: String?, image: NSImage?)) -> SnapPeekContent {
        var areas: [SnapPeekContent.Area] = []
        if let landing, nearest != nil {
            areas.append(.init(frame: landing, kind: .landing))
        }
        for band in bands {
            areas += band.rects(in: frame, depth: depth).map { .init(frame: $0, kind: .band) }
        }
        for band in bands {
            let description = describe(band.key)
            guard description.title != nil || description.image != nil,
                  let label = labelFrame(of: band, in: frame, depth: depth, size: labelSize) else { continue }
            areas.append(.init(frame: label, kind: .label, title: description.title, image: description.image))
        }
        return SnapPeekContent(areas: areas)
    }

    static let labelSize = CGSize(width: 132, height: 58)
}

/// The Rectangle mode's peek: a band along the screen's edges for each snap area, and where a window
/// lands from the band the cursor is nearest.
final class SnapAreaPeek {
    static let shared = SnapAreaPeek()

    /// The distance between the points where the snap area is looked up.
    static let step: CGFloat = 4
    /// How deep a band is drawn. The snap areas themselves reach as far in as their margins.
    static let depth: CGFloat = 12

    /// Who hears of the Rectangle mode's drags.
    var peek: () -> SnapPeekDragListening = { SnapPeekManager.shared }

    private var bands: [NSScreen: [SnapAreaBand<SnapArea>]] = [:]

    func reset() {
        bands.removeAll()
    }

    /// The bands of `screen`, looked up through `snapping` once and kept until `reset()`.
    func bands(of screen: NSScreen, snapping: SnappingManager) -> [SnapAreaBand<SnapArea>] {
        if let known = bands[screen] { return known }
        let found = SnapAreaBands.bands(perimeterOf: screen.frame, step: Self.step) { point -> SnapArea? in
            let area = snapping.snapAreaContainingCursor(priorSnapArea: nil, at: point)
            return area?.screen == screen ? area : nil
        }
        bands[screen] = found
        return found
    }

    func content(for screen: NSScreen, cursor: CGPoint, snapping: SnappingManager) -> SnapPeekContent {
        let bands = bands(of: screen, snapping: snapping)
        let onScreen = cursor.x >= screen.frame.minX && cursor.x <= screen.frame.maxX
            && cursor.y >= screen.frame.minY && cursor.y <= screen.frame.maxY
        let nearest = onScreen ? SnapAreaBands.nearest(to: cursor, among: bands, in: screen.frame, depth: Self.depth) : nil
        // A window in the middle of the screen stands in for one being dragged.
        let window = Window(id: nil, rect: screen.frame.insetBy(dx: screen.frame.width / 4, dy: screen.frame.height / 4))
        let landing = nearest.flatMap { snapping.getBoxRect(hotSpot: bands[$0].key, currentWindow: window) }
        return SnapAreaBands.content(bands: bands, in: screen.frame, depth: Self.depth, nearest: nearest, landing: landing) {
            ($0.action.displayName ?? $0.action.name, $0.action.image)
        }
    }
}

extension RectangleSnapMode: SnapPeekProviding {
    var peekFollowsCursor: Bool { true }

    func peekWillShow() {
        SnapAreaPeek.shared.reset()
    }

    func peekContents(cursor: CGPoint, snapping: SnappingManager) -> [(screen: NSScreen, content: SnapPeekContent)] {
        NSScreen.screens.map { ($0, SnapAreaPeek.shared.content(for: $0, cursor: cursor, snapping: snapping)) }
    }

    /// In the Rectangle mode the peek shows during a drag only while its modifiers are held.
    func dragBegan(_ drag: SnapDrag) {
        SnapAreaPeek.shared.peek().dragBegan(alwaysShow: false)
    }

    func dragEnded() {
        SnapAreaPeek.shared.peek().dragEnded()
    }
}
