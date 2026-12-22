/// WindowControlTests.swift

import XCTest
@testable import Rectangle

/// A window that keeps the frame it is given, as far as `accepts` lets it.
final class ControlTestWindow: AccessibilityElement {
    let id: CGWindowID
    /// In the coordinates of `AccessibilityElement.frame`; null once the window is gone.
    var current: CGRect
    var accepts: (CGRect) -> CGRect = { $0 }
    /// Frames the window takes one after another each time it is read, as one that is still moving does.
    var drift: [CGRect] = []

    init(id: CGWindowID, frame: CGRect) {
        self.id = id
        current = frame
        super.init(AXUIElementCreateSystemWide())
    }

    override var frame: CGRect {
        if !drift.isEmpty { current = drift.removeFirst() }
        return current
    }
    override var pid: pid_t? { nil }
    override var windowId: CGWindowID? { id }
    override var isSheet: Bool? { false }
    override var isSystemDialog: Bool? { false }
    override var minimumSize: CGSize? { nil }
    override func getWindowId() -> CGWindowID? { id }
    override func isResizable() -> Bool { true }
    override func setImmediateFrame(_ target: CGRect, from before: CGRect, sizeFirst: Bool,
                                    placement: ImmediateWindowPlacement? = nil) {
        setFrame(target)
    }
    override func setFrame(_ frame: CGRect, adjustSizeFirst: Bool = true, adjustPosition: Bool = true) {
        guard !current.isNull else { return }
        current = accepts(frame)
    }
    // Wraps the system-wide element, so a timeout set here would become the process default.
    override func setMessagingTimeout(_ seconds: Float) {}
    // Bringing it forward would act on a real window.
    override func bringToFront(force: Bool = false) { XCTFail("a window was brought to the front") }
}

final class WindowControlTests: XCTestCase {

    private var scheduler: ManualScheduler!
    private var history: WindowHistory!
    private var manager: WindowManager!
    private var screen: NSScreen!
    private var usable: CGRect!
    private var windows: [ControlWindow] = []
    private var environment: WindowControl.Environment!
    private var savedGap: Float = 0
    private var trusted = true
    private var titlesOn = false
    private var titleRequests: [Bool] = []
    private var performed: [ExecutionParameters] = []

    private let first = CGRect(x: 100, y: 100, width: 700, height: 500)
    private let second = CGRect(x: 300, y: 200, width: 600, height: 400)

    override func setUpWithError() throws {
        try super.setUpWithError()
        savedGap = Defaults.gapSize.value
        Defaults.gapSize.value = 0
        scheduler = ManualScheduler()
        history = WindowHistory()
        manager = WindowManager(windowHistory: history, delegateProviders: [])
        screen = try XCTUnwrap(NSScreen.screens.first)
        usable = screen.adjustedVisibleFrame().screenFlipped
        trusted = true
        titlesOn = false
        titleRequests = []
        performed = []
        windows = [window(1, first, app: "Editor", title: "secret.txt"), window(2, second, app: "Terminal", title: "ssh")]

        environment = WindowControl.Environment()
        environment.isTrusted = { [unowned self] in trusted }
        environment.includesTitles = { [unowned self] in titlesOn }
        environment.windows = { [unowned self] titles in
            titleRequests.append(titles)
            return windows
        }
        let map = ObserverFixture.map(screen: screen)
        environment.positions = { map }
        environment.history = history
        environment.schedule = { [unowned self] in scheduler.schedule($0, $1) }
        environment.perform = { [unowned self] in
            performed.append($0)
            manager.execute($0)
        }
        environment.place = { [unowned self] window, id, target in
            guard case .frame(let rect) = target.placement else { return XCTFail("only frames are placed") }
            window.setFrame(rect.screenFlipped)
            history.recordAction(windowId: id, resultingRect: window.frame, action: .specified, subAction: nil)
        }
    }

    override func tearDown() {
        Defaults.gapSize.value = savedGap
        super.tearDown()
    }

    private func window(_ id: CGWindowID, _ frame: CGRect, app: String = "App", title: String? = nil) -> ControlWindow {
        ControlWindow(id: id, element: ControlTestWindow(id: id, frame: frame), app: app, bundleId: "test.\(app)",
                      title: title, frame: frame)
    }

