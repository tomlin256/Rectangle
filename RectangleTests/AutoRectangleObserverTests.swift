/// AutoRectangleObserverTests.swift

import XCTest
@testable import Rectangle

/// Runs what is scheduled when the test moves its clock on, in the order it falls due.
final class ManualScheduler {
    private(set) var time: TimeInterval = 0
    private var queue: [(due: TimeInterval, order: Int, body: () -> Void)] = []
    private var scheduled = 0

    var pending: Int { queue.count }

    func schedule(_ delay: TimeInterval, _ body: @escaping () -> Void) {
        scheduled += 1
        queue.append((time + delay, scheduled, body))
    }

    func advance(by interval: TimeInterval) {
        let end = time + interval
        while let next = queue.filter({ $0.due <= end + 1e-9 }).min(by: { ($0.due, $0.order) < ($1.due, $1.order) }) {
            queue.removeAll { $0.order == next.order }
            time = max(time, next.due)
            next.body()
        }
        time = end
    }
}

/// A window whose every Accessibility answer the test sets. Its frame is given in AppKit screen
/// coordinates, the coordinates of snap positions.
final class ObservedTestWindow: AccessibilityElement {
    var standard: Bool? = true
    var sheet: Bool? = false
    var minimized: Bool? = false
    var fullScreen: Bool? = false
    var resizable = true
    var processId: pid_t? = 100
    var appKitFrame: CGRect? = CGRect(x: 0, y: 0, width: 720, height: 870)
    private let id: CGWindowID?

    init(id: CGWindowID?) {
        self.id = id
        super.init(AXUIElementCreateSystemWide())
    }

    override var isStandardWindow: Bool? { standard }
    override var isSheet: Bool? { sheet }
    override var isMinimized: Bool? { minimized }
    override var isFullScreen: Bool? { fullScreen }
    override var frame: CGRect { appKitFrame?.screenFlipped ?? .null }
    override var pid: pid_t? { processId }
    override func isResizable() -> Bool { resizable }
    override func getWindowId() -> CGWindowID? { id }
    // Wraps the system-wide element, so a timeout set here would become the process default.
    override func setMessagingTimeout(_ seconds: Float) {}
}

/// The positions and windows the observer tests share: two halves of one display.
struct ObserverFixture {
    static let left = CGRect(x: 0, y: 0, width: 720, height: 870)
    static let right = CGRect(x: 720, y: 0, width: 720, height: 870)
    static let nowhere = CGRect(x: 300, y: 200, width: 500, height: 400)

    static func map(screen: NSScreen, arrangement: String = "arr") -> PositionMap {
        func entry(_ id: String, _ frame: CGRect) -> PositionMap.Entry {
            PositionMap.Entry(id: "0/\(id)", position: SnapPosition(id: id, frame: frame,
                                                                    target: SnapTarget(screen: screen, placement: .frame(frame))))
        }
        return PositionMap(arrangement: arrangement, entries: [entry("left", left), entry("right", right)])
    }
}

final class PositionMapTests: XCTestCase {

