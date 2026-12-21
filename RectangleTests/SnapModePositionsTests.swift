/// SnapModePositionsTests.swift

import XCTest
@testable import Rectangle

final class RectangleSnapPositionsTests: XCTestCase {

    private final class Manager: SnappingManager {}

    private var screen: NSScreen!
    private var savedGap: Float = 0
    private var savedSnappingEnabled: Bool?
    private var savedFit = false

    override func setUpWithError() throws {
        try super.setUpWithError()
        screen = try XCTUnwrap(NSScreen.screens.first)
        savedGap = Defaults.gapSize.value
        savedSnappingEnabled = Defaults.windowSnapping.enabled
        savedFit = Defaults.fitBesideSnappedWindows.enabled
        Defaults.gapSize.value = 0
        // A manager made here listens for no events.
        Defaults.windowSnapping.enabled = false
        Defaults.fitBesideSnappedWindows.enabled = false
    }

    override func tearDown() {
        Defaults.gapSize.value = savedGap
        Defaults.windowSnapping.enabled = savedSnappingEnabled
        Defaults.fitBesideSnappedWindows.enabled = savedFit
        super.tearDown()
    }

    /// Every action `compound` gives over a grid of cursors, from no prior snap area and from every action
    /// as the prior one.
    private func reachableActions(of compound: CompoundSnapArea) throws -> Set<WindowAction> {
        let directional = try XCTUnwrap(compound.compatibleDirectionals.first)
        let frame = screen.frame
        let priors: [SnapArea?] = [nil] + WindowAction.active.map { SnapArea(screen: screen, directional: directional, action: $0) }
        var reached = Set<WindowAction>()
        let steps = 24
        for column in 0...steps {
            for row in 0...steps {
                let cursor = CGPoint(x: frame.minX + frame.width * CGFloat(column) / CGFloat(steps),
                                     y: frame.minY + frame.height * CGFloat(row) / CGFloat(steps))
                for prior in priors {
                    if let area = compound.calculation.snapArea(cursorLocation: cursor, screen: screen,
                                                                directional: directional, priorSnapArea: prior) {
                        reached.insert(area.action)
                    }
                }
            }
        }
        return reached
    }

    func testCompoundActionsAreTheOnesItsCalculationGives() throws {
        for compound in CompoundSnapArea.all {
            let listed = compound.actions
            XCTAssertEqual(Set(listed).count, listed.count, "\(compound) lists an action twice")
            XCTAssertEqual(Set(listed), try reachableActions(of: compound), "\(compound)")
        }
    }

    func testActionsOfTheDefaultAreasEachOnceInAreaOrder() {
        let landscape = RectangleSnapPositions.actions(of: SnapAreaModel.defaultLandscape)
        XCTAssertEqual(landscape.map(\.action),
                       [.topLeft, .maximize, .topRight, .leftHalf, .topHalf, .bottomHalf, .rightHalf, .bottomLeft,
                        .firstThird, .centerThird, .lastThird, .firstTwoThirds, .lastTwoThirds, .bottomRight])
        XCTAssertEqual(landscape.map(\.directional),
                       [.tl, .t, .tr, .l, .l, .l, .r, .bl, .b, .b, .b, .b, .b, .br])

        let portrait = RectangleSnapPositions.actions(of: SnapAreaModel.defaultPortrait)
        XCTAssertEqual(portrait.map(\.action),
                       [.topLeft, .maximize, .topRight, .firstThird, .centerThird, .lastThird, .firstTwoThirds,
                        .lastTwoThirds, .topHalf, .bottomHalf, .bottomLeft, .leftHalf, .rightHalf, .bottomRight])

        XCTAssertTrue(RectangleSnapPositions.actions(of: [:]).isEmpty)
        XCTAssertTrue(RectangleSnapPositions.actions(of: [.t: SnapAreaConfig()]).isEmpty, "an area set to nothing")
    }