    private func element(_ index: Int) -> ControlTestWindow {
        windows[index].element as! ControlTestWindow
    }

    private func control() -> WindowControl { WindowControl(environment: environment) }

    private func move(_ control: WindowControl, _ moves: WindowControl.Move...) throws -> [WindowControl.Outcome] {
        try result { control.moveWindows(moves, reply: $0) }.get().moves
    }

    private func undo(_ control: WindowControl) throws -> [WindowControl.Outcome] {
        try result { control.undoLastMove(reply: $0) }.get().moves
    }

    /// What `body` replies, once the scheduler has run everything it waits for.
    private func result<T>(_ body: (@escaping (Result<T, ControlError>) -> Void) -> Void) throws -> Result<T, ControlError> {
        var replies: [Result<T, ControlError>] = []
        body { replies.append($0) }
        scheduler.advance(by: 60)
        XCTAssertEqual(replies.count, 1, "one reply for one request")
        return try XCTUnwrap(replies.first)
    }

    private func assertRefused(_ moves: [WindowControl.Move], _ code: String, naming text: String? = nil,
                               file: StaticString = #filePath, line: UInt = #line) throws {
        let control = control()
        switch try result({ control.moveWindows(moves, reply: $0) }) {
        case .success(let outcomes): XCTFail("made \(outcomes)", file: file, line: line)
        case .failure(let error):
            XCTAssertEqual(error.code, code, error.message, file: file, line: line)
            if let text { XCTAssertTrue(error.message.contains(text), error.message, file: file, line: line) }
        }
        XCTAssertEqual([element(0).current, element(1).current], [first, second], "nothing moved", file: file, line: line)
        XCTAssertTrue(performed.isEmpty, file: file, line: line)
    }

    private var leftHalf: CGRect {
        CGRect(x: usable.minX, y: usable.minY, width: (usable.width / 2).rounded(.down), height: usable.height)
    }

    // MARK: - Listing

    func testTitlesAreNeitherReadNorListedWhenOff() throws {
        let listed = try control().listWindows().get()
        XCTAssertTrue(listed.titlesHidden)
        XCTAssertEqual(listed.windows.map(\.title), [nil, nil], "not even when the list holds them")
        XCTAssertEqual(titleRequests, [false])
        XCTAssertEqual(listed.windows.map(\.app), ["Editor", "Terminal"])
        XCTAssertEqual(listed.windows.map(\.windowId), [1, 2])
        XCTAssertEqual(listed.windows.first?.frame, ControlFrame(first))
        XCTAssertEqual(listed.windows.first?.bundleId, "test.Editor")
    }

    func testTitlesAreListedWhenOn() throws {
        titlesOn = true
        let listed = try control().listWindows().get()
        XCTAssertFalse(listed.titlesHidden)
        XCTAssertEqual(listed.windows.map(\.title), ["secret.txt", "ssh"])
        XCTAssertEqual(titleRequests, [true])
    }

    func testMovingNeverReadsTitles() throws {
        titlesOn = true
        _ = try move(control(), .init(windowId: 1, frame: ControlFrame(second)))
        XCTAssertEqual(titleRequests, [false])
    }

    func testAWindowIsOnTheDisplayThatHoldsMostOfIt() {
        func display(_ x: CGFloat) -> ControlScreen {
            ControlScreen(screen: screen, name: "", frame: CGRect(x: x, y: 0, width: 1000, height: 800),
                          usableFrame: .zero, isMain: false)
        }
        let screens = [display(-1000), display(0)]
        func at(_ x: CGFloat) -> Int? {
            WindowControl.display(of: CGRect(x: x, y: 100, width: 400, height: 300).screenFlipped, among: screens)
        }
        XCTAssertEqual(at(-300), 0)
        XCTAssertEqual(at(-100), 1)
        XCTAssertNil(at(5000))
    }