    private typealias Display = DisplayArrangement.Display
    private let main = DisplayArrangement.Display(displayId: "MAIN", frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
    private let side = DisplayArrangement.Display(displayId: "SIDE", frame: CGRect(x: -1080, y: -200, width: 1080, height: 1920))

    func testArrangementIdNamesTheDisplaysAndWhereTheyAre() {
        let id = DisplayArrangement.id(of: [main, side])
        XCTAssertEqual(id.count, 12)
        XCTAssertTrue(id.allSatisfy { $0.isHexDigit })
        XCTAssertEqual(DisplayArrangement.id(of: [side, main]), id, "the order they are listed in does not matter")
        XCTAssertNotEqual(DisplayArrangement.id(of: [main]), id, "a display gone")
        XCTAssertNotEqual(DisplayArrangement.id(of: [main, Display(displayId: "SIDE", frame: side.frame.offsetBy(dx: 0, dy: 100))]), id, "moved")
        XCTAssertNotEqual(DisplayArrangement.id(of: [main, Display(displayId: "OTHER", frame: side.frame)]), id, "another display")
        XCTAssertNotEqual(DisplayArrangement.id(of: [Display(displayId: "MAIN", frame: CGRect(x: 0, y: 0, width: 1920, height: 1080)), side]), id, "resized")
        XCTAssertEqual(DisplayArrangement.id(of: [Display(displayId: nil, frame: main.frame)]),
                       DisplayArrangement.id(of: [Display(displayId: nil, frame: main.frame)]))
        XCTAssertEqual(DisplayArrangement.ordered([main, side], frame: \.frame), [side, main], "left to right")
    }

    func testIdsCarryTheDisplaysPlaceInTheArrangement() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        func position(_ id: String, _ frame: CGRect) -> SnapPosition {
            SnapPosition(id: id, frame: frame, target: SnapTarget(screen: screen, placement: .frame(frame)))
        }
        let map = PositionMap.make(displays: [main, side], display: { $0 }, positions: { display in
            display.displayId == "MAIN" ? [position("a", CGRect(x: 0, y: 0, width: 720, height: 900)), position("b", CGRect(x: 720, y: 0, width: 720, height: 900))]
                                        : [position("a", self.side.frame)]
        })
        XCTAssertEqual(map.ids, ["0/a", "1/a", "1/b"], "the display on the left is first, however they were listed")
        XCTAssertEqual(map.arrangement, DisplayArrangement.id(of: [main, side]))
        XCTAssertEqual(map.entry(withId: "1/b")?.position.id, "b")
        XCTAssertNil(map.entry(withId: "2/a"))

        XCTAssertEqual(map.weights(of: side.frame), ["0/a": 1])
        XCTAssertEqual(map.restingPosition(of: CGRect(x: 0, y: 0, width: 720, height: 900)), "1/a")
        XCTAssertEqual(map.restingPosition(of: CGRect(x: 20, y: 0, width: 720, height: 900)), "1/a", "near enough")
        XCTAssertNil(map.restingPosition(of: CGRect(x: 360, y: 0, width: 720, height: 900)), "astride two")
        XCTAssertNil(map.restingPosition(of: CGRect(x: 5000, y: 0, width: 10, height: 10)))
    }

    func testTheCurrentMapIsOfTheModeThatListsPositions() throws {
        final class PlainMode: SnapMode {
            let id = "plain"
            let displayName = "Plain"
            func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? { nil }
        }
        XCTAssertNil(PositionMap.current(mode: PlainMode()), "a mode that lists no positions is not learned")
        let screens = NSScreen.screens
        let map = try XCTUnwrap(PositionMap.current(mode: SnapModes.rectangle, screens: screens))
        XCTAssertFalse(map.entries.isEmpty)
        XCTAssertEqual(Set(map.ids).count, map.ids.count)
        XCTAssertTrue(map.ids.allSatisfy { $0.first?.isNumber == true && $0.contains("/") })
        XCTAssertEqual(map.arrangement, DisplayArrangement.id(of: screens.map {
            Display(displayId: ZoneStore.displayId(of: $0), frame: $0.frame)
        }))
        XCTAssertEqual(PositionMap.current(mode: SnapModes.rectangle, screens: screens)?.ids, map.ids)
    }
}

final class PlacementObserverTests: XCTestCase {

    private var scheduler: ManualScheduler!
    private var screen: NSScreen!
    private var recorded: [PlacementObservation] = []
    private var learning = true
    private var mouseDown = false
    private var map: PositionMap?
    private var siblings: [CGRect] = []
    private var ignored: Set<String> = []
    private var bundleIds: [pid_t: String] = [:]
    private var placements: [(window: AccessibilityElement, windowId: CGWindowID?, target: SnapTarget)] = []
    private var observer: PlacementObserver!

    /// Long enough for a window that keeps still to be observed.
    private let rest = PlacementObserver.settleDelay * 2

