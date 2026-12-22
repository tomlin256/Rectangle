/// SnapZoneTests.swift

import XCTest
@testable import Rectangle

extension XCTestCase {
    /// Puts back the settings that only the snap areas read once the test is over. The areas are restored as
    /// stored too: setting `typedValue` to nil stores "null", which other tests take for areas of the user's.
    func restoreSnapAreaSettingsAfterTest() {
        let edges = Defaults.snapBeforeReachingEdges.value
        let belowMenuBar = Defaults.cornerSnapAreaBelowMenuBar.enabled
        let cornerSize = Defaults.cornerSnapAreaSize.value
        let areas = [Defaults.landscapeSnapAreas, Defaults.portraitSnapAreas].map { ($0, $0.typedValue, $0.value) }
        addTeardownBlock {
            Defaults.snapBeforeReachingEdges.value = edges
            Defaults.cornerSnapAreaBelowMenuBar.enabled = belowMenuBar
            Defaults.cornerSnapAreaSize.value = cornerSize
            for (setting, typed, stored) in areas {
                setting.typedValue = typed
                setting.value = stored
            }
        }
    }
}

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

    func testEveningSpacesColumnsAndRows() throws {
        let columns = ZoneLayout(zones: [zone(0, 0, 2000, 10000), zone(2000, 0, 5000, 10000), zone(5000, 0, 10000, 10000)])
        XCTAssertEqual(columns.evening(zonesAt: [0, 1, 2], axis: .vertical), .columns(3))
        XCTAssertNil(columns.evening(zonesAt: [0, 1, 2], axis: .horizontal), "columns have one step down")
        // Two of the three: the edge between them goes to the middle of the two, the third keeps its size.
        XCTAssertEqual(columns.evening(zonesAt: [0, 1], axis: .vertical)?.zones.map(\.maxX), [2500, 5000, 10000])
        XCTAssertEqual(columns.evening(zonesAt: [1, 2], axis: .vertical)?.zones.map(\.maxX), [2000, 6000, 10000])

        let rows = ZoneLayout(zones: [zone(0, 0, 10000, 6000), zone(0, 6000, 10000, 9000), zone(0, 9000, 10000, 10000)])
        XCTAssertEqual(rows.evening(zonesAt: [0, 1, 2], axis: .horizontal), .rows(3))
        XCTAssertNil(rows.evening(zonesAt: [0, 1, 2], axis: .vertical))
    }

    func testEveningASubsetLeavesTheRestAlone() throws {
        // A column on the left and three rows on the right.
        let layout = ZoneLayout(zones: [zone(0, 0, 4000, 10000), zone(4000, 0, 10000, 2000),
                                        zone(4000, 2000, 10000, 5000), zone(4000, 5000, 10000, 10000)])
        let evened = try XCTUnwrap(layout.evening(zonesAt: [1, 2, 3], axis: .horizontal))
        XCTAssertEqual(evened.zones, [zone(0, 0, 4000, 10000), zone(4000, 0, 10000, 3333),
                                      zone(4000, 3333, 10000, 6666), zone(4000, 6666, 10000, 10000)])
        XCTAssertNil(layout.evening(zonesAt: [1, 2, 3], axis: .vertical), "the three rows have one step across")
        // The column and one row, across: the line between them runs the whole height, so every row moves.
        XCTAssertEqual(layout.evening(zonesAt: [0, 1], axis: .vertical)?.zones.map(\.minX), [0, 5000, 5000, 5000])
    }

    func testEveningMovesWholeDividersThatTouchAChosenZone() throws {
        // Three columns over two rows, each line running the whole height.
        let cuts = [0, 2000, 5000, 10000]
        let sixZones = ZoneLayout(zones: [0, 5000].flatMap { top in
            (0..<3).map { self.zone(cuts[$0], top, cuts[$0 + 1], top + 5000) }
        })
        let evened = try XCTUnwrap(sixZones.evening(zonesAt: [0, 1, 2], axis: .vertical))
        XCTAssertEqual(evened.zones.map(\.maxX), [3333, 6666, 10000, 3333, 6666, 10000],
                       "the bottom row is on the same dividers, so it moves with the top")

        // Three rows, the top and the bottom one cut at 4000: two dividers at one position.
        let twoDividers = ZoneLayout(zones: [zone(0, 0, 4000, 3000), zone(4000, 0, 10000, 3000), zone(0, 3000, 10000, 7000),
                                             zone(0, 7000, 4000, 10000), zone(4000, 7000, 10000, 10000)])
        XCTAssertEqual(twoDividers.dividers().filter { $0.axis == .vertical }.count, 2)
        let top = try XCTUnwrap(twoDividers.evening(zonesAt: [0, 1], axis: .vertical))
        XCTAssertEqual(top.zones.map(\.maxX), [5000, 10000, 10000, 4000, 10000], "the bottom divider touches no chosen zone")
        XCTAssertEqual(top.zones.map(\.minX), [0, 5000, 0, 0, 4000])

        // Each row's own line moves to its own third.
        let offset = try XCTUnwrap(offsetRows.evening(zonesAt: [0, 1, 2, 3], axis: .vertical))
        XCTAssertEqual(offset.zones, [zone(0, 0, 3333, 5000), zone(3333, 0, 10000, 5000),
                                      zone(0, 5000, 6666, 10000), zone(6666, 5000, 10000, 10000)])
    }

    func testEveningRefused() throws {
        XCTAssertNil(ZoneLayout.columns(3).evening(zonesAt: [0, 1, 2], axis: .vertical), "already even")
        XCTAssertNil(ZoneLayout.columns(3).evening(zonesAt: [1], axis: .vertical), "one zone has one step")
        XCTAssertNil(ZoneLayout.columns(3).evening(zonesAt: [], axis: .vertical))
        XCTAssertNil(ZoneLayout.columns(3).evening(zonesAt: [0, 3], axis: .vertical), "3 is not a zone")
        XCTAssertNil(ZoneLayout.columns(3).evening(zonesAt: [-1, 0, 1], axis: .vertical))
        XCTAssertNil(grid.evening(zonesAt: [0, 1, 2, 3], axis: .vertical))
        XCTAssertNil(grid.evening(zonesAt: [0, 1, 2, 3], axis: .horizontal))

        // The line at 8000 runs the whole height. Evening the top row would take it to 6666, left of the
        // edge at 7400 of the bottom zone that ends on it.
        let blocked = ZoneLayout(zones: [zone(0, 0, 2000, 5000), zone(2000, 0, 8000, 5000), zone(8000, 0, 10000, 5000),
                                         zone(0, 5000, 7400, 10000), zone(7400, 5000, 8000, 10000), zone(8000, 5000, 10000, 10000)])
        XCTAssertNoThrow(try blocked.validate())
        XCTAssertNil(blocked.evening(zonesAt: [0, 1, 2], axis: .vertical))
        // The same with that edge at 6400: the zone would keep its sides in order but be 266 wide.
        var squeezed = blocked
        squeezed.zones[3].maxX = 6400
        squeezed.zones[4].minX = 6400
        XCTAssertNoThrow(try squeezed.validate())
        XCTAssertNil(squeezed.evening(zonesAt: [0, 1, 2], axis: .vertical))
        XCTAssertNotNil(squeezed.evening(zonesAt: [0, 1], axis: .vertical), "the line at 2000 alone is free to move")

        // Seven columns of 500 and an eighth of 6500.
        var narrow = ZoneLayout(zones: [zone(0, 0, 3500, 10000), zone(3500, 0, 10000, 10000)])
        for index in 0..<6 {
            narrow = try XCTUnwrap(narrow.splitting(zoneAt: index, axis: .vertical, at: 500 * (index + 1)))
        }
        XCTAssertEqual(narrow.zones.count, 8)
        XCTAssertNil(narrow.evening(zonesAt: Set(0..<7), axis: .vertical), "500 each, already even")
        XCTAssertNotNil(narrow.evening(zonesAt: Set(0..<8), axis: .vertical), "1250 each")
    }

    func testEveningAPinwheelSpacesItsLines() throws {
        var layout = try pinwheel()
        layout = layout.moving(divider(.vertical, 3000, 3000, 10000), to: 2000).layout
        XCTAssertNoThrow(try layout.validate())
        let evened = try XCTUnwrap(layout.evening(zonesAt: Set(layout.zones.indices), axis: .vertical))
        XCTAssertNoThrow(try evened.validate())
        XCTAssertEqual(Set(evened.zones.flatMap { [$0.minX, $0.maxX] }), [0, 3333, 6666, 10000])
        XCTAssertEqual(Set(layout.zones.flatMap { [$0.minX, $0.maxX] }), [0, 2000, 7000, 10000])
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

    func testRandomEveningStaysValid() throws {
        var generator = Generator(state: 8)
        var layout = ZoneLayout.columns(2)
        var evened = 0, refused = 0
        for step in 0..<400 {
            let before = layout
            if layout.zones.count < 9 {
                let axis: ZoneAxis = generator.next(below: 2) == 0 ? .vertical : .horizontal
                layout = layout.splitting(zoneAt: generator.next(below: layout.zones.count), axis: axis,
                                          at: generator.next(below: ZoneLayout.unit + 1)) ?? layout
            } else if let pair = layout.mergeablePairs().first {
                layout = try XCTUnwrap(layout.merging(pair))
            }
            let chosen = Set(layout.zones.indices.filter { _ in generator.next(below: 2) == 0 })
            let axis: ZoneAxis = generator.next(below: 2) == 0 ? .vertical : .horizontal
            if let result = layout.evening(zonesAt: chosen, axis: axis) {
                XCTAssertNoThrow(try result.validate(), "step \(step), \(chosen) \(axis) of \(layout.zones)")
                XCTAssertEqual(result.zones.count, layout.zones.count)
                XCTAssertNotEqual(result, layout)
                layout = result
                evened += 1
            } else {
                refused += 1
            }
            XCTAssertNoThrow(try layout.validate(), "step \(step), from \(before.zones)")
        }
        XCTAssertGreaterThan(evened, 30)
        XCTAssertGreaterThan(refused, 30)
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
        XCTAssertEqual(controlOption, 786432, "the default the declaration spells out is Control with Option")
        let entries = Dictionary(uniqueKeysWithValues: SettingsCatalog.entries.map { ($0.key, $0) })
        XCTAssertEqual(entries["snapPeekModifiers"]?.defaultValue.int, controlOption)
        XCTAssertEqual(entries["snapZoneSkipModifiers"]?.defaultValue.int, Int(NSEvent.ModifierFlags.shift.rawValue))
        XCTAssertEqual(Defaults.snapZoneModifiers.key, "snapZoneSkipModifiers")
        XCTAssertEqual(entries["snapZoneKeyAction"]?.defaultValue.int, ZoneKeyAction.snap.rawValue)
        XCTAssertEqual(Defaults.snapZoneKeyAction.key, "snapZoneKeyAction")
        XCTAssertEqual(ZoneKeyAction.allCases.map(\.rawValue), [0, 1], "stored values")
        XCTAssertEqual(entries["snapPeekHoldDelay"]?.defaultValue.float, 0.3)
        XCTAssertEqual(entries["snapPeek"]?.defaultValue.bool, true)
        XCTAssertNil(entries["snapZoneLayouts"]?.defaultValue.string)
        XCTAssertEqual(Defaults.snapZoneLayouts.key, "snapZoneLayouts")
        XCTAssertEqual(Defaults.snapPeek.key, "snapPeek")
        XCTAssertEqual(Defaults.snapPeekModifiers.key, "snapPeekModifiers")
        XCTAssertEqual(Defaults.snapPeekHoldDelay.key, "snapPeekHoldDelay")
    }

    func testSettingsExportAndImport() throws {
        let keys = ["snapZoneLayouts", "snapZoneSkipModifiers", "snapZoneKeyAction", "snapPeek", "snapPeekModifiers",
                    "snapPeekHoldDelay"]
        // `Defaults.load` also applies the file's shortcuts; they are put back afterwards.
        let shortcutKeys = WindowAction.active.map(\.name)
        let savedShortcuts = shortcutKeys.map { UserDefaults.standard.object(forKey: $0) }
        let savedLayouts = Defaults.snapZoneLayouts.value
        let saved = (Defaults.snapPeek.enabled, Defaults.snapPeekModifiers.value, Defaults.snapPeekHoldDelay.value)
        let savedKey = (Defaults.snapZoneModifiers.value, Defaults.snapZoneKeyAction.value)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            Defaults.snapZoneLayouts.load(from: CodableDefault(string: savedLayouts))
            if savedLayouts == nil { UserDefaults.standard.removeObject(forKey: "snapZoneLayouts") }
            (Defaults.snapPeek.enabled, Defaults.snapPeekModifiers.value, Defaults.snapPeekHoldDelay.value) = saved
            (Defaults.snapZoneModifiers.value, Defaults.snapZoneKeyAction.value) = savedKey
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
        Defaults.snapZoneModifiers.value = Defaults.noZoneModifiers
        Defaults.snapZoneKeyAction.value = .dropFree
        let exported = try XCTUnwrap(Defaults.encoded())
        let converted = try XCTUnwrap(Defaults.convert(jsonString: exported)).defaults
        XCTAssertEqual(converted["snapPeek"]?.bool, false)
        XCTAssertEqual(converted["snapPeekModifiers"]?.int, Int(NSEvent.ModifierFlags.option.rawValue))
        XCTAssertEqual(converted["snapPeekHoldDelay"]?.float, 1.5)
        XCTAssertEqual(converted["snapZoneSkipModifiers"]?.int, Defaults.noZoneModifiers)
        XCTAssertEqual(converted["snapZoneKeyAction"]?.int, ZoneKeyAction.dropFree.rawValue)
        XCTAssertEqual(converted["snapZoneLayouts"]?.string?.contains("export-test"), true)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("RectangleConfig.json")
        try exported.write(to: file, atomically: true, encoding: .utf8)
        shared.reset(forDisplay: "export-test")
        Defaults.snapPeek.enabled = true
        Defaults.snapPeekModifiers.value = controlOption
        Defaults.snapPeekHoldDelay.value = 0.3
        Defaults.snapZoneModifiers.value = 131072
        Defaults.snapZoneKeyAction.value = .snap
        XCTAssertEqual(shared.layout(forDisplay: "export-test", isLandscape: true), .columns(2))

        Defaults.load(fileUrl: file, notificationCenter: NotificationCenter())
        XCTAssertEqual(shared.layout(forDisplay: "export-test", isLandscape: true), threeColumns)
        XCTAssertFalse(Defaults.snapPeek.enabled)
        XCTAssertEqual(Defaults.snapPeekModifiers.value, Int(NSEvent.ModifierFlags.option.rawValue))
        XCTAssertEqual(Defaults.snapPeekHoldDelay.value, 1.5)
        XCTAssertEqual(Defaults.snapZoneModifiers.value, Defaults.noZoneModifiers, "off survives an export")
        XCTAssertEqual(Defaults.snapZoneKeyAction.value, .dropFree)
    }
}