    func testScreensAndPositionsAreGivenFromTheTopLeft() throws {
        let screens = control().listScreens().screens
        XCTAssertEqual(screens.map(\.display), Array(0..<NSScreen.screens.count))
        let main = try XCTUnwrap(screens.first(where: \.isMain))
        XCTAssertEqual(main.frame, ControlFrame(CGRect(origin: .zero, size: screen.frame.size)))
        XCTAssertEqual(main.usableFrame, ControlFrame(usable))

        let positions = control().listPositions()
        XCTAssertEqual(positions.positions.map(\.id), ["0/left", "0/right"])
        XCTAssertEqual(positions.positions.first?.frame, ControlFrame(ObserverFixture.left.screenFlipped))
        XCTAssertEqual(positions.positions.first?.display, 0)
        XCTAssertEqual(positions.positions.first?.name, "left", "the display is told by its number alone, which counts from 0")
        XCTAssertTrue(positions.actions.contains("leftHalf"))
        XCTAssertTrue(positions.actions.contains("restore"))
        for action in ["tileAll", "stackAll", "reverseAll", "cycleStackedWindows", "leftTodo"] {
            XCTAssertFalse(positions.actions.contains(action), "\(action) moves other windows")
        }
    }

    // MARK: - Refusals: nothing moves

    func testWithoutTheGrantNothingIsListedOrMoved() throws {
        trusted = false
        XCTAssertThrowsError(try control().listWindows().get()) { XCTAssertEqual($0 as? ControlError, .noAccessibility) }
        try assertRefused([.init(windowId: 1, action: "leftHalf")], "no_accessibility")
        XCTAssertThrowsError(try undo(control())) { XCTAssertEqual($0 as? ControlError, .noAccessibility) }
        XCTAssertEqual(titleRequests, [])
    }

    func testOneBadMoveStopsTheBatchAndIsNamed() throws {
        let good = WindowControl.Move(windowId: 1, action: "leftHalf")
        try assertRefused([good, .init(windowId: 99, action: "leftHalf")], "unknown_window", naming: "moves[1]")
        try assertRefused([good, .init(windowId: 2, action: "sideways")], "unknown_action", naming: "sideways")
        try assertRefused([good, .init(windowId: 2, action: "tileAll")], "unknown_action")
        try assertRefused([good, .init(windowId: 2, position: "0/middle")], "unknown_position", naming: "0/middle")
        try assertRefused([good, .init(windowId: 2, action: "leftHalf", display: 40)], "unknown_display", naming: "40")
        try assertRefused([good, .init(windowId: 2, action: "nextDisplay", display: 0)], "invalid_arguments")
        try assertRefused([good, .init(windowId: 2, action: "restore")], "nothing_to_restore")
        try assertRefused([good, good], "duplicate_window")
        try assertRefused([good, .init(windowId: 2)], "invalid_arguments", naming: "exactly one")
        try assertRefused([good, .init(windowId: 2, action: "leftHalf", position: "0/left")], "invalid_arguments")
        try assertRefused([good, .init(windowId: 2, position: "0/left", display: 0)], "invalid_arguments", naming: "display")
        try assertRefused([good, .init(windowId: 2, frame: ControlFrame(CGRect(x: 0, y: 0, width: 0, height: 9)))], "invalid_arguments")
        try assertRefused([good, .init(windowId: 2, frame: ControlFrame(CGRect(x: 90000, y: 0, width: 300, height: 300)))], "frame_off_screen")
        try assertRefused([], "invalid_arguments")
        try assertRefused(Array(repeating: good, count: WindowControl.batchLimit + 1), "invalid_arguments")
    }

    func testMinimizedAndFullScreenWindowsAreRefused() throws {
        windows[1].isMinimized = true
        try assertRefused([.init(windowId: 2, action: "leftHalf")], "window_minimized")
        windows[1].isMinimized = false
        windows[1].isFullScreen = true
        try assertRefused([.init(windowId: 2, action: "leftHalf")], "window_full_screen")
    }

    // MARK: - Moves

    func testAnActionMovesTheNamedWindowAndReportsWhereItEndedUp() throws {
        let outcome = try XCTUnwrap(move(control(), .init(windowId: 2, action: "leftHalf")).first)
        XCTAssertEqual(outcome.status, .placed)
        XCTAssertEqual(outcome.frame, ControlFrame(element(1).current))
        XCTAssertEqual(outcome.requestedFrame, outcome.frame)
        XCTAssertEqual(element(1).current, leftHalf)
        XCTAssertEqual(element(0).current, first, "the other window stays")
        XCTAssertEqual(performed.first?.preservesFocus, true)
        XCTAssertEqual(performed.first?.source, .newWindow)
        XCTAssertEqual(performed.first?.screen, screen, "its own display, not the one under the cursor")
    }