    override func setUpWithError() throws {
        try super.setUpWithError()
        scheduler = ManualScheduler()
        screen = try XCTUnwrap(NSScreen.screens.first)
        recorded = []
        learning = true
        mouseDown = false
        map = ObserverFixture.map(screen: screen)
        siblings = []
        ignored = []
        bundleIds = [100: "com.example.editor", 200: "com.example.other"]
        var environment = PlacementObserver.Environment()
        environment.positions = { [unowned self] in self.map }
        environment.bundleId = { [unowned self] in self.bundleIds[$0] }
        environment.siblingFrames = { [unowned self] _, _ in self.siblings.map(\.screenFlipped) }
        environment.isIgnoredApp = { [unowned self] in self.ignored.contains($0) }
        environment.schedule = { [unowned self] in self.scheduler.schedule($0, $1) }
        environment.isPrimaryMouseButtonDown = { [unowned self] in self.mouseDown }
        environment.now = { [unowned self] in Date(timeIntervalSince1970: 5000 + self.scheduler.time) }
        environment.ownPid = 1
        // Placing moves the window, as the real thing does.
        environment.place = { [unowned self] window, windowId, target in
            self.placements.append((window, windowId, target))
            if case .frame(let rect) = target.placement { (window as? ObservedTestWindow)?.appKitFrame = rect }
        }
        placements = []
        observer = PlacementObserver(environment: environment, isLearning: { [unowned self] in self.learning },
                                     record: { [unowned self] in self.recorded.append($0) })
    }

    /// Suggests the right half for every window that opens.
    private func suggestRight() {
        observer.suggestion = { _, map in map.entry(withId: "0/right") }
    }

    private func window(_ id: CGWindowID, at frame: CGRect = ObserverFixture.left, pid: pid_t = 100) -> ObservedTestWindow {
        let window = ObservedTestWindow(id: id)
        window.appKitFrame = frame
        window.processId = pid
        return window
    }

    func testAWindowIsObservedOnceItHasKeptItsFrame() throws {
        observer.windowChanged(window(7))
        scheduler.advance(by: PlacementObserver.settleDelay)
        XCTAssertTrue(recorded.isEmpty, "one look does not show that it is at rest")
        scheduler.advance(by: PlacementObserver.settleDelay)
        let observation = try XCTUnwrap(recorded.first)
        XCTAssertEqual(recorded.count, 1)
        XCTAssertEqual(observation.context.bundleId, "com.example.editor")
        XCTAssertEqual(observation.context.arrangement, "arr")
        XCTAssertEqual(observation.context.time, Date(timeIntervalSince1970: 5000 + rest))
        XCTAssertEqual(observation.positions, ["0/left", "0/right"])
        XCTAssertEqual(observation.weights, ["0/left": 1])
        XCTAssertEqual(observation.kind, .placedByHand)
        XCTAssertEqual(scheduler.pending, 0)
    }

    func testAWindowNearAPositionCountsInPartAndOneNowhereForNothing() {
        observer.windowChanged(window(7, at: CGRect(x: 0, y: 0, width: 648, height: 870)))
        observer.windowChanged(window(8, at: ObserverFixture.nowhere))
        scheduler.advance(by: rest)
        XCTAssertEqual(recorded.count, 2)
        XCTAssertEqual(recorded[0].weights["0/left"] ?? 0, 0.9, accuracy: 1e-9)
        XCTAssertEqual(recorded[1].restingPosition(), nil)
        XCTAssertGreaterThan(recorded[1].nowhere, 0.5)
    }

    func testAWindowThatIsStillChangingIsWaitedForThenGivenUp() {
        let moving = window(7)
        observer.windowChanged(moving)
        for step in 1...3 {
            scheduler.advance(by: PlacementObserver.settleDelay)
            moving.appKitFrame = ObserverFixture.left.offsetBy(dx: CGFloat(step * 10), dy: 0)
        }
        XCTAssertTrue(recorded.isEmpty)
        moving.appKitFrame = ObserverFixture.right
        scheduler.advance(by: rest)
        XCTAssertEqual(recorded.map(\.weights), [["0/right": 1]], "where it came to rest")

        let restless = window(8)
        observer.windowChanged(restless)
        for step in 1...(PlacementObserver.settleAttempts + 4) {
            scheduler.advance(by: PlacementObserver.settleDelay)
            restless.appKitFrame = ObserverFixture.left.offsetBy(dx: CGFloat(step), dy: 0)
        }
        XCTAssertEqual(recorded.count, 1)
        XCTAssertEqual(scheduler.pending, 0, "given up")
    }

    func testAHeldMouseButtonIsWaitedFor() {
        let dragged = window(7)
        mouseDown = true
        observer.windowChanged(dragged)
        scheduler.advance(by: 10)
        XCTAssertTrue(recorded.isEmpty)
        dragged.appKitFrame = ObserverFixture.right
        mouseDown = false
        scheduler.advance(by: rest + PlacementObserver.settleDelay)
        XCTAssertEqual(recorded.map(\.weights), [["0/right": 1]])

        mouseDown = true
        observer.windowChanged(window(8))
        scheduler.advance(by: PlacementObserver.settleDelay * Double(PlacementObserver.mouseWaits + 5))
        XCTAssertEqual(scheduler.pending, 0, "a button that is never let go is given up")
        XCTAssertEqual(recorded.count, 1)
    }

