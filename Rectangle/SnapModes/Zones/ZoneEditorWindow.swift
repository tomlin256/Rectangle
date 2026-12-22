/// ZoneEditorWindow.swift

import Cocoa

/// Draws one display's layout while it is edited and turns the mouse and keys into edits of its model.
final class ZoneEditorView: NSView {
    let model: ZoneEditorModel
    /// The frame of the screen the view covers, to turn view coordinates into screen coordinates.
    let screenFrame: CGRect
    var onDone: (() -> Void)?
    var onCancel: (() -> Void)?
    /// Shows the menu of a Control-click. A right-click's menu is shown by AppKit, from `menu(for:)`.
    var showMenu: (NSMenu, NSEvent, NSView) -> Void = { menu, event, view in
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    private var hover: CGPoint?
    private var tracking: NSTrackingArea?
    private let undoButton = NSButton(title: String(localized: "Undo"), target: nil, action: nil)
    private let toolbar = NSStackView()

    init(model: ZoneEditorModel, screenFrame: CGRect) {
        self.model = model
        self.screenFrame = screenFrame
        super.init(frame: CGRect(origin: .zero, size: screenFrame.size))
        model.onChange = { [weak self] in self?.layoutChanged() }
        buildToolbar()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func screenPoint(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x + screenFrame.minX, y: point.y + screenFrame.minY)
    }

    private func viewPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - screenFrame.minX, y: point.y - screenFrame.minY)
    }

    private func viewRect(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    }

    // MARK: - Toolbar

    private func buildToolbar() {
        let hint = NSTextField(labelWithString: String(localized: "Drag an edge to resize. Click to split, Shift-click to split across. Click ⊕ to combine."))
        let selectionHint = NSTextField(labelWithString: String(localized: "Option-click to select zones. Right-click to make widths or heights even."))
        for label in [hint, selectionHint] {
            label.textColor = .white
            label.font = .systemFont(ofSize: 12)
        }
        undoButton.target = self
        undoButton.action = #selector(undo(_:))
        let reset = NSButton(title: String(localized: "Reset"), target: self, action: #selector(reset(_:)))
        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancel(_:)))
        let done = NSButton(title: String(localized: "Done"), target: self, action: #selector(done(_:)))
        done.keyEquivalent = "\r"
        let buttons = NSStackView(views: [undoButton, reset, cancel, done])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        toolbar.orientation = .vertical
        toolbar.alignment = .centerX
        toolbar.spacing = 8
        toolbar.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        toolbar.addArrangedSubview(hint)
        toolbar.addArrangedSubview(selectionHint)
        toolbar.addArrangedSubview(buttons)
        toolbar.wantsLayer = true
        toolbar.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
        toolbar.layer?.cornerRadius = 10
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(toolbar)
        let usable = viewRect(model.usableFrame)
        NSLayoutConstraint.activate([
            toolbar.centerXAnchor.constraint(equalTo: leadingAnchor, constant: usable.midX),
            toolbar.topAnchor.constraint(equalTo: topAnchor, constant: bounds.height - usable.maxY + 16),
        ])
        undoButton.isEnabled = model.canUndo
    }

    private func layoutChanged() {
        undoButton.isEnabled = model.canUndo
        needsDisplay = true
    }

    @objc private func undo(_ sender: Any?) { model.undo() }
    @objc private func reset(_ sender: Any?) { model.reset() }
    @objc private func cancel(_ sender: Any?) { onCancel?() }
    @objc private func done(_ sender: Any?) { onDone?() }
    @objc private func makeWidthsEven(_ sender: Any?) { model.makeEven(.vertical) }
    @objc private func makeHeightsEven(_ sender: Any?) { model.makeEven(.horizontal) }
    @objc private func clearSelection(_ sender: Any?) { model.clearSelection() }

    // MARK: - Menu

    /// The menu of a right-click or Control-click anywhere in the view: the two ways to make the selected
    /// zones even, or every zone when none is selected, each enabled when it would change the layout.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, enabled: Bool) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            menu.addItem(item)
        }
        add(String(localized: "Make Widths Even"), #selector(makeWidthsEven(_:)), enabled: model.canMakeEven(.vertical))
        add(String(localized: "Make Heights Even"), #selector(makeHeightsEven(_:)), enabled: model.canMakeEven(.horizontal))
        menu.addItem(.separator())
        add(String(localized: "Clear Selection"), #selector(clearSelection(_:)), enabled: !model.selection.isEmpty)
        return menu
    }

    // MARK: - Mouse and keys

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    private func snaps(_ event: NSEvent) -> Bool { !event.modifierFlags.contains(.command) }
    private func splitsAcross(_ event: NSEvent) -> Bool { event.modifierFlags.contains(.shift) }

    override func mouseMoved(with event: NSEvent) {
        hover = screenPoint(event)
        updateCursor()
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hover = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.modifierFlags.contains(.control) {
            if let menu = menu(for: event) { showMenu(menu, event, self) }
        } else if event.modifierFlags.contains(.option) {
            model.toggleSelection(at: screenPoint(event))
        } else {
            model.mouseDown(at: screenPoint(event))
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        hover = screenPoint(event)
        model.mouseDragged(to: screenPoint(event), snap: snaps(event))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        model.mouseUp(at: screenPoint(event), horizontal: splitsAcross(event), snap: snaps(event))
        hover = screenPoint(event)
        updateCursor()
        needsDisplay = true
    }

    override func flagsChanged(with event: NSEvent) {
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onCancel?()
        case 36, 76: onDone?()
        case 6 where event.modifierFlags.contains(.command): model.undo()
        default: super.keyDown(with: event)
        }
    }

    private func updateCursor() {
        guard let hover else { return }
        switch model.draggedDivider.map(ZoneEditorModel.Hit.divider) ?? model.hit(at: hover) {
        case .divider(let divider): (divider.axis == .vertical ? NSCursor.resizeLeftRight : .resizeUpDown).set()
        case .mergeButton: NSCursor.pointingHand.set()
        case .zone: NSCursor.crosshair.set()
        case nil: NSCursor.arrow.set()
        }
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()

        let labels = model.zoneLabels
        for (index, frame) in model.zoneFrames.enumerated() {
            let rect = viewRect(frame).insetBy(dx: 3, dy: 3)
            let selected = model.selection.contains(index)
            let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
            NSColor.controlAccentColor.withAlphaComponent(selected ? 0.6 : 0.25).setFill()
            path.fill()
            NSColor.white.withAlphaComponent(selected ? 1 : 0.8).setStroke()
            path.lineWidth = selected ? 4 : 1.5
            path.stroke()
            drawLabel(labels[index], in: rect)
        }

        let held = model.draggedDivider
        let hit = hover.flatMap { model.hit(at: $0) }
        for divider in model.layout.dividers() {
            let active = divider == held || (held == nil && hit == .divider(divider))
            let line = model.line(of: divider)
            let path = NSBezierPath()
            path.move(to: viewPoint(line.from))
            path.line(to: viewPoint(line.to))
            path.lineWidth = active ? 5 : 2
            path.lineCapStyle = .round
            (active ? NSColor.controlAccentColor : NSColor.white).setStroke()
            path.stroke()
        }

        if held == nil, let hover,
           let preview = model.splitPreview(at: hover, horizontal: NSEvent.modifierFlags.contains(.shift),
                                            snap: !NSEvent.modifierFlags.contains(.command)) {
            let path = NSBezierPath()
            path.move(to: viewPoint(preview.from))
            path.line(to: viewPoint(preview.to))
            path.lineWidth = 1.5
            path.setLineDash([6, 4], count: 2, phase: 0)
            NSColor.white.setStroke()
            path.stroke()
        }

        if held == nil {
            for button in model.mergeButtons {
                let center = viewPoint(button.center)
                let radius = ZoneEditorModel.mergeButtonRadius
                let circle = NSBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                (hit == .mergeButton(button.pair) ? NSColor.controlAccentColor : NSColor.black.withAlphaComponent(0.75)).setFill()
                circle.fill()
                NSColor.white.setStroke()
                circle.lineWidth = 1.5
                circle.stroke()
                let mark = NSAttributedString(string: "⊕", attributes: [.font: NSFont.systemFont(ofSize: 17, weight: .medium),
                                                                        .foregroundColor: NSColor.white])
                let size = mark.size()
                mark.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
            }
        }
    }

    private func drawLabel(_ label: (title: String, detail: String), in rect: CGRect) {
        let title = NSAttributedString(string: label.title, attributes: [
            .font: NSFont.systemFont(ofSize: min(64, max(14, min(rect.width, rect.height) / 4)), weight: .semibold),
            .foregroundColor: NSColor.white])
        let detail = NSAttributedString(string: label.detail, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular), .foregroundColor: NSColor.white])
        let height = title.size().height + detail.size().height
        guard height <= rect.height else { return }
        var top = rect.midY + height / 2
        for line in [title, detail] {
            let size = line.size()
            if size.width <= rect.width { line.draw(at: CGPoint(x: rect.midX - size.width / 2, y: top - size.height)) }
            top -= size.height
        }
    }
}

