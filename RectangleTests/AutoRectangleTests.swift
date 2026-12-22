/// AutoRectangleTests.swift

import XCTest
@testable import Rectangle

final class AutoRectangleTests: XCTestCase {

    private final class CreationSpy: WindowCreationObserving {
        private final class Token {}
        private(set) var attachedPids: [pid_t] = []
        private var handlers: [pid_t: (AccessibilityElement) -> Void] = [:]

        func observeWindowCreation(pid: pid_t, onReady: @escaping () -> Void,
                                   onWindowCreated: @escaping (AccessibilityElement) -> Void,
                                   onFailed: @escaping () -> Void) -> AnyObject? {
            attachedPids.append(pid)
            handlers[pid] = onWindowCreated
            onReady()
            return Token()
        }

        func windowCreated(_ window: AccessibilityElement, in pid: pid_t) {
            handlers[pid]?(window)
        }
    }

    private final class Manager: SnappingManager {
        override func unsnapRestore(windowId: CGWindowID, currentRect: CGRect, cursorLoc: CGPoint?) {}
    }

    /// A mode with no target anywhere, so that the only target a drag can have is Auto-Zones'.
    private final class EmptyMode: SnapMode, SnapModeAutoPlacing {
        let id = "test-empty"
        let displayName = "Test Empty"
        func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? { nil }
    }

    /// A model that is sure of the position it saw last: nothing like decayed counts.
    private final class LastSeenModel: LearningModel {
        static let type = LearningModelType(id: "last-seen", make: { LastSeenModel() }, restore: { _ in LastSeenModel() })
        let id = "last-seen"
        private var last: [String: SnapPosition.ID] = [:]

        func observe(_ observation: PlacementObservation) {
            last[observation.context.bundleId] = observation.restingPosition()
        }
        func predictions(for context: PlacementContext, among positions: [SnapPosition.ID]) -> [Prediction] {
            positions.map { Prediction(position: $0, probability: last[context.bundleId] == $0 ? 1 : 0, evidence: 1) }
        }
        func forget(bundleId: String) { last.removeValue(forKey: bundleId) }
        func forgetAll() { last.removeAll() }
        func encodedState() throws -> Data { Data("{\"version\":1}".utf8) }
    }

    private var directory: URL!
    private var directoryReads = 0
    private var scheduler: ManualScheduler!
    private var center: NotificationCenter!
    private var spy: CreationSpy!
    private var screen: NSScreen!
    private var configuration = AutoRectangleConfiguration()
    private var types: [LearningModelType] = []
    private var reports: [String] = []
    private var frontWindow: AccessibilityElement?
    private var placements: [(windowId: CGWindowID?, target: SnapTarget)] = []
    private var mouseDown = false
    private var questions: QuestionSpy!
    private var savedDecorator: ((SnapMode) -> SnapMode)?
    private var savedSnappingEnabled: Bool?
    private var savedMode: String?
    private var savedModifiers = 0
    private var savedHaptic: Bool?
    private var savedRegistered: [SnapMode] = []
    private var savedActions: [CGWindowID: RectangleAction] = [:]
    private var savedRestoreRects: [CGWindowID: CGRect] = [:]
    private var made: [AutoRectangle] = []