    func testTheLatestRequestForAWindowIsTheOneObserved() {
        let snapped = window(7)
        observer.windowChanged(snapped)
        scheduler.advance(by: PlacementObserver.settleDelay)
        observer.windowChanged(snapped)
        scheduler.advance(by: rest * 2)
        XCTAssertEqual(recorded.count, 1)
    }

    func testTheSameWindowAtTheSameFrameIsObservedOnce() {
        let kept = window(7)
        observer.windowChanged(kept)
        scheduler.advance(by: rest)
        observer.windowChanged(kept)
        scheduler.advance(by: rest)
        XCTAssertEqual(recorded.count, 1)
        kept.appKitFrame = ObserverFixture.right
        observer.windowChanged(kept)
        scheduler.advance(by: rest)
        kept.appKitFrame = ObserverFixture.left
        observer.windowChanged(kept)
        scheduler.advance(by: rest)
        XCTAssertEqual(recorded.map(\.weights), [["0/left": 1], ["0/right": 1], ["0/left": 1]])

        // A window with no id cannot be told from another, so each request is observed.
        let anonymous = ObservedTestWindow(id: nil)
        observer.windowChanged(anonymous)
        scheduler.advance(by: rest)
        observer.windowChanged(anonymous)
        scheduler.advance(by: rest)
        XCTAssertEqual(recorded.count, 5)
    }

    func testTheContextCarriesSiblingsAndRecentPlacements() {
        siblings = [ObserverFixture.right, ObserverFixture.nowhere, ObserverFixture.right]
        observer.windowChanged(window(7))
        scheduler.advance(by: rest)
        siblings = []
        observer.windowChanged(window(8, at: ObserverFixture.nowhere, pid: 200))
        scheduler.advance(by: rest)
        observer.windowChanged(window(9, at: ObserverFixture.right))
        scheduler.advance(by: rest)

        XCTAssertEqual(recorded.map(\.context.siblings), [["0/right", "0/right"], [], []])
        let editorLeft = PlacementContext.Placement(bundleId: "com.example.editor", position: "0/left")
        let otherNowhere = PlacementContext.Placement(bundleId: "com.example.other", position: nil)
        XCTAssertEqual(recorded.map(\.context.recent), [[], [editorLeft], [editorLeft, otherNowhere]])
        XCTAssertEqual(observer.recent, [editorLeft, otherNowhere,
                                         PlacementContext.Placement(bundleId: "com.example.editor", position: "0/right")])

        for id in 20..<40 {
            observer.windowChanged(window(CGWindowID(id)))
        }
        scheduler.advance(by: rest)
        XCTAssertEqual(observer.recent.count, PlacementObserver.recentLimit)
        XCTAssertEqual(recorded.last?.context.recent.count, PlacementObserver.recentLimit)

        observer.forget(bundleId: "com.example.editor")
        XCTAssertTrue(observer.recent.isEmpty)
    }

    func testWindowsThatAreNotOrdinaryOrNotToBeTouchedRecordNothing() {
        let sheet = window(1); sheet.sheet = true
        let dialog = window(2); dialog.standard = false
        let unknown = window(3); unknown.standard = nil
        let minimized = window(4); minimized.minimized = true
        let fullScreen = window(5); fullScreen.fullScreen = true
        let fixedSize = window(6); fixedSize.resizable = false
        let own = window(7, pid: 1)
        let nameless = window(8, pid: 300)
        let vanished = window(9); vanished.appKitFrame = nil
        let noProcess = window(10); noProcess.processId = nil
        ignored = ["com.example.other"]
        let ofIgnoredApp = window(11, pid: 200)
        for window in [sheet, dialog, unknown, minimized, fullScreen, fixedSize, own, nameless, vanished, noProcess, ofIgnoredApp] {
            observer.windowChanged(window)
            observer.windowOpened(window)
        }
        scheduler.advance(by: rest + PlacementObserver.openGrace + rest)
        XCTAssertTrue(recorded.isEmpty)
        XCTAssertEqual(scheduler.pending, 0)

        observer.windowChanged(window(12))
        scheduler.advance(by: rest)
        XCTAssertEqual(recorded.count, 1, "an ordinary window of another application is observed")
    }

