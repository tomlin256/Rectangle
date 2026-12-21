/// AutoRectangle.swift

import Cocoa

/// Auto-Rectangle: learns where each application's windows come to rest.
///
/// It is a layer over the active snap mode, whichever that is: it has no snap mode of its own. What it
/// learns stays in files on this Mac, keyed by bundle identifier, and holds no window title.
final class AutoRectangle {
    static let shared = AutoRectangle()

    /// What Auto-Rectangle reads from outside itself.
    struct Environment {
        /// Where the files are kept; a throw here is a problem like an unreadable file.
        var directory: () throws -> URL = { try LearningFiles.standardDirectory() }
        var configuration: () -> AutoRectangleConfiguration = { .stored }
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
    /// The mode that drags snap by while learning is on, kept so that each drag meets the same one.
    private var layer: AutoRectangleSnapMode?
    /// Whether `SnapModes.decorator` is the one set here.
    private var decorates = false
    private var observers: [NSObjectProtocol] = []
    private var pendingSave: UUID?

    init(environment: Environment = Environment()) {
        self.environment = environment
    }

    deinit {
        stop()
    }

    var isLearning: Bool {
        learner != nil && configuration.setting.learns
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
            center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
                self?.saveNow()
            },
        ]
        let observer = PlacementObserver(environment: environment.observer,
                                         isLearning: { [weak self] in self?.isLearning == true },
                                         record: { [weak self] in self?.record($0) })
        observer.suggestion = { [weak self] in self?.suggestion(for: $0, in: $1) }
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
        removeDecorator()
        learner = nil
        files = nil
        problem = nil
    }

    /// Reads the settings again, as after one has changed.
    func reload() {
        guard observer != nil else { return }
        configuration = environment.configuration()
        if configuration.setting.learns {
            loadLearner()
        }
        if let learner, learner.log.capacity != configuration.logCapacity {
            learner.setLogCapacity(configuration.logCapacity)
            scheduleSave()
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
            let message = (error as? LearningModelError)?.description ?? "Auto-Rectangle: \(error.localizedDescription)"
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
            environment.report("Auto-Rectangle: what was learned could not be written to \(files.directory.path): \(error.localizedDescription)")
        }
    }
}
