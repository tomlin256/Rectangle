/// PlacementObserver.swift

import Cocoa

/// Turns a window that was moved, resized or opened into an observation, once the window is at rest, and
/// puts a window that has just opened at the position `suggestion` gives for it.
///
/// Only ordinary windows that can be resized are observed or placed, and none of an ignored application.
/// The same window at the same place is observed once. A window that was placed here is not observed
/// there: only what the user does counts, so that a placement does not teach the model to make it again.
final class PlacementObserver {

    /// What the observer reads from outside itself.
    struct Environment {
        /// The positions there are now; nil when the active snap mode cannot list them.
        var positions: () -> PositionMap? = { PositionMap.current() }
        var bundleId: (pid_t) -> String? = { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
        /// The frames of the application's other ordinary windows, in the coordinates of
        /// `AccessibilityElement.frame`.
        var siblingFrames: (pid_t, CGWindowID?) -> [CGRect] = PlacementObserver.siblingFrames
        var isIgnoredApp: (String) -> Bool = { bundleId in
            Defaults.disabledApps.typedValue?.contains(bundleId) == true
                || (Defaults.todo.userEnabled && Defaults.todoMode.enabled && Defaults.todoApplication.value == bundleId)
        }
        var schedule: (TimeInterval, @escaping () -> Void) -> Void = { delay, body in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: body)
        }
        var isPrimaryMouseButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
        var now: () -> Date = { Date() }
        var ownPid: pid_t = ProcessInfo.processInfo.processIdentifier
        /// Puts a window at a target.
        var place: (AccessibilityElement, CGWindowID?, SnapTarget) -> Void = PlacementObserver.place
        /// Asks the user whether a window of the application with this bundle identifier should go to a
        /// position, and calls back once with the answer: true to put it there. A question that is
        /// withdrawn, or that another question replaces, is never answered.
        var ask: (PositionMap.Entry, String, @escaping (Bool) -> Void) -> Void = { _, _, _ in }
        /// Takes back the question that is being asked, when there is one.
        var withdrawQuestion: () -> Void = {}
    }

    /// How long a window has to keep its frame to be at rest.
    static let settleDelay: TimeInterval = 0.3
    /// How often a window that is still changing is looked at again before it is given up.
    static let settleAttempts = 12
    /// How often a held mouse button is waited for before the window is given up.
    static let mouseWaits = 200
    /// How long a window that has just opened is left for the user to move, before where it opened counts.
    static let openGrace: TimeInterval = 20
    /// How long after a window was placed here a move of it elsewhere counts against the position.
    static let movedAwayWindow: TimeInterval = 10
    /// How much of a position a window has to overlap to be at it already.
    static let atPosition = 0.99
    /// How many placements a context remembers.
    static let recentLimit = 8
    /// Cap on each Accessibility read of a window, which runs on the main thread.
    static let probeTimeout: Float = 0.1

    private let environment: Environment
    private let isLearning: () -> Bool
    private let record: (PlacementObservation) -> Void

    /// Asked about each window that has just opened and is at rest: the position to put it at, or nil to
    /// leave it where it is.
    var suggestion: ((PlacementContext, PositionMap) -> PositionMap.Entry?)?

    /// Asked about each window that has just opened and is at rest, when `suggestion` gave nothing: the
    /// position to ask the user about, or nil to ask nothing. A yes puts the window there and counts for
    /// the position; a no leaves it and counts against the position.
    var question: ((PlacementContext, PositionMap) -> PositionMap.Entry?)?

    /// Asked once about each window that is dragged: the position to offer while the window heads for
    /// it, or nil to offer none.
    var dragSuggestion: ((PlacementContext, PositionMap) -> PositionMap.Entry?)?

    /// A position offered for a window that is being dragged.
    struct Offer {
        let entry: PositionMap.Entry
        /// The window's frame when the drag began, in AppKit screen coordinates.
        let windowFrame: CGRect
        /// What is recorded if the offer is declined.
        fileprivate let declined: PlacementObservation
    }

    private(set) var recent: [PlacementContext.Placement] = []
    /// The latest request to observe each window; an older one that is still waiting gives way to it.
    private var waiting: [CGWindowID: UUID] = [:]
    /// Windows that have opened and not been moved since, with what is recorded when their grace ends.
    private var opened: [CGWindowID: (token: UUID, observation: PlacementObservation)] = [:]
    /// Windows that were placed here within `movedAwayWindow`, with the position each was put at.
    private var placed: [CGWindowID: (token: UUID, position: SnapPosition.ID, observation: PlacementObservation)] = [:]
    private var lastObserved = LastFrames()
    /// The window the user is being asked about.
    private var asking: (windowId: CGWindowID?, token: UUID)?

    init(environment: Environment = Environment(), isLearning: @escaping () -> Bool,
         record: @escaping (PlacementObservation) -> Void) {
        self.environment = environment
        self.isLearning = isLearning
        self.record = record
    }

    /// The user has moved or resized `window`. It is observed where it comes to rest.
    func windowChanged(_ window: AccessibilityElement) {
        settle(window, opened: false)
    }