    func testTheSameActionAgainGivesTheSamePlace() throws {
        let control = control()
        let saved = Defaults.subsequentExecutionMode.value
        defer { Defaults.subsequentExecutionMode.value = saved }
        Defaults.subsequentExecutionMode.value = .resize
        for _ in 0..<3 {
            XCTAssertEqual(try move(control, .init(windowId: 1, action: "leftHalf")).first?.status, .placed)
            XCTAssertEqual(element(0).current, leftHalf)
        }
        XCTAssertEqual(history.restoreRects[1], first, "still the frame the user gave it")
        XCTAssertEqual(try move(control, .init(windowId: 1, action: "restore")).first?.status, .placed)
        XCTAssertEqual(element(0).current, first)
    }

    func testAPositionAndAFramePlaceTheWindow() throws {
        let target = CGRect(x: 50, y: 60, width: 640, height: 480)
        let outcomes = try move(control(), .init(windowId: 1, position: "0/right"), .init(windowId: 2, frame: ControlFrame(target)))
        XCTAssertEqual(outcomes.map(\.status), [.placed, .placed])
        XCTAssertEqual(outcomes.map(\.windowId), [1, 2])
        XCTAssertEqual(element(0).current, ObserverFixture.right.screenFlipped)
        XCTAssertEqual(element(1).current, target)
        XCTAssertEqual(history.restoreRects[2], second)
    }

    func testAWindowThatRefusesTheSizeReportsItsRealFrame() throws {
        element(0).accepts = { CGRect(origin: $0.origin, size: CGSize(width: max($0.width, 900), height: $0.height)) }
        let outcome = try XCTUnwrap(move(control(), .init(windowId: 1, frame: ControlFrame(CGRect(x: 0, y: 50, width: 300, height: 300)))).first)
        XCTAssertEqual(outcome.status, .adjusted)
        XCTAssertEqual(outcome.frame?.width, 900)
        XCTAssertEqual(outcome.requestedFrame?.width, 300)
        XCTAssertNil(outcome.error)
    }

    /// As on the way to a taller display: the size is held to that of the display the window leaves.
    func testAFrameAndItsUndoAreSetAgainWhenTheSizeIsHeldAtFirst() throws {
        let control = control(), window = element(0)
        func holdTheNextWrite() {
            window.accepts = { frame in
                window.accepts = { $0 }
                return CGRect(origin: frame.origin, size: CGSize(width: frame.width, height: frame.height - 200))
            }
        }
        let target = CGRect(x: 0, y: 50, width: 800, height: 600)
        holdTheNextWrite()
        XCTAssertEqual(try move(control, .init(windowId: 1, frame: ControlFrame(target))).first?.status, .placed)
        XCTAssertEqual(window.current, target)
        holdTheNextWrite()
        XCTAssertEqual(try undo(control).first?.status, .placed)
        XCTAssertEqual(window.current, first)
        XCTAssertNil(history.lastRectangleActions[1])
    }

    func testAWindowThatIsStillMovingIsReportedAtRest() throws {
        let target = CGRect(x: 0, y: 50, width: 800, height: 600)
        let window = element(0)
        environment.place = { _, _, _ in
            window.drift = (1...4).map { target.offsetBy(dx: CGFloat(400 - $0 * 100), dy: 0) }
        }
        let outcome = try XCTUnwrap(move(control(), .init(windowId: 1, frame: ControlFrame(target))).first)
        XCTAssertEqual(outcome.frame, ControlFrame(target))
        XCTAssertEqual(outcome.status, .placed)
    }