/// Records what a mode asks the peek to show.
final class RecordingPeekPresenter: SnapPeekPresenting {
    var shows: [[(screen: NSScreen, content: SnapPeekContent)]] = []
    var hides = 0
    var isShown = false
    var edit: (title: String, action: () -> Void)?
    /// The title of the Edit button offered at each show; nil where none was.
    var editTitles: [String?] = []

    func show(_ contents: [(screen: NSScreen, content: SnapPeekContent)]) {
        shows.append(contents)
        editTitles.append(edit?.title)
        isShown = true
    }

    func hide() {
        hides += 1
        isShown = false
    }
}

final class ZoneSnapModeTests: XCTestCase {

    private final class WindowElement: AccessibilityElement {
        var currentFrame = CGRect(x: 120, y: 120, width: 800, height: 600)
        var writes: [CGRect] = []
        override var frame: CGRect { currentFrame }
        override func setFrame(_ frame: CGRect, adjustSizeFirst: Bool = true, adjustPosition: Bool = true) {
            currentFrame = frame
            writes.append(frame)
        }
    }

    private final class Manager: SnappingManager {
        override func unsnapRestore(windowId: CGWindowID, currentRect: CGRect, cursorLoc: CGPoint?) {}
    }

    private let key = "snapZoneLayoutsTest"
    private var store: ZoneStore!
    private var presenter: RecordingPeekPresenter!
    private var peek: SnapPeekManager!
    private var peekSnapping: SnappingManager!
    private var activeMode: SnapMode = SnapModes.rectangle
    private var screen: NSScreen!
    private var gap = ZoneSnapMode.Gap(size: 0, skipTop: false)
    /// The modifier keys the mode is told are down, the ones it is told to act on, and what they do. With no
    /// keys to act on, as each test starts, every drag snaps.
    private var heldModifiers: NSEvent.ModifierFlags = []
    private var keyModifiers: NSEvent.ModifierFlags = []
    private var keyAction = ZoneKeyAction.snap
    private var saved: (snapping: Bool?, mode: String?, modifiers: Int, haptic: Bool?) = (nil, nil, 0, nil)
    private var savedRegistered: [SnapMode] = []
    private var savedActions: [CGWindowID: RectangleAction] = [:]
    private var savedRestoreRects: [CGWindowID: CGRect] = [:]