    func testPositionsHaveTheFrameTheActionComputes() throws {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 870)
        let positions = RectangleSnapPositions.positions(areas: SnapAreaModel.defaultLandscape, screen: screen,
                                                         visibleFrame: visibleFrame)
        XCTAssertEqual(positions.map(\.id),
                       ["topLeft", "maximize", "topRight", "leftHalf", "topHalf", "bottomHalf", "rightHalf", "bottomLeft",
                        "firstThird", "centerThird", "lastThird", "firstTwoThirds", "lastTwoThirds", "bottomRight"])
        func frame(_ id: String) -> CGRect? { positions.first { $0.id == id }?.frame }
        XCTAssertEqual(frame("maximize"), visibleFrame)
        XCTAssertEqual(frame("leftHalf"), CGRect(x: 0, y: 0, width: 720, height: 870))
        XCTAssertEqual(frame("rightHalf"), CGRect(x: 720, y: 0, width: 720, height: 870))
        XCTAssertEqual(frame("topRight"), CGRect(x: 720, y: 435, width: 720, height: 435))
        XCTAssertEqual(frame("firstThird"), CGRect(x: 0, y: 0, width: 480, height: 870))
        XCTAssertEqual(frame("lastTwoThirds"), CGRect(x: 480, y: 0, width: 960, height: 870))

        let leftHalf = try XCTUnwrap(positions.first { $0.id == "leftHalf" })
        XCTAssertEqual(leftHalf.target, SnapTarget(screen: screen, placement: .action(.leftHalf), previewOrigin: .l))
        XCTAssertEqual(leftHalf.target.snapArea, SnapArea(screen: screen, directional: .l, action: .leftHalf))
    }

    /// On the display the tests run on, with and without gaps, each position is where the drag's own
    /// footprint for that snap area is.
    func testModePositionsAreWhereTheFootprintIs() throws {
        let manager = Manager()
        let window = Window(id: nil, rect: screen.frame.insetBy(dx: screen.frame.width / 4, dy: screen.frame.height / 4))
        for gap: Float in [0, 12] {
            Defaults.gapSize.value = gap
            let positions = SnapModes.rectangle.positions(on: screen)
            XCTAssertFalse(positions.isEmpty)
            XCTAssertEqual(Set(positions.map(\.id)).count, positions.count, "each id once")
            XCTAssertEqual(positions, SnapModes.rectangle.positions(on: screen), "the same from call to call")
            for position in positions {
                let area = try XCTUnwrap(position.target.snapArea, position.id)
                XCTAssertEqual(area.screen, screen)
                XCTAssertEqual(area.action.name, position.id)
                XCTAssertEqual(position.frame, manager.getBoxRect(hotSpot: area, currentWindow: window), "\(position.id), gap \(gap)")
            }
        }
    }

    func testAPositionIsNamedAsTheMenuNamesItsAction() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let positions = SnapModes.rectangle.positions(on: screen)
        let left = try XCTUnwrap(positions.first { $0.id == WindowAction.leftHalf.name })
        XCTAssertEqual(left.name, WindowAction.leftHalf.displayName)
        XCTAssertFalse(positions.contains { $0.name.isEmpty })
    }

    func testAnActionWhoseResultDependsOnTheWindowIsNoPosition() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 870)
        XCTAssertNotNil(RectangleSnapPositions.landingRect(of: .leftHalf, visibleFrame: visibleFrame))
        XCTAssertNil(RectangleSnapPositions.landingRect(of: .center, visibleFrame: visibleFrame), "keeps the window's size")
        XCTAssertNil(RectangleSnapPositions.landingRect(of: .maximizeHeight, visibleFrame: visibleFrame), "keeps the window's width")
        XCTAssertNil(RectangleSnapPositions.landingRect(of: .tileAll, visibleFrame: visibleFrame), "no calculation")
        let areas: [Directional: SnapAreaConfig] = [.t: SnapAreaConfig(action: .center), .l: SnapAreaConfig(action: .leftHalf)]
        XCTAssertEqual(RectangleSnapPositions.positions(areas: areas, screen: screen, visibleFrame: visibleFrame).map(\.id),
                       ["leftHalf"])
    }
}

