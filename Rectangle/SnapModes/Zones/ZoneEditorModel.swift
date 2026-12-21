/// ZoneEditorModel.swift

import Cocoa

/// One display's zone layout while it is being edited: the working copy, what the mouse does to it, and
/// undo. Points are in AppKit screen coordinates throughout. Nothing is stored until `save()`.
final class ZoneEditorModel {
    /// How near the cursor must be to a divider to take hold of it.
    static let hitTolerance: CGFloat = 6
    /// How near a divider or a split must come to a snap position to land on it.
    static let snapTolerance: CGFloat = 8
    static let mergeButtonRadius: CGFloat = 14
    /// Halves, thirds and quarters of the layout, in layout units.
    static let snapFractions = [2500, 3333, 5000, 6667, 7500]

    enum Hit: Equatable {
        case mergeButton(ZonePair)
        case divider(ZoneDivider)
        case zone(Int)
    }

    let displayId: String?
    let usableFrame: CGRect
    let isLandscape: Bool
    private let store: ZoneStore
    private let original: ZoneLayout

    private(set) var layout: ZoneLayout {
        didSet {
            guard layout != oldValue else { return }
            // An index names another zone once zones are added or removed.
            if layout.zones.count != oldValue.zones.count { selection = [] }
            onChange?()
        }
    }
    /// The indexes of the zones picked out for `makeEven`. Empty whenever the number of zones changes.
    private(set) var selection: Set<Int> = [] {
        didSet { if selection != oldValue { onChange?() } }
    }
    /// Called after each change to `layout` or `selection`.
    var onChange: (() -> Void)?

    private var undoStack: [ZoneLayout] = []
    /// The divider the mouse holds, where it is now.
    private(set) var draggedDivider: ZoneDivider?
    /// Where the mouse went down in a zone, for a click that splits it.
    private var pressedInZone: CGPoint?

    init(displayId: String?, usableFrame: CGRect, isLandscape: Bool, store: ZoneStore = .shared) {
        self.displayId = displayId
        self.usableFrame = usableFrame
        self.isLandscape = isLandscape
        self.store = store
        original = store.layout(forDisplay: displayId, isLandscape: isLandscape)
        layout = original
    }

    // MARK: - Geometry

    private var unit: CGFloat { CGFloat(ZoneLayout.unit) }

    func x(ofUnits units: Int) -> CGFloat { usableFrame.minX + usableFrame.width * CGFloat(units) / unit }
    func y(ofUnits units: Int) -> CGFloat { usableFrame.maxY - usableFrame.height * CGFloat(units) / unit }

    /// The position of `point` on the axis that a line of `axis` crosses, in layout units.
    func units(of point: CGPoint, across axis: ZoneAxis) -> Int {
        let fraction = axis == .vertical ? (point.x - usableFrame.minX) / usableFrame.width
                                         : (usableFrame.maxY - point.y) / usableFrame.height
        return Int((fraction * unit).rounded())
    }

    /// The frame of each zone, with no gap between them.
    var zoneFrames: [CGRect] { layout.frames(in: usableFrame) }

    /// The two ends of `divider`.
    func line(of divider: ZoneDivider) -> (from: CGPoint, to: CGPoint) {
        switch divider.axis {
        case .vertical:
            let x = x(ofUnits: divider.position)
            return (CGPoint(x: x, y: y(ofUnits: divider.start)), CGPoint(x: x, y: y(ofUnits: divider.end)))
        case .horizontal:
            let y = y(ofUnits: divider.position)
            return (CGPoint(x: x(ofUnits: divider.start), y: y), CGPoint(x: x(ofUnits: divider.end), y: y))
        }
    }

    /// Each pair of zones that can be combined, with the middle of the edge they share, where its button is.
    var mergeButtons: [(pair: ZonePair, center: CGPoint)] {
        layout.mergeablePairs().map { pair in
            let first = layout.zones[pair.first], second = layout.zones[pair.second]
            if first.minY == second.minY, first.maxY == second.maxY {
                let shared = first.maxX == second.minX ? first.maxX : first.minX
                return (pair, CGPoint(x: x(ofUnits: shared), y: (y(ofUnits: first.minY) + y(ofUnits: first.maxY)) / 2))
            }
            let shared = first.maxY == second.minY ? first.maxY : first.minY
            return (pair, CGPoint(x: (x(ofUnits: first.minX) + x(ofUnits: first.maxX)) / 2, y: y(ofUnits: shared)))
        }
    }