    /// A 1440 by 900 display with a 30 pt menu bar, and a second one to its right.
    private var left: ZoneSnapMode.Display {
        .init(screen: screen, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
              usableFrame: CGRect(x: 0, y: 0, width: 1440, height: 870), displayId: "L")
    }
    private var right: ZoneSnapMode.Display {
        .init(screen: screen, frame: CGRect(x: 1440, y: 0, width: 1000, height: 900),
              usableFrame: CGRect(x: 1440, y: 0, width: 1000, height: 900), displayId: "R")
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        UserDefaults.standard.removeObject(forKey: key)
        store = ZoneStore(setting: JSONDefault<[String: ZoneLayout]>(key: key), center: NotificationCenter())
        presenter = RecordingPeekPresenter()
        screen = try XCTUnwrap(NSScreen.screens.first)
        gap = ZoneSnapMode.Gap(size: 0, skipTop: false)
        heldModifiers = []
        keyModifiers = []
        keyAction = .snap
        saved = (Defaults.windowSnapping.enabled, Defaults.snapMode.value, Defaults.snapModifiers.value,
                 Defaults.hapticFeedbackOnSnap.enabled)
        savedRegistered = SnapModes.registered
        savedActions = AppDelegate.windowHistory.lastRectangleActions
        savedRestoreRects = AppDelegate.windowHistory.restoreRects
        // The manager listens for no events of its own: the tests hand it each one.
        Defaults.windowSnapping.enabled = false
        Defaults.hapticFeedbackOnSnap.enabled = false
        Defaults.snapModifiers.value = 0
        Defaults.snapMode.value = nil
        // A peek of the tests' own, which shows through the recording presenter and never by the modifiers.
        peekSnapping = Manager()
        peekSnapping.isFullScreen = false
        activeMode = SnapModes.rectangle
        peek = SnapPeekManager(presenter: presenter, scheduler: ManualPeekScheduler(),
                               settings: { .init(enabled: false, modifiers: [], holdDelay: 0.3) },
                               activeMode: { [unowned self] in self.activeMode }, cursor: { .zero })
        peek.attach(snapping: peekSnapping)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: key)
        peek = nil
        peekSnapping = nil
        activeMode = SnapModes.rectangle
        Defaults.windowSnapping.enabled = saved.snapping
        Defaults.snapMode.value = saved.mode
        Defaults.snapModifiers.value = saved.modifiers
        Defaults.hapticFeedbackOnSnap.enabled = saved.haptic
        SnapModes.registered = savedRegistered
        AppDelegate.windowHistory.lastRectangleActions = savedActions
        AppDelegate.windowHistory.restoreRects = savedRestoreRects
        super.tearDown()
    }

    private func mode(_ displays: [ZoneSnapMode.Display]? = nil) -> ZoneSnapMode {
        let mode = ZoneSnapMode(store: store, displays: { [unowned self] in displays ?? [self.left, self.right] },
                                gap: { [unowned self] in self.gap }, peek: { [unowned self] in self.peek },
                                modifiers: { [unowned self] in self.heldModifiers },
                                keyModifiers: { [unowned self] in self.keyModifiers },
                                keyAction: { [unowned self] in self.keyAction })
        activeMode = mode
        return mode
    }

    private func frame(_ target: SnapTarget?) -> CGRect? {
        if case .frame(let rect)? = target?.placement { return rect }
        return nil
    }

    private var drag: SnapDrag { SnapDrag(manager: Manager(), windowId: nil, windowElement: nil) }

    private func mouse(_ type: CGEventType, at point: CGPoint) throws -> NSEvent {
        let cgEvent = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type,
                                            mouseCursorPosition: point, mouseButton: .left))
        return try XCTUnwrap(NSEvent(cgEvent: cgEvent))
    }

    func testZoneModeIsRegisteredAndPickerShows() {
        XCTAssertEqual(SnapModes.registered.map(\.id), ["rectangle", "zones"], "the test host's launch registered it")
        SnapModes.registerExtraModes()
        SnapModes.registerExtraModes()
        XCTAssertEqual(SnapModes.registered.map(\.id), ["rectangle", "zones"])
        XCTAssertTrue(SnapModes.mode(withId: "zones") === ZoneSnapMode.shared)
        XCTAssertTrue(SnapModes.active === SnapModes.rectangle, "registered, not selected")

        let model = SnapModePickerModel()
        XCTAssertTrue(model.isShown)
        XCTAssertEqual(model.options.map(\.id), ["rectangle", "zones"])
        XCTAssertEqual(model.options.last?.name, ZoneSnapMode.shared.displayName)
        model.selectedId = "zones"
        XCTAssertTrue(SnapModes.active === ZoneSnapMode.shared)
    }

    /// The Snap Areas pane hides these settings in Zone mode, so none of them may change a target.
    func testSnapAreaSettingsLeaveTheZoneTargetsAlone() {
        restoreSnapAreaSettingsAfterTest()
        let mode = mode()
        // Corners, edges, just inside the edges, below the menu bar, and the middle, on both displays.
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 899), CGPoint(x: 15, y: 860), CGPoint(x: 720, y: 899),
                      CGPoint(x: 100, y: 780), CGPoint(x: 700, y: 400), CGPoint(x: 1439, y: 450),
                      CGPoint(x: 1445, y: 5), CGPoint(x: 2439, y: 899), CGPoint(x: 1900, y: 450)]
        func targets() -> [SnapTarget?] { points.map { mode.target(at: $0, drag: drag, prior: nil) } }

        Defaults.snapBeforeReachingEdges.value = 0
        Defaults.cornerSnapAreaBelowMenuBar.enabled = true
        Defaults.cornerSnapAreaSize.value = 20
        let before = targets()
        XCTAssertFalse(before.contains(nil), "every point is over a zone")

        Defaults.snapBeforeReachingEdges.value = 20
        XCTAssertEqual(targets(), before)
        Defaults.cornerSnapAreaBelowMenuBar.enabled = false
        XCTAssertEqual(targets(), before)
        Defaults.cornerSnapAreaSize.value = 200
        XCTAssertEqual(targets(), before)
        Defaults.landscapeSnapAreas.typedValue = [.t: SnapAreaConfig(action: .leftHalf)]
        XCTAssertEqual(targets(), before)
        Defaults.portraitSnapAreas.typedValue = [.t: SnapAreaConfig(action: .leftHalf)]
        XCTAssertEqual(targets(), before)
    }

    func testTargetIsZoneUnderCursor() throws {
        let mode = mode()
        // The standard layout: two columns.
        XCTAssertEqual(frame(mode.target(at: CGPoint(x: 300, y: 400), drag: drag, prior: nil)),
                       CGRect(x: 0, y: 0, width: 720, height: 870))
        XCTAssertEqual(frame(mode.target(at: CGPoint(x: 1000, y: 400), drag: drag, prior: nil)),
                       CGRect(x: 720, y: 0, width: 720, height: 870))
        XCTAssertEqual(mode.target(at: CGPoint(x: 300, y: 400), drag: drag, prior: nil)?.screen, screen)
        XCTAssertNil(mode.target(at: CGPoint(x: 300, y: 400), drag: drag, prior: nil)?.action)
        // Under the menu bar the zone below is meant.
        XCTAssertEqual(frame(mode.target(at: CGPoint(x: 300, y: 895), drag: drag, prior: nil)),
                       CGRect(x: 0, y: 0, width: 720, height: 870))
        // The other display has its own layout.
        try store.save(.rows(2), forDisplay: "R")
        XCTAssertEqual(frame(mode.target(at: CGPoint(x: 1500, y: 800), drag: drag, prior: nil)),
                       CGRect(x: 1440, y: 450, width: 1000, height: 450))
        XCTAssertEqual(frame(mode.target(at: CGPoint(x: 2440, y: 0), drag: drag, prior: nil)),
                       CGRect(x: 1440, y: 0, width: 1000, height: 450))
        XCTAssertNil(mode.target(at: CGPoint(x: 3000, y: 400), drag: drag, prior: nil), "on no display")
        XCTAssertNil(mode.target(at: CGPoint(x: 300, y: -5), drag: drag, prior: nil))

        // A saved layout and the gap between windows both show in the target.
        try store.save(.columns(3), forDisplay: "L")
        gap = ZoneSnapMode.Gap(size: 10, skipTop: false)
        XCTAssertEqual(frame(mode.target(at: CGPoint(x: 700, y: 400), drag: drag, prior: nil)),
                       CGRect(x: 485, y: 10, width: 470, height: 850))
        gap = ZoneSnapMode.Gap(size: 10, skipTop: true)
        XCTAssertEqual(frame(mode.target(at: CGPoint(x: 700, y: 400), drag: drag, prior: nil)),
                       CGRect(x: 485, y: 10, width: 470, height: 860))
        let target = try XCTUnwrap(mode.target(at: CGPoint(x: 700, y: 400), drag: drag, prior: nil))
        XCTAssertEqual(mode.previewRect(for: target, window: Window(id: nil, rect: .zero), drag: drag),
                       CGRect(x: 485, y: 10, width: 470, height: 860), "the footprint shows where the window will be")
    }

    func testTargetChangesOnlyAcrossZones() {
        let mode = mode()
        let first = mode.target(at: CGPoint(x: 100, y: 100), drag: drag, prior: nil)
        XCTAssertEqual(mode.target(at: CGPoint(x: 600, y: 800), drag: drag, prior: first), first)
        XCTAssertEqual(mode.target(at: CGPoint(x: 719, y: 0), drag: drag, prior: first), first)
        XCTAssertNotEqual(mode.target(at: CGPoint(x: 720, y: 100), drag: drag, prior: first), first)
        XCTAssertNotEqual(mode.target(at: CGPoint(x: 1500, y: 100), drag: drag, prior: first), first)
    }

    func testSkipModifiersGiveNoTarget() {
        (keyModifiers, keyAction) = (.shift, .dropFree)
        let mode = mode()
        let point = CGPoint(x: 300, y: 400)
        let first = mode.target(at: point, drag: drag, prior: nil)
        XCTAssertNotNil(first)
        heldModifiers = .shift
        XCTAssertTrue(mode.dropsFree)
        XCTAssertNil(mode.target(at: point, drag: drag, prior: first), "held: the window drops where it is")
        XCTAssertNil(mode.target(at: CGPoint(x: 1500, y: 100), drag: drag, prior: nil), "on every display")
        // Caps Lock and Fn are not modifier keys that count.
        heldModifiers = [.shift, .capsLock, .function]
        XCTAssertNil(mode.target(at: point, drag: drag, prior: first))
        heldModifiers = []
        XCTAssertEqual(mode.target(at: point, drag: drag, prior: nil), first, "let go: it snaps again")
    }

    func testOtherModifiersStillSnap() {
        (keyModifiers, keyAction) = (.shift, .dropFree)
        let mode = mode()
        let point = CGPoint(x: 300, y: 400)
        for held: NSEvent.ModifierFlags in [[], [.shift, .option], [.control, .option], .command, .capsLock] {
            heldModifiers = held
            XCTAssertFalse(mode.dropsFree, "\(held.rawValue)")
            XCTAssertNotNil(mode.target(at: point, drag: drag, prior: nil), "\(held.rawValue)")
        }
        keyModifiers = [.control, .shift]
        heldModifiers = .shift
        XCTAssertNotNil(mode.target(at: point, drag: drag, prior: nil), "one key of a set of two is not the set")
        heldModifiers = [.control, .shift]
        XCTAssertNil(mode.target(at: point, drag: drag, prior: nil))
    }

    func testNoKeyAlwaysSnaps() {
        let mode = mode()
        for action in ZoneKeyAction.allCases {
            keyAction = action
            for held: NSEvent.ModifierFlags in [[], .shift, .capsLock] {
                heldModifiers = held
                XCTAssertFalse(mode.dropsFree, "\(action) \(held.rawValue)")
                XCTAssertNotNil(mode.target(at: CGPoint(x: 300, y: 400), drag: drag, prior: nil))
            }
        }
    }

    /// Runs `body` with the key settings as they are when neither has been set, and puts them back.
    private func withDefaultKeySettings(_ body: () throws -> Void) rethrows {
        let saved = (Defaults.snapZoneModifiers.value, Defaults.snapZoneKeyAction.value)
        defer { (Defaults.snapZoneModifiers.value, Defaults.snapZoneKeyAction.value) = saved }
        Defaults.snapZoneModifiers.value = 131072
        Defaults.snapZoneKeyAction.value = .snap
        try body()
    }

    /// A mode that takes the key and its action from the settings.
    private func modeFromSettings() -> ZoneSnapMode {
        ZoneSnapMode(store: store, displays: { [unowned self] in [self.left] },
                     gap: { [unowned self] in self.gap }, peek: { [unowned self] in self.peek },
                     modifiers: { [unowned self] in self.heldModifiers })
    }

    func testPlainDragHasNoTargetByDefault() {
        // Settings that were never stored read as Shift, and snapping while it is held.
        XCTAssertEqual(IntDefault(key: "snapZoneSkipModifiersUnsetTest", defaultValue: 131072).value, 131072)
        XCTAssertEqual(SettingsCatalog.entries.first { $0.key == "snapZoneKeyAction" }?.defaultValue.int, 0)
        withDefaultKeySettings {
            let mode = modeFromSettings()
            let point = CGPoint(x: 300, y: 400)
            XCTAssertTrue(mode.dropsFree)
            XCTAssertNil(mode.target(at: point, drag: drag, prior: nil))
            heldModifiers = .shift
            XCTAssertFalse(mode.dropsFree)
            XCTAssertNotNil(mode.target(at: point, drag: drag, prior: nil))
        }
    }

    func testKeyAndActionComeFromTheSettings() {
        withDefaultKeySettings {
            let mode = modeFromSettings()
            heldModifiers = .option
            XCTAssertTrue(mode.dropsFree, "Shift is the key, and is not held")
            Defaults.snapZoneModifiers.value = Int(NSEvent.ModifierFlags.option.rawValue)
            XCTAssertFalse(mode.dropsFree)
            Defaults.snapZoneKeyAction.value = .dropFree
            XCTAssertTrue(mode.dropsFree)
            heldModifiers = []
            XCTAssertFalse(mode.dropsFree)
            Defaults.snapZoneKeyAction.value = .snap
            XCTAssertTrue(mode.dropsFree)
            Defaults.snapZoneModifiers.value = Defaults.noZoneModifiers
            XCTAssertEqual(ZoneSnapMode.storedModifiers, [])
            XCTAssertFalse(mode.dropsFree, "no key set: every drag snaps")
            // A stored 0 reads as unset when the app starts, so no key has a value of its own.
            XCTAssertLessThan(Defaults.noZoneModifiers, 0)
        }
    }

    func testSnapKeyGivesTheZone() {
        keyModifiers = .shift
        let mode = mode()
        let point = CGPoint(x: 300, y: 400)
        XCTAssertNil(mode.target(at: point, drag: drag, prior: nil))
        for held: NSEvent.ModifierFlags in [.shift, [.shift, .capsLock, .function]] {
            heldModifiers = held
            XCTAssertEqual(frame(mode.target(at: point, drag: drag, prior: nil)),
                           CGRect(x: 0, y: 0, width: 720, height: 870))
        }
        let first = mode.target(at: point, drag: drag, prior: nil)
        heldModifiers = []
        XCTAssertNil(mode.target(at: point, drag: drag, prior: first), "let go: the window drops where it is")
    }

    func testOtherModifiersDoNotSnapWithSnapKey() {
        keyModifiers = .shift
        let mode = mode()
        for held: NSEvent.ModifierFlags in [[], [.shift, .option], [.control, .option], .command, .capsLock] {
            heldModifiers = held
            XCTAssertTrue(mode.dropsFree, "\(held.rawValue)")
            XCTAssertNil(mode.target(at: CGPoint(x: 300, y: 400), drag: drag, prior: nil), "\(held.rawValue)")
        }
    }

    func testZoneContent() throws {
        try store.save(.columns(3), forDisplay: "L")
        let mode = mode()
        let content = mode.peekContent(of: left)
        XCTAssertEqual(content.areas.map(\.frame), [CGRect(x: 0, y: 0, width: 480, height: 870),
                                                    CGRect(x: 480, y: 0, width: 480, height: 870),
                                                    CGRect(x: 960, y: 0, width: 480, height: 870)])
        XCTAssertEqual(content.areas.map(\.title), ["1", "2", "3"])
        XCTAssertEqual(content.areas.map(\.detail), ["480 × 870", "480 × 870", "480 × 870"])
        XCTAssertEqual(content.areas.map(\.kind), [.zone, .zone, .zone])
        XCTAssertEqual(content.areas.map(\.frame), mode.zoneFrames(of: left), "the zones are shown where windows land")

        gap = ZoneSnapMode.Gap(size: 10, skipTop: false)
        XCTAssertEqual(mode.peekContent(of: left).areas.map(\.detail), ["465 × 850", "470 × 850", "465 × 850"])
        XCTAssertEqual(mode.peekContent(of: right).areas.map(\.detail), ["485 × 880", "485 × 880"])
        XCTAssertEqual(SnapPeekContent.sizeText(CGSize(width: 719.6, height: 0.4)), "720 × 0")
    }

    func testDragShowsEveryZoneAndEndHides() throws {
        let mode = mode()
        mode.dragBegan(drag)
        XCTAssertEqual(presenter.shows.count, 1)
        let shown = try XCTUnwrap(presenter.shows.first)
        XCTAssertEqual(shown.count, 2, "every display")
        XCTAssertEqual(shown.map(\.content), [mode.peekContent(of: left), mode.peekContent(of: right)])
        XCTAssertEqual(presenter.hides, 0)
        XCTAssertEqual(mode.peekContents(cursor: .zero, snapping: peekSnapping).map(\.content), shown.map(\.content),
                       "the same zones as on a held modifier")
        XCTAssertFalse(mode.peekFollowsCursor)
        mode.dragEnded()
        XCTAssertEqual(presenter.hides, 1)
        XCTAssertFalse(presenter.isShown)
        mode.dragEnded()
        XCTAssertEqual(presenter.hides, 1, "a drag ends once")
    }

    private func flagsEvent(_ flags: CGEventFlags) throws -> NSEvent {
        let cgEvent = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: true))
        cgEvent.type = .flagsChanged
        cgEvent.flags = flags
        return try XCTUnwrap(NSEvent(cgEvent: cgEvent))
    }

    func testZonePeekEmptyWhileSkipHeld() throws {
        (keyModifiers, keyAction) = (.shift, .dropFree)
        let mode = mode()
        heldModifiers = .shift
        XCTAssertEqual(mode.peekContents(cursor: .zero, snapping: peekSnapping).count, 2,
                       "with no drag the key means nothing to the peek")

        heldModifiers = []
        mode.dragBegan(drag)
        XCTAssertEqual(presenter.shows.last?.count, 2)
        // Shift goes down with the mouse still: the zones go at once.
        heldModifiers = .shift
        peek.handle(event: try flagsEvent(.maskShift))
        XCTAssertEqual(presenter.shows.count, 2)
        XCTAssertEqual(presenter.shows.last?.count, 0, "no zones on any display")
        XCTAssertEqual(presenter.hides, 0, "the peek is still the drag's, to show again")
        // And come back when it is let go.
        heldModifiers = []
        peek.handle(event: try flagsEvent([]))
        XCTAssertEqual(presenter.shows.count, 3)
        XCTAssertEqual(presenter.shows.last?.map(\.content), [mode.peekContent(of: left), mode.peekContent(of: right)])
        mode.dragEnded()
        XCTAssertEqual(presenter.hides, 1)

        // A drag that starts with the key held shows nothing until it is let go.
        heldModifiers = .shift
        mode.dragBegan(drag)
        XCTAssertEqual(presenter.shows.last?.count, 0)
        mode.dragEnded()
        XCTAssertEqual(mode.peekContents(cursor: .zero, snapping: peekSnapping).count, 2, "the drag is over")
    }

    func testZonePeekShowsOnlyWhileSnapKeyHeld() throws {
        keyModifiers = .shift
        let mode = mode()
        XCTAssertEqual(mode.peekContents(cursor: .zero, snapping: peekSnapping).count, 2,
                       "with no drag the key means nothing to the peek")
        mode.dragBegan(drag)
        XCTAssertEqual(presenter.shows.last?.count, 0, "a plain drag shows no zones")
        // Shift goes down with the mouse still: the zones show at once.
        heldModifiers = .shift
        peek.handle(event: try flagsEvent(.maskShift))
        XCTAssertEqual(presenter.shows.last?.map(\.content), [mode.peekContent(of: left), mode.peekContent(of: right)])
        heldModifiers = []
        peek.handle(event: try flagsEvent([]))
        XCTAssertEqual(presenter.shows.last?.count, 0)
        mode.dragEnded()
        XCTAssertFalse(presenter.isShown)
    }

    /// The active mode, on the real screen so that the mouse events and the zones agree on where things are.
    private func liveMode() -> ZoneSnapMode {
        let mode = ZoneSnapMode(store: store, gap: { [unowned self] in self.gap }, peek: { [unowned self] in self.peek },
                                modifiers: { [unowned self] in self.heldModifiers },
                                keyModifiers: { [unowned self] in self.keyModifiers },
                                keyAction: { [unowned self] in self.keyAction })
        activeMode = mode
        return mode
    }

    func testSkipKeyUnderAStillMouseDropsTheWindowFree() throws {
        (keyModifiers, keyAction) = (.shift, .dropFree)
        let mode = liveMode()
        SnapModes.registered = [SnapModes.rectangle, mode]
        Defaults.snapMode.value = mode.id
        let zones = mode.zoneFrames(of: ZoneSnapMode.Display(screen))
        let manager = Manager()
        manager.beginNativeDrag()
        let element = WindowElement(AXUIElementCreateSystemWide())
        manager.windowElement = element
        manager.windowId = .max
        manager.initialWindowRect = element.currentFrame.offsetBy(dx: -30, dy: -20)

        let inFirst = CGPoint(x: zones[0].midX, y: zones[0].midY).screenFlipped
        manager.handle(event: try mouse(.leftMouseDragged, at: inFirst))
        XCTAssertEqual(frame(manager.currentSnapTarget), zones[0])
        XCTAssertEqual(manager.box?.realIsVisible, true)

        // Shift goes down and the mouse does not move: the footprint and the zones go.
        heldModifiers = .shift
        let down = try flagsEvent(.maskShift)
        down.cgEvent?.location = inFirst
        let shiftDown = try XCTUnwrap(down.cgEvent.flatMap { NSEvent(cgEvent: $0) })
        manager.handle(event: shiftDown)
        peek.handle(event: shiftDown)
        XCTAssertNil(manager.currentSnapTarget)
        XCTAssertEqual(manager.box?.realIsVisible, false)
        XCTAssertEqual(presenter.shows.last?.count, 0)

        // Shift comes up: both are back.
        heldModifiers = []
        let up = try flagsEvent([])
        up.cgEvent?.location = inFirst
        let shiftUp = try XCTUnwrap(up.cgEvent.flatMap { NSEvent(cgEvent: $0) })
        manager.handle(event: shiftUp)
        peek.handle(event: shiftUp)
        XCTAssertEqual(frame(manager.currentSnapTarget), zones[0])
        XCTAssertEqual(manager.box?.realIsVisible, true)
        XCTAssertEqual(presenter.shows.last?.count, NSScreen.screens.count, "every display's zones")

        // Released with Shift held, the window stays where it was dropped.
        heldModifiers = .shift
        manager.handle(event: shiftDown)
        manager.handle(event: try mouse(.leftMouseUp, at: inFirst))
        XCTAssertTrue(element.writes.isEmpty)
        XCTAssertFalse(presenter.isShown)
    }

    func testSnapKeyUnderAStillMouseSnaps() throws {
        keyModifiers = .shift
        let mode = liveMode()
        SnapModes.registered = [SnapModes.rectangle, mode]
        Defaults.snapMode.value = mode.id
        let zones = mode.zoneFrames(of: ZoneSnapMode.Display(screen))
        let manager = Manager()
        manager.beginNativeDrag()
        let element = WindowElement(AXUIElementCreateSystemWide())
        manager.windowElement = element
        manager.windowId = .max
        manager.initialWindowRect = element.currentFrame.offsetBy(dx: -30, dy: -20)
        let inFirst = CGPoint(x: zones[0].midX, y: zones[0].midY).screenFlipped
        func press(_ held: NSEvent.ModifierFlags, _ flags: CGEventFlags) throws {
            heldModifiers = held
            let cgEvent = try XCTUnwrap(try flagsEvent(flags).cgEvent)
            cgEvent.location = inFirst
            let event = try XCTUnwrap(NSEvent(cgEvent: cgEvent))
            manager.handle(event: event)
            peek.handle(event: event)
        }

        manager.handle(event: try mouse(.leftMouseDragged, at: inFirst))
        XCTAssertTrue(manager.windowMoving)
        XCTAssertNil(manager.currentSnapTarget)
        XCTAssertNotEqual(manager.box?.realIsVisible, true, "no footprint")

        try press(.shift, .maskShift)
        XCTAssertEqual(frame(manager.currentSnapTarget), zones[0])
        XCTAssertEqual(manager.box?.realIsVisible, true)
        XCTAssertEqual(presenter.shows.last?.count, NSScreen.screens.count)

        try press([], [])
        XCTAssertNil(manager.currentSnapTarget)
        XCTAssertEqual(manager.box?.realIsVisible, false)
        XCTAssertEqual(presenter.shows.last?.count, 0)

        try press(.shift, .maskShift)
        manager.handle(event: try mouse(.leftMouseUp, at: inFirst))
        XCTAssertEqual(element.writes, [zones[0].screenFlipped])
        XCTAssertFalse(presenter.isShown)
    }

    func testPlainDragDropsTheWindowFree() throws {
        keyModifiers = .shift
        let mode = liveMode()
        SnapModes.registered = [SnapModes.rectangle, mode]
        Defaults.snapMode.value = mode.id
        let manager = Manager()
        manager.beginNativeDrag()
        let element = WindowElement(AXUIElementCreateSystemWide())
        manager.windowElement = element
        manager.windowId = .max
        manager.initialWindowRect = element.currentFrame.offsetBy(dx: -30, dy: -20)
        let middle = CGPoint(x: screen.frame.midX, y: screen.frame.midY).screenFlipped
        manager.handle(event: try mouse(.leftMouseDragged, at: middle))
        manager.handle(event: try mouse(.leftMouseUp, at: middle))
        XCTAssertTrue(element.writes.isEmpty, "the window stays where it was dropped")
        XCTAssertFalse(presenter.isShown)
    }

    func testDropPlacesWindowInZoneFrame() throws {
        let mode = liveMode()
        SnapModes.registered = [SnapModes.rectangle, mode]
        Defaults.snapMode.value = mode.id
        let live = ZoneSnapMode.Display(screen)
        let zones = mode.zoneFrames(of: live)
        XCTAssertEqual(zones.count, 2)

        let manager = Manager()
        manager.beginNativeDrag()
        let element = WindowElement(AXUIElementCreateSystemWide())
        manager.windowElement = element
        manager.windowId = .max
        manager.initialWindowRect = element.currentFrame.offsetBy(dx: -30, dy: -20)

        // The second zone of the standard layout: the right column in landscape, the bottom row in portrait.
        let inSecond = CGPoint(x: zones[1].midX, y: zones[1].midY).screenFlipped
        manager.handle(event: try mouse(.leftMouseDragged, at: inSecond))
        XCTAssertTrue(presenter.isShown, "the zones show once the window moves")
        XCTAssertEqual(presenter.shows.count, 1)
        XCTAssertEqual(frame(manager.currentSnapTarget), zones[1])
        XCTAssertEqual(manager.box?.realIsVisible, true, "the footprint previews the zone")
        XCTAssertTrue(element.writes.isEmpty)

        let inFirst = CGPoint(x: zones[0].midX, y: zones[0].midY).screenFlipped
        manager.handle(event: try mouse(.leftMouseDragged, at: inFirst))
        XCTAssertEqual(frame(manager.currentSnapTarget), zones[0])
        XCTAssertEqual(presenter.shows.count, 1, "shown once for the drag")

        manager.handle(event: try mouse(.leftMouseUp, at: inFirst))
        XCTAssertEqual(element.writes, [zones[0].screenFlipped])
        XCTAssertFalse(presenter.isShown, "and hidden when it ends")
        XCTAssertEqual(AppDelegate.windowHistory.lastRectangleActions[.max]?.rect, zones[0].screenFlipped,
                       "the next drag of the window restores its size")
    }

    func testRectangleModeUnaffected() throws {
        let mode = ZoneSnapMode(store: store, peek: { [unowned self] in self.peek })
        SnapModes.registered = [SnapModes.rectangle, mode]
        XCTAssertTrue(SnapModes.active === SnapModes.rectangle)

        let manager = Manager()
        manager.beginNativeDrag()
        let element = WindowElement(AXUIElementCreateSystemWide())
        manager.windowElement = element
        manager.windowId = .max
        manager.initialWindowRect = element.currentFrame.offsetBy(dx: -30, dy: -20)

        // In the middle of the screen Rectangle mode has no snap area, where Zone mode has a zone.
        manager.handle(event: try mouse(.leftMouseDragged, at: CGPoint(x: screen.frame.midX, y: screen.frame.midY)))
        XCTAssertTrue(manager.windowMoving)
        XCTAssertNil(manager.currentSnapTarget)
        // At the left edge it has one, and it is a window action.
        manager.handle(event: try mouse(.leftMouseDragged, at: CGPoint(x: 0, y: screen.frame.midY)))
        XCTAssertNotNil(manager.currentSnapTarget?.action)
        XCTAssertNotNil(manager.currentSnapArea)
        XCTAssertTrue(presenter.shows.isEmpty, "the zones are not shown in Rectangle mode")
        // A press ends the drag without running the action.
        manager.beginNativeDrag()
        XCTAssertTrue(element.writes.isEmpty)
        XCTAssertEqual(presenter.hides, 0)
    }
}