final class ZoneSnapPositionsTests: XCTestCase {

    private let key = "snapZoneLayoutsPositionsTest"
    private var screen: NSScreen!
    private var store: ZoneStore!

    private var left: ZoneSnapMode.Display {
        .init(screen: screen, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
              usableFrame: CGRect(x: 0, y: 0, width: 1440, height: 870), displayId: "L")
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        UserDefaults.standard.removeObject(forKey: key)
        screen = try XCTUnwrap(NSScreen.screens.first)
        store = makeStore()
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: key)
        super.tearDown()
    }

    /// A store that reads what is stored now, as one made at launch does.
    private func makeStore() -> ZoneStore {
        ZoneStore(setting: JSONDefault<[String: ZoneLayout]>(key: key), center: NotificationCenter())
    }

    private func mode(_ store: ZoneStore, gap: CGFloat = 0) -> ZoneSnapMode {
        ZoneSnapMode(store: store, displays: { [unowned self] in [self.left] },
                     gap: { ZoneSnapMode.Gap(size: gap, skipTop: false) })
    }

    func testZonesAreNamedByTheirNumber() {
        XCTAssertEqual(mode(makeStore()).positions(of: left).map(\.name).prefix(2), ["Zone 1", "Zone 2"])
    }

    func testPositionsAreTheZonesInLayoutOrder() {
        let mode = mode(store)
        let positions = mode.positions(of: left)
        XCTAssertEqual(positions.map(\.id), ["zone:0,0,5000,10000", "zone:5000,0,10000,10000"])
        XCTAssertEqual(positions.map(\.frame),
                       [CGRect(x: 0, y: 0, width: 720, height: 870), CGRect(x: 720, y: 0, width: 720, height: 870)])
        XCTAssertEqual(positions.map(\.target), positions.map { SnapTarget(screen: screen, placement: .frame($0.frame)) })
        XCTAssertEqual(mode.positions(on: screen), positions, "the display that is on the screen")
    }

    func testFramesHaveTheGapsADragSnapsWith() {
        let mode = mode(store, gap: 10)
        XCTAssertEqual(mode.positions(of: left).map(\.frame), mode.zoneFrames(of: left))
        XCTAssertEqual(mode.positions(of: left).first?.frame, CGRect(x: 10, y: 10, width: 705, height: 850))
    }

    func testIdsSurviveARelaunchAndChangeWithTheZone() throws {
        let column = Zone(minX: 0, minY: 0, maxX: 5000, maxY: 10000)
        let split = ZoneLayout(zones: [column, Zone(minX: 5000, minY: 0, maxX: 10000, maxY: 4000),
                                       Zone(minX: 5000, minY: 4000, maxX: 10000, maxY: 10000)])
        try store.save(split, forDisplay: "L")
        let ids = mode(store).positions(of: left).map(\.id)
        XCTAssertEqual(ids, ["zone:0,0,5000,10000", "zone:5000,0,10000,4000", "zone:5000,4000,10000,10000"])
        XCTAssertEqual(mode(makeStore()).positions(of: left).map(\.id), ids, "a store made at the next launch")

        // The column that was left alone keeps its id from the standard layout; the edited zones have new ones.
        XCTAssertEqual(ids.first, ZoneSnapMode.positionId(of: ZoneLayout.standard(isLandscape: true).zones[0]))
        XCTAssertFalse(ids.contains(ZoneSnapMode.positionId(of: ZoneLayout.standard(isLandscape: true).zones[1])))

        try store.save(.columns(3), forDisplay: "L")
        XCTAssertTrue(Set(mode(store).positions(of: left).map(\.id)).isDisjoint(with: ids))
    }

    func testBothModesListPositions() {
        let modes: [SnapMode] = [SnapModes.rectangle, ZoneSnapMode.shared]
        XCTAssertEqual(modes.compactMap { ($0 as? SnapModePositions)?.id }, ["rectangle", "zones"])
    }
}
