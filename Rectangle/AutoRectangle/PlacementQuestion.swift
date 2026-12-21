/// PlacementQuestion.swift

import SwiftUI

/// Shows a question about a position on screen. `PlacementQuestionPresenter` is the one that draws; tests
/// use their own.
protocol PlacementQuestionShowing: AnyObject {
    /// Shows `frame`, in AppKit screen coordinates, as the place a window of `application` would go, with
    /// a way to say yes and a way to say no. `answer` is called on the main thread, at most once.
    func show(frame: CGRect, application: String, modifiers: NSEvent.ModifierFlags, answer: @escaping (Bool) -> Void)
    func hide()
}

/// One question at a time about where a new window should go, which declines itself when it is left
/// unanswered.
final class PlacementQuestion {
    /// How long a question waits for an answer.
    static let timeout: TimeInterval = 6
    static let returnKey: UInt16 = 36
    static let escapeKey: UInt16 = 53

    private let presenter: PlacementQuestionShowing
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    private let modifiers: () -> NSEvent.ModifierFlags
    private var open: (token: UUID, completion: (Bool) -> Void)?

    init(presenter: PlacementQuestionShowing = PlacementQuestionPresenter(),
         schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, body in
             DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: body)
         },
         modifiers: @escaping () -> NSEvent.ModifierFlags) {
        self.presenter = presenter
        self.schedule = schedule
        self.modifiers = modifiers
    }

    var isAsking: Bool { open != nil }

    /// Asks whether a window of `application` should go to `frame`. `completion` is called once: with the
    /// answer, or with false when `timeout` passes without one. A question that is still open is withdrawn
    /// first, and its completion is never called.
    func ask(frame: CGRect, application: String, completion: @escaping (Bool) -> Void) {
        withdraw()
        let token = UUID()
        open = (token, completion)
        presenter.show(frame: frame, application: application, modifiers: modifiers()) { [weak self] accepted in
            self?.answer(accepted, token: token)
        }
        schedule(Self.timeout) { [weak self] in
            self?.answer(false, token: token)
        }
    }

    /// Takes the open question back without an answer.
    func withdraw() {
        guard open != nil else { return }
        open = nil
        presenter.hide()
    }

    private func answer(_ accepted: Bool, token: UUID) {
        guard let open, open.token == token else { return }
        self.open = nil
        presenter.hide()
        open.completion(accepted)
    }

    /// What a key press answers while a question shows: true for Return and false for Escape, each held
    /// with exactly `required` of Control, Option, Shift and Command; nil for any other press, and always
    /// nil when `required` holds none of the four, so that a bare key is never taken from what is typed.
    static func answer(forKeyCode keyCode: UInt16, flags: NSEvent.ModifierFlags, required: NSEvent.ModifierFlags) -> Bool? {
        let considered: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        let wanted = required.intersection(considered)
        guard !wanted.isEmpty, flags.intersection(considered) == wanted else { return nil }
        switch keyCode {
        case returnKey: return true
        case escapeKey: return false
        default: return nil
        }
    }
}

/// Draws a question: the footprint where the window would go, and a small panel in it with the two
/// answers. Neither takes the keyboard focus from the application the window belongs to.
final class PlacementQuestionPresenter: PlacementQuestionShowing {
    private var footprint: FootprintWindow?
    private(set) var panel: NSPanel?
    private var keys: ActiveEventMonitor?
    private var answer: ((Bool) -> Void)?
    /// The modifiers that answer the question that shows; read on the event tap's thread.
    private let armed = Armed()

    private final class Armed {
        private let lock = NSLock()
        private var modifiers: NSEvent.ModifierFlags?

        var value: NSEvent.ModifierFlags? {
            get { lock.lock(); defer { lock.unlock() }; return modifiers }
            set { lock.lock(); defer { lock.unlock() }; modifiers = newValue }
        }
    }

    func show(frame: CGRect, application: String, modifiers: NSEvent.ModifierFlags, answer: @escaping (Bool) -> Void) {
        hide()
        self.answer = answer

        let footprint = FootprintWindow(initialFrame: frame)
        footprint.showPreview(in: frame, from: nil, duration: 0, below: nil)
        self.footprint = footprint

        let content = PlacementQuestionView(application: application, chord: Self.chord(modifiers)) { [weak self] accepted in
            self?.answer?(accepted)
        }
        let hosting = NSHostingView(rootView: content)
        let size = hosting.fittingSize
        let panel = NSPanel(contentRect: CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                                                width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .transient]
        panel.contentView = hosting
        panel.orderFrontRegardless()
        self.panel = panel

        armed.value = modifiers
        let armed = self.armed
        let monitor = ActiveEventMonitor(mask: .keyDown, filterer: { event in
            // On the tap's thread: a press that answers is taken from the application.
            guard let required = armed.value else { return false }
            return PlacementQuestion.answer(forKeyCode: event.keyCode, flags: event.modifierFlags, required: required) != nil
        }, handler: { [weak self] event in
            guard let self, let required = armed.value,
                  let accepted = PlacementQuestion.answer(forKeyCode: event.keyCode, flags: event.modifierFlags, required: required)
            else { return }
            self.answer?(accepted)
        })
        monitor.start()
        keys = monitor
    }

    func hide() {
        armed.value = nil
        keys?.stop()
        keys = nil
        answer = nil
        panel?.orderOut(nil)
        panel = nil
        footprint?.close()
        footprint = nil
    }

    /// The modifier keys as the menus write them, in their order.
    static func chord(_ flags: NSEvent.ModifierFlags) -> String {
        var chord = ""
        if flags.contains(.control) { chord += "⌃" }
        if flags.contains(.option) { chord += "⌥" }
        if flags.contains(.shift) { chord += "⇧" }
        if flags.contains(.command) { chord += "⌘" }
        return chord
    }
}

/// The panel of a question: what is asked, and a button for each answer with the keys that give it.
struct PlacementQuestionView: View {
    let application: String
    let chord: String
    let answer: (Bool) -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text("Move this \(application) window here?")
                .font(.headline)
            HStack(spacing: 12) {
                Button { answer(false) } label: { Text(chord.isEmpty ? "Leave It" : "Leave It  \(chord)⎋") }
                Button { answer(true) } label: { Text(chord.isEmpty ? "Move Here" : "Move Here  \(chord)↩") }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .fixedSize()
    }
}