final class SnapPeekWindowTests: XCTestCase {

    private func content(on screen: NSScreen) -> SnapPeekContent {
        let frame = screen.frame
        return SnapPeekContent(areas: [
            .init(frame: CGRect(x: frame.minX + 100, y: frame.minY + 100, width: 400, height: 300), kind: .zone,
                  title: "1", detail: "400 × 300"),
            .init(frame: CGRect(x: frame.minX, y: frame.minY + 500, width: 12, height: 200), kind: .band),
        ])
    }

    func testViewDrawsAreasWhereTheyAre() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let view = SnapPeekView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.screenFrame = screen.frame
        view.content = content(on: screen)
        XCTAssertEqual(view.viewRect(for: CGRect(x: screen.frame.minX + 100, y: screen.frame.minY + 100, width: 400, height: 300)),
                       CGRect(x: 100, y: 100, width: 400, height: 300))
        XCTAssertNil(view.hitTest(CGPoint(x: 200, y: 200)), "clicks pass through")
        XCTAssertFalse(view.isOpaque)

        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        // Bitmap rows count from the top.
        func alpha(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
            bitmap.colorAt(x: Int(x * scale), y: Int((view.bounds.height - y) * scale))?.alphaComponent ?? -1
        }
        XCTAssertGreaterThan(alpha(150, 150), 0, "inside the zone")
        XCTAssertGreaterThan(alpha(6, 600), 0.5, "inside the band, which is solid")
        XCTAssertEqual(alpha(700, 250), 0, "outside every area nothing is drawn")
        XCTAssertEqual(alpha(300, 450), 0)