    /// `window` has just opened. Where it opened is observed unless the user moves it within `openGrace`,
    /// in which case only where it was moved to is.
    func windowOpened(_ window: AccessibilityElement) {
        settle(window, opened: true)
    }

    /// Forgets the placements that contexts remember of an application.
    func forget(bundleId: String?) {
        if let bundleId {
            recent.removeAll { $0.bundleId == bundleId }
            opened = opened.filter { $0.value.observation.context.bundleId != bundleId }
            placed = placed.filter { $0.value.observation.context.bundleId != bundleId }
        } else {
            recent.removeAll()
            opened.removeAll()
            placed.removeAll()
        }
        if asking != nil {
            asking = nil
            environment.withdrawQuestion()
        }
    }

    private func settle(_ window: AccessibilityElement, opened: Bool) {
        guard isLearning() else { return }
        let token = UUID()
        let windowId = window.getWindowId()
        if let windowId { waiting[windowId] = token }
        wait(for: window, windowId: windowId, token: token, opened: opened, lastFrame: nil, attempt: 0, mouseWait: 0)
    }

    private func wait(for window: AccessibilityElement, windowId: CGWindowID?, token: UUID, opened: Bool,
                      lastFrame: CGRect?, attempt: Int, mouseWait: Int) {
        environment.schedule(Self.settleDelay) { [weak self] in
            guard let self else { return }
            if let windowId, self.waiting[windowId] != token { return }
            func giveUp() {
                if let windowId { self.waiting.removeValue(forKey: windowId) }
            }
            // A held button is a drag that is not over, as after Escape.
            if self.environment.isPrimaryMouseButtonDown() {
                guard mouseWait < Self.mouseWaits else { return giveUp() }
                return self.wait(for: window, windowId: windowId, token: token, opened: opened, lastFrame: nil,
                                 attempt: attempt, mouseWait: mouseWait + 1)
            }
            window.setMessagingTimeout(Self.probeTimeout)
            let frame = window.frame
            window.setMessagingTimeout(0)
            guard !frame.isNull else { return giveUp() }
            guard frame == lastFrame else {
                guard attempt < Self.settleAttempts else { return giveUp() }
                return self.wait(for: window, windowId: windowId, token: token, opened: opened, lastFrame: frame,
                                 attempt: attempt + 1, mouseWait: mouseWait)
            }
            giveUp()
            self.observe(window, windowId: windowId, frame: frame, opened: opened)
        }
    }

    /// The position to offer while `window` is dragged, when `dragSuggestion` gives one for it; nil for a
    /// window that is not observed, and for one that rests at that position as the drag begins.
    func offer(forDragOf window: AccessibilityElement) -> Offer? {
        guard isLearning(), let dragSuggestion else { return nil }
        window.setMessagingTimeout(Self.probeTimeout)
        let frame = window.frame
        window.setMessagingTimeout(0)
        guard !frame.isNull, let seen = see(window, windowId: window.getWindowId(), frame: frame),
              let entry = dragSuggestion(seen.observation.context, seen.map),
              seen.observation.restingPosition() != entry.id else { return nil }
        var declined = seen.observation
        declined.weights = [entry.id: 1]
        declined.kind = .declined
        return Offer(entry: entry, windowFrame: frame.screenFlipped, declined: declined)
    }

    /// The user turned `offer` down: that counts against its position.
    func declined(_ offer: Offer) {
        guard isLearning() else { return }
        var observation = offer.declined
        observation.context.time = environment.now()
        commit(observation)
    }

    /// `window` at `frame` as an observation of a placement by hand, with the positions it was made
    /// among; nil for a window that is not observed, and when the active snap mode lists no positions.
    private func see(_ window: AccessibilityElement, windowId: CGWindowID?, frame: CGRect) -> (observation: PlacementObservation, map: PositionMap)? {
        guard let pid = window.pid else { return nil }
        window.setMessagingTimeout(Self.probeTimeout)
        let candidate = NewWindowActionPolicy.Candidate(pid: pid, bundleIdentifier: environment.bundleId(pid),
                                                        windowId: windowId, isStandardWindow: window.isStandardWindow,
                                                        isSheet: window.isSheet, isMinimized: window.isMinimized,
                                                        isFullScreen: window.isFullScreen, hasFrame: true)
        let resizable = window.isResizable()
        window.setMessagingTimeout(0)
        guard resizable, let bundleId = candidate.bundleIdentifier,
              NewWindowActionPolicy.shouldApply(candidate, ownPid: environment.ownPid, isIgnoredApp: environment.isIgnoredApp,
                                                alreadyHandled: { _ in false }),
              let map = environment.positions() else { return nil }
        let siblings = environment.siblingFrames(pid, windowId).compactMap { map.restingPosition(of: $0.screenFlipped) }
        let context = PlacementContext(bundleId: bundleId, arrangement: map.arrangement, siblings: siblings,
                                       recent: recent, time: environment.now())
        return (PlacementObservation(context: context, positions: map.ids, weights: map.weights(of: frame.screenFlipped),
                                     kind: .placedByHand), map)
    }