/// A window over one screen that takes the keyboard and mouse while the zones are edited.
final class ZoneEditorWindow: NSWindow {
    let editorView: ZoneEditorView

    init(model: ZoneEditorModel, screen: NSScreen) {
        editorView = ZoneEditorView(model: model, screenFrame: screen.frame)
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        title = Bundle.main.appName
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue: FootprintStyle.previewLevel.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        contentView = editorView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Starts and ends zone editing.
protocol ZoneEditing: AnyObject {
    func begin()
}

/// Edits the zones of every display at once, one window per screen, until Done or Cancel.
final class ZoneEditor: ZoneEditing {
    static let shared = ZoneEditor()

    private let store: ZoneStore
    private let peek: () -> SnapPeekManager
    private(set) var session: ZoneEditorSession?
    private(set) var windows: [ZoneEditorWindow] = []
    /// Shows why the layouts could not be saved; the editor stays open.
    var reportFailure: (Error) -> Void = { error in
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "The zones could not be saved")
        alert.informativeText = "\(error)"
        alert.runModal()
    }

    var isEditing: Bool { session != nil }

    init(store: ZoneStore = .shared, peek: @escaping () -> SnapPeekManager = { SnapPeekManager.shared }) {
        self.store = store
        self.peek = peek
    }

    func begin() {
        begin(on: NSScreen.screens)
    }

    /// Opens an editor window on each of `screens`, for the model given for it or one made from the stored
    /// layout of its display. Does nothing while an edit is already open.
    func begin(on screens: [NSScreen], models given: [ZoneEditorModel]? = nil) {
        guard session == nil, !screens.isEmpty else { return }
        peek().isSuspended = true
        let models = given ?? screens.map {
            ZoneEditorModel(displayId: ZoneStore.displayId(of: $0), usableFrame: $0.adjustedVisibleFrame(),
                            isLandscape: $0.frame.isLandscape, store: store)
        }
        session = ZoneEditorSession(models: models)
        windows = zip(models, screens).map { model, screen in
            let window = ZoneEditorWindow(model: model, screen: screen)
            window.editorView.onDone = { [weak self] in self?.done() }
            window.editorView.onCancel = { [weak self] in self?.cancel() }
            return window
        }
        NSApp.activate(ignoringOtherApps: true)
        for window in windows.reversed() {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(window.editorView)
        }
    }

    /// Saves every changed layout and closes the editor. When one cannot be saved the failure is reported
    /// and the editor stays open.
    func done() {
        guard let session else { return }
        do {
            try session.save()
            end()
        } catch {
            reportFailure(error)
        }
    }

    /// Closes the editor and keeps the layouts as they were stored.
    func cancel() {
        end()
    }

    private func end() {
        for window in windows { window.close() }
        windows = []
        session = nil
        peek().isSuspended = false
    }
}