        view.content = SnapPeekContent()
        let empty = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: empty)
        XCTAssertEqual(empty.colorAt(x: Int(150 * scale), y: Int((view.bounds.height - 150) * scale))?.alphaComponent, 0)
    }

    func testPresenterShowsOneWindowPerScreenAndHides() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let presenter = SnapPeekPresenter()
        defer { presenter.windows.values.forEach { $0.close() } }
        XCTAssertTrue(presenter.windows.isEmpty, "no window before the first peek")

        presenter.show([(screen, content(on: screen))])
        let window = try XCTUnwrap(presenter.windows[screen])
        XCTAssertEqual(presenter.windows.count, 1)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(window.frame, screen.frame)
        XCTAssertTrue(window.ignoresMouseEvents)
        XCTAssertFalse(window.canBecomeKey)
        XCTAssertEqual(window.level, FootprintStyle.previewLevel)
        XCTAssertEqual(window.peekView.content, content(on: screen))
        XCTAssertEqual(window.peekView.screenFrame, screen.frame)

        presenter.show([(screen, SnapPeekContent())])
        XCTAssertTrue(presenter.windows[screen] === window, "the window is reused")
        XCTAssertEqual(window.peekView.content, SnapPeekContent())

        presenter.show([])
        XCTAssertFalse(window.isVisible, "a screen with nothing to show is cleared")
        presenter.show([(screen, content(on: screen))])
        XCTAssertTrue(window.isVisible)
        presenter.hide()
        XCTAssertFalse(window.isVisible)
    }
}
