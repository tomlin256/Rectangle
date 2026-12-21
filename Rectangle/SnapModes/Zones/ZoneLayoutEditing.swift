/// ZoneLayoutEditing.swift

import Foundation

/// The direction of a line in a layout: a vertical line has zones to its left and right, a horizontal one
/// has zones above and below.
enum ZoneAxis: Hashable {
    case vertical, horizontal
}

/// A straight run of edges that zones share, as long as it can be: it ends at the border of the layout or
/// where a zone lies across its line. `position` is where the line sits on the axis it crosses, and
/// `start` to `end` is the stretch it covers along its own direction, all in layout units.
struct ZoneDivider: Hashable {
    let axis: ZoneAxis
    let position: Int
    let start: Int
    let end: Int
}

/// Two zones, by index, that share one whole edge, so that together they make a rect.
struct ZonePair: Hashable {
    let first: Int
    let second: Int
}

private extension Zone {
    /// The near and far edge on the axis that a line of `axis` crosses.
    func across(_ axis: ZoneAxis) -> (min: Int, max: Int) {
        axis == .vertical ? (minX, maxX) : (minY, maxY)
    }

    /// The near and far edge in the direction that a line of `axis` runs.
    func along(_ axis: ZoneAxis) -> (min: Int, max: Int) {
        axis == .vertical ? (minY, maxY) : (minX, maxX)
    }

    mutating func setAcross(_ axis: ZoneAxis, min: Int? = nil, max: Int? = nil) {
        switch axis {
        case .vertical:
            if let min { minX = min }
            if let max { maxX = max }
        case .horizontal:
            if let min { minY = min }
            if let max { maxY = max }
        }
    }
}

/// Edits of a layout. Each gives a layout that is valid whenever the one it started from is.
extension ZoneLayout {

    /// Every divider, vertical ones first, then by position and start.
    func dividers() -> [ZoneDivider] {
        [ZoneAxis.vertical, .horizontal].flatMap { axis -> [ZoneDivider] in
            let positions = Set(zones.map { $0.across(axis).max }).filter { $0 < Self.unit }.sorted()
            return positions.flatMap { position -> [ZoneDivider] in
                // Each zone that ends at the line has one that starts there across from it, so the zones on
                // one side are enough to find the runs.
                let stretches = zones.filter { $0.across(axis).max == position }.map { $0.along(axis) }
                    .sorted { $0.min < $1.min }
                var runs: [(min: Int, max: Int)] = []
                for stretch in stretches {
                    if let last = runs.last, stretch.min <= last.max {
                        runs[runs.count - 1].max = max(last.max, stretch.max)
                    } else {
                        runs.append(stretch)
                    }
                }
                return runs.map { ZoneDivider(axis: axis, position: position, start: $0.min, end: $0.max) }
            }
        }
    }

    /// The indexes of the zones that end at `divider` and of those that start at it.
    private func zones(on divider: ZoneDivider) -> (before: [Int], after: [Int]) {
        var before: [Int] = [], after: [Int] = []
        for (index, zone) in zones.enumerated() {
            let along = zone.along(divider.axis)
            guard along.min >= divider.start, along.max <= divider.end else { continue }
            let across = zone.across(divider.axis)
            if across.max == divider.position { before.append(index) }
            if across.min == divider.position { after.append(index) }
        }
        return (before, after)
    }

    /// The positions `divider` can move to with every zone on it keeping `minimumSide`; nil when `divider`
    /// is not one of this layout's.
    func range(of divider: ZoneDivider) -> ClosedRange<Int>? {
        let (before, after) = zones(on: divider)
        guard let lower = before.map({ zones[$0].across(divider.axis).min }).max(),
              let upper = after.map({ zones[$0].across(divider.axis).max }).min(),
              lower + Self.minimumSide <= upper - Self.minimumSide else { return nil }
        return (lower + Self.minimumSide)...(upper - Self.minimumSide)
    }

