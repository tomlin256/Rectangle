/// ZoneLayout.swift

import Foundation

/// One zone of a layout: a rect in layout units. Both axes run from 0 to `ZoneLayout.unit` across the usable
/// frame of a display, x from its left edge and y from its top edge.
struct Zone: Codable, Hashable {
    var minX: Int
    var minY: Int
    var maxX: Int
    var maxY: Int

    var width: Int { maxX - minX }
    var height: Int { maxY - minY }

    func overlaps(_ other: Zone) -> Bool {
        minX < other.maxX && other.minX < maxX && minY < other.maxY && other.minY < maxY
    }
}

enum ZoneLayoutError: Error, Equatable, CustomStringConvertible {
    case empty
    case outOfBounds(Zone)
    case tooSmall(Zone)
    case overlap(Zone, Zone)
    /// The zones lie inside the layout and do not overlap, yet leave part of it uncovered.
    case gap

    var description: String {
        switch self {
        case .empty: return "a zone layout needs at least one zone"
        case .outOfBounds(let zone): return "\(zone) reaches outside 0...\(ZoneLayout.unit)"
        case .tooSmall(let zone): return "\(zone) has a side under \(ZoneLayout.minimumSide) units"
        case .overlap(let first, let second): return "\(first) overlaps \(second)"
        case .gap: return "the zones leave part of the layout uncovered"
        }
    }
}

/// Zones that tile the usable frame of a display: together they cover it, and no two overlap.
/// The order of `zones` is the order they are numbered in.
struct ZoneLayout: Codable, Equatable {
    /// The length of each axis in layout units.
    static let unit = 10000
    /// The least width and height of a zone, in layout units.
    static let minimumSide = 500

    var zones: [Zone]

    /// `count` equal columns, left to right.
    static func columns(_ count: Int) -> ZoneLayout {
        ZoneLayout(zones: (0..<count).map {
            Zone(minX: unit * $0 / count, minY: 0, maxX: unit * ($0 + 1) / count, maxY: unit)
        })
    }

    /// `count` equal rows, top to bottom.
    static func rows(_ count: Int) -> ZoneLayout {
        ZoneLayout(zones: (0..<count).map {
            Zone(minX: 0, minY: unit * $0 / count, maxX: unit, maxY: unit * ($0 + 1) / count)
        })
    }

    /// The layout of a display that has none stored: two columns in landscape, two rows in portrait.
    static func standard(isLandscape: Bool) -> ZoneLayout {
        isLandscape ? columns(2) : rows(2)
    }

    /// Throws unless the zones tile the layout and each side of each zone is at least `minimumSide`.
    func validate() throws {
        guard !zones.isEmpty else { throw ZoneLayoutError.empty }
        var area = 0
        for (index, zone) in zones.enumerated() {
            guard zone.minX >= 0, zone.minY >= 0, zone.maxX <= Self.unit, zone.maxY <= Self.unit else {
                throw ZoneLayoutError.outOfBounds(zone)
            }
            guard zone.width >= Self.minimumSide, zone.height >= Self.minimumSide else {
                throw ZoneLayoutError.tooSmall(zone)
            }
            for other in zones[(index + 1)...] where zone.overlaps(other) {
                throw ZoneLayoutError.overlap(zone, other)
            }
            area += zone.width * zone.height
        }
        // Inside the bounds and free of overlap, the zones cover everything exactly when their areas add up.
        guard area == Self.unit * Self.unit else { throw ZoneLayoutError.gap }
    }

    var isValid: Bool { (try? validate()) != nil }

    /// The frame of each zone inside `usableFrame`, in the same coordinates as `usableFrame` with y upwards,
    /// on whole points. An edge two zones share lands on the same point for both, so no seam opens.
    /// `gap` is left clear at each edge on the border of the layout, and half of it at each edge inside, so
    /// neighbouring zones stand `gap` apart. With `skipTopGap` the top border has no gap.
    func frames(in usableFrame: CGRect, gap: CGFloat = 0, skipTopGap: Bool = false) -> [CGRect] {
        func x(_ units: Int) -> CGFloat {
            usableFrame.minX + (usableFrame.width * CGFloat(units) / CGFloat(Self.unit)).rounded()
        }
        func y(_ units: Int) -> CGFloat {
            usableFrame.maxY - (usableFrame.height * CGFloat(units) / CGFloat(Self.unit)).rounded()
        }
        func inset(_ units: Int) -> CGFloat {
            units == 0 || units == Self.unit ? gap : gap / 2
        }
        return zones.map { zone in
            let left = x(zone.minX) + inset(zone.minX)
            let right = x(zone.maxX) - inset(zone.maxX)
            let top = y(zone.minY) - (zone.minY == 0 && skipTopGap ? 0 : inset(zone.minY))
            let bottom = y(zone.maxY) + inset(zone.maxY)
            return CGRect(x: left, y: bottom, width: max(0, right - left), height: max(0, top - bottom))
        }
    }

    /// The index of the zone that holds `point`, given in the coordinates of `usableFrame`. A point outside
    /// `usableFrame`, as under the menu bar, counts as the nearest point inside it; a point on an edge two
    /// zones share belongs to the zone to its right or below.
    func zoneIndex(at point: CGPoint, in usableFrame: CGRect) -> Int? {
        guard usableFrame.width > 0, usableFrame.height > 0 else { return nil }
        let frames = frames(in: usableFrame)
        let x = min(max(point.x, usableFrame.minX), usableFrame.maxX)
        let y = min(max(point.y, usableFrame.minY), usableFrame.maxY)
        return frames.firstIndex { frame in
            let insideX = x >= frame.minX && (x < frame.maxX || frame.maxX == usableFrame.maxX)
            let insideY = y <= frame.maxY && (y > frame.minY || frame.minY == usableFrame.minY)
            return insideX && insideY
        }
    }
}