    private func observe(_ window: AccessibilityElement, windowId: CGWindowID?, frame: CGRect, opened wasOpened: Bool) {
        guard isLearning(), let (observation, map) = see(window, windowId: windowId, frame: frame) else { return }
        if let windowId {
            guard lastObserved[windowId] != frame else { return }
            lastObserved[windowId] = frame
        }
        let context = observation.context
        guard wasOpened else {
            if let windowId {
                // The user has put it somewhere: that is the answer.
                if let asking, asking.windowId == windowId {
                    self.asking = nil
                    environment.withdrawQuestion()
                }
                opened.removeValue(forKey: windowId)
                // Moved elsewhere just after it was placed: the placement was not wanted.
                if let was = placed.removeValue(forKey: windowId), observation.restingPosition() != was.position {
                    var penalty = was.observation
                    penalty.context.time = context.time
                    commit(penalty)
                }
            }
            return commit(observation)
        }
        if let entry = suggestion?(context, map), (observation.weights[entry.id] ?? 0) < Self.atPosition {
            environment.place(window, windowId, entry.position.target)
            if let windowId { remember(windowId, placedAt: entry.id, in: observation) }
            return
        }
        if let entry = question?(context, map), (observation.weights[entry.id] ?? 0) < Self.atPosition {
            return ask(about: entry, for: window, windowId: windowId, seen: observation)
        }
        guard let windowId else { return commit(observation) }
        let token = UUID()
        opened[windowId] = (token, observation)
        environment.schedule(Self.openGrace) { [weak self] in
            guard let self, let held = self.opened[windowId], held.token == token else { return }
            self.opened.removeValue(forKey: windowId)
            guard self.isLearning() else { return }
            // What was placed while the window waited comes before it.
            var observation = held.observation
            observation.context.recent = self.recent
            self.commit(observation)
        }
    }

    private func ask(about entry: PositionMap.Entry, for window: AccessibilityElement, windowId: CGWindowID?,
                     seen: PlacementObservation) {
        let token = UUID()
        asking = (windowId, token)
        environment.ask(entry, seen.context.bundleId) { [weak self] accepted in
            guard let self, self.asking?.token == token else { return }
            self.asking = nil
            guard self.isLearning() else { return }
            var answer = seen
            answer.context.time = self.environment.now()
            answer.context.recent = self.recent
            answer.weights = [entry.id: 1]
            answer.kind = accepted ? .accepted : .declined
            if accepted { self.environment.place(window, windowId, entry.position.target) }
            self.commit(answer)
        }
    }

    /// Keeps, for `movedAwayWindow`, what is recorded if the user moves the window away.
    private func remember(_ windowId: CGWindowID, placedAt position: SnapPosition.ID, in observation: PlacementObservation) {
        var penalty = observation
        penalty.weights = [position: 1]
        penalty.kind = .movedAway
        let token = UUID()
        placed[windowId] = (token, position, penalty)
        environment.schedule(Self.movedAwayWindow) { [weak self] in
            if self?.placed[windowId]?.token == token { self?.placed.removeValue(forKey: windowId) }
        }
    }

    /// Puts `window` at `target`, as a window action does for a new window: without bringing it forward.
    static func place(_ window: AccessibilityElement, windowId: CGWindowID?, at target: SnapTarget) {
        switch target.placement {
        case .action(let action):
            NotificationCenter.default.post(name: action.notificationName,
                                            object: ExecutionParameters(action, screen: target.screen, windowElement: window,
                                                                        windowId: windowId, source: .newWindow, preservesFocus: true))
        case .frame(let rect):
            window.setFrame(rect.screenFlipped)
            // Recorded as an action so that a drag of this window restores its size.
            AppDelegate.windowHistory.recordAction(windowId: windowId, resultingRect: window.frame, action: .specified, subAction: nil)
        }
    }

    private func commit(_ observation: PlacementObservation) {
        record(observation)
        guard !observation.isPenalty else { return }
        recent.append(PlacementContext.Placement(bundleId: observation.context.bundleId,
                                                 position: observation.restingPosition()))
        if recent.count > Self.recentLimit {
            recent.removeFirst(recent.count - Self.recentLimit)
        }
    }

    static func siblingFrames(pid: pid_t, excluding windowId: CGWindowID?) -> [CGRect] {
        let application = AccessibilityElement(pid)
        application.setMessagingTimeout(probeTimeout)
        return (application.windowElements ?? []).compactMap { window in
            guard window.isStandardWindow == true, window.isMinimized != true,
                  windowId == nil || window.getWindowId() != windowId else { return nil }
            let frame = window.frame
            return frame.isNull ? nil : frame
        }
    }

    /// The frame each window was last observed at, bounded so a long session cannot grow it forever.
    private struct LastFrames {
        private var frames: [CGWindowID: CGRect] = [:]
        private var order: [CGWindowID] = []
        private let limit = 512

        subscript(id: CGWindowID) -> CGRect? {
            get { frames[id] }
            set {
                if frames.updateValue(newValue ?? .null, forKey: id) == nil {
                    order.append(id)
                    if order.count > limit {
                        frames.removeValue(forKey: order.removeFirst())
                    }
                }
            }
        }
    }
}
