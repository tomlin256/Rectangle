/// SnapPeekManager.swift

import Cocoa

/// A snap mode that can show its snap positions in the peek.
protocol SnapPeekProviding: SnapMode {
    /// Whether the content depends on where the cursor is, and so is asked for again as it moves.
    var peekFollowsCursor: Bool { get }

    /// The peek is about to show: anything kept from the last time is out of date.
    func peekWillShow()

    /// What to show on each screen, with the cursor at `cursor` in AppKit screen coordinates.
    func peekContents(cursor: CGPoint, snapping: SnappingManager) -> [(screen: NSScreen, content: SnapPeekContent)]
}

extension SnapPeekProviding {
    var peekFollowsCursor: Bool { false }
    func peekWillShow() {}
}

/// What a snap mode tells the peek about a drag.
protocol SnapPeekDragListening: AnyObject {
    /// A window has started to move. With `alwaysShow` the peek stays up until the drag ends.
    func dragBegan(alwaysShow: Bool)
    func dragEnded()
}

/// Runs work after a delay; `cancel` on what it returns stops work that has not run.
protocol SnapPeekScheduling {
    func schedule(after delay: TimeInterval, _ work: @escaping () -> Void) -> SnapPeekScheduled
}

protocol SnapPeekScheduled {
    func cancel()
}

extension DispatchWorkItem: SnapPeekScheduled {}

struct MainQueuePeekScheduler: SnapPeekScheduling {
    func schedule(after delay: TimeInterval, _ work: @escaping () -> Void) -> SnapPeekScheduled {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return item
    }
}

/// Shows the active snap mode's snap positions while the peek modifiers are held, and during a drag when
/// the mode asks. It is the only user of the presenter.
final class SnapPeekManager: SnapPeekDragListening {
    static let shared = SnapPeekManager()

    struct Settings: Equatable {
        var enabled: Bool
        var modifiers: NSEvent.ModifierFlags
        var holdDelay: TimeInterval

        static var current: Settings {
            Settings(enabled: Defaults.snapPeek.enabled,
                     modifiers: NSEvent.ModifierFlags(rawValue: UInt(Defaults.snapPeekModifiers.value)),
                     holdDelay: TimeInterval(Defaults.snapPeekHoldDelay.value))
        }
    }

    private let presenter: SnapPeekPresenting
    private let scheduler: SnapPeekScheduling
    private let settings: () -> Settings
    private let activeMode: () -> SnapMode
    private let cursor: () -> CGPoint

    private var trigger = SnapPeekTrigger()
    private var hold: SnapPeekScheduled?
    private var events: EventMonitor?
    private var motion: EventMonitor?
    private var layoutObserver: NSObjectProtocol?
    private weak var snapping: SnappingManager?
    /// The mode whose content is showing.
    private var shownMode: SnapPeekProviding?
    private var dragging = false

    var isShown: Bool { trigger.isShown }

    /// While set, as during zone editing, the peek is down and no event brings it up.
    var isSuspended = false {
        didSet {
            guard isSuspended != oldValue else { return }
            hold?.cancel()
            hold = nil
            if trigger.isShown { hide() }
            trigger = SnapPeekTrigger()
            dragging = false
        }
    }

    init(presenter: SnapPeekPresenting = SnapPeekPresenter.shared,
         scheduler: SnapPeekScheduling = MainQueuePeekScheduler(),
         settings: @escaping () -> Settings = { .current },
         activeMode: @escaping () -> SnapMode = { SnapModes.active },
         cursor: @escaping () -> CGPoint = { NSEvent.mouseLocation }) {
        self.presenter = presenter
        self.scheduler = scheduler
        self.settings = settings
        self.activeMode = activeMode
        self.cursor = cursor
    }

    deinit {
        if let layoutObserver { NotificationCenter.default.removeObserver(layoutObserver) }
    }

    /// Uses `snapping` for content that comes from its snap areas, without listening for events.
    func attach(snapping: SnappingManager) {
        self.snapping = snapping
    }

    /// Starts listening for the modifiers. `snapping` is the manager whose drags the peek belongs to.
    func start(snapping: SnappingManager) {
        attach(snapping: snapping)
        guard events == nil else { return }
        let listener = PassiveEventMonitor(mask: [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] in
            self?.handle(event: $0)
        }
        listener.start()
        events = listener
        layoutObserver = Notification.Name.snapZoneLayoutsChanged.onPost { [weak self] _ in self?.refresh() }
    }

    func handle(event: NSEvent) {
        switch event.type {
        case .flagsChanged:
            let shownForDrag = dragging && trigger.isShown
            handle(.flags(event.modifierFlags))
            // What a mode shows for a drag can depend on the keys held.
            if shownForDrag { refresh() }
        case .keyDown: handle(.keyDown)
        case .leftMouseDown, .rightMouseDown:
            // A click on the peek's own Edit button is the button's, and must find it still there.
            if !(event.window is SnapPeekEditPanel) { handle(.mouseDown) }
        case .mouseMoved, .leftMouseDragged: cursorMoved()
        default: break
        }
    }

    func dragBegan(alwaysShow: Bool) {
        guard !isSuspended else { return }
        dragging = true
        handle(.dragBegan(alwaysShow: alwaysShow))
    }

    func dragEnded() {
        handle(.dragEnded)
        dragging = false
    }

    /// The Edit button was clicked: the peek goes down and the mode's editor opens.
    func editRequested() {
        guard let mode = shownMode as? SnapModeEditing else { return }
        handle(.mouseDown)
        mode.beginEditing()
    }

    func handle(_ event: SnapPeekTrigger.Event) {
        guard !isSuspended else { return }
        let settings = settings()
        let config = SnapPeekTrigger.Config(enabled: settings.enabled, modifiers: settings.modifiers)
        for effect in trigger.handle(event, config: config) {
            switch effect {
            case .startHold(let token):
                hold?.cancel()
                hold = scheduler.schedule(after: settings.holdDelay) { [weak self] in
                    self?.handle(.holdElapsed(token: token))
                }
            case .cancelHold:
                hold?.cancel()
                hold = nil
            case .show:
                show()
            case .hide:
                hide()
            }
        }
    }

    /// Shows the active mode's content again if the peek is up, as after a layout was saved.
    func refresh() {
        guard trigger.isShown, let shownMode else { return }
        shownMode.peekWillShow()
        present(shownMode)
    }

    private func show() {
        // Nothing is shown over a fullscreen window, where drags do not snap either, or for a mode that
        // has no peek.
        guard let snapping, !snapping.isFullScreen, let mode = activeMode() as? SnapPeekProviding else { return }
        shownMode = mode
        // The Edit button is offered when the mouse is free to click it.
        if !dragging, let editing = mode as? SnapModeEditing {
            presenter.edit = (editing.editTitle, { [weak self] in self?.editRequested() })
        } else {
            presenter.edit = nil
        }
        mode.peekWillShow()
        present(mode)
        if mode.peekFollowsCursor, motion == nil {
            let listener = PassiveEventMonitor(mask: [.mouseMoved, .leftMouseDragged]) { [weak self] in
                self?.handle(event: $0)
            }
            listener.start()
            motion = listener
        }
    }

    private func hide() {
        motion?.stop()
        motion = nil
        shownMode = nil
        presenter.hide()
    }

    private func cursorMoved() {
        guard trigger.isShown, let shownMode, shownMode.peekFollowsCursor else { return }
        present(shownMode)
    }

    private func present(_ mode: SnapPeekProviding) {
        guard let snapping else { return }
        presenter.show(mode.peekContents(cursor: cursor(), snapping: snapping))
    }
}