    /// The number of each zone, its size in points and its share of the usable frame.
    var zoneLabels: [(title: String, detail: String)] {
        zip(layout.zones, zoneFrames).enumerated().map { index, pair in
            let (zone, frame) = pair
            let share = "\(Int((CGFloat(zone.width) / 100).rounded()))% × \(Int((CGFloat(zone.height) / 100).rounded()))%"
            return ("\(index + 1)", "\(SnapPeekContent.sizeText(frame.size)) · \(share)")
        }
    }

    /// What is under `point`: a combine button first, then a divider within `hitTolerance`, then a zone.
    func hit(at point: CGPoint) -> Hit? {
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot() }
        if let button = mergeButtons.first(where: { distance($0.center, point) <= Self.mergeButtonRadius }) {
            return .mergeButton(button.pair)
        }
        let near = layout.dividers().compactMap { divider -> (ZoneDivider, CGFloat)? in
            let line = line(of: divider)
            let nearest = CGPoint(x: min(max(point.x, min(line.from.x, line.to.x)), max(line.from.x, line.to.x)),
                                  y: min(max(point.y, min(line.from.y, line.to.y)), max(line.from.y, line.to.y)))
            let away = distance(nearest, point)
            return away <= Self.hitTolerance ? (divider, away) : nil
        }
        if let nearest = near.min(by: { $0.1 < $1.1 }) { return .divider(nearest.0) }
        guard usableFrame.insetBy(dx: -0.5, dy: -0.5).contains(point) else { return nil }
        return layout.zoneIndex(at: point, in: usableFrame).map(Hit.zone)
    }

    /// `units` moved onto a snap position when one is within `snapTolerance` of it: a half, third or quarter
    /// of the layout, the lines in `extra`, or a divider of the same axis other than `excluding`.
    func snapped(_ units: Int, axis: ZoneAxis, excluding: ZoneDivider? = nil, extra: [Int] = []) -> Int {
        let length = axis == .vertical ? usableFrame.width : usableFrame.height
        guard length > 0 else { return units }
        let tolerance = Self.snapTolerance / length * unit
        let others = layout.dividers().filter { $0.axis == axis && $0 != excluding }.map(\.position)
        let candidates = Self.snapFractions + extra + others
        guard let nearest = candidates.min(by: { abs($0 - units) < abs($1 - units) }),
              CGFloat(abs(nearest - units)) <= tolerance else { return units }
        return nearest
    }

    // MARK: - Edits

    var canUndo: Bool { !undoStack.isEmpty }
    var isDirty: Bool { layout != original }

    private func change(to newLayout: ZoneLayout) {
        guard newLayout != layout else { return }
        undoStack.append(layout)
        layout = newLayout
    }

    func undo() {
        guard draggedDivider == nil, let previous = undoStack.popLast() else { return }
        layout = previous
    }

    /// Puts back the standard layout for the display's orientation. Undoable, like any edit.
    func reset() {
        change(to: .standard(isLandscape: isLandscape))
    }

    func merge(_ pair: ZonePair) {
        if let merged = layout.merging(pair) { change(to: merged) }
    }

    /// Adds the zone at `point` to the selection, or takes it out if it is there. False when `point` is on a
    /// combine button, on a divider or in no zone, which changes nothing.
    @discardableResult
    func toggleSelection(at point: CGPoint) -> Bool {
        guard draggedDivider == nil, case .zone(let index)? = hit(at: point) else { return false }
        selection.formSymmetricDifference([index])
        return true
    }

    func clearSelection() {
        selection = []
    }

    /// The zones `makeEven` acts on: the selected ones, or every zone when none is selected.
    var zonesToEven: Set<Int> {
        selection.isEmpty ? Set(layout.zones.indices) : selection
    }

    /// Whether `makeEven(axis)` would change the layout.
    func canMakeEven(_ axis: ZoneAxis) -> Bool {
        draggedDivider == nil && layout.evening(zonesAt: zonesToEven, axis: axis) != nil
    }

    /// Spaces `zonesToEven` evenly, as `ZoneLayout.evening` does: `.vertical` evens widths, `.horizontal`
    /// heights. One edit to undo. The selection stays. False when it would change nothing or give a layout
    /// that is not valid, and while a divider is held.
    @discardableResult
    func makeEven(_ axis: ZoneAxis) -> Bool {
        guard draggedDivider == nil, let evened = layout.evening(zonesAt: zonesToEven, axis: axis) else { return false }
        change(to: evened)
        return true
    }

    /// The position a split of the zone at `point` would have, and the line it would draw; nil when
    /// `point` is in no zone or the zone is too small to split there.
    func splitPreview(at point: CGPoint, horizontal: Bool, snap: Bool) -> (index: Int, axis: ZoneAxis, position: Int, from: CGPoint, to: CGPoint)? {
        guard case .zone(let index)? = hit(at: point) else { return nil }
        let axis: ZoneAxis = horizontal ? .horizontal : .vertical
        let zone = layout.zones[index]
        var position = units(of: point, across: axis)
        if snap {
            let middle = axis == .vertical ? (zone.minX + zone.maxX) / 2 : (zone.minY + zone.maxY) / 2
            position = snapped(position, axis: axis, extra: [middle])
        }
        guard layout.splitting(zoneAt: index, axis: axis, at: position) != nil else { return nil }
        switch axis {
        case .vertical:
            let x = x(ofUnits: position)
            return (index, axis, position, CGPoint(x: x, y: y(ofUnits: zone.minY)), CGPoint(x: x, y: y(ofUnits: zone.maxY)))
        case .horizontal:
            let y = y(ofUnits: position)
            return (index, axis, position, CGPoint(x: x(ofUnits: zone.minX), y: y), CGPoint(x: x(ofUnits: zone.maxX), y: y))
        }
    }

    /// Splits the zone at `point` there: by a vertical line, or a horizontal one with `horizontal`.
    @discardableResult
    func split(at point: CGPoint, horizontal: Bool, snap: Bool) -> Bool {
        guard let preview = splitPreview(at: point, horizontal: horizontal, snap: snap),
              let split = layout.splitting(zoneAt: preview.index, axis: preview.axis, at: preview.position) else { return false }
        change(to: split)
        return true
    }

    // MARK: - Mouse

    /// A press at `point`: combines the pair whose button is there, takes hold of the divider there, or
    /// notes the zone there for a click.
    func mouseDown(at point: CGPoint) {
        pressedInZone = nil
        switch hit(at: point) {
        case .mergeButton(let pair): merge(pair)
        case .divider(let divider):
            undoStack.append(layout)
            draggedDivider = divider
        case .zone: pressedInZone = point
        case nil: break
        }
    }

    /// The held divider follows the mouse, landing on snap positions unless `snap` is off.
    func mouseDragged(to point: CGPoint, snap: Bool) {
        guard let divider = draggedDivider else { return }
        var position = units(of: point, across: divider.axis)
        if snap { position = snapped(position, axis: divider.axis, excluding: divider) }
        let moved = layout.moving(divider, to: position)
        draggedDivider = moved.divider
        layout = moved.layout
    }

    /// A release at `point`: lets go of a held divider, or completes a click in a zone by splitting it.
    func mouseUp(at point: CGPoint, horizontal: Bool, snap: Bool) {
        if draggedDivider != nil {
            draggedDivider = nil
            // A divider put back where it was is no edit.
            if undoStack.last == layout { undoStack.removeLast() }
        } else if pressedInZone != nil {
            split(at: point, horizontal: horizontal, snap: snap)
        }
        pressedInZone = nil
    }

    // MARK: - Saving

    /// Stores the layout for the display if it was changed. Throws what `ZoneStore.save` throws.
    func save() throws {
        guard isDirty else { return }
        try store.save(layout, forDisplay: displayId)
    }
}

/// The layouts of every display, edited together and saved or discarded together.
final class ZoneEditorSession {
    let models: [ZoneEditorModel]

    init(models: [ZoneEditorModel]) {
        self.models = models
    }

    var isDirty: Bool { models.contains(where: \.isDirty) }

    /// Saves each display's layout that was changed. Throws at the first that cannot be saved; those before
    /// it stay saved.
    func save() throws {
        for model in models { try model.save() }
    }
}