    func testNothingIsRecordedWithoutPositionsOrWhileNotLearning() {
        map = nil
        observer.windowChanged(window(7))
        scheduler.advance(by: rest)
        XCTAssertTrue(recorded.isEmpty, "the active mode lists no positions")

        map = ObserverFixture.map(screen: screen)
        learning = false
        observer.windowChanged(window(8))
        XCTAssertEqual(scheduler.pending, 0, "not even waited for")

        learning = true
        observer.windowChanged(window(9))
        scheduler.advance(by: PlacementObserver.settleDelay)
        learning = false
        scheduler.advance(by: rest)
        XCTAssertTrue(recorded.isEmpty, "turned off while it waited")
    }

    func testWhereAWindowOpenedCountsOnceItHasBeenLeftThere() {
        observer.windowChanged(window(1, at: ObserverFixture.right, pid: 200))
        scheduler.advance(by: rest)
        observer.windowOpened(window(7, at: ObserverFixture.nowhere))
        scheduler.advance(by: rest)
        XCTAssertEqual(recorded.count, 1, "not yet: the user may be about to move it")
        observer.windowChanged(window(2, at: ObserverFixture.left, pid: 200))
        scheduler.advance(by: PlacementObserver.openGrace)
        XCTAssertEqual(recorded.count, 3)
        XCTAssertEqual(recorded[2].context.bundleId, "com.example.editor")
        XCTAssertNil(recorded[2].restingPosition())
        XCTAssertEqual(recorded[2].context.recent.map(\.position), ["0/right", "0/left"], "what was placed while it waited comes before it")
    }

    func testAWindowMovedSoonAfterItOpenedCountsWhereItWasMovedTo() {
        let opened = window(7, at: ObserverFixture.nowhere)
        observer.windowOpened(opened)
        scheduler.advance(by: rest + 5)
        opened.appKitFrame = ObserverFixture.left
        observer.windowChanged(opened)
        scheduler.advance(by: rest + PlacementObserver.openGrace * 2)
        XCTAssertEqual(recorded.map(\.weights), [["0/left": 1]], "where it opened is not counted as well")
        XCTAssertEqual(scheduler.pending, 0)
    }

    // MARK: - Placing

    func testAWindowThatOpensIsPutAtTheSuggestedPositionAndNotRecorded() {
        var asked: [(context: PlacementContext, map: PositionMap)] = []
        observer.suggestion = { context, map in
            asked.append((context, map))
            return map.entry(withId: "0/right")
        }
        let opened = window(7, at: ObserverFixture.nowhere)
        observer.windowOpened(opened)
        XCTAssertTrue(placements.isEmpty, "not before it is at rest")
        scheduler.advance(by: rest)
        XCTAssertEqual(placements.count, 1)
        XCTAssertTrue(placements.first?.window === opened)
        XCTAssertEqual(placements.first?.windowId, 7)
        XCTAssertEqual(placements.first?.target, SnapTarget(screen: screen, placement: .frame(ObserverFixture.right)))
        XCTAssertEqual(asked.map(\.context.bundleId), ["com.example.editor"])
        XCTAssertEqual(asked.first?.map.ids, ["0/left", "0/right"])

        scheduler.advance(by: PlacementObserver.openGrace * 2)
        XCTAssertTrue(recorded.isEmpty, "a placement made here teaches nothing")
        XCTAssertEqual(scheduler.pending, 0)
    }

    func testWithNoSuggestionNothingMoves() {
        observer.suggestion = { _, _ in nil }
        observer.windowOpened(window(7, at: ObserverFixture.nowhere))
        scheduler.advance(by: rest + PlacementObserver.openGrace)
        XCTAssertTrue(placements.isEmpty)
        XCTAssertEqual(recorded.count, 1, "where it opened is recorded as when nothing places")
    }

    func testAWindowAlreadyAtTheSuggestedPositionIsLeftAndCounts() {
        suggestRight()
        observer.windowOpened(window(7, at: ObserverFixture.right))
        scheduler.advance(by: rest + PlacementObserver.openGrace)
        XCTAssertTrue(placements.isEmpty)
        XCTAssertEqual(recorded.map(\.weights), [["0/right": 1]], "the application opened it there itself")
    }

