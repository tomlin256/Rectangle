/// OwnBuildSnapCornerTests.swift

import XCTest
@testable import Rectangle

#if OWN_BUILD
/// Top corner snap areas that start below the menu bar.
final class OwnBuildSnapCornerTests: XCTestCase {
    private let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let margins = NSEdgeInsets(top: 5, left: 5, bottom: 5, right: 5)

    private func corner(_ x: CGFloat, _ y: CGFloat, inset: CGFloat = 30,
                        in frame: CGRect? = nil) -> Directional? {
        OwnBuildSnapCorners.topCorner(at: CGPoint(x: x, y: y), frame: frame ?? self.frame, topInset: inset,
                                      margins: margins, cornerSize: 20)
    }

    private func upstream(_ x: CGFloat, _ y: CGFloat) -> Directional? {
        SnapEdgeDetection.direction(at: CGPoint(x: x, y: y), in: frame, screens: [frame],
                                    margins: margins, cornerSize: 20, earlyDistance: 0)
    }

    func testTopCornersReachBelowMenuBar() {
        // The menu bar covers y 870...900; the corner reaches down to 900 - 30 - 5 - 20 = 845.
        XCTAssertEqual(corner(10, 860), .tl)
        XCTAssertEqual(corner(1430, 860), .tr)
        XCTAssertEqual(corner(24, 845), .tl)
        XCTAssertEqual(corner(1416, 845), .tr)
        XCTAssertEqual(corner(0, 900), .tl)
        XCTAssertEqual(corner(1440, 900), .tr)
        XCTAssertNil(corner(24, 844))
        XCTAssertNil(corner(1416, 844))
        XCTAssertNil(corner(25, 860))
        XCTAssertNil(corner(1415, 860))
        // Upstream gives the side edge here, the drag that never reached the corner.
        XCTAssertEqual(upstream(2, 860), .l)
        XCTAssertEqual(corner(2, 860), .tl)
    }

    func testZeroInsetFallsBackToUpstream() {
        for inset in [CGFloat(0), -4] {
            for x in stride(from: CGFloat(0), through: 1440, by: 24) {
                for y in stride(from: CGFloat(820), through: 900, by: 4) {
                    XCTAssertNil(corner(x, y, inset: inset), "(\(x), \(y)) inset \(inset)")
                }
            }
        }
    }

    func testBottomAndEdgesUnaffected() {
        // Bottom corners, side edges, the top edge between the corners and the middle are left to upstream.
        XCTAssertNil(corner(10, 10))
        XCTAssertNil(corner(1430, 10))
        XCTAssertNil(corner(2, 450))
        XCTAssertNil(corner(1438, 450))
        XCTAssertNil(corner(720, 898))
        XCTAssertNil(corner(720, 860))
        XCTAssertNil(corner(720, 450))
    }