    /// The layout with `divider` at `position`, or as near to it as `range(of:)` allows, and the divider
    /// where it then is. Every zone edge on the divider moves with it. A divider that is not one of this
    /// layout's changes nothing.
    func moving(_ divider: ZoneDivider, to position: Int) -> (layout: ZoneLayout, divider: ZoneDivider) {
        guard let range = range(of: divider) else { return (self, divider) }
        let position = min(max(position, range.lowerBound), range.upperBound)
        let (before, after) = zones(on: divider)
        var moved = self
        for index in before { moved.zones[index].setAcross(divider.axis, max: position) }
        for index in after { moved.zones[index].setAcross(divider.axis, min: position) }
        return (moved, ZoneDivider(axis: divider.axis, position: position, start: divider.start, end: divider.end))
    }

    /// The layout with the zone at `index` cut in two by a line of `axis` at `position`, the two halves taking
    /// its place in order: left then right, or top then bottom. Nil when `index` is not a zone or either half
    /// would be under `minimumSide`.
    func splitting(zoneAt index: Int, axis: ZoneAxis, at position: Int) -> ZoneLayout? {
        guard zones.indices.contains(index) else { return nil }
        let across = zones[index].across(axis)
        guard position - across.min >= Self.minimumSide, across.max - position >= Self.minimumSide else { return nil }
        var first = zones[index], second = zones[index]
        first.setAcross(axis, max: position)
        second.setAcross(axis, min: position)
        var split = self
        split.zones.replaceSubrange(index...index, with: [first, second])
        return split
    }

    /// The layout with the zones at `indexes` spaced evenly across the lines of `axis`: `.vertical` evens
    /// their widths, `.horizontal` their heights. Of the distinct edges those zones have on that axis, the
    /// first and last stay and the ones between are put at equal steps. Each divider at an edge between
    /// that has one of the zones on it moves whole, carrying every zone on it; a divider at the same
    /// position with none of them on it stays. A zone that reaches over several steps is as wide as they are.
    /// Nil when an index is not a zone, there are fewer than two steps, nothing would move, or the result
    /// would not be a valid layout.
    func evening(zonesAt indexes: Set<Int>, axis: ZoneAxis) -> ZoneLayout? {
        guard indexes.allSatisfy(zones.indices.contains) else { return nil }
        let edges = Set(indexes.flatMap { [zones[$0].across(axis).min, zones[$0].across(axis).max] }).sorted()
        let steps = edges.count - 1
        guard steps >= 2, let first = edges.first, let last = edges.last else { return nil }
        var target: [Int: Int] = [:]
        for (step, edge) in edges.enumerated() { target[edge] = first + (last - first) * step / steps }

        var evened = self
        for divider in dividers() where divider.axis == axis {
            guard let position = target[divider.position], position != divider.position else { continue }
            let (before, after) = zones(on: divider)
            guard !indexes.isDisjoint(with: before + after) else { continue }
            for index in before { evened.zones[index].setAcross(axis, max: position) }
            for index in after { evened.zones[index].setAcross(axis, min: position) }
        }
        return evened != self && evened.isValid ? evened : nil
    }

    /// The rect two zones make together when they share one whole edge; nil otherwise.
    private func union(_ first: Zone, _ second: Zone) -> Zone? {
        for axis in [ZoneAxis.vertical, .horizontal] {
            guard first.along(axis) == second.along(axis) else { continue }
            let (near, far) = first.across(axis).min <= second.across(axis).min ? (first, second) : (second, first)
            guard near.across(axis).max == far.across(axis).min else { continue }
            var joined = near
            joined.setAcross(axis, max: far.across(axis).max)
            return joined
        }
        return nil
    }

    /// Every pair of zones that can be combined, with `first` less than `second`, in index order.
    func mergeablePairs() -> [ZonePair] {
        zones.indices.flatMap { first in
            zones.indices.filter { $0 > first && union(zones[first], zones[$0]) != nil }
                .map { ZonePair(first: first, second: $0) }
        }
    }

    /// The layout with the two zones of `pair` combined into one, which takes the place of the lower index.
    /// Nil when the two do not share one whole edge.
    func merging(_ pair: ZonePair) -> ZoneLayout? {
        guard zones.indices.contains(pair.first), zones.indices.contains(pair.second), pair.first != pair.second,
              let joined = union(zones[pair.first], zones[pair.second]) else { return nil }
        var merged = self
        merged.zones[min(pair.first, pair.second)] = joined
        merged.zones.remove(at: max(pair.first, pair.second))
        return merged
    }
}