    func testOnlyWindowsThatOpenArePlaced() {
        suggestRight()
        observer.windowChanged(window(7))
        scheduler.advance(by: rest)
        XCTAssertTrue(placements.isEmpty, "a window the user moved stays where it was put")
        XCTAssertEqual(recorded.count, 1)

        let sheet = window(8)
        sheet.sheet = true
        observer.windowOpened(sheet)
        scheduler.advance(by: rest)
        XCTAssertTrue(placements.isEmpty, "a window that is not observed is not placed")
    }

    func testMovingAPlacedWindowAwayAtOnceCountsAgainstThePosition() {
        suggestRight()
        let opened = window(7, at: ObserverFixture.nowhere)
        observer.windowOpened(opened)
        scheduler.advance(by: rest)
        XCTAssertEqual(opened.appKitFrame, ObserverFixture.right)

        opened.appKitFrame = ObserverFixture.left
        observer.windowChanged(opened)
        scheduler.advance(by: rest)
        XCTAssertEqual(recorded.map(\.kind), [.movedAway, .placedByHand])
        XCTAssertEqual(recorded[0].weights, ["0/right": 1])
        XCTAssertEqual(recorded[0].context.bundleId, "com.example.editor")
        XCTAssertEqual(recorded[0].positions, ["0/left", "0/right"])
        XCTAssertEqual(recorded[1].weights, ["0/left": 1])
        XCTAssertEqual(observer.recent.map(\.position), ["0/left"], "a move away is no placement")

        // Once is enough: the next move of the window is only a move.
        opened.appKitFrame = ObserverFixture.nowhere
        observer.windowChanged(opened)
        scheduler.advance(by: rest)
        XCTAssertEqual(recorded.map(\.kind), [.movedAway, .placedByHand, .placedByHand])
    }

    func testMovingAPlacedWindowLaterOrKeepingItCountsAgainstNothing() {
        suggestRight()
        let later = window(7, at: ObserverFixture.nowhere)
        observer.windowOpened(later)
        scheduler.advance(by: rest + PlacementObserver.movedAwayWindow)
        later.appKitFrame = ObserverFixture.left
        observer.windowChanged(later)
        scheduler.advance(by: rest)
        XCTAssertEqual(recorded.map(\.kind), [.placedByHand])

        // Acting on a placed window without taking it from the position is no move away.
        let kept = window(8, at: ObserverFixture.nowhere)
        observer.windowOpened(kept)
        scheduler.advance(by: rest)
        kept.appKitFrame = ObserverFixture.right.insetBy(dx: 4, dy: 0)
        observer.windowChanged(kept)
        scheduler.advance(by: rest)
        XCTAssertEqual(recorded.map(\.kind), [.placedByHand, .placedByHand])
        XCTAssertEqual(recorded.last?.restingPosition(), "0/right")
    }

    func testForgettingDropsWhatWasPlaced() {
        suggestRight()
        let opened = window(7, at: ObserverFixture.nowhere)
        observer.windowOpened(opened)
        scheduler.advance(by: rest)
        observer.forget(bundleId: "com.example.editor")
        opened.appKitFrame = ObserverFixture.left
        observer.windowChanged(opened)
        scheduler.advance(by: rest)
        XCTAssertEqual(recorded.map(\.kind), [.placedByHand])
    }

