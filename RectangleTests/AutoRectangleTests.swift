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

    private final class Manager: SnappingManager {}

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
    private var savedDecorator: ((SnapMode) -> SnapMode)?
    private var savedSnappingEnabled: Bool?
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
        screen = try XCTUnwrap(NSScreen.screens.first)
        configuration = AutoRectangleConfiguration()
        types = [LearningModels.decayedCounts, LastSeenModel.type]
        reports = []
        frontWindow = nil
        placements = []
        savedDecorator = SnapModes.decorator
        SnapModes.decorator = nil
        savedSnappingEnabled = Defaults.windowSnapping.enabled
        // A manager made here listens for no events.
        Defaults.windowSnapping.enabled = false
    }

    override func tearDown() {
        made.forEach { $0.stop() }
        made = []
        SnapModes.decorator = savedDecorator
        Defaults.windowSnapping.enabled = savedSnappingEnabled
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    /// An Auto-Rectangle over the test's directory, settings, clock and windows, as one made at launch.
    private func make() -> AutoRectangle {
        var observer = PlacementObserver.Environment()
        observer.positions = { [unowned self] in ObserverFixture.map(screen: self.screen) }
        observer.bundleId = { $0 == 100 ? "com.example.editor" : ($0 == 200 ? "com.example.other" : nil) }
        observer.siblingFrames = { _, _ in [] }
        observer.isIgnoredApp = { _ in false }
        observer.schedule = { [unowned self] in self.scheduler.schedule($0, $1) }
        observer.isPrimaryMouseButtonDown = { false }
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
                    "autoRectangleEvidence"] {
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

        configuration.setting = .always
        center.post(name: .configImported, object: nil)
        XCTAssertEqual(auto.suggestion(for: context, in: ObserverFixture.map(screen: screen))?.id, "0/right")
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
