/// WindowControl.swift

import Cocoa

/// Lists windows, displays and positions, and moves windows by id, for a caller that is not the user's
/// hand: the tools an AI assistant is given.
///
/// Everything runs on the main thread. Batches of moves run one after another, and the moves of a batch
/// too: `WindowManager` finishes only the newest placement, so two at once would lose the first.
final class WindowControl {

    /// What is read from and done to the world outside.
    struct Environment {
        var isTrusted: () -> Bool = { AXIsProcessTrusted() }
        /// The windows, each with its title only when asked for.
        var windows: (Bool) -> [ControlWindow] = ControlWindowList.current
        var includesTitles: () -> Bool = { Defaults.assistantWindowTitles.enabled }
        /// The displays, in the order that numbers them.
        var screens: () -> [ControlScreen] = ControlScreen.current
        /// The positions of the active snap mode; nil when it cannot list them.
        var positions: () -> PositionMap? = { PositionMap.current() }
        var modes: () -> [SnapMode] = { SnapModes.registered }
        var activeModeId: () -> String = { SnapModes.active.id }
        var setMode: (String) -> Void = { id in
            Defaults.snapMode.value = id
            // The settings window re-reads what it shows on this.
            Notification.Name.configImported.post()
        }
        /// Runs a window action, as a shortcut does.
        var perform: (ExecutionParameters) -> Void = {
            NotificationCenter.default.post(name: $0.action.notificationName, object: $0)
        }
        /// Puts a window at a frame. Called again when the window did not take the frame at first.
        var place: (AccessibilityElement, CGWindowID?, SnapTarget) -> Void = PlacementObserver.place
        var history: WindowHistory = AppDelegate.windowHistory
        /// Where `windowActionCompleted` is posted.
        var notificationCenter: NotificationCenter = .default
        var schedule: (TimeInterval, @escaping () -> Void) -> Void = { delay, body in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: body)
        }
    }

    typealias Reply<Success> = (Result<Success, ControlError>) -> Void

    /// How many moves one batch may hold.
    static let batchLimit = 50
    /// How long a window has to keep its frame to be at rest after a move.
    static let settleDelay: TimeInterval = 0.1
    /// How often a window that is still changing is looked at again before its frame is reported as it is.
    static let settleAttempts = 15
    /// How often a frame is set again when the window comes to rest elsewhere. On its way to another display
    /// a window is held to the size of the one it leaves, and takes the rest only once it has arrived.
    static let frameRetries = 2
    /// How long a window action may take to say that it is done.
    static let actionTimeout: TimeInterval = 5
    /// How far a window may be from the requested frame, in points, and still count as placed there.
    static let tolerance: CGFloat = 2

    /// Actions that arrange other windows than the one they are given.
    static let excludedActions = NewWindowActionPolicy.notForNewWindows.subtracting([.restore])

    /// The actions a move may name.
    static let actions = WindowAction.active.filter { !excludedActions.contains($0) }

    private let environment: Environment
    private var lastBatch: [Snapshot] = []
    private var waiting: [(@escaping () -> Void) -> Void] = []
    private var isBusy = false

    init(environment: Environment = Environment()) {
        self.environment = environment
    }

    // MARK: - Reading

    struct Screens: Encodable {
        struct Screen: Encodable, Equatable {
            let display: Int
            let name: String
            let isMain: Bool
            let frame: ControlFrame
            let usableFrame: ControlFrame
        }
        let screens: [Screen]
    }

    func listScreens() -> Screens {
        Screens(screens: environment.screens().enumerated().map { index, screen in
            Screens.Screen(display: index, name: screen.name, isMain: screen.isMain,
                           frame: ControlFrame(screen.frame.screenFlipped),
                           usableFrame: ControlFrame(screen.usableFrame.screenFlipped))
        })
    }

    struct Windows: Encodable {
        struct Window: Encodable, Equatable {
            let windowId: CGWindowID
            let app: String
            let bundleId: String?
            let title: String?
            /// The display that holds most of the window; nil for a window that is on none.
            let display: Int?
            let frame: ControlFrame
            let focused: Bool
            let minimized: Bool
            let fullScreen: Bool
            let resizable: Bool
        }
        /// Whether titles were left out because the setting says so.
        let titlesHidden: Bool
        let windows: [Window]
    }

    func listWindows() -> Result<Windows, ControlError> {
        guard environment.isTrusted() else { return .failure(.noAccessibility) }
        let includesTitles = environment.includesTitles()
        let screens = environment.screens()
        return .success(Windows(titlesHidden: !includesTitles, windows: environment.windows(includesTitles).map { window in
            Windows.Window(windowId: window.id, app: window.app, bundleId: window.bundleId,
                           title: includesTitles ? window.title : nil,
                           display: Self.display(of: window.frame, among: screens), frame: ControlFrame(window.frame),
                           focused: window.isFocused, minimized: window.isMinimized, fullScreen: window.isFullScreen,
                           resizable: window.isResizable)
        }))
    }

    struct Positions: Encodable {
        struct Mode: Encodable, Equatable {
            let id: String
            let name: String
        }
        struct Position: Encodable, Equatable {
            let id: String
            let name: String
            let display: Int?
            let frame: ControlFrame
        }
        let snapMode: String
        let snapModes: [Mode]
        let positions: [Position]
        let actions: [String]
    }

    func listPositions() -> Positions {
        let map = environment.positions()
        return Positions(snapMode: environment.activeModeId(),
                         snapModes: environment.modes().map { Positions.Mode(id: $0.id, name: $0.displayName) },
                         positions: (map?.entries ?? []).map { entry in
                             Positions.Position(id: entry.id, name: entry.position.name,
                                                display: entry.displayIndex,
                                                frame: ControlFrame(entry.position.frame.screenFlipped))
                         },
                         actions: Self.actions.map(\.name))
    }

    // MARK: - Snap mode

    struct SnapModeChange: Encodable, Equatable {
        let snapMode: String
        let previousSnapMode: String
    }

    func setSnapMode(_ id: String) -> Result<SnapModeChange, ControlError> {
        let ids = environment.modes().map(\.id)
        guard ids.contains(id) else {
            return .failure(ControlError(code: "unknown_snap_mode",
                                         message: "There is no snap mode \"\(id)\". There are: \(ids.joined(separator: ", "))."))
        }
        let previous = environment.activeModeId()
        if previous != id { environment.setMode(id) }
        return .success(SnapModeChange(snapMode: id, previousSnapMode: previous))
    }

    // MARK: - Moving

    /// One window and where it goes: exactly one of `action`, `position` and `frame`.
    struct Move: Decodable, Equatable {
        var windowId: CGWindowID
        var action: String?
        var position: String?
        var frame: ControlFrame?
        /// The display an action places the window on; the window's own when nil.
        var display: Int?
    }

    struct Outcome: Encodable, Equatable {
        enum Status: String, Encodable {
            /// The window is where it was asked to be.
            case placed
            /// The window moved, but took another frame than the one asked for.
            case adjusted
            /// The window was not moved as asked; `error` says why.
            case failed
        }
        let windowId: CGWindowID
        let status: Status
        /// Where the window is now; nil when it can no longer be read.
        let frame: ControlFrame?
        /// Where it was asked to be, when that is known.
        let requestedFrame: ControlFrame?
        let error: ControlError?
    }

    struct Outcomes: Encodable, Equatable {
        let moves: [Outcome]
    }

    private enum Destination {
        case action(WindowAction, NSScreen?)
        case frame(CGRect, NSScreen)
    }

    /// A window as it was before a batch, for putting it back.
    private struct Snapshot {
        let id: CGWindowID
        let element: AccessibilityElement
        let frame: CGRect
        let lastAction: RectangleAction?
        let restoreRect: CGRect?
    }

    /// Makes `moves` in order. When any of them cannot be made as asked, none is, and the error names it.
    /// A move that fails once it is under way does not stop those after it.
    func moveWindows(_ moves: [Move], reply: @escaping Reply<Outcomes>) {
        enqueue { [self] done in
            func finish(_ result: Result<Outcomes, ControlError>) {
                reply(result)
                done()
            }
            guard environment.isTrusted() else { return finish(.failure(.noAccessibility)) }
            let planned: [(window: ControlWindow, destination: Destination)]
            do throws(ControlError) {
                planned = try plan(moves)
            } catch {
                return finish(.failure(error))
            }
            let history = environment.history
            lastBatch = planned.map { window, _ in
                Snapshot(id: window.id, element: window.element, frame: window.frame,
                         lastAction: history.lastRectangleActions[window.id], restoreRect: history.restoreRects[window.id])
            }
            forEach(planned, step: { item, next in self.make(item.destination, of: item.window, reply: next) },
                    completion: { finish(.success(Outcomes(moves: $0))) })
        }
    }

    /// Puts the windows of the last batch back where they were before it.
    func undoLastMove(reply: @escaping Reply<Outcomes>) {
        enqueue { [self] done in
            func finish(_ result: Result<Outcomes, ControlError>) {
                reply(result)
                done()
            }
            guard environment.isTrusted() else { return finish(.failure(.noAccessibility)) }
            guard !lastBatch.isEmpty else { return finish(.failure(.nothingToUndo)) }
            let batch = lastBatch
            lastBatch = []
            forEach(batch, step: { snapshot, next in
                let history = self.environment.history
                self.put(snapshot.element, id: snapshot.id, at: snapshot.frame,
                         write: { snapshot.element.setFrame(snapshot.frame) }) { outcome in
                    history.lastRectangleActions[snapshot.id] = snapshot.lastAction
                    history.restoreRects[snapshot.id] = snapshot.restoreRect
                    next(outcome)
                }
            }, completion: { finish(.success(Outcomes(moves: $0))) })
        }
    }

    // MARK: - Checking a batch

    private func plan(_ moves: [Move]) throws(ControlError) -> [(window: ControlWindow, destination: Destination)] {
        guard !moves.isEmpty else { throw .invalidArguments("moves is empty: give at least one move.") }
        guard moves.count <= Self.batchLimit else {
            throw .invalidArguments("moves holds \(moves.count) moves, and at most \(Self.batchLimit) fit in one call.")
        }
        let windows = Dictionary(environment.windows(false).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let screens = environment.screens()
        let positions = environment.positions()
        var seen = Set<CGWindowID>()
        var planned: [(window: ControlWindow, destination: Destination)] = []
        for (index, move) in moves.enumerated() {
            func problem(_ code: String, _ message: String) -> ControlError {
                ControlError(code: code, message: "moves[\(index)]: \(message) No window was moved.")
            }
            guard seen.insert(move.windowId).inserted else {
                throw problem("duplicate_window", "window \(move.windowId) is in this call twice.")
            }
            guard let window = windows[move.windowId] else {
                throw problem("unknown_window", "there is no window \(move.windowId). It may have closed or be on another Space; list_windows gives the ids.")
            }
            guard !window.isMinimized else {
                throw problem("window_minimized", "window \(move.windowId) is minimized.")
            }
            guard !window.isFullScreen else {
                throw problem("window_full_screen", "window \(move.windowId) is in full screen.")
            }
            guard [move.action != nil, move.position != nil, move.frame != nil].filter({ $0 }).count == 1 else {
                throw problem("invalid_arguments", "give exactly one of action, position and frame.")
            }
            guard move.display == nil || move.action != nil else {
                throw problem("invalid_arguments", "display goes with action only: a position and a frame are on a display already.")
            }
            planned.append((window, try destination(of: move, window: window, screens: screens, positions: positions, problem: problem)))
        }
        return planned
    }

    private func destination(of move: Move, window: ControlWindow, screens: [ControlScreen], positions: PositionMap?,
                             problem: (String, String) -> ControlError) throws(ControlError) -> Destination {
        if let id = move.position {
            guard let entry = positions?.entry(withId: id) else {
                throw problem("unknown_position", "there is no position \"\(id)\" in the active snap mode; list_positions gives the ids.")
            }
            let target = entry.position.target
            switch target.placement {
            case .action(let action): return .action(action, target.screen)
            case .frame(let frame): return .frame(frame.screenFlipped, target.screen)
            }
        }
        if let frame = move.frame?.rect {
            guard frame.width > 0, frame.height > 0 else {
                throw problem("invalid_arguments", "a frame needs a width and a height above 0.")
            }
            guard let index = Self.display(of: frame, among: screens) else {
                throw problem("frame_off_screen", "the frame is on no display; list_screens gives their frames.")
            }
            return .frame(frame, screens[index].screen)
        }
        guard let name = move.action, let action = Self.actions.first(where: { $0.name == name || $0.aliasName == name }) else {
            throw problem("unknown_action", "there is no action \"\(move.action ?? "")\" for one window; list_positions gives the names.")
        }
        if action == .restore, environment.history.restoreRects[window.id] == nil {
            throw problem("nothing_to_restore", "no earlier frame is known for window \(window.id).")
        }
        // These count from the display the window is on.
        if action.classification == .display || action == .restore {
            guard move.display == nil else {
                throw problem("invalid_arguments", "\(action.name) chooses the display itself: leave display out.")
            }
            return .action(action, nil)
        }
        if let display = move.display {
            guard screens.indices.contains(display) else {
                throw problem("unknown_display", "there is no display \(display); list_screens gives the numbers.")
            }
            return .action(action, screens[display].screen)
        }
        // Named, so that the setting that acts on the display under the cursor does not apply.
        return .action(action, Self.display(of: window.frame, among: screens).map { screens[$0].screen })
    }

    /// The place in `screens` of the display that holds most of `frame`, which is in the coordinates of
    /// `AccessibilityElement.frame`; nil when none holds any of it.
    static func display(of frame: CGRect, among screens: [ControlScreen]) -> Int? {
        let areas = screens.map { screen -> CGFloat in
            let shared = screen.frame.intersection(frame.screenFlipped)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        guard let most = areas.max(), most > 0 else { return nil }
        return areas.firstIndex(of: most)
    }

    // MARK: - Making a move

    private func make(_ destination: Destination, of window: ControlWindow, reply: @escaping (Outcome) -> Void) {
        // Read afresh: the moves before this one took time.
        let frame = window.element.frame
        guard !frame.isNull else {
            return reply(Outcome(windowId: window.id, status: .failed, frame: nil, requestedFrame: nil, error: .windowGone))
        }
        switch destination {
        case .action(let action, let screen):
            if action != .restore { startAfresh(window.id, at: frame) }
            run(action, of: window, on: screen, reply: reply)
        case .frame(let requested, let screen):
            startAfresh(window.id, at: frame)
            let target = SnapTarget(screen: screen, placement: .frame(requested.screenFlipped))
            put(window.element, id: window.id, at: requested,
                write: { self.environment.place(window.element, window.id, target) }, reply: reply)
        }
    }

    /// Forgets the last action on a window, so that the same one asked for again gives the same place
    /// and does not cycle on, and keeps the frame the user gave the window as the one to restore.
    private func startAfresh(_ id: CGWindowID, at frame: CGRect) {
        let history = environment.history
        let last = history.lastRectangleActions.removeValue(forKey: id)
        if last?.rect != frame || history.restoreRects[id] == nil {
            history.restoreRects[id] = frame
        }
    }

    private func run(_ action: WindowAction, of window: ControlWindow, on screen: NSScreen?, reply: @escaping (Outcome) -> Void) {
        var requested = action == .restore ? environment.history.restoreRects[window.id] : nil
        // `WindowManager` announces a move it has made before it calls the completion, and completes a
        // move it rejects with no announcement. It announces no restore.
        var isMade = action == .restore
        var isFinished = false
        let center = environment.notificationCenter
        let observer = Notification.Name.windowActionCompleted.onPost(center: center) { notification in
            guard let completion = notification.object as? WindowActionCompletion,
                  completion.result.windowId == window.id else { return }
            isMade = true
            requested = completion.result.calcResult.rect.screenFlipped
        }
        let finish: (ControlError?) -> Void = { [weak self] error in
            guard !isFinished else { return }
            isFinished = true
            center.removeObserver(observer)
            self?.settle(window.element, id: window.id, requested: requested, error: error, reply: reply)
        }
        environment.schedule(Self.actionTimeout) { finish(.timedOut) }
        // `.newWindow` is the source of a placement the user's own hand did not make: it repeats nothing,
        // opens no panel and teaches Auto-Rectangle nothing.
        environment.perform(ExecutionParameters(action, updateRestoreRect: false, screen: screen, windowElement: window.element,
                                                windowId: window.id, source: .newWindow, preservesFocus: true,
                                                completion: { finish(isMade ? nil : .notApplied) },
                                                cancellation: { finish(.interrupted) }))
    }

    /// Calls `write`, which sets the frame of `element` to `frame`, until the window has it or `retries` are used up.
    private func put(_ element: AccessibilityElement, id: CGWindowID, at frame: CGRect, retries: Int = frameRetries,
                     write: @escaping () -> Void, reply: @escaping (Outcome) -> Void) {
        write()
        settle(element, id: id, requested: frame, error: nil) { outcome in
            guard outcome.status == .adjusted, retries > 0 else { return reply(outcome) }
            self.put(element, id: id, at: frame, retries: retries - 1, write: write, reply: reply)
        }
    }

    /// Waits until the window keeps its frame, then reports it.
    private func settle(_ element: AccessibilityElement, id: CGWindowID, requested: CGRect?, error: ControlError?,
                        reply: @escaping (Outcome) -> Void) {
        func look(last: CGRect, attempt: Int) {
            environment.schedule(Self.settleDelay) {
                let frame = element.frame
                if frame != last, attempt < Self.settleAttempts { return look(last: frame, attempt: attempt + 1) }
                reply(Self.outcome(id: id, frame: frame, requested: requested, error: error))
            }
        }
        look(last: element.frame, attempt: 1)
    }

    static func outcome(id: CGWindowID, frame: CGRect, requested: CGRect?, error: ControlError?) -> Outcome {
        let requestedFrame = requested.map(ControlFrame.init)
        guard !frame.isNull else {
            return Outcome(windowId: id, status: .failed, frame: nil, requestedFrame: requestedFrame, error: .windowGone)
        }
        let status: Outcome.Status
        if error != nil {
            status = .failed
        } else if let requested, !isNear(frame, requested) {
            status = .adjusted
        } else {
            status = .placed
        }
        return Outcome(windowId: id, status: status, frame: ControlFrame(frame), requestedFrame: requestedFrame, error: error)
    }

    private static func isNear(_ first: CGRect, _ second: CGRect) -> Bool {
        abs(first.minX - second.minX) <= tolerance && abs(first.minY - second.minY) <= tolerance
            && abs(first.maxX - second.maxX) <= tolerance && abs(first.maxY - second.maxY) <= tolerance
    }

    // MARK: - Order

    /// Runs `operation` once those before it are done. It calls its argument when it is done itself.
    private func enqueue(_ operation: @escaping (@escaping () -> Void) -> Void) {
        waiting.append(operation)
        startNext()
    }

    private func startNext() {
        guard !isBusy, !waiting.isEmpty else { return }
        isBusy = true
        waiting.removeFirst()({ [self] in
            isBusy = false
            startNext()
        })
    }

    private func forEach<Item>(_ items: [Item], step: @escaping (Item, @escaping (Outcome) -> Void) -> Void,
                               completion: @escaping ([Outcome]) -> Void) {
        func run(_ index: Int, _ outcomes: [Outcome]) {
            guard index < items.count else { return completion(outcomes) }
            step(items[index]) { run(index + 1, outcomes + [$0]) }
        }
        run(0, [])
    }
}
