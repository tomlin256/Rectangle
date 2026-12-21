/// PositionMap.swift

import Cocoa
import CryptoKit

/// The displays and how they are arranged, as a learning model keys what it learns.
enum DisplayArrangement {
    struct Display: Equatable {
        /// `ZoneStore.displayId(of:)`; nil for a display that gives none.
        let displayId: String?
        let frame: CGRect
    }

    /// The displays from left to right, and from the bottom up where two start at the same x.
    static func ordered<Element>(_ displays: [Element], frame: (Element) -> CGRect) -> [Element] {
        displays.sorted {
            let first = frame($0), second = frame($1)
            return first.minX != second.minX ? first.minX < second.minX : first.minY < second.minY
        }
    }

    /// Twelve hexadecimal digits that are the same for the same displays in the same places, in whatever
    /// order they are given, and differ when a display comes, goes, moves or changes size.
    static func id(of displays: [Display]) -> String {
        let text = ordered(displays, frame: \.frame).map { display in
            let frame = display.frame
            return "\(display.displayId ?? "?"):\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width)),\(Int(frame.height))"
        }.joined(separator: "|")
        return SHA256.hash(data: Data(text.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}

/// Every position of the active snap mode on every display, as a learning model is told of them.
struct PositionMap {
    struct Entry: Equatable {
        /// The position's id with its display before it: the display's place in
        /// `DisplayArrangement.ordered`, a slash, and `position.id`.
        let id: SnapPosition.ID
        let position: SnapPosition

        /// The display's place in `DisplayArrangement.ordered`, read back from `id`.
        var displayIndex: Int? {
            Int(id.prefix { $0 != "/" })
        }
    }

    let arrangement: String
    let entries: [Entry]

    var ids: [SnapPosition.ID] { entries.map(\.id) }

    /// What the settings call the position of `entry`: its name, with its display where there are several.
    func name(of entry: Entry) -> String {
        guard Set(entries.map(\.displayIndex)).count > 1, let index = entry.displayIndex else { return entry.position.name }
        return String(localized: "\(entry.position.name), display \(index + 1)")
    }

    func entry(withId id: SnapPosition.ID) -> Entry? {
        entries.first { $0.id == id }
    }

    /// `PlacementWeights.weights` of a window at `frame`, in AppKit screen coordinates.
    func weights(of frame: CGRect) -> [SnapPosition.ID: Double] {
        PlacementWeights.weights(of: frame, among: entries.map { (id: $0.id, frame: $0.position.frame) })
    }

    /// The position a window at `frame` rests at; nil for a window that is at none.
    func restingPosition(of frame: CGRect, least: Double = 0.5) -> SnapPosition.ID? {
        let weights = weights(of: frame)
        return ids.first { (weights[$0] ?? 0) >= least && weights[$0] == weights.values.max() }
    }

    /// The map of `displays`, each with the positions `positions` gives for it.
    static func make<Display>(displays: [Display], display: (Display) -> DisplayArrangement.Display,
                              positions: (Display) -> [SnapPosition]) -> PositionMap {
        let ordered = DisplayArrangement.ordered(displays) { display($0).frame }
        let entries = ordered.enumerated().flatMap { index, element in
            positions(element).map { Entry(id: "\(index)/\($0.id)", position: $0) }
        }
        return PositionMap(arrangement: DisplayArrangement.id(of: ordered.map(display)), entries: entries)
    }

    /// The map of the connected displays in `mode`; nil when `mode` cannot list its positions.
    static func current(mode: SnapMode = SnapModes.active, screens: [NSScreen] = NSScreen.screens) -> PositionMap? {
        guard let mode = mode as? SnapModePositions else { return nil }
        return make(displays: screens,
                    display: { DisplayArrangement.Display(displayId: ZoneStore.displayId(of: $0), frame: $0.frame) },
                    positions: mode.positions(on:))
    }
}