    func testTopInsetDerivation() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // Menu bar 30 pt, Dock at the bottom.
        XCTAssertEqual(OwnBuildSnapCorners.topInset(screenFrame: screen,
                                                    visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 800)), 30)
        // Auto-hidden menu bar, or a display without one.
        XCTAssertEqual(OwnBuildSnapCorners.topInset(screenFrame: screen, visibleFrame: screen), 0)
        // A visible frame above the screen's top never gives a negative inset.
        XCTAssertEqual(OwnBuildSnapCorners.topInset(screenFrame: screen,
                                                    visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 910)), 0)
        // Dock on the left side changes only the visible frame's left edge.
        XCTAssertEqual(OwnBuildSnapCorners.topInset(screenFrame: screen,
                                                    visibleFrame: CGRect(x: 60, y: 0, width: 1380, height: 875)), 25)
        // A notched display's taller menu bar, on a screen offset from the origin.
        let notched = CGRect(x: -1512, y: 100, width: 1512, height: 982)
        XCTAssertEqual(OwnBuildSnapCorners.topInset(screenFrame: notched,
                                                    visibleFrame: CGRect(x: -1512, y: 100, width: 1512, height: 944)), 38)
    }

    func testOffFlagAndOutsideFrame() throws {
        let saved = Defaults.cornerSnapAreaBelowMenuBar.enabled
        defer { Defaults.cornerSnapAreaBelowMenuBar.enabled = saved }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let point = CGPoint(x: screen.frame.minX + 1, y: screen.frame.maxY)
        Defaults.cornerSnapAreaBelowMenuBar.enabled = false
        XCTAssertNil(OwnBuildSnapCorners.topCorner(at: point, on: screen, margins: margins))

        let offset = CGRect(x: 1440, y: 0, width: 1440, height: 900)
        XCTAssertNil(corner(1439, 890, in: offset))
        XCTAssertNil(corner(2881, 890, in: offset))
        XCTAssertNil(corner(1450, 901, in: offset))
        XCTAssertEqual(corner(1450, 890, in: offset), .tl)
        XCTAssertEqual(corner(2870, 850, in: offset), .tr)
    }

    func testDefaultsRegisteredOnce() throws {
        let key = Defaults.cornerSnapAreaBelowMenuBar.key
        let saved = Defaults.cornerSnapAreaBelowMenuBar.enabled
        let shortcutKeys = WindowAction.active.map(\.name) + TodoManager.defaultsKeys + StackBadgeManager.defaultsKeys
        let savedShortcuts = shortcutKeys.map { UserDefaults.standard.object(forKey: $0) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            Defaults.cornerSnapAreaBelowMenuBar.enabled = saved
            for (key, value) in zip(shortcutKeys, savedShortcuts) {
                if let value { UserDefaults.standard.set(value, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
            try? FileManager.default.removeItem(at: directory)
        }

        // The test host's launch registered it.
        XCTAssertEqual(Defaults.array.filter { $0.key == key }.count, 1)
        Defaults.registerOwnBuildDefaults()
        Defaults.registerOwnBuildDefaults()
        XCTAssertEqual(Defaults.array.filter { $0.key == key }.count, 1)

        Defaults.cornerSnapAreaBelowMenuBar.enabled = false
        let exported = try XCTUnwrap(Defaults.encoded())
        XCTAssertEqual(Defaults.convert(jsonString: exported)?.defaults[key]?.bool, false)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("RectangleConfig.json")
        try exported.write(to: file, atomically: true, encoding: .utf8)
        Defaults.cornerSnapAreaBelowMenuBar.enabled = true
        Defaults.load(fileUrl: file, notificationCenter: NotificationCenter())
        XCTAssertFalse(Defaults.cornerSnapAreaBelowMenuBar.enabled)
    }

    func testSettingsModelReadsWritesAndSyncs() {
        let saved = Defaults.cornerSnapAreaBelowMenuBar.enabled
        let savedSize = Defaults.cornerSnapAreaSize.value
        defer {
            Defaults.cornerSnapAreaBelowMenuBar.enabled = saved
            Defaults.cornerSnapAreaSize.value = savedSize
        }
        Defaults.cornerSnapAreaBelowMenuBar.enabled = true
        Defaults.cornerSnapAreaSize.value = 20
        let center = NotificationCenter()
        let model = OwnBuildCornerSnapSettingsModel(center: center)
        XCTAssertTrue(model.belowMenuBar)
        XCTAssertEqual(model.cornerSize, 20)

        model.belowMenuBar = false
        model.cornerSize = 60
        XCTAssertFalse(Defaults.cornerSnapAreaBelowMenuBar.enabled)
        XCTAssertEqual(Defaults.cornerSnapAreaSize.value, 60)

        model.cornerSize = 500
        XCTAssertEqual(model.cornerSize, 200)
        XCTAssertEqual(Defaults.cornerSnapAreaSize.value, 200)
        model.cornerSize = 1
        XCTAssertEqual(model.cornerSize, 5)
        XCTAssertEqual(Defaults.cornerSnapAreaSize.value, 5)

        // An import, or a value set outside the range elsewhere, reads as it is and is not written back.
        Defaults.cornerSnapAreaBelowMenuBar.enabled = true
        Defaults.cornerSnapAreaSize.value = 300
        Notification.Name.configImported.post(center: center)
        XCTAssertTrue(model.belowMenuBar)
        XCTAssertEqual(model.cornerSize, 300)
        XCTAssertEqual(Defaults.cornerSnapAreaSize.value, 300)
    }

    func testManagerUsesBelowMenuBarCorner() throws {
        let saved = Defaults.cornerSnapAreaBelowMenuBar.enabled
        let savedSize = Defaults.cornerSnapAreaSize.value
        let edgeDefaults = [Defaults.snapEdgeMarginTop, Defaults.snapEdgeMarginLeft,
                            Defaults.snapEdgeMarginBottom, Defaults.snapEdgeMarginRight]
        let savedEdges = edgeDefaults.map(\.value)
        defer {
            Defaults.cornerSnapAreaBelowMenuBar.enabled = saved
            Defaults.cornerSnapAreaSize.value = savedSize
            zip(edgeDefaults, savedEdges).forEach { $0.value = $1 }
        }
        edgeDefaults.forEach { $0.value = 5 }
        Defaults.cornerSnapAreaSize.value = 20
        guard let screen = NSScreen.screens.first(where: {
            OwnBuildSnapCorners.topInset(screenFrame: $0.frame, visibleFrame: $0.visibleFrame) > 0
        }) else { throw XCTSkip("no screen shows a menu bar") }
        let inset = OwnBuildSnapCorners.topInset(screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
        let manager = SnappingManager()
        // Just below the menu bar, inside the left corner's width.
        let location = CGPoint(x: screen.frame.minX + 10, y: screen.frame.maxY - inset - 2)
        Defaults.cornerSnapAreaBelowMenuBar.enabled = true
        XCTAssertEqual(manager.directionalLocationOfCursor(loc: location, screen: screen), .tl)
        Defaults.cornerSnapAreaBelowMenuBar.enabled = false
        XCTAssertNotEqual(manager.directionalLocationOfCursor(loc: location, screen: screen), .tl)
    }
}
#endif