    private let rest = PlacementObserver.settleDelay * 2
    private var files: LearningFiles { LearningFiles(directory: directory) }

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("AutoRectangleTests-\(UUID().uuidString)")
        directoryReads = 0
        scheduler = ManualScheduler()
        center = NotificationCenter()
        spy = CreationSpy()
        questions = QuestionSpy()
        screen = try XCTUnwrap(NSScreen.screens.first)
        configuration = AutoRectangleConfiguration()
        types = [LearningModels.decayedCounts, LastSeenModel.type]
        reports = []
        frontWindow = nil
        placements = []
        savedDecorator = SnapModes.decorator
        SnapModes.decorator = nil
        savedSnappingEnabled = Defaults.windowSnapping.enabled
        savedMode = Defaults.snapMode.value
        savedModifiers = Defaults.snapModifiers.value
        savedHaptic = Defaults.hapticFeedbackOnSnap.enabled
        savedRegistered = SnapModes.registered
        savedActions = AppDelegate.windowHistory.lastRectangleActions
        savedRestoreRects = AppDelegate.windowHistory.restoreRects
        // A manager made here listens for no events: the tests hand it each one.
        Defaults.windowSnapping.enabled = false
        Defaults.hapticFeedbackOnSnap.enabled = false
        Defaults.snapModifiers.value = 0
        Defaults.snapMode.value = ZoneSnapMode.shared.id
        mouseDown = false
    }

    override func tearDown() {
        made.forEach { $0.stop() }
        made = []
        SnapModes.decorator = savedDecorator
        Defaults.windowSnapping.enabled = savedSnappingEnabled
        Defaults.snapMode.value = savedMode
        Defaults.snapModifiers.value = savedModifiers
        Defaults.hapticFeedbackOnSnap.enabled = savedHaptic
        SnapModes.registered = savedRegistered
        AppDelegate.windowHistory.lastRectangleActions = savedActions
        AppDelegate.windowHistory.restoreRects = savedRestoreRects
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    /// An Auto-Zones over the test's directory, settings, clock and windows, as one made at launch.
    private func make() -> AutoRectangle {
        var observer = PlacementObserver.Environment()
        observer.positions = { [unowned self] in ObserverFixture.map(screen: self.screen) }
        observer.bundleId = { $0 == 100 ? "com.example.editor" : ($0 == 200 ? "com.example.other" : nil) }
        observer.siblingFrames = { _, _ in [] }
        observer.isIgnoredApp = { _ in false }
        observer.schedule = { [unowned self] in self.scheduler.schedule($0, $1) }
        observer.isPrimaryMouseButtonDown = { [unowned self] in self.mouseDown }
        observer.now = { [unowned self] in Date(timeIntervalSince1970: 9000 + self.scheduler.time) }
        observer.ownPid = 1
        observer.place = { [unowned self] window, windowId, target in
            self.placements.append((windowId, target))
            if case .frame(let rect) = target.placement { (window as? ObservedTestWindow)?.appKitFrame = rect }
        }
        var environment = AutoRectangle.Environment()
        environment.directory = { [unowned self] in
            self.directoryReads += 1
            return self.directory
        }
        environment.configuration = { [unowned self] in self.configuration }
        environment.types = { [unowned self] in self.types }
        environment.notificationCenter = center
        environment.workspaceNotificationCenter = NotificationCenter()
        environment.windowObservers = { [unowned self] in self.spy }
        environment.runningApplications = {
            [NewWindowActionManager.Application(pid: 100, bundleIdentifier: "com.example.editor"),
             NewWindowActionManager.Application(pid: 200, bundleIdentifier: "com.example.other")]
        }
        environment.existingWindows = { _ in [] }
        environment.frontWindow = { [unowned self] in self.frontWindow }
        environment.observer = observer
        environment.report = { [unowned self] in self.reports.append($0) }
        environment.questionPresenter = { [unowned self] in self.questions }
        environment.applicationName = { $0 == "com.example.editor" ? "Editor" : "Other" }
        let auto = AutoRectangle(environment: environment)
        made.append(auto)
        return auto
    }

    private func window(_ id: CGWindowID, at frame: CGRect = ObserverFixture.left, pid: pid_t = 100) -> ObservedTestWindow {
        let window = ObservedTestWindow(id: id)
        window.appKitFrame = frame
        window.processId = pid
        return window
    }

    /// Drags `window` and lets go, as `SnappingManager` tells the mode a drag snaps by.
    private func drag(_ window: ObservedTestWindow) {
        let mode = SnapModes.forDrags
        mode.dragBegan(SnapDrag(manager: Manager(), windowId: window.getWindowId(), windowElement: window))
        mode.dragEnded()
    }

    private func evidence(_ auto: AutoRectangle, _ bundleId: String = "com.example.editor") -> Double {
        let context = PlacementContext(bundleId: bundleId, arrangement: "arr", time: Date())
        return auto.learner?.predictions(for: context, among: ["0/left", "0/right"]).first?.evidence ?? -1
    }

    // MARK: - Settings

    func testTheSettingsAreListedExportedAndLearnOnlyByDefault() {
        XCTAssertEqual(AutoRectangleConfiguration(),
                       AutoRectangleConfiguration(setting: .learnOnly, modelId: "decayed-counts", logCapacity: 5000,
                                                  thresholds: ActingThresholds(probability: 0.7, evidence: 5)))
        XCTAssertEqual(AutoRectangleSetting.allCases.map(\.rawValue), [0, 1, 2, 3])
        XCTAssertEqual(AutoRectangleSetting.allCases.map(\.learns), [false, true, true, true])
        for key in ["autoRectangle", "autoRectangleLearningModel", "autoRectangleLogCapacity", "autoRectangleProbability",
                    "autoRectangleEvidence", "autoRectangleAskModifiers"] {
            XCTAssertTrue(Defaults.extraArray.contains { $0.key == key }, "\(key) exports and imports")
            XCTAssertTrue(SettingsCatalog.entries.contains { $0.key == key }, "\(key) is in the settings editor")
        }
    }

    // MARK: - Watching

    func testLearnOnlyDecoratesTheActiveModeAndStopUndoesIt() throws {
        let auto = make()
        XCTAssertNil(SnapModes.decorator)
        auto.start()
        XCTAssertTrue(auto.isLearning)
        XCTAssertNil(auto.problem)
        XCTAssertTrue(reports.isEmpty)
        let layer = try XCTUnwrap(SnapModes.forDrags as? AutoRectangleSnapMode)
        XCTAssertTrue(layer.inner === SnapModes.active)
        XCTAssertTrue(SnapModes.forDrags === layer, "each drag meets the same one")
        XCTAssertEqual(spy.attachedPids, [100, 200], "new windows of the running applications are watched")

        auto.stop()
        XCTAssertNil(SnapModes.decorator)
        XCTAssertFalse(auto.isLearning)
    }

    func testADragAShortcutAResizeAndANewWindowEachRecordOnce() throws {
        let auto = make()
        auto.start()
        let learner = try XCTUnwrap(auto.learner)

        drag(window(7))
        scheduler.advance(by: rest)
        XCTAssertEqual(learner.log.observations.map(\.weights), [["0/left": 1]])
        XCTAssertEqual(evidence(auto), 1, "the model was taught as the log was filled")

        // A shortcut names its window, or acts on the front one.
        center.post(name: .windowActionWillExecute, object: ExecutionParameters(.rightHalf, windowElement: window(8, at: ObserverFixture.right)))
        frontWindow = window(9, at: ObserverFixture.right, pid: 200)
        center.post(name: .windowActionWillExecute, object: ExecutionParameters(.rightHalf, source: .menuItem))
        scheduler.advance(by: rest)
        XCTAssertEqual(learner.log.observations.map(\.context.bundleId), ["com.example.editor", "com.example.editor", "com.example.other"])

        // A drag that snaps is observed by its release and a new window by its opening, not by the action.
        center.post(name: .windowActionWillExecute, object: ExecutionParameters(.leftHalf, windowElement: window(10), source: .dragToSnap))
        center.post(name: .windowActionWillExecute, object: ExecutionParameters(.leftHalf, windowElement: window(11), source: .newWindow))
        scheduler.advance(by: rest)
        XCTAssertEqual(learner.log.observations.count, 3)

        SnapModes.forDrags.windowResized(SnapDrag(manager: Manager(), windowId: 12, windowElement: window(12)))
        scheduler.advance(by: rest)
        XCTAssertEqual(learner.log.observations.count, 4)

        spy.windowCreated(window(13, at: ObserverFixture.right), in: 100)
        scheduler.advance(by: NewWindowActionManager.defaultDelay + rest)
        XCTAssertEqual(learner.log.observations.count, 4, "left for the user to move first")
        scheduler.advance(by: PlacementObserver.openGrace)
        XCTAssertEqual(learner.log.observations.count, 5)
        XCTAssertEqual(learner.log.observations.last?.weights, ["0/right": 1])
        XCTAssertEqual(learner.log.observations.last?.context.recent.count, 4, "the context's sequence is filled")
        XCTAssertEqual(evidence(auto), 4, accuracy: 0.2)
    }

    func testOffWatchesNothingAndReadsNoFile() {
        configuration.setting = .off
        let auto = make()
        auto.start()
        XCTAssertFalse(auto.isLearning)
        XCTAssertNil(auto.learner)
        XCTAssertNil(SnapModes.decorator)
        XCTAssertTrue(spy.attachedPids.isEmpty)
        XCTAssertEqual(directoryReads, 0)
        center.post(name: .windowActionWillExecute, object: ExecutionParameters(.leftHalf, windowElement: window(7)))
        scheduler.advance(by: 60)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testTurningItOffAndOnAgain() throws {
        let auto = make()
        auto.start()
        drag(window(7))
        scheduler.advance(by: rest)

        configuration.setting = .off
        center.post(name: .configImported, object: nil)
        XCTAssertFalse(auto.isLearning)
        XCTAssertNil(SnapModes.decorator)
        center.post(name: .windowActionWillExecute, object: ExecutionParameters(.leftHalf, windowElement: window(8)))
        scheduler.advance(by: 60)
        XCTAssertEqual(auto.learner?.log.observations.count, 1, "nothing is recorded while it is off")

        configuration.setting = .always
        center.post(name: .configImported, object: nil)
        XCTAssertTrue(auto.isLearning)
        XCTAssertNotNil(SnapModes.forDrags as? AutoRectangleSnapMode)
        drag(window(9))
        scheduler.advance(by: rest)
        XCTAssertEqual(auto.learner?.log.observations.count, 2, "what was learned before is kept")
    }

    private func select(_ mode: SnapMode) {
        Defaults.snapMode.value = mode.id
        center.post(name: UserDefaults.didChangeNotification, object: nil)
    }

    func testInTheRectangleModeItDoesNothing() {
        XCTAssertTrue(ZoneSnapMode.shared is SnapModeAutoPlacing)
        XCTAssertFalse(SnapModes.rectangle is SnapModeAutoPlacing)
        select(SnapModes.rectangle)
        for setting in [AutoRectangleSetting.learnOnly, .ask, .always] {
            configuration.setting = setting
            let auto = make()
            auto.start()
            XCTAssertFalse(auto.isLearning, "\(setting)")
            XCTAssertNil(auto.learner)
            XCTAssertNil(auto.problem, "the mode is no fault to report")
            XCTAssertNil(SnapModes.decorator, "a drag is Rectangle's alone")
            drag(window(7))
            center.post(name: .windowActionWillExecute, object: ExecutionParameters(.leftHalf, windowElement: window(8)))
            scheduler.advance(by: 60)
            auto.stop()
        }
        XCTAssertTrue(spy.attachedPids.isEmpty)
        XCTAssertEqual(directoryReads, 0)
        XCTAssertTrue(placements.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testChangingTheModeStopsAndStartsItAtOnce() throws {
        let auto = asking()
        let learned = try XCTUnwrap(auto.learner).log.observations
        XCTAssertEqual(learned.count, 9)
        open(20)
        XCTAssertTrue(questions.isShowing)

        select(SnapModes.rectangle)
        XCTAssertFalse(questions.isShowing, "the question is taken back")
        XCTAssertFalse(auto.isLearning)
        XCTAssertNil(SnapModes.decorator)
        let shown = questions.shown.count
        drag(window(21))
        center.post(name: .windowActionWillExecute, object: ExecutionParameters(.leftHalf, windowElement: window(22)))
        open(23)
        scheduler.advance(by: 60)
        XCTAssertEqual(questions.shown.count, shown, "nothing is asked")
        XCTAssertTrue(placements.isEmpty)
        XCTAssertEqual(auto.learner?.log.observations, learned, "what was learned is kept, and nothing added")
        XCTAssertEqual(configuration.setting, .ask)

        select(ZoneSnapMode.shared)
        XCTAssertTrue(auto.isLearning)
        XCTAssertTrue(SnapModes.forDrags is AutoRectangleSnapMode)
        open(24)
        XCTAssertTrue(questions.isShowing, "it goes on from what it had learned")
    }

    func testAModeChosenLaterReadsTheFilesThen() {
        select(SnapModes.rectangle)
        let auto = make()
        auto.start()
        XCTAssertEqual(directoryReads, 0)
        select(ZoneSnapMode.shared)
        XCTAssertEqual(directoryReads, 1)
        XCTAssertTrue(auto.isLearning)
        XCTAssertEqual(spy.attachedPids, [100, 200])
        center.post(name: UserDefaults.didChangeNotification, object: nil)
        XCTAssertEqual(spy.attachedPids, [100, 200], "another setting's change starts nothing again")
    }

    func testADecoratorSetElsewhereIsLeftAlone() {
        configuration.setting = .off
        let auto = make()
        let other = SnapModes.rectangle
        SnapModes.decorator = { _ in other }
        auto.start()
        auto.reload()
        auto.stop()
        XCTAssertNotNil(SnapModes.decorator)
    }

    // MARK: - Placing

    /// Opens a window of the editor nowhere and waits until it has been looked at.
    @discardableResult
    private func open(_ id: CGWindowID) -> ObservedTestWindow {
        let opened = window(id, at: ObserverFixture.nowhere)
        spy.windowCreated(opened, in: 100)
        scheduler.advance(by: NewWindowActionManager.defaultDelay + rest)
        return opened
    }

    func testAlwaysPutsANewWindowAtThePositionTheModelIsSureOf() throws {
        configuration.setting = .always
        let auto = make()
        auto.start()
        for id in 1...5 { drag(window(CGWindowID(id), at: ObserverFixture.right)) }
        scheduler.advance(by: rest)
        XCTAssertEqual(evidence(auto), 4.8, accuracy: 0.2)

        open(20)
        XCTAssertTrue(placements.isEmpty, "under the evidence threshold nothing moves")
        scheduler.advance(by: PlacementObserver.openGrace)
        XCTAssertEqual(auto.learner?.log.observations.count, 6, "and where it opened is recorded")

        for id in 6...9 { drag(window(CGWindowID(id), at: ObserverFixture.right)) }
        scheduler.advance(by: rest)
        let opened = open(21)
        XCTAssertEqual(placements.map(\.windowId), [21])
        XCTAssertEqual(placements.first?.target, SnapTarget(screen: screen, placement: .frame(ObserverFixture.right)))
        XCTAssertEqual(opened.appKitFrame, ObserverFixture.right)
        scheduler.advance(by: PlacementObserver.openGrace)
        XCTAssertEqual(auto.learner?.log.observations.count, 10, "a placement is not recorded")

        spy.windowCreated(window(22, at: ObserverFixture.nowhere, pid: 200), in: 200)
        scheduler.advance(by: NewWindowActionManager.defaultDelay + rest)
        XCTAssertEqual(placements.map(\.windowId), [21], "another application has its own habits")
    }

    func testBelowTheProbabilityThresholdNothingMoves() {
        configuration.setting = .always
        let auto = make()
        auto.start()
        for id in 1...12 { drag(window(CGWindowID(id), at: id % 2 == 0 ? ObserverFixture.right : ObserverFixture.left)) }
        scheduler.advance(by: rest)
        XCTAssertGreaterThan(evidence(auto), 5)
        open(20)
        XCTAssertTrue(placements.isEmpty)

        configuration.thresholds.probability = 0.4
        center.post(name: .configImported, object: nil)
        open(21)
        XCTAssertEqual(placements.map(\.windowId), [21], "the thresholds are the settings'")
    }

    func testLearnOnlyAndAskPlaceNothing() {
        let auto = make()
        auto.start()
        for id in 1...9 { drag(window(CGWindowID(id), at: ObserverFixture.right)) }
        scheduler.advance(by: rest)
        open(20)
        configuration.setting = .ask
        center.post(name: .configImported, object: nil)
        open(21)
        XCTAssertTrue(placements.isEmpty)
        let context = PlacementContext(bundleId: "com.example.editor", arrangement: "arr", time: Date())
        XCTAssertNil(auto.suggestion(for: context, in: ObserverFixture.map(screen: screen)))
        XCTAssertEqual(auto.dragSuggestion(for: context, in: ObserverFixture.map(screen: screen))?.id, "0/right",
                       "Ask offers in a drag, where the footprint is the question")

        configuration.setting = .always
        center.post(name: .configImported, object: nil)
        XCTAssertEqual(auto.suggestion(for: context, in: ObserverFixture.map(screen: screen))?.id, "0/right")
        XCTAssertEqual(auto.dragSuggestion(for: context, in: ObserverFixture.map(screen: screen))?.id, "0/right")

        configuration.setting = .learnOnly
        center.post(name: .configImported, object: nil)
        XCTAssertNil(auto.dragSuggestion(for: context, in: ObserverFixture.map(screen: screen)))
    }

    func testAWrongPlacementStopsBeingMade() {
        configuration.setting = .always
        let auto = make()
        auto.start()
        for id in 1...9 { drag(window(CGWindowID(id), at: ObserverFixture.right)) }
        scheduler.advance(by: rest)

        // The window is placed, and the user takes it straight back to the left.
        let unwanted = open(20)
        XCTAssertEqual(placements.count, 1)
        unwanted.appKitFrame = ObserverFixture.left
        drag(unwanted)
        scheduler.advance(by: rest)
        XCTAssertEqual(auto.learner?.log.observations.suffix(2).map(\.kind), [.movedAway, .placedByHand])

        open(21)
        XCTAssertEqual(placements.count, 1, "one move away takes the position under the threshold")
    }

    // MARK: - Asking

    /// An Auto-Zones set to Ask that has seen nine windows of the editor go to the right half.
    private func asking() -> AutoRectangle {
        configuration.setting = .ask
        let auto = make()
        auto.start()
        for id in 1...9 { drag(window(CGWindowID(id), at: ObserverFixture.right)) }
        scheduler.advance(by: rest)
        return auto
    }

    func testAskShowsTheLearnedPositionAndYesPutsTheWindowThere() throws {
        let auto = asking()
        let learner = try XCTUnwrap(auto.learner)
        let opened = open(20)
        XCTAssertEqual(questions.shown.map(\.frame), [ObserverFixture.right])
        XCTAssertEqual(questions.shown.map(\.application), ["Editor"])
        XCTAssertEqual(questions.shown.map(\.modifiers), [[.control, .option, .command]])
        XCTAssertTrue(placements.isEmpty, "nothing moves before the answer")

        questions.press(true)
        XCTAssertFalse(questions.isShowing)
        XCTAssertEqual(placements.map(\.windowId), [20])
        XCTAssertEqual(opened.appKitFrame, ObserverFixture.right)
        XCTAssertEqual(learner.log.observations.count, 10)
        XCTAssertEqual(learner.log.observations.last?.kind, .accepted)
        XCTAssertEqual(learner.log.observations.last?.weights, ["0/right": 1])
    }

    func testNoOrNoAnswerCountsAgainstThePositionUntilItIsNotAskedAgain() throws {
        let auto = asking()
        let learner = try XCTUnwrap(auto.learner)
        open(20)
        questions.press(false)
        XCTAssertEqual(learner.log.observations.last?.kind, .declined)
        XCTAssertTrue(placements.isEmpty)

        open(21)
        XCTAssertEqual(questions.shown.count, 1, "one no takes the position under the threshold")

        for id in 30...40 { drag(window(CGWindowID(id), at: ObserverFixture.right)) }
        scheduler.advance(by: rest)
        open(22)
        XCTAssertEqual(questions.shown.count, 2, "and the habit brings the question back")
        scheduler.advance(by: PlacementQuestion.timeout)
        XCTAssertFalse(questions.isShowing)
        XCTAssertEqual(learner.log.observations.last?.kind, .declined, "left unanswered")
        XCTAssertTrue(placements.isEmpty)
    }

    func testAQuestionIsTakenBackWhenTheSettingStopsAsking() {
        let auto = asking()
        open(20)
        XCTAssertTrue(questions.isShowing)
        configuration.setting = .learnOnly
        center.post(name: .configImported, object: nil)
        XCTAssertFalse(questions.isShowing)
        open(21)
        XCTAssertEqual(questions.shown.count, 1, "Learn only asks nothing")

        configuration.setting = .ask
        center.post(name: .configImported, object: nil)
        open(22)
        XCTAssertTrue(questions.isShowing)
        auto.stop()
        XCTAssertFalse(questions.isShowing)
        XCTAssertTrue(placements.isEmpty)
    }

    func testTheModifiersAreTheSettings() {
        configuration.askModifiers = Int(NSEvent.ModifierFlags.shift.rawValue)
        _ = asking()
        open(20)
        XCTAssertEqual(questions.shown.map(\.modifiers), [[.shift]])
    }

    // MARK: - What was learned

    func testWhatWasLearnedIsListedByApplication() throws {
        let auto = make()
        XCTAssertTrue(auto.learned(in: ObserverFixture.map(screen: screen)).isEmpty, "before it starts")
        auto.start()
        for id in 1...9 { drag(window(CGWindowID(id), at: ObserverFixture.right)) }
        drag(window(50, at: ObserverFixture.left, pid: 200))
        scheduler.advance(by: rest)

        let map = ObserverFixture.map(screen: screen)
        let learned = auto.learned(in: map)
        XCTAssertEqual(learned.map(\.bundleId), ["com.example.editor", "com.example.other"])
        XCTAssertEqual(learned.map(\.position?.id), ["0/right", "0/left"])
        XCTAssertEqual(learned[0].evidence, evidence(auto))
        XCTAssertGreaterThan(learned[0].probability, 0.85)
        XCTAssertEqual(learned[1].evidence, 1)

        let elsewhere = auto.learned(in: ObserverFixture.map(screen: screen, arrangement: "other displays"))
        XCTAssertEqual(elsewhere.map(\.bundleId), ["com.example.editor", "com.example.other"])
        XCTAssertEqual(elsewhere.map(\.position), [nil, nil], "nothing was seen with those displays")
        XCTAssertEqual(auto.learned(in: nil).map(\.position), [nil, nil], "the snap mode lists no positions")
    }

    func testTheSettingsModelListsForgetsAndWritesTheSetting() throws {
        let auto = make()
        auto.start()
        for id in 1...9 { drag(window(CGWindowID(id), at: ObserverFixture.right)) }
        drag(window(50, at: ObserverFixture.left, pid: 200))
        scheduler.advance(by: rest)

        let model = AutoRectangleSettingsModel(
            auto: auto, read: { [unowned self] in self.configuration.setting },
            write: { [unowned self] in self.configuration.setting = $0 },
            positions: { [unowned self] in ObserverFixture.map(screen: self.screen) },
            applicationName: { $0 == "com.example.editor" ? "editor" : "Other" }, center: center)
        XCTAssertEqual(model.setting, .learnOnly)
        XCTAssertTrue(model.isLearning)
        XCTAssertNil(model.problem)
        XCTAssertEqual(model.rows.map(\.application), ["editor", "Other"], "by name, whatever its case")
        XCTAssertEqual(model.rows.map(\.id), ["com.example.editor", "com.example.other"])
        XCTAssertEqual(model.rows.last?.detail, "left · 60% · 1 windows")
        XCTAssertTrue(try XCTUnwrap(model.rows.first).detail.hasPrefix("right · "))

        model.setting = .always
        XCTAssertEqual(configuration.setting, .always)
        XCTAssertEqual(auto.configuration.setting, .always, "taken up at once")
        open(20)
        XCTAssertEqual(placements.map(\.windowId), [20])

        model.forget(try XCTUnwrap(model.rows.first))
        XCTAssertEqual(model.rows.map(\.id), ["com.example.other"])
        XCTAssertEqual(evidence(auto), 0)
        XCTAssertEqual(try files.loadLog().observations.map(\.context.bundleId), ["com.example.other"])
        model.forgetAll()
        XCTAssertTrue(model.rows.isEmpty)
        XCTAssertTrue(try files.loadLog().observations.isEmpty)

        model.setting = .off
        XCTAssertFalse(model.isLearning)
        XCTAssertFalse(auto.isLearning)

        configuration.setting = .ask
        center.post(name: .configImported, object: nil)
        XCTAssertEqual(model.setting, .ask, "an import shows")
        XCTAssertTrue(model.isLearning)
    }

    func testTheSettingsModelShowsWhatStandsInTheWay() {
        configuration.modelId = "no-such-model"
        let auto = make()
        auto.start()
        let model = AutoRectangleSettingsModel(auto: auto, read: { .learnOnly }, write: { _ in }, positions: { nil },
                                               applicationName: { $0 }, center: center)
        XCTAssertEqual(model.problem, auto.problem)
        XCTAssertNotNil(model.problem)
        XCTAssertFalse(model.isLearning)
        XCTAssertTrue(model.rows.isEmpty)
    }

    // MARK: - Export and import

    func testWhatWasLearnedIsExportedAndImported() throws {
        let auto = make()
        auto.start()
        for id in 1...9 { drag(window(CGWindowID(id), at: ObserverFixture.right)) }
        scheduler.advance(by: rest)
        let before = evidence(auto)
        let exported = try auto.exportLearned()
        XCTAssertEqual(try ObservationLog(data: exported).observations.count, 9)

        auto.forget(bundleId: nil)
        XCTAssertEqual(evidence(auto), 0)
        try auto.importLearned(exported)
        XCTAssertEqual(evidence(auto), before, "the model learned afresh from the log")
        XCTAssertEqual(try files.loadLog().observations.count, 9, "and the files are written at once")
        XCTAssertNotNil(try files.loadState(modelId: "decayed-counts"))

        XCTAssertThrowsError(try auto.importLearned(Data("not a log".utf8)))
        XCTAssertThrowsError(try auto.importLearned(Data("{\"version\":99,\"observations\":[]}".utf8))) { error in
            XCTAssertTrue("\(error)".contains("99"), "\(error)")
        }
        XCTAssertEqual(evidence(auto), before, "a file that cannot be read changes nothing")
        XCTAssertEqual(try files.loadLog().observations.count, 9)
    }

    func testAnImportIsCutToTheLogCapacity() throws {
        let auto = make()
        auto.start()
        for id in 1...9 { drag(window(CGWindowID(id), at: ObserverFixture.right)) }
        scheduler.advance(by: rest)
        let exported = try auto.exportLearned()
        configuration.logCapacity = 4
        center.post(name: .configImported, object: nil)
        try auto.importLearned(exported)
        XCTAssertEqual(auto.learner?.log.observations.count, 4)
        XCTAssertEqual(evidence(auto), 3.8, accuracy: 0.2, "the model knows what the log holds")
    }

    // MARK: - The data

    func testTheDataIsWhatTheLearnerHoldsNow() throws {
        let auto = make()
        XCTAssertNil(try auto.learningData(), "no learner before the start")
        XCTAssertTrue(auto.writtenFiles().isEmpty)
        auto.start()
        for id in 1...3 { drag(window(CGWindowID(id), at: ObserverFixture.right)) }
        scheduler.advance(by: rest)
        let data = try XCTUnwrap(try auto.learningData())
        XCTAssertEqual(data.observations, auto.learner?.log.observations)
        XCTAssertEqual(data.observations.count, 3)
        XCTAssertEqual(data.modelId, "decayed-counts")
        let model = try XCTUnwrap(auto.learner?.model as? DecayedCountModel)
        XCTAssertEqual(try DecayedCountModel(state: data.state).state, model.state)
        XCTAssertFalse(model.state.contexts.isEmpty)
    }

    func testTheFilesAreWrittenBeforeTheyAreShown() throws {
        let auto = make()
        auto.start()
        for id in 1...3 { drag(window(CGWindowID(id), at: ObserverFixture.right)) }
        scheduler.advance(by: rest)
        XCTAssertLessThan(rest, AutoRectangle.saveDelay)
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.logURL.path), "not yet written")
        XCTAssertEqual(auto.writtenFiles(), [files.logURL, files.stateURL(modelId: "decayed-counts")])
        XCTAssertEqual(try files.loadLog().observations.count, 3)
        XCTAssertNotNil(try files.loadState(modelId: "decayed-counts"))
    }

    func testTheDataCanBeShownWheneverThereIsALearner() throws {
        let auto = make()
        auto.start()
        let model = AutoRectangleSettingsModel(auto: auto, read: { [unowned self] in self.configuration.setting },
                                               write: { [unowned self] in self.configuration.setting = $0 },
                                               positions: { nil }, applicationName: { $0 }, center: center)
        XCTAssertTrue(model.canShowData)
        model.setting = .off
        XCTAssertFalse(model.isLearning)
        XCTAssertTrue(model.canShowData, "what was learned is still held")

        let unread = make()
        unread.start()
        XCTAssertFalse(AutoRectangleSettingsModel(auto: unread, read: { .off }, write: { _ in }, positions: { nil },
                                                  applicationName: { $0 }, center: center).canShowData,
                       "Off since the start: the files were never read")

        configuration.setting = .learnOnly
        configuration.modelId = "no-such-model"
        let blocked = make()
        blocked.start()
        let stuck = AutoRectangleSettingsModel(auto: blocked, read: { .learnOnly }, write: { _ in }, positions: { nil },
                                               applicationName: { $0 }, center: center)
        XCTAssertNotNil(stuck.problem)
        XCTAssertFalse(stuck.canShowData)
    }

    func testThereIsNothingToExportOrImportWhileOff() throws {
        configuration.setting = .off
        let auto = make()
        auto.start()
        XCTAssertThrowsError(try auto.exportLearned()) { XCTAssertEqual($0 as? AutoRectangle.TransferError, .notLearning) }
        XCTAssertThrowsError(try auto.importLearned(Data())) { XCTAssertEqual($0 as? AutoRectangle.TransferError, .notLearning) }
        XCTAssertTrue(AutoRectangle.TransferError.notLearning.description.contains("Turn it on"))
    }

    func testTheSettingsModelExportsToAndImportsFromAFile() throws {
        let auto = make()
        auto.start()
        for id in 1...9 { drag(window(CGWindowID(id), at: ObserverFixture.right)) }
        scheduler.advance(by: rest)
        let model = AutoRectangleSettingsModel(auto: auto, read: { .learnOnly }, write: { _ in },
                                               positions: { [unowned self] in ObserverFixture.map(screen: self.screen) },
                                               applicationName: { $0 }, center: center)
        // Somewhere of the user's choosing, which is there before anything is saved to it.
        let folder = directory.appendingPathComponent("chosen")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("exported.json")
        model.exportLearned(to: url)
        XCTAssertNil(model.transferProblem)
        XCTAssertEqual(try ObservationLog(data: Data(contentsOf: url)).observations.count, 9)

        model.forgetAll()
        model.importLearned(from: url)
        XCTAssertNil(model.transferProblem)
        XCTAssertEqual(model.rows.map(\.id), ["com.example.editor"])

        model.importLearned(from: folder.appendingPathComponent("no such file.json"))
        XCTAssertNotNil(model.transferProblem)
        XCTAssertEqual(model.rows.map(\.id), ["com.example.editor"], "and nothing changed")
        try Data("{\"version\":99,\"observations\":[]}".utf8).write(to: url)
        model.importLearned(from: url)
        XCTAssertTrue(try XCTUnwrap(model.transferProblem).contains("99"))
        model.exportLearned(to: url)
        XCTAssertNil(model.transferProblem, "the next one that goes well clears it")
    }

    // MARK: - Offering in a drag

    private func mouse(_ type: CGEventType, at point: CGPoint) throws -> NSEvent {
        let cgEvent = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left))
        return try XCTUnwrap(NSEvent(cgEvent: cgEvent))
    }

    /// An Auto-Zones that has seen nine windows of the editor go to the right half, in a snap mode
    /// with no targets of its own, and a manager holding a window of the editor that has begun to move.
    private func midDrag(setting: AutoRectangleSetting) throws -> (auto: AutoRectangle, manager: Manager, window: ObservedTestWindow) {
        let empty = EmptyMode()
        SnapModes.registered = [SnapModes.rectangle, empty]
        Defaults.snapMode.value = empty.id
        configuration.setting = setting
        let auto = make()
        auto.start()
        for id in 1...9 { drag(window(CGWindowID(id), at: ObserverFixture.right)) }
        scheduler.advance(by: rest)

        let manager = Manager()
        manager.beginNativeDrag()
        let dragged = window(CGWindowID.max - 5, at: CGRect(x: 100, y: 235, width: 600, height: 400))
        manager.windowElement = dragged
        manager.windowId = dragged.getWindowId()
        manager.initialWindowRect = dragged.frame.offsetBy(dx: -30, dy: -20)
        return (auto, manager, dragged)
    }

    /// Where the cursor is once the window, grabbed at its title bar, has been dragged right by `dx`.
    private func grabbed(_ dx: CGFloat) -> CGPoint {
        CGPoint(x: 300 + dx, y: 600).screenFlipped
    }

    func testADragHeadingForTheLearnedPositionShowsItAndAReleaseSnapsThere() throws {
        for setting in [AutoRectangleSetting.ask, .always] {
            let (auto, manager, dragged) = try midDrag(setting: setting)
            let before = try XCTUnwrap(auto.learner).log.observations.count

            manager.handle(event: try mouse(.leftMouseDragged, at: grabbed(0)))
            XCTAssertTrue(manager.windowMoving)
            XCTAssertNil(manager.currentSnapTarget, "\(setting)")
            manager.handle(event: try mouse(.leftMouseDragged, at: grabbed(200)))
            XCTAssertNil(manager.currentSnapTarget, "not there yet")
            manager.handle(event: try mouse(.leftMouseDragged, at: grabbed(400)))
            XCTAssertEqual(manager.currentSnapTarget, SnapTarget(screen: screen, placement: .frame(ObserverFixture.right)), "\(setting)")
            XCTAssertEqual(manager.box?.realIsVisible, true, "the footprint shows it")
            XCTAssertTrue(dragged.writes.isEmpty, "nothing moves before the release")

            manager.handle(event: try mouse(.leftMouseUp, at: grabbed(400)))
            XCTAssertEqual(dragged.writes, [ObserverFixture.right])
            scheduler.advance(by: rest)
            let observations = try XCTUnwrap(auto.learner).log.observations
            XCTAssertEqual(observations.count, before + 1, "taking the offer is a placement by hand")
            XCTAssertEqual(observations.last?.weights, ["0/right": 1])
            XCTAssertEqual(observations.last?.kind, .placedByHand)
            auto.stop()
        }
    }

    func testADragThatHeadsElsewhereOrInLearnOnlyIsOfferedNothing() throws {
        var (_, manager, dragged) = try midDrag(setting: .always)
        manager.handle(event: try mouse(.leftMouseDragged, at: grabbed(0)))
        manager.handle(event: try mouse(.leftMouseDragged, at: grabbed(-90)))
        XCTAssertNil(manager.currentSnapTarget)
        manager.handle(event: try mouse(.leftMouseUp, at: grabbed(-90)))
        XCTAssertTrue(dragged.writes.isEmpty)
        made.forEach { $0.stop() }

        (_, manager, dragged) = try midDrag(setting: .learnOnly)
        manager.handle(event: try mouse(.leftMouseDragged, at: grabbed(0)))
        manager.handle(event: try mouse(.leftMouseDragged, at: grabbed(400)))
        XCTAssertNil(manager.currentSnapTarget, "Learn only places nothing")
        manager.handle(event: try mouse(.leftMouseUp, at: grabbed(400)))
        XCTAssertTrue(dragged.writes.isEmpty)
    }

    func testEscapeOverTheOfferDeclinesItAndItIsNotOfferedAgain() throws {
        let (auto, manager, dragged) = try midDrag(setting: .always)
        let learner = try XCTUnwrap(auto.learner)
        manager.handle(event: try mouse(.leftMouseDragged, at: grabbed(0)))
        manager.handle(event: try mouse(.leftMouseDragged, at: grabbed(400)))
        XCTAssertNotNil(manager.currentSnapTarget)

        mouseDown = true
        let escape = try XCTUnwrap(NSEvent(cgEvent: try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true))))
        manager.handle(event: escape)
        XCTAssertNil(manager.currentSnapTarget)
        XCTAssertEqual(learner.log.observations.last?.kind, .declined)
        XCTAssertEqual(learner.log.observations.last?.weights, ["0/right": 1])

        mouseDown = false
        manager.handle(event: try mouse(.leftMouseUp, at: grabbed(400)))
        XCTAssertTrue(dragged.writes.isEmpty, "the window stays where it was let go")
        scheduler.advance(by: rest)
        XCTAssertEqual(learner.log.observations.suffix(2).map(\.kind), [.declined, .placedByHand])

        let context = PlacementContext(bundleId: "com.example.editor", arrangement: "arr", time: Date())
        XCTAssertNil(auto.dragSuggestion(for: context, in: ObserverFixture.map(screen: screen)), "one decline is enough")
    }

    // MARK: - Files

    func testWhatIsLearnedIsWrittenAfterADelayAndReadAtTheNextLaunch() throws {
        let auto = make()
        auto.start()
        for id in 1...3 { drag(window(CGWindowID(id))) }
        scheduler.advance(by: rest)
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.logURL.path), "not written at once")
        scheduler.advance(by: AutoRectangle.saveDelay)
        XCTAssertEqual(try files.loadLog().observations.count, 3)
        XCTAssertNotNil(try files.loadState(modelId: "decayed-counts"))

        drag(window(4, at: ObserverFixture.right))
        scheduler.advance(by: rest)
        auto.stop()
        XCTAssertEqual(try files.loadLog().observations.count, 4, "stopping writes what is unwritten")

        let next = make()
        next.start()
        XCTAssertEqual(next.learner?.log.observations.count, 4)
        XCTAssertEqual(try XCTUnwrap(next.learner?.model as? DecayedCountModel).state.contexts["com.example.editor"]?["arr"]?.positions.keys.sorted(),
                       ["0/left", "0/right"])
        XCTAssertEqual(evidence(next), 4, accuracy: 0.2)
    }

    func testQuittingWritesWhatIsUnwritten() throws {
        let auto = make()
        auto.start()
        drag(window(1))
        scheduler.advance(by: rest)
        center.post(name: NSApplication.willTerminateNotification, object: nil)
        XCTAssertEqual(try files.loadLog().observations.count, 1)
    }

    func testAFileOfANewerVersionStopsLearningAndIsLeftAsItIs() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let newer = Data("{\"version\":2,\"observations\":[]}".utf8)
        try newer.write(to: files.logURL)
        let auto = make()
        auto.start()
        XCTAssertFalse(auto.isLearning)
        XCTAssertNil(auto.learner)
        XCTAssertNil(SnapModes.decorator)
        XCTAssertTrue(spy.attachedPids.isEmpty)
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(auto.problem, reports.first)
        XCTAssertTrue(try XCTUnwrap(auto.problem).contains("the observation log has version 2"))

        center.post(name: .configImported, object: nil)
        XCTAssertEqual(reports.count, 1, "the same problem is reported once")
        center.post(name: .windowActionWillExecute, object: ExecutionParameters(.leftHalf, windowElement: window(7)))
        scheduler.advance(by: 60)
        auto.stop()
        XCTAssertEqual(try Data(contentsOf: files.logURL), newer)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["observations.json"])

        // With the file moved away, the next reading of the settings starts again.
        try FileManager.default.removeItem(at: files.logURL)
        let next = make()
        next.start()
        XCTAssertTrue(next.isLearning)
        XCTAssertNil(next.problem)
    }

    // MARK: - The model

    func testAnUnknownModelIdStopsLearningAndNamesTheModelsThereAre() throws {
        configuration.modelId = "bayes"
        let auto = make()
        auto.start()
        XCTAssertFalse(auto.isLearning)
        XCTAssertEqual(auto.problem, LearningModelError.unknownModel(id: "bayes", known: ["decayed-counts", "last-seen"]).description)
        XCTAssertEqual(reports, [try XCTUnwrap(auto.problem)])

        configuration.modelId = "last-seen"
        center.post(name: .configImported, object: nil)
        XCTAssertTrue(auto.isLearning)
        XCTAssertNil(auto.problem)
        XCTAssertEqual(auto.learner?.model.id, "last-seen")
    }

    func testChangingTheModelTeachesTheNewOneByReplayAndNeverFallsBack() throws {
        let auto = make()
        auto.start()
        drag(window(1))
        drag(window(2, at: ObserverFixture.right))
        scheduler.advance(by: rest)

        configuration.modelId = "last-seen"
        center.post(name: .configImported, object: nil)
        XCTAssertEqual(auto.learner?.model.id, "last-seen")
        let context = PlacementContext(bundleId: "com.example.editor", arrangement: "arr", time: Date())
        XCTAssertEqual(auto.learner?.predictions(for: context, among: ["0/left", "0/right"]).map(\.probability), [0, 1])

        configuration.modelId = "gone"
        center.post(name: .configImported, object: nil)
        XCTAssertFalse(auto.isLearning, "learning by another model than the one named would be a silent fall back")
        XCTAssertNil(auto.learner)
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(try files.loadLog().observations.count, 2, "what was learned was written first")

        configuration.modelId = "decayed-counts"
        center.post(name: .configImported, object: nil)
        XCTAssertTrue(auto.isLearning)
        XCTAssertEqual(auto.learner?.log.observations.count, 2)
    }

    func testTheLogCapacityFollowsTheSetting() {
        let auto = make()
        auto.start()
        for id in 1...5 { drag(window(CGWindowID(id))) }
        scheduler.advance(by: rest)
        configuration.logCapacity = 2
        center.post(name: .configImported, object: nil)
        XCTAssertEqual(auto.learner?.log.observations.count, 2)
        XCTAssertEqual(auto.learner?.log.capacity, 2)
    }

    // MARK: - Forgetting

    func testForgetReachesTheModelTheLogAndTheFilesAtOnce() throws {
        let auto = make()
        auto.start()
        drag(window(1))
        drag(window(2, pid: 200))
        scheduler.advance(by: rest)

        auto.forget(bundleId: "com.example.editor")
        XCTAssertEqual(try files.loadLog().observations.map(\.context.bundleId), ["com.example.other"])
        XCTAssertFalse(String(decoding: try Data(contentsOf: files.logURL), as: UTF8.self).contains("com.example.editor"))
        XCTAssertFalse(String(decoding: try XCTUnwrap(files.loadState(modelId: "decayed-counts")), as: UTF8.self).contains("com.example.editor"))
        XCTAssertEqual(evidence(auto), 0)
        XCTAssertEqual(evidence(auto, "com.example.other"), 1)

        auto.forget(bundleId: nil)
        XCTAssertTrue(try files.loadLog().observations.isEmpty)
        XCTAssertEqual(evidence(auto, "com.example.other"), 0)
    }
}