    func testPlacingByAnActionPostsItForTheWindowWithoutBringingItForward() throws {
        let opened = window(7)
        var posted: [ExecutionParameters] = []
        let token = NotificationCenter.default.addObserver(forName: WindowAction.leftHalf.notificationName, object: nil, queue: nil) {
            if let parameters = $0.object as? ExecutionParameters { posted.append(parameters) }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        PlacementObserver.place(opened, windowId: 7, at: SnapTarget(screen: screen, placement: .action(.leftHalf), previewOrigin: .l))
        let parameters = try XCTUnwrap(posted.first)
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(parameters.action, .leftHalf)
        XCTAssertTrue(parameters.windowElement === opened)
        XCTAssertEqual(parameters.windowId, 7)
        XCTAssertEqual(parameters.screen, screen)
        XCTAssertEqual(parameters.source, .newWindow, "so the placement is not observed as the user's")
        XCTAssertTrue(parameters.preservesFocus)
    }

    func testPlacingByAFrameSetsItAndRecordsItForTheNextDrag() {
        final class Settable: AccessibilityElement {
            var current = CGRect(x: 10, y: 10, width: 300, height: 200)
            override var frame: CGRect { current }
            override func setFrame(_ frame: CGRect, adjustSizeFirst: Bool = true, adjustPosition: Bool = true) { current = frame }
        }
        let windowId = CGWindowID.max - 3
        let savedActions = AppDelegate.windowHistory.lastRectangleActions
        defer { AppDelegate.windowHistory.lastRectangleActions = savedActions }
        let element = Settable(AXUIElementCreateSystemWide())
        PlacementObserver.place(element, windowId: windowId, at: SnapTarget(screen: screen, placement: .frame(ObserverFixture.right)))
        XCTAssertEqual(element.current, ObserverFixture.right.screenFlipped)
        XCTAssertEqual(AppDelegate.windowHistory.lastRectangleActions[windowId]?.action, .specified)
        XCTAssertEqual(AppDelegate.windowHistory.lastRectangleActions[windowId]?.rect, ObserverFixture.right.screenFlipped)
    }

    func testAWindowThatOpensWhileItsAppIsForgottenIsDropped() {
        observer.windowOpened(window(7))
        scheduler.advance(by: rest)
        observer.forget(bundleId: nil)
        scheduler.advance(by: PlacementObserver.openGrace)
        XCTAssertTrue(recorded.isEmpty)
    }
}

final class AutoRectangleSnapModeTests: XCTestCase {

    private final class Inner: SnapMode {
        let id = "inner"
        let displayName = "Inner"
        var calls: [String] = []
        var offered: SnapTarget?

        func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? {
            calls.append("target")
            return offered
        }
        func previewRect(for target: SnapTarget, window: Window, drag: SnapDrag) -> CGRect? {
            calls.append("preview")
            return CGRect(x: 1, y: 2, width: 3, height: 4)
        }
        func dragBegan(_ drag: SnapDrag) { calls.append("began") }
        func dragEnded() { calls.append("ended") }
        func windowResized(_ drag: SnapDrag) { calls.append("resized") }
    }

    private final class Manager: SnappingManager {}

    private var savedSnappingEnabled: Bool?

    override func setUp() {
        super.setUp()
        savedSnappingEnabled = Defaults.windowSnapping.enabled
        // A manager made here listens for no events.
        Defaults.windowSnapping.enabled = false
    }

    override func tearDown() {
        Defaults.windowSnapping.enabled = savedSnappingEnabled
        super.tearDown()
    }

    func testItIsTheInnerModeWithChangedWindowsReported() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let inner = Inner()
        inner.offered = SnapTarget(screen: screen, placement: .action(.leftHalf), previewOrigin: .l)
        var changed: [AccessibilityElement] = []
        let mode = AutoRectangleSnapMode(inner) { changed.append($0) }
        XCTAssertEqual([mode.id, mode.displayName], ["inner", "Inner"])

        let manager = Manager()
        let element = ObservedTestWindow(id: 7)
        let drag = SnapDrag(manager: manager, windowId: 7, windowElement: element)
        mode.dragBegan(drag)
        XCTAssertEqual(mode.target(at: .zero, drag: drag, prior: nil), inner.offered)
        XCTAssertEqual(mode.previewRect(for: try XCTUnwrap(inner.offered), window: Window(id: 7, rect: .zero), drag: drag),
                       CGRect(x: 1, y: 2, width: 3, height: 4))
        XCTAssertTrue(changed.isEmpty, "nothing until the mouse lets go")
        mode.dragEnded()
        XCTAssertEqual(inner.calls, ["began", "target", "preview", "ended"])
        XCTAssertEqual(changed.count, 1)
        XCTAssertTrue(changed.first === element)

        mode.dragEnded()
        XCTAssertEqual(changed.count, 1, "an end with no drag before it reports nothing")

        mode.windowResized(drag)
        XCTAssertEqual(inner.calls.last, "resized")
        XCTAssertEqual(changed.count, 2)

        let unknown = SnapDrag(manager: manager, windowId: nil, windowElement: nil)
        mode.dragBegan(unknown)
        mode.dragEnded()
        mode.windowResized(unknown)
        XCTAssertEqual(changed.count, 2, "a drag whose window is not known reports nothing")
    }
}