    func testAWindowThatClosesFailsAloneAndTheRestAreMoved() throws {
        environment.place = { [unowned self] window, _, _ in
            if window === element(0) { element(0).current = .null }
            window.setFrame(CGRect(x: 10, y: 50, width: 500, height: 500))
        }
        let frame = ControlFrame(CGRect(x: 10, y: 50, width: 500, height: 500))
        let outcomes = try move(control(), .init(windowId: 1, frame: frame), .init(windowId: 2, frame: frame))
        XCTAssertEqual(outcomes.map(\.status), [.failed, .placed])
        XCTAssertEqual(outcomes.first?.error, .windowGone)
        XCTAssertNil(outcomes.first?.frame)
    }

    func testAnActionThatIsRejectedInterruptedOrNeverAnswersFails() throws {
        environment.perform = { $0.completion?() }
        XCTAssertEqual(try move(control(), .init(windowId: 1, action: "leftHalf")).first?.error, .notApplied)
        environment.perform = { $0.cancellation?() }
        XCTAssertEqual(try move(control(), .init(windowId: 1, action: "leftHalf")).first?.error, .interrupted)
        environment.perform = { _ in }
        let outcome = try XCTUnwrap(move(control(), .init(windowId: 1, action: "leftHalf")).first)
        XCTAssertEqual(outcome.error, .timedOut)
        XCTAssertEqual(outcome.status, .failed)
        XCTAssertEqual(outcome.frame, ControlFrame(first), "a failed move still says where the window is")
    }

    func testBatchesRunOneAfterAnother() throws {
        let control = control()
        var order: [String] = []
        let held = CGRect(x: 0, y: 50, width: 500, height: 500)
        control.moveWindows([.init(windowId: 1, frame: ControlFrame(held))]) { _ in
            XCTAssertEqual(self.element(1).current, self.second, "the second batch has not begun")
            order.append("first")
        }
        control.moveWindows([.init(windowId: 2, frame: ControlFrame(held))]) { _ in order.append("second") }
        scheduler.advance(by: 60)
        XCTAssertEqual(order, ["first", "second"])
        XCTAssertEqual(element(1).current, held)
    }

    // MARK: - Undo

    func testUndoPutsTheWholeBatchBackOnce() throws {
        let control = control()
        history.restoreRects[2] = CGRect(x: 1, y: 2, width: 3, height: 4)
        _ = try move(control, .init(windowId: 1, action: "leftHalf"), .init(windowId: 2, position: "0/right"))
        let outcomes = try undo(control)
        XCTAssertEqual(outcomes.map(\.status), [.placed, .placed])
        XCTAssertEqual([element(0).current, element(1).current], [first, second])
        XCTAssertNil(history.lastRectangleActions[1])
        XCTAssertNil(history.restoreRects[1])
        XCTAssertEqual(history.restoreRects[2], CGRect(x: 1, y: 2, width: 3, height: 4))
        XCTAssertThrowsError(try undo(control)) { XCTAssertEqual($0 as? ControlError, .nothingToUndo) }
    }

    func testARefusedBatchLeavesTheOneBeforeItToUndo() throws {
        let control = control()
        _ = try move(control, .init(windowId: 1, action: "leftHalf"))
        XCTAssertThrowsError(try move(control, .init(windowId: 99, action: "leftHalf")))
        _ = try undo(control)
        XCTAssertEqual(element(0).current, first)
    }

    // MARK: - Snap mode

    func testTheSnapModeIsSetOnlyToOneThereIs() throws {
        var active = "rectangle", writes: [String] = []
        environment.modes = { [SnapModes.rectangle, ZoneSnapMode.shared] }
        environment.activeModeId = { active }
        environment.setMode = { writes.append($0); active = $0 }
        let ids = [SnapModes.rectangle.id, ZoneSnapMode.shared.id]
        active = ids[0]
        XCTAssertThrowsError(try control().setSnapMode("grid").get()) { error in
            XCTAssertEqual((error as? ControlError)?.code, "unknown_snap_mode")
            XCTAssertTrue((error as? ControlError)?.message.contains(ids[1]) == true, "it names the modes there are")
        }
        XCTAssertEqual(try control().setSnapMode(ids[1]).get(),
                       WindowControl.SnapModeChange(snapMode: ids[1], previousSnapMode: ids[0]))
        _ = try control().setSnapMode(ids[1]).get()
        XCTAssertEqual(writes, [ids[1]], "setting the mode in use writes nothing")
    }
}
