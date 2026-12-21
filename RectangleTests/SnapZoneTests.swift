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
