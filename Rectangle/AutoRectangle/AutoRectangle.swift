/// AutoRectangle.swift

import Cocoa

/// Auto-Zones: learns where each application's windows come to rest.
///
/// It is a layer over the active snap mode, when that is one it works in (`SnapModeAutoPlacing`), and does
/// nothing in any other: what was learned is kept until such a mode is active again. What it learns stays in files on this Mac, keyed by bundle identifier, and holds no window title.
final class AutoRectangle {
    static let shared = AutoRectangle()

    /// What Auto-Zones reads from outside itself.
    struct Environment {
        /// Where the files are kept; a throw here is a problem like an unreadable file.
        var directory: () throws -> URL = { try LearningFiles.standardDirectory() }
        var configuration: () -> AutoRectangleConfiguration = { .stored }
        var activeMode: () -> SnapMode = { SnapModes.active }
        var types: () -> [LearningModelType] = { LearningModels.registered }
        var notificationCenter: NotificationCenter = .default
        var workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter
        var windowObservers: () -> WindowCreationObserving = { AccessibilityWindowCreationObserver() }
        var runningApplications: () -> [NewWindowActionManager.Application] = {
            NSWorkspace.shared.runningApplications.map(NewWindowActionManager.Application.init)
        }
        var existingWindows: (pid_t) -> [AccessibilityElement] = { pid in
            let application = AccessibilityElement(pid)
            application.setMessagingTimeout(NewWindowActionManager.probeTimeout)
            return application.windowElements ?? []
        }
        var frontWindow: () -> AccessibilityElement? = { AccessibilityElement.getFrontWindowElement() }
        var questionPresenter: () -> PlacementQuestionShowing = { PlacementQuestionPresenter() }
        var applicationName: (String) -> String = AutoRectangle.applicationName
        var observer = PlacementObserver.Environment()
        var report: (String) -> Void = { message in
            NSLog("%@", message)
            Logger.log(message)
        }
    }

    /// How long after an observation the files are written, so a run of observations is written once.
    static let saveDelay: TimeInterval = 5

    private let environment: Environment
    private(set) var configuration = AutoRectangleConfiguration()
    private(set) var learner: PlacementLearner?
    /// Why nothing is being learned, when a file or a setting stands in the way; nil otherwise. The files
    /// are left as they are for as long as there is one.
    private(set) var problem: String?
    private(set) var observer: PlacementObserver?
    private var files: LearningFiles?
    private var newWindows: NewWindowActionManager?
    private var question: PlacementQuestion?
    /// The mode that drags snap by while learning is on, kept so that each drag meets the same one.
    private var layer: AutoRectangleSnapMode?
    /// Whether `SnapModes.decorator` is the one set here.
    private var decorates = false
    private var observers: [NSObjectProtocol] = []
    /// The id of the mode that was active when the settings were read last.
    private var modeId: String?
    private var pendingSave: UUID?

    init(environment: Environment = Environment()) {
        self.environment = environment
    }

    deinit {
        stop()
    }

    var isLearning: Bool {
        learner != nil && mayLearn
    }

    /// Whether the setting and the active snap mode both allow it.
    private var mayLearn: Bool {
        configuration.setting.learns && environment.activeMode() is SnapModeAutoPlacing
    }

