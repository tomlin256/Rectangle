/// SnapZoneTests.swift

import XCTest
@testable import Rectangle

final class ZoneLayoutTests: XCTestCase {

    private func zone(_ minX: Int, _ minY: Int, _ maxX: Int, _ maxY: Int) -> Zone {
        Zone(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    /// A column on the left, and two rows on the right.
    private var threeZones: ZoneLayout {
        ZoneLayout(zones: [zone(0, 0, 4000, 10000), zone(4000, 0, 10000, 3000), zone(4000, 3000, 10000, 10000)])
    }

    private func assertInvalid(_ layout: ZoneLayout, _ expected: ZoneLayoutError,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try layout.validate(), file: file, line: line) { error in
            XCTAssertEqual(error as? ZoneLayoutError, expected, file: file, line: line)
        }
        XCTAssertFalse(layout.isValid, file: file, line: line)
    }

    func testDefaultsAreValid() throws {
        XCTAssertEqual(ZoneLayout.standard(isLandscape: true), .columns(2))
        XCTAssertEqual(ZoneLayout.standard(isLandscape: false), .rows(2))
        XCTAssertEqual(ZoneLayout.columns(2).zones, [zone(0, 0, 5000, 10000), zone(5000, 0, 10000, 10000)])
        XCTAssertEqual(ZoneLayout.rows(2).zones, [zone(0, 0, 10000, 5000), zone(0, 5000, 10000, 10000)])
        for count in 1...7 {
            XCTAssertNoThrow(try ZoneLayout.columns(count).validate(), "\(count) columns")
            XCTAssertNoThrow(try ZoneLayout.rows(count).validate(), "\(count) rows")
            XCTAssertEqual(ZoneLayout.columns(count).zones.count, count)
        }
        XCTAssertNoThrow(try threeZones.validate())
        XCTAssertTrue(threeZones.isValid)
    }

    func testValidateRejectsGapOverlapAndTooSmall() {
        assertInvalid(ZoneLayout(zones: []), .empty)
        assertInvalid(ZoneLayout(zones: [zone(0, 0, 5000, 10000)]), .gap)
        assertInvalid(ZoneLayout(zones: [zone(0, 0, 5000, 10000), zone(5000, 0, 10000, 9000)]), .gap)
        assertInvalid(ZoneLayout(zones: [zone(0, 0, 6000, 10000), zone(5000, 0, 10000, 10000)]),
                      .overlap(zone(0, 0, 6000, 10000), zone(5000, 0, 10000, 10000)))
        assertInvalid(ZoneLayout(zones: [zone(0, 0, 10000, 10000), zone(0, 0, 10000, 10000)]),
                      .overlap(zone(0, 0, 10000, 10000), zone(0, 0, 10000, 10000)))
        assertInvalid(ZoneLayout(zones: [zone(0, 0, 499, 10000), zone(499, 0, 10000, 10000)]),
                      .tooSmall(zone(0, 0, 499, 10000)))
        assertInvalid(ZoneLayout(zones: [zone(0, 0, 10000, 9501), zone(0, 9501, 10000, 10000)]),
                      .tooSmall(zone(0, 9501, 10000, 10000)))
        assertInvalid(ZoneLayout(zones: [zone(-500, 0, 5000, 10000), zone(5000, 0, 10000, 10000)]),
                      .outOfBounds(zone(-500, 0, 5000, 10000)))
        assertInvalid(ZoneLayout(zones: [zone(0, 0, 5000, 10000), zone(5000, 0, 10000, 10500)]),
                      .outOfBounds(zone(5000, 0, 10000, 10500)))
        // The least side is allowed.
        XCTAssertNoThrow(try ZoneLayout(zones: [zone(0, 0, 500, 10000), zone(500, 0, 10000, 10000)]).validate())
        XCTAssertFalse(ZoneLayoutError.gap.description.isEmpty)
        XCTAssertTrue(ZoneLayoutError.tooSmall(zone(0, 0, 499, 10000)).description.contains("500"))
    }

    func testFramesCoverUsableFrame() {
        let landscape = CGRect(x: 0, y: 0, width: 1440, height: 870)
        XCTAssertEqual(ZoneLayout.columns(2).frames(in: landscape),
                       [CGRect(x: 0, y: 0, width: 720, height: 870), CGRect(x: 720, y: 0, width: 720, height: 870)])
        // y is measured from the top in a layout and from the bottom in a frame.
        XCTAssertEqual(threeZones.frames(in: landscape),
                       [CGRect(x: 0, y: 0, width: 576, height: 870),
                        CGRect(x: 576, y: 609, width: 864, height: 261),
                        CGRect(x: 576, y: 0, width: 864, height: 609)])

        // Sizes that do not divide evenly, on a display placed away from the origin.
        let frames = [landscape, CGRect(x: -1081, y: 133, width: 1079, height: 1893), CGRect(x: 7, y: 3, width: 1001, height: 997)]
        let layouts = [ZoneLayout.columns(3), .rows(3), .columns(7), threeZones]
        for frame in frames {
            for layout in layouts {
                let zoneFrames = layout.frames(in: frame)
                XCTAssertEqual(zoneFrames.count, layout.zones.count)
                var area: CGFloat = 0
                for (index, zoneFrame) in zoneFrames.enumerated() {
                    XCTAssertTrue(frame.contains(zoneFrame), "\(zoneFrame) in \(frame)")
                    XCTAssertEqual(zoneFrame, zoneFrame.integral, "whole points")
                    for other in zoneFrames[(index + 1)...] {
                        XCTAssertTrue(zoneFrame.intersection(other).isEmpty, "\(zoneFrame) and \(other)")
                    }
                    area += zoneFrame.width * zoneFrame.height
                }
                XCTAssertEqual(area, frame.width * frame.height, "no seam between zones of \(layout.zones.count) in \(frame)")
            }
        }
    }

    func testFramesWithGap() {
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        XCTAssertEqual(ZoneLayout.columns(2).frames(in: frame, gap: 10),
                       [CGRect(x: 10, y: 10, width: 485, height: 780), CGRect(x: 505, y: 10, width: 485, height: 780)],
                       "the full gap at the border, half at the shared edge")
        XCTAssertEqual(ZoneLayout.rows(2).frames(in: frame, gap: 10),
                       [CGRect(x: 10, y: 405, width: 980, height: 385), CGRect(x: 10, y: 10, width: 980, height: 385)])
        XCTAssertEqual(ZoneLayout.rows(2).frames(in: frame, gap: 10, skipTopGap: true),
                       [CGRect(x: 10, y: 405, width: 980, height: 395), CGRect(x: 10, y: 10, width: 980, height: 385)],
                       "only the top border loses its gap")
        XCTAssertEqual(ZoneLayout.columns(1).frames(in: frame, gap: 10), [frame.insetBy(dx: 10, dy: 10)])
        XCTAssertEqual(ZoneLayout.columns(2).frames(in: frame, gap: 0), ZoneLayout.columns(2).frames(in: frame))
        // A gap wider than a zone leaves it empty rather than inside out.
        let narrow = ZoneLayout.columns(2).frames(in: CGRect(x: 0, y: 0, width: 20, height: 800), gap: 10)
        XCTAssertEqual(narrow.map(\.width), [0, 0])
    }

    func testZoneAtPoint() {
        let frame = CGRect(x: 100, y: 50, width: 1000, height: 800)
        let layout = threeZones   // the column ends at x 500; the rows meet at y 610
        XCTAssertEqual(layout.zoneIndex(at: CGPoint(x: 300, y: 400), in: frame), 0)
        XCTAssertEqual(layout.zoneIndex(at: CGPoint(x: 800, y: 700), in: frame), 1)
        XCTAssertEqual(layout.zoneIndex(at: CGPoint(x: 800, y: 300), in: frame), 2)
        // A shared edge belongs to the zone to its right, or below it.
        XCTAssertEqual(layout.zoneIndex(at: CGPoint(x: 500, y: 400), in: frame), 2)
        XCTAssertEqual(layout.zoneIndex(at: CGPoint(x: 499.5, y: 400), in: frame), 0)
        XCTAssertEqual(layout.zoneIndex(at: CGPoint(x: 800, y: 610), in: frame), 2)
        XCTAssertEqual(layout.zoneIndex(at: CGPoint(x: 800, y: 610.5), in: frame), 1)
        // The border of the frame is inside it.
        XCTAssertEqual(layout.zoneIndex(at: CGPoint(x: 100, y: 50), in: frame), 0)
        XCTAssertEqual(layout.zoneIndex(at: CGPoint(x: 1100, y: 850), in: frame), 1)
        XCTAssertEqual(layout.zoneIndex(at: CGPoint(x: 1100, y: 50), in: frame), 2)
        // Outside the frame counts as the nearest point inside: under the menu bar, over the Dock.
        XCTAssertEqual(layout.zoneIndex(at: CGPoint(x: 800, y: 880), in: frame), 1)
        XCTAssertEqual(layout.zoneIndex(at: CGPoint(x: 0, y: 0), in: frame), 0)
        XCTAssertEqual(layout.zoneIndex(at: CGPoint(x: 5000, y: -20), in: frame), 2)
        XCTAssertNil(layout.zoneIndex(at: CGPoint(x: 300, y: 400), in: .zero))
        // Every point of a frame is in exactly one zone.
        for x in stride(from: frame.minX, through: frame.maxX, by: 12.5) {
            for y in stride(from: frame.minY, through: frame.maxY, by: 12.5) {
                XCTAssertNotNil(layout.zoneIndex(at: CGPoint(x: x, y: y), in: frame), "(\(x), \(y))")
            }
        }
    }

    func testCodableRoundTrip() throws {
        let data = try JSONEncoder().encode(threeZones)
        XCTAssertEqual(try JSONDecoder().decode(ZoneLayout.self, from: data), threeZones)

        let stored = #"{"zones":[{"minX":0,"minY":0,"maxX":10000,"maxY":2500},{"minX":0,"minY":2500,"maxX":10000,"maxY":10000}]}"#
        let decoded = try JSONDecoder().decode(ZoneLayout.self, from: Data(stored.utf8))
        XCTAssertEqual(decoded.zones, [zone(0, 0, 10000, 2500), zone(0, 2500, 10000, 10000)])
        XCTAssertThrowsError(try JSONDecoder().decode(ZoneLayout.self, from: Data(#"{"zones":[{"minX":0}]}"#.utf8)))

        let byDisplay = ["A": threeZones, "B": ZoneLayout.rows(3)]
        let roundTripped = try JSONDecoder().decode([String: ZoneLayout].self, from: JSONEncoder().encode(byDisplay))
        XCTAssertEqual(roundTripped, byDisplay)
    }
}

final class ZoneLayoutEditingTests: XCTestCase {

    private func zone(_ minX: Int, _ minY: Int, _ maxX: Int, _ maxY: Int) -> Zone {
        Zone(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    private func divider(_ axis: ZoneAxis, _ position: Int, _ start: Int, _ end: Int) -> ZoneDivider {
        ZoneDivider(axis: axis, position: position, start: start, end: end)
    }

    /// Two columns over two rows, the lines meeting in a cross.
    private var grid: ZoneLayout {
        ZoneLayout(zones: [zone(0, 0, 5000, 5000), zone(5000, 0, 10000, 5000),
                           zone(0, 5000, 5000, 10000), zone(5000, 5000, 10000, 10000)])
    }

    /// Two rows, the top one cut at 4000 and the bottom one at 6000.
    private var offsetRows: ZoneLayout {
        ZoneLayout(zones: [zone(0, 0, 4000, 5000), zone(4000, 0, 10000, 5000),
                           zone(0, 5000, 6000, 10000), zone(6000, 5000, 10000, 10000)])
    }

    /// Four zones turning round a fifth in the middle: a layout that no sequence of splits gives.
    private func pinwheel() throws -> ZoneLayout {
        let cuts = [0, 3000, 7000, 10000]
        var layout = ZoneLayout(zones: (0..<3).flatMap { row in
            (0..<3).map { self.zone(cuts[$0], cuts[row], cuts[$0 + 1], cuts[row + 1]) }
        })
        let joins = [(zone(0, 0, 3000, 3000), zone(3000, 0, 7000, 3000)),            // top
                     (zone(7000, 0, 10000, 3000), zone(7000, 3000, 10000, 7000)),    // right
                     (zone(3000, 7000, 7000, 10000), zone(7000, 7000, 10000, 10000)),// bottom
                     (zone(0, 3000, 3000, 7000), zone(0, 7000, 3000, 10000))]        // left
        for (first, second) in joins {
            let pair = ZonePair(first: try XCTUnwrap(layout.zones.firstIndex(of: first)),
                                second: try XCTUnwrap(layout.zones.firstIndex(of: second)))
            layout = try XCTUnwrap(layout.merging(pair))
        }
        return layout
    }

    func testDividersOfGridAndOfOffsetRows() {
        XCTAssertEqual(ZoneLayout.columns(1).dividers(), [])
        XCTAssertEqual(ZoneLayout.columns(3).dividers(),
                       [divider(.vertical, 3333, 0, 10000), divider(.vertical, 6666, 0, 10000)])
        XCTAssertEqual(ZoneLayout.rows(2).dividers(), [divider(.horizontal, 5000, 0, 10000)])
        // Lines that cross run on through the crossing.
        XCTAssertEqual(grid.dividers(), [divider(.vertical, 5000, 0, 10000), divider(.horizontal, 5000, 0, 10000)])
        // A line stops where a zone lies across it.
        XCTAssertEqual(offsetRows.dividers(),
                       [divider(.vertical, 4000, 0, 5000), divider(.vertical, 6000, 5000, 10000),
                        divider(.horizontal, 5000, 0, 10000)])
        // Two runs on one line, apart from each other.
        let apart = ZoneLayout(zones: [zone(0, 0, 5000, 3000), zone(5000, 0, 10000, 3000), zone(0, 3000, 10000, 7000),
                                       zone(0, 7000, 5000, 10000), zone(5000, 7000, 10000, 10000)])
        XCTAssertNoThrow(try apart.validate())
        XCTAssertEqual(apart.dividers().filter { $0.axis == .vertical },
                       [divider(.vertical, 5000, 0, 3000), divider(.vertical, 5000, 7000, 10000)])
    }

    func testMoveClampsAtMinimum() throws {
        let layout = ZoneLayout.columns(3)
        let first = divider(.vertical, 3333, 0, 10000)
        XCTAssertEqual(layout.range(of: first), 500...6166, "up to the least width of the middle column")
        XCTAssertEqual(layout.moving(first, to: 2000).layout.zones.map(\.maxX), [2000, 6666, 10000])
        XCTAssertEqual(layout.moving(first, to: 2000).divider, divider(.vertical, 2000, 0, 10000))
        XCTAssertEqual(layout.moving(first, to: -400).layout.zones[0], zone(0, 0, 500, 10000))
        XCTAssertEqual(layout.moving(first, to: 9999).layout.zones[1], zone(6166, 0, 6666, 10000))
        XCTAssertEqual(layout.moving(first, to: 9999).divider.position, 6166)
        XCTAssertEqual(layout.moving(first, to: 3333).layout, layout)
        for position in [-400, 500, 2000, 6166, 9999] {
            XCTAssertNoThrow(try layout.moving(first, to: position).layout.validate(), "to \(position)")
        }

        // A divider this layout does not have moves nothing.
        let stranger = divider(.vertical, 4000, 0, 10000)
        XCTAssertNil(layout.range(of: stranger))
        XCTAssertEqual(layout.moving(stranger, to: 2000).layout, layout)
        XCTAssertEqual(layout.moving(stranger, to: 2000).divider, stranger)

        // Zones already at the least width leave the divider nowhere to go.
        let tight = ZoneLayout(zones: [zone(0, 0, 500, 10000), zone(500, 0, 1000, 10000), zone(1000, 0, 10000, 10000)])
        XCTAssertEqual(tight.range(of: divider(.vertical, 500, 0, 10000)), 500...500)
        XCTAssertEqual(tight.moving(divider(.vertical, 500, 0, 10000), to: 300).layout, tight)
    }

    func testMoveCarriesEveryZoneOnTheDivider() throws {
        // The line through the cross moves all four zones.
        let moved = grid.moving(divider(.vertical, 5000, 0, 10000), to: 6500)
        XCTAssertEqual(moved.layout.zones, [zone(0, 0, 6500, 5000), zone(6500, 0, 10000, 5000),
                                            zone(0, 5000, 6500, 10000), zone(6500, 5000, 10000, 10000)])
        XCTAssertNoThrow(try moved.layout.validate())
        XCTAssertEqual(grid.moving(divider(.horizontal, 5000, 0, 10000), to: 2500).layout.zones.map(\.minY), [0, 0, 2500, 2500])

        // A divider that stops at a zone moves only its own two.
        let top = offsetRows.moving(divider(.vertical, 4000, 0, 5000), to: 7000)
        XCTAssertEqual(top.layout.zones, [zone(0, 0, 7000, 5000), zone(7000, 0, 10000, 5000),
                                          zone(0, 5000, 6000, 10000), zone(6000, 5000, 10000, 10000)])
        XCTAssertNoThrow(try top.layout.validate())
        // The line between the rows is bounded by the nearest edge on each side.
        XCTAssertEqual(offsetRows.range(of: divider(.horizontal, 5000, 0, 10000)), 500...9500)
        let rows = offsetRows.moving(divider(.horizontal, 5000, 0, 10000), to: 8000)
        XCTAssertEqual(rows.layout.zones.map(\.maxY), [8000, 8000, 10000, 10000])
        XCTAssertNoThrow(try rows.layout.validate())
        // Moved onto the same line, two dividers become one run.
        let joined = offsetRows.moving(divider(.vertical, 4000, 0, 5000), to: 6000).layout
        XCTAssertEqual(joined.dividers().filter { $0.axis == .vertical }, [divider(.vertical, 6000, 0, 10000)])
    }

    func testSplitBothAxesAndRefusedWhenTooSmall() throws {
        let layout = ZoneLayout.columns(2)
        let vertical = try XCTUnwrap(layout.splitting(zoneAt: 1, axis: .vertical, at: 8000))
        XCTAssertEqual(vertical.zones, [zone(0, 0, 5000, 10000), zone(5000, 0, 8000, 10000), zone(8000, 0, 10000, 10000)])
        XCTAssertNoThrow(try vertical.validate())
        let horizontal = try XCTUnwrap(layout.splitting(zoneAt: 0, axis: .horizontal, at: 2500))
        XCTAssertEqual(horizontal.zones, [zone(0, 0, 5000, 2500), zone(0, 2500, 5000, 10000), zone(5000, 0, 10000, 10000)])
        XCTAssertNoThrow(try horizontal.validate())

        XCTAssertNotNil(layout.splitting(zoneAt: 0, axis: .vertical, at: 500), "the least width is allowed")
        XCTAssertNotNil(layout.splitting(zoneAt: 0, axis: .vertical, at: 4500))
        XCTAssertNil(layout.splitting(zoneAt: 0, axis: .vertical, at: 499))
        XCTAssertNil(layout.splitting(zoneAt: 0, axis: .vertical, at: 4501))
        XCTAssertNil(layout.splitting(zoneAt: 0, axis: .vertical, at: 7000), "outside the zone")
        XCTAssertNil(layout.splitting(zoneAt: 0, axis: .vertical, at: 0))
        XCTAssertNil(layout.splitting(zoneAt: 2, axis: .vertical, at: 5000), "no such zone")
        XCTAssertNil(layout.splitting(zoneAt: -1, axis: .horizontal, at: 5000))
        let thin = ZoneLayout(zones: [zone(0, 0, 900, 10000), zone(900, 0, 10000, 10000)])
        XCTAssertNil(thin.splitting(zoneAt: 0, axis: .vertical, at: 450), "too narrow to cut anywhere")
        XCTAssertNotNil(thin.splitting(zoneAt: 0, axis: .horizontal, at: 5000))
    }

    func testMergeablePairsNeedAWholeSharedEdge() throws {
        XCTAssertEqual(ZoneLayout.columns(1).mergeablePairs(), [])
        XCTAssertEqual(ZoneLayout.columns(3).mergeablePairs(), [ZonePair(first: 0, second: 1), ZonePair(first: 1, second: 2)])
        XCTAssertEqual(grid.mergeablePairs(), [ZonePair(first: 0, second: 1), ZonePair(first: 0, second: 2),
                                               ZonePair(first: 1, second: 3), ZonePair(first: 2, second: 3)],
                       "neighbours, never the diagonal")
        // The rows meet along part of an edge only, so only the zones within a row combine.
        XCTAssertEqual(offsetRows.mergeablePairs(), [ZonePair(first: 0, second: 1), ZonePair(first: 2, second: 3)])

        XCTAssertEqual(try XCTUnwrap(grid.merging(ZonePair(first: 0, second: 2))).zones,
                       [zone(0, 0, 5000, 10000), zone(5000, 0, 10000, 5000), zone(5000, 5000, 10000, 10000)])
        XCTAssertEqual(grid.merging(ZonePair(first: 2, second: 0)), grid.merging(ZonePair(first: 0, second: 2)),
                       "either order, and the result takes the lower index")
        XCTAssertNil(grid.merging(ZonePair(first: 0, second: 3)))
        XCTAssertNil(grid.merging(ZonePair(first: 0, second: 0)))
        XCTAssertNil(grid.merging(ZonePair(first: 0, second: 4)))
        XCTAssertNil(offsetRows.merging(ZonePair(first: 0, second: 2)))
        for pair in grid.mergeablePairs() {
            XCTAssertNoThrow(try XCTUnwrap(grid.merging(pair)).validate())
        }
    }

    func testMergeThenSplitRoundTrips() throws {
        let merged = try XCTUnwrap(grid.merging(ZonePair(first: 0, second: 1)))
        XCTAssertEqual(merged.zones.first, zone(0, 0, 10000, 5000))
        XCTAssertEqual(merged.splitting(zoneAt: 0, axis: .vertical, at: 5000), grid)

        let split = try XCTUnwrap(ZoneLayout.rows(2).splitting(zoneAt: 1, axis: .horizontal, at: 7000))
        XCTAssertEqual(split.merging(ZonePair(first: 1, second: 2)), .rows(2))

        // Down to one zone and back up.
        var layout = grid
        while let pair = layout.mergeablePairs().first {
            layout = try XCTUnwrap(layout.merging(pair))
        }
        XCTAssertEqual(layout, .columns(1))
    }

    func testPinwheelFromMerges() throws {
        let layout = try pinwheel()
        XCTAssertNoThrow(try layout.validate())
        XCTAssertEqual(Set(layout.zones), [zone(0, 0, 7000, 3000), zone(7000, 0, 10000, 7000), zone(3000, 7000, 10000, 10000),
                                           zone(0, 3000, 3000, 10000), zone(3000, 3000, 7000, 7000)])
        XCTAssertEqual(layout.mergeablePairs(), [], "no two zones of a pinwheel make a rect")
        XCTAssertEqual(layout.dividers(), [divider(.vertical, 3000, 3000, 10000), divider(.vertical, 7000, 0, 7000),
                                           divider(.horizontal, 3000, 0, 7000), divider(.horizontal, 7000, 3000, 10000)])

        let right = divider(.vertical, 7000, 0, 7000)
        XCTAssertEqual(layout.range(of: right), 3500...9500)
        let moved = layout.moving(right, to: 8000).layout
        XCTAssertNoThrow(try moved.validate())
        XCTAssertEqual(Set(moved.zones), [zone(0, 0, 8000, 3000), zone(8000, 0, 10000, 7000), zone(3000, 7000, 10000, 10000),
                                          zone(0, 3000, 3000, 10000), zone(3000, 3000, 8000, 7000)])
        for divider in layout.dividers() {
            let range = try XCTUnwrap(layout.range(of: divider))
            for position in [range.lowerBound, range.upperBound, 0, 10000] {
                XCTAssertNoThrow(try layout.moving(divider, to: position).layout.validate(), "\(divider) to \(position)")
            }
        }
    }

    /// SplitMix64: the same sequence on every run.
    private struct Generator {
        var state: UInt64
        mutating func next(below bound: Int) -> Int {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return Int((z ^ (z >> 31)) % UInt64(bound))
        }
    }

    func testRandomEditsStayValid() throws {
        var generator = Generator(state: 20261221)
        var layout = ZoneLayout.columns(2)
        var moves = 0, splits = 0, merges = 0, mostZones = 0
        for step in 0..<500 {
            let before = layout
            // Past a dozen zones, merge more than split, so the layout grows and shrinks.
            let choice = generator.next(below: layout.zones.count > 12 ? 4 : 3)
            switch choice {
            case 0:
                let dividers = layout.dividers()
                guard !dividers.isEmpty else { continue }
                let divider = dividers[generator.next(below: dividers.count)]
                let result = layout.moving(divider, to: generator.next(below: ZoneLayout.unit + 1))
                XCTAssertTrue(result.layout.dividers().contains { $0.axis == result.divider.axis && $0.position == result.divider.position
                    && $0.start <= result.divider.start && $0.end >= result.divider.end }, "step \(step): the moved divider is one of the layout's")
                layout = result.layout
                moves += 1
            case 1:
                let index = generator.next(below: layout.zones.count)
                let axis: ZoneAxis = generator.next(below: 2) == 0 ? .vertical : .horizontal
                if let split = layout.splitting(zoneAt: index, axis: axis, at: generator.next(below: ZoneLayout.unit + 1)) {
                    XCTAssertEqual(split.zones.count, layout.zones.count + 1)
                    layout = split
                    splits += 1
                }
            default:
                let pairs = layout.mergeablePairs()
                guard !pairs.isEmpty else { continue }
                let merged = try XCTUnwrap(layout.merging(pairs[generator.next(below: pairs.count)]))
                XCTAssertEqual(merged.zones.count, layout.zones.count - 1)
                layout = merged
                merges += 1
            }
            XCTAssertNoThrow(try layout.validate(), "step \(step), from \(before.zones)")
            mostZones = max(mostZones, layout.zones.count)
        }
        XCTAssertGreaterThan(moves, 50)
        XCTAssertGreaterThan(splits, 20)
        XCTAssertGreaterThan(merges, 20)
        XCTAssertGreaterThan(mostZones, 5, "the walk reached layouts with many zones")
    }
}

final class ZoneStoreTests: XCTestCase {

    private let key = "snapZoneLayoutsTest"
    private var setting: JSONDefault<[String: ZoneLayout]>!
    private var center: NotificationCenter!
    private var reports: [String] = []
    private var store: ZoneStore!

    private let threeColumns = ZoneLayout.columns(3)
    private let controlOption = Int(NSEvent.ModifierFlags([.control, .option]).rawValue)
    private let broken = ZoneLayout(zones: [Zone(minX: 0, minY: 0, maxX: 4000, maxY: 10000)])

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: key)
        setting = JSONDefault<[String: ZoneLayout]>(key: key)
        center = NotificationCenter()
        reports = []
        store = ZoneStore(setting: setting, center: center, report: { [unowned self] in self.reports.append($0) })
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: key)
        super.tearDown()
    }

    private func changes() -> (observer: NSObjectProtocol, seen: () -> [String]) {
        var seen: [String] = []
        let observer = center.addObserver(forName: .snapZoneLayoutsChanged, object: nil, queue: nil) {
            seen.append($0.object as? String ?? "")
        }
        return (observer, { seen })
    }

    func testStoreFallsBackToDefaultPerOrientation() {
        XCTAssertEqual(store.layout(forDisplay: "A", isLandscape: true), .columns(2))
        XCTAssertEqual(store.layout(forDisplay: "A", isLandscape: false), .rows(2))
        XCTAssertFalse(store.hasLayout(forDisplay: "A"))
        XCTAssertNil(store.problem(forDisplay: "A"))
        XCTAssertTrue(reports.isEmpty, "a display with no layout of its own is nothing to report")
        XCTAssertNil(setting.value, "reading stores nothing")
    }

    func testStoreSavesPerDisplay() throws {
        let (observer, seen) = changes()
        defer { center.removeObserver(observer) }

        try store.save(threeColumns, forDisplay: "A")
        XCTAssertEqual(store.layout(forDisplay: "A", isLandscape: true), threeColumns)
        XCTAssertEqual(store.layout(forDisplay: "A", isLandscape: false), threeColumns, "its own layout, whatever its orientation")
        XCTAssertEqual(store.layout(forDisplay: "B", isLandscape: true), .columns(2), "another display is not affected")
        XCTAssertTrue(store.hasLayout(forDisplay: "A"))
        XCTAssertEqual(seen(), ["A"])

        try store.save(.rows(3), forDisplay: "B")
        XCTAssertEqual(store.layout(forDisplay: "A", isLandscape: true), threeColumns)
        XCTAssertEqual(store.layout(forDisplay: "B", isLandscape: true), .rows(3))
        XCTAssertEqual(seen(), ["A", "B"])

        // A second store on the same setting reads what the first wrote, as after a restart.
        let reread = JSONDefault<[String: ZoneLayout]>(key: key)
        XCTAssertEqual(ZoneStore(setting: reread).layout(forDisplay: "B", isLandscape: true), .rows(3))

        store.reset(forDisplay: "A")
        XCTAssertFalse(store.hasLayout(forDisplay: "A"))
        XCTAssertEqual(store.layout(forDisplay: "A", isLandscape: true), .columns(2))
        XCTAssertEqual(store.layout(forDisplay: "B", isLandscape: true), .rows(3))
        XCTAssertEqual(seen(), ["A", "B", "A"])
        store.reset(forDisplay: "A")
        XCTAssertEqual(seen(), ["A", "B", "A"], "nothing to reset, nothing announced")
    }

    func testSaveRefusesAnInvalidLayoutAndAMissingDisplay() throws {
        let (observer, seen) = changes()
        defer { center.removeObserver(observer) }

        XCTAssertThrowsError(try store.save(broken, forDisplay: "A")) {
            XCTAssertEqual($0 as? ZoneStoreError, .invalidLayout(.gap))
        }
        XCTAssertThrowsError(try store.save(threeColumns, forDisplay: nil)) {
            XCTAssertEqual($0 as? ZoneStoreError, .noDisplayId)
        }
        XCTAssertFalse(store.hasLayout(forDisplay: "A"))
        XCTAssertNil(setting.value)
        XCTAssertEqual(seen(), [])
        XCTAssertTrue(ZoneStoreError.noDisplayId.description.contains("UUID"))
        XCTAssertTrue(ZoneStoreError.invalidLayout(.gap).description.contains("uncovered"))

        XCTAssertEqual(store.layout(forDisplay: nil, isLandscape: false), .rows(2))
        XCTAssertEqual(store.layout(forDisplay: nil, isLandscape: true), .columns(2))
        XCTAssertEqual(reports.count, 1, "a display with no id is reported, once")
        XCTAssertTrue(reports[0].contains("UUID"))
    }

    func testInvalidStoredLayoutGivesDefault() throws {
        setting.typedValue = ["A": broken, "B": threeColumns]
        XCTAssertEqual(store.problem(forDisplay: "A"), .gap)
        XCTAssertNil(store.problem(forDisplay: "B"))
        XCTAssertEqual(store.layout(forDisplay: "A", isLandscape: true), .columns(2))
        XCTAssertEqual(store.layout(forDisplay: "A", isLandscape: true), .columns(2))
        XCTAssertEqual(reports.count, 1, "reported once, however often it is read")
        XCTAssertTrue(reports[0].contains("display A"))
        XCTAssertTrue(reports[0].contains("snapZoneLayouts"))
        XCTAssertTrue(reports[0].contains("uncovered"))
        XCTAssertEqual(setting.typedValue?["A"], broken, "the stored layout is not repaired or dropped")
        XCTAssertEqual(store.layout(forDisplay: "B", isLandscape: true), threeColumns)

        // Saving a good layout replaces it, and a later fault is reported afresh.
        try store.save(.rows(2), forDisplay: "A")
        XCTAssertNil(store.problem(forDisplay: "A"))
        XCTAssertEqual(store.layout(forDisplay: "A", isLandscape: true), .rows(2))
        setting.typedValue = ["A": broken]
        _ = store.layout(forDisplay: "A", isLandscape: true)
        XCTAssertEqual(reports.count, 2)

        // Text that is not a layout at all reads as no layouts.
        setting.load(from: CodableDefault(string: "not json"))
        XCTAssertEqual(store.layout(forDisplay: "A", isLandscape: true), .columns(2))
    }

    func testDisplayIdOfARealScreen() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let id = try XCTUnwrap(ZoneStore.displayId(of: screen))
        XCTAssertNotNil(UUID(uuidString: id), "\(id) is a UUID")
        XCTAssertEqual(ZoneStore.displayId(of: screen), id)
        XCTAssertEqual(store.layout(for: screen), .standard(isLandscape: screen.frame.isLandscape))
        try store.save(threeColumns, forDisplay: id)
        XCTAssertEqual(store.layout(for: screen), threeColumns)
    }

    func testSettingsDefaults() {
        let saved = (Defaults.snapPeek.enabled, Defaults.snapPeekModifiers.value, Defaults.snapPeekHoldDelay.value)
        defer { (Defaults.snapPeek.enabled, Defaults.snapPeekModifiers.value, Defaults.snapPeekHoldDelay.value) = saved }
        XCTAssertEqual(controlOption, 786432, "the default the declaration spells out is Control with Option")
        let entries = Dictionary(uniqueKeysWithValues: SettingsCatalog.entries.map { ($0.key, $0) })
        XCTAssertEqual(entries["snapPeekModifiers"]?.defaultValue.int, controlOption)
        XCTAssertEqual(entries["snapPeekHoldDelay"]?.defaultValue.float, 0.3)
        XCTAssertEqual(entries["snapPeek"]?.defaultValue.bool, true)
        XCTAssertNil(entries["snapZoneLayouts"]?.defaultValue.string)
        XCTAssertEqual(Defaults.snapZoneLayouts.key, "snapZoneLayouts")
        XCTAssertEqual(Defaults.snapPeek.key, "snapPeek")
        XCTAssertEqual(Defaults.snapPeekModifiers.key, "snapPeekModifiers")
        XCTAssertEqual(Defaults.snapPeekHoldDelay.key, "snapPeekHoldDelay")
    }

    func testSettingsExportAndImport() throws {
        let keys = ["snapZoneLayouts", "snapPeek", "snapPeekModifiers", "snapPeekHoldDelay"]
        // `Defaults.load` also applies the file's shortcuts; they are put back afterwards.
        let shortcutKeys = WindowAction.active.map(\.name)
        let savedShortcuts = shortcutKeys.map { UserDefaults.standard.object(forKey: $0) }
        let savedLayouts = Defaults.snapZoneLayouts.value
        let saved = (Defaults.snapPeek.enabled, Defaults.snapPeekModifiers.value, Defaults.snapPeekHoldDelay.value)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            Defaults.snapZoneLayouts.load(from: CodableDefault(string: savedLayouts))
            if savedLayouts == nil { UserDefaults.standard.removeObject(forKey: "snapZoneLayouts") }
            (Defaults.snapPeek.enabled, Defaults.snapPeekModifiers.value, Defaults.snapPeekHoldDelay.value) = saved
            for (key, value) in zip(shortcutKeys, savedShortcuts) {
                if let value { UserDefaults.standard.set(value, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
            try? FileManager.default.removeItem(at: directory)
        }

        for key in keys {
            XCTAssertEqual(Defaults.array.filter { $0.key == key }.count, 1, "\(key) is registered once")
        }

        let shared = ZoneStore(setting: Defaults.snapZoneLayouts, center: center)
        try shared.save(threeColumns, forDisplay: "export-test")
        Defaults.snapPeek.enabled = false
        Defaults.snapPeekModifiers.value = Int(NSEvent.ModifierFlags.option.rawValue)
        Defaults.snapPeekHoldDelay.value = 1.5
        let exported = try XCTUnwrap(Defaults.encoded())
        let converted = try XCTUnwrap(Defaults.convert(jsonString: exported)).defaults
        XCTAssertEqual(converted["snapPeek"]?.bool, false)
        XCTAssertEqual(converted["snapPeekModifiers"]?.int, Int(NSEvent.ModifierFlags.option.rawValue))
        XCTAssertEqual(converted["snapPeekHoldDelay"]?.float, 1.5)
        XCTAssertEqual(converted["snapZoneLayouts"]?.string?.contains("export-test"), true)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("RectangleConfig.json")
        try exported.write(to: file, atomically: true, encoding: .utf8)
        shared.reset(forDisplay: "export-test")
        Defaults.snapPeek.enabled = true
        Defaults.snapPeekModifiers.value = controlOption
        Defaults.snapPeekHoldDelay.value = 0.3
        XCTAssertEqual(shared.layout(forDisplay: "export-test", isLandscape: true), .columns(2))

        Defaults.load(fileUrl: file, notificationCenter: NotificationCenter())
        XCTAssertEqual(shared.layout(forDisplay: "export-test", isLandscape: true), threeColumns)
        XCTAssertFalse(Defaults.snapPeek.enabled)
        XCTAssertEqual(Defaults.snapPeekModifiers.value, Int(NSEvent.ModifierFlags.option.rawValue))
        XCTAssertEqual(Defaults.snapPeekHoldDelay.value, 1.5)
    }
}