    /// Reads the files and starts watching, as the setting allows. Called once the app may use Accessibility.
    func start() {
        stop()
        let center = environment.notificationCenter
        observers = [
            Notification.Name.configImported.onPost(center: center) { [weak self] _ in self?.reload() },
            Notification.Name.windowActionWillExecute.onPost(center: center) { [weak self] notification in
                self?.actionWillExecute(notification.object as? ExecutionParameters)
            },
            // The mode picker writes the snap mode with no notice of its own.
            center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
                guard let self, self.environment.activeMode().id != self.modeId else { return }
                self.reload()
            },
            center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
                self?.saveNow()
            },
        ]
        question = PlacementQuestion(presenter: environment.questionPresenter(), schedule: environment.observer.schedule,
                                     modifiers: { [weak self] in
                                         NSEvent.ModifierFlags(rawValue: UInt(self?.configuration.askModifiers ?? 0))
                                     })
        var observing = environment.observer
        observing.ask = { [weak self] entry, bundleId, answer in
            guard let self, let question = self.question else { return }
            question.ask(frame: entry.position.frame, application: self.environment.applicationName(bundleId), completion: answer)
        }
        observing.withdrawQuestion = { [weak self] in self?.question?.withdraw() }
        let observer = PlacementObserver(environment: observing,
                                         isLearning: { [weak self] in self?.isLearning == true },
                                         record: { [weak self] in self?.record($0) })
        observer.suggestion = { [weak self] in self?.suggestion(for: $0, in: $1) }
        observer.question = { [weak self] in self?.questionSuggestion(for: $0, in: $1) }
        observer.dragSuggestion = { [weak self] in self?.dragSuggestion(for: $0, in: $1) }
        self.observer = observer
        newWindows = NewWindowActionManager(
            ownPid: environment.observer.ownPid,
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: environment.workspaceNotificationCenter,
            observers: environment.windowObservers(),
            // No action is run: the manager is used for the new windows it finds, which `execute` receives.
            actionProvider: { [weak self] in self?.isLearning == true ? .maximize : nil },
            runningApplications: environment.runningApplications,
            existingWindows: environment.existingWindows,
            isIgnoredApp: environment.observer.isIgnoredApp,
            execute: { [weak observer] parameters in
                if let window = parameters.windowElement { observer?.windowOpened(window) }
            },
            schedule: environment.observer.schedule,
            isPrimaryMouseButtonDown: environment.observer.isPrimaryMouseButtonDown)
        reload()
    }

    /// Stops watching and writes what is unwritten.
    func stop() {
        saveNow()
        observers.forEach(environment.notificationCenter.removeObserver)
        observers = []
        newWindows = nil
        observer = nil
        question?.withdraw()
        question = nil
        removeDecorator()
        learner = nil
        files = nil
        problem = nil
    }

    /// Reads the settings again, as after one has changed.
    func reload() {
        guard observer != nil else { return }
        configuration = environment.configuration()
        modeId = environment.activeMode().id
        if mayLearn {
            loadLearner()
        }
        if let learner, learner.log.capacity != configuration.logCapacity {
            learner.setLogCapacity(configuration.logCapacity)
            scheduleSave()
        }
        if !isLearning || configuration.setting != .ask {
            question?.withdraw()
        }
        if isLearning {
            SnapModes.decorator = { [weak self] inner in self?.layer(over: inner) ?? inner }
            decorates = true
        } else {
            removeDecorator()
        }
        newWindows?.reloadFromDefaults()
    }

    /// Makes the learner from the files, or changes its model to the one the settings name. Whatever
    /// stands in the way becomes `problem` and is reported once.
    private func loadLearner() {
        do {
            if let learner {
                try learner.useModel(withId: configuration.modelId)
            } else {
                let files = LearningFiles(directory: try environment.directory())
                let log = try files.loadLog(capacity: configuration.logCapacity)
                learner = try PlacementLearner(modelId: configuration.modelId, log: log,
                                               state: try files.loadState(modelId: configuration.modelId),
                                               types: environment.types())
                self.files = files
            }
            problem = nil
        } catch {
            let message = (error as? LearningModelError)?.description ?? "Auto-Zones: \(error.localizedDescription)"
            if message != problem { environment.report(message) }
            problem = message
            if learner?.model.id != configuration.modelId {
                // Learning by another model than the one asked for would be a silent fall back.
                saveNow()
                learner = nil
            }
        }
    }

    private func layer(over inner: SnapMode) -> SnapMode {
        if let layer, layer.inner === inner { return layer }
        var hooks = AutoRectangleSnapMode.Hooks(windowChanged: { [weak self] in self?.observer?.windowChanged($0) })
        hooks.offer = { [weak self] in self?.observer?.offer(forDragOf: $0) }
        hooks.declined = { [weak self] in self?.observer?.declined($0) }
        hooks.isPrimaryMouseButtonDown = environment.observer.isPrimaryMouseButtonDown
        let mode = AutoRectangleSnapMode(inner, hooks: hooks)
        layer = mode
        return mode
    }

    private func removeDecorator() {
        if decorates { SnapModes.decorator = nil }
        decorates = false
        layer = nil
    }

    /// A window action is about to run on a window: that window is observed where the action leaves it.
    /// A drag that snaps is observed by its release, and a new window by its opening.
    private func actionWillExecute(_ parameters: ExecutionParameters?) {
        guard isLearning, let parameters, parameters.source != .dragToSnap, parameters.source != .newWindow,
              let window = parameters.windowElement ?? environment.frontWindow() else { return }
        observer?.windowChanged(window)
    }

    /// The position a window that has just opened is put at: the likeliest, when the setting is Always and
    /// the model is sure enough of it.
    func suggestion(for context: PlacementContext, in map: PositionMap) -> PositionMap.Entry? {
        configuration.setting == .always ? likeliest(for: context, in: map) : nil
    }

    /// The position the user is asked about for a window that has just opened: the likeliest, when the
    /// setting is Ask and the model is sure enough of it.
    func questionSuggestion(for context: PlacementContext, in map: PositionMap) -> PositionMap.Entry? {
        configuration.setting == .ask ? likeliest(for: context, in: map) : nil
    }

    /// The position offered while a window is dragged toward it: the likeliest, when the setting is Ask or
    /// Always and the model is sure enough of it. In a drag the footprint is the question, and letting go
    /// over it the answer.
    func dragSuggestion(for context: PlacementContext, in map: PositionMap) -> PositionMap.Entry? {
        configuration.setting == .ask || configuration.setting == .always ? likeliest(for: context, in: map) : nil
    }

    private func likeliest(for context: PlacementContext, in map: PositionMap) -> PositionMap.Entry? {
        guard isLearning, let learner,
              let choice = configuration.thresholds.choice(among: learner.predictions(for: context, among: map.ids))
        else { return nil }
        return map.entry(withId: choice.position)
    }

    private func record(_ observation: PlacementObservation) {
        guard isLearning, let learner else { return }
        learner.record(observation)
        scheduleSave()
    }

    /// Forgets what was learned about one application, or about all with nil, and writes the files.
    func forget(bundleId: String?) {
        guard let learner else { return }
        if let bundleId {
            learner.forget(bundleId: bundleId)
        } else {
            learner.forgetAll()
        }
        observer?.forget(bundleId: bundleId)
        pendingSave = UUID()
        saveNow()
    }

    /// What has been learned about one application.
    struct Learned: Equatable {
        let bundleId: String
        /// The likeliest position among those of the map asked about; nil when nothing was seen of the
        /// application with these displays and this snap mode.
        let position: PositionMap.Entry?
        let probability: Double
        let evidence: Double
    }

    /// Every application in the observation log, by bundle identifier, with the position the model holds
    /// likeliest for it among those of `map`.
    func learned(in map: PositionMap?) -> [Learned] {
        guard let learner else { return [] }
        return Set(learner.log.observations.map(\.context.bundleId)).sorted().map { bundleId in
            guard let map else { return Learned(bundleId: bundleId, position: nil, probability: 0, evidence: 0) }
            let context = PlacementContext(bundleId: bundleId, arrangement: map.arrangement, time: environment.observer.now())
            let top = PlacementLearner.top(of: learner.predictions(for: context, among: map.ids))
            guard let top, top.evidence > 0 else { return Learned(bundleId: bundleId, position: nil, probability: 0, evidence: 0) }
            return Learned(bundleId: bundleId, position: map.entry(withId: top.position), probability: top.probability,
                           evidence: top.evidence)
        }
    }

    enum TransferError: Error, Equatable, CustomStringConvertible {
        /// There is nothing to export, and nowhere to import to, while nothing is being learned.
        case notLearning

        var description: String {
            "Auto-Zones is not learning, so there is nothing to export or to import into. Turn it on first."
        }
    }

    /// The observation log as a file to keep or to take to another Mac.
    func exportLearned() throws -> Data {
        guard let learner else { throw TransferError.notLearning }
        return try learner.log.encoded()
    }

    /// Replaces what was learned with the log in `data`, as `exportLearned()` gave it: the model learns
    /// afresh from it, and the files are written. Throws, changing nothing, for data that is not such a
    /// log or is of a newer version.
    func importLearned(_ data: Data) throws {
        guard let learner else { throw TransferError.notLearning }
        let imported = try ObservationLog(data: data, capacity: configuration.logCapacity)
        try learner.replaceLog(with: imported.observations)
        observer?.forget(bundleId: nil)
        pendingSave = UUID()
        saveNow()
    }

    /// The learner's observations and its model's state, as they are in memory now.
    struct LearningData: Equatable {
        /// The observation log, oldest first.
        let observations: [PlacementObservation]
        let modelId: String
        /// What the model's `encodedState()` gave.
        let state: Data
    }

    /// What the learner holds; nil while there is no learner, as before the first start with a setting that
    /// learns, or while `problem` stands in the way. Throws when the model cannot encode its state.
    func learningData() throws -> LearningData? {
        guard let learner else { return nil }
        return LearningData(observations: learner.log.observations, modelId: learner.model.id,
                            state: try learner.model.encodedState())
    }

    /// Writes the files as the learner is now, and gives the observation log's and the model's state's;
    /// none while there is no learner. A file that could not be written is reported and left out.
    func writtenFiles() -> [URL] {
        guard let learner, let files else { return [] }
        pendingSave = UUID()
        saveNow()
        return [files.logURL, files.stateURL(modelId: learner.model.id)].filter {
            FileManager.default.fileExists(atPath: $0.path)
        }
    }

    /// The name the Finder shows for the application with `bundleId`, or the identifier when the
    /// application is not found.
    static func applicationName(bundleId: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return bundleId }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    private func scheduleSave() {
        guard pendingSave == nil else { return }
        let token = UUID()
        pendingSave = token
        environment.observer.schedule(Self.saveDelay) { [weak self] in
            guard let self, self.pendingSave == token else { return }
            self.saveNow()
        }
    }

    /// Writes the files when there is something unwritten.
    func saveNow() {
        guard pendingSave != nil else { return }
        pendingSave = nil
        guard let learner, let files else { return }
        do {
            try files.save(learner)
        } catch {
            environment.report("Auto-Zones: what was learned could not be written to \(files.directory.path): \(error.localizedDescription)")
        }
    }
}
