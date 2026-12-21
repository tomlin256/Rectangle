/// SnapPeekWindow.swift

import Cocoa

/// Draws a `SnapPeekContent` over the whole of the view, which covers one screen.
final class SnapPeekView: NSView {
    var content = SnapPeekContent() {
        didSet { if content != oldValue { needsDisplay = true } }
    }

    /// The frame of the screen the view covers, to place the content's screen coordinates in the view.
    var screenFrame = CGRect.zero {
        didSet { if screenFrame != oldValue { needsDisplay = true } }
    }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `frame`, given in screen coordinates, in the view's own.
    func viewRect(for frame: CGRect) -> CGRect {
        frame.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let base = Defaults.footprintColor.typedValue?.nsColor ?? (dark ? NSColor.white : NSColor.black)
        let alpha = min(1, max(0.05, CGFloat(Defaults.effectiveFootprintAlpha)))
        let border = max(1, CGFloat(Defaults.footprintBorderWidth.value))
        for area in content.areas {
            let rect = viewRect(for: area.frame)
            guard rect.width > 0, rect.height > 0 else { continue }
            let inset = rect.insetBy(dx: border / 2, dy: border / 2)
            let radius = min(FootprintStyle.cornerRadius, min(inset.width, inset.height) / 2)
            let path = NSBezierPath(roundedRect: inset, xRadius: max(0, radius), yRadius: max(0, radius))
            path.lineWidth = border
            switch area.kind {
            case .zone:
                base.withAlphaComponent(alpha * 0.5).setFill()
                path.fill()
                NSColor.lightGray.setStroke()
                path.stroke()
            case .band:
                NSColor.controlAccentColor.withAlphaComponent(0.85).setFill()
                path.fill()
            case .landing:
                base.withAlphaComponent(alpha * 0.35).setFill()
                path.fill()
                NSColor.controlAccentColor.setStroke()
                path.lineWidth = border + 1
                path.stroke()
            case .label:
                NSColor.black.withAlphaComponent(0.6).setFill()
                path.fill()
            }
            drawLabel(of: area, in: rect)
        }
    }

    private func drawLabel(of area: SnapPeekContent.Area, in rect: CGRect) {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.6)
        shadow.shadowBlurRadius = 3
        let titleSize = area.kind == .label ? 12 : min(64, max(13, min(rect.width, rect.height) / 4))
        var lines: [NSAttributedString] = []
        if let title = area.title {
            lines.append(NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: titleSize, weight: .semibold),
                .foregroundColor: NSColor.white, .shadow: shadow]))
        }
        if let detail = area.detail {
            lines.append(NSAttributedString(string: detail, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular),
                .foregroundColor: NSColor.white, .shadow: shadow]))
        }
        let imageSide: CGFloat = area.image == nil ? 0 : 26
        let height = lines.reduce(imageSide) { $0 + $1.size().height }
        guard height <= rect.height else { return }
        var top = rect.midY + height / 2
        if let image = area.image {
            Self.whitened(image).draw(in: CGRect(x: rect.midX - imageSide / 2, y: top - imageSide,
                                                 width: imageSide, height: imageSide))
            top -= imageSide
        }
        for line in lines {
            let size = line.size()
            guard size.width <= rect.width else { continue }
            line.draw(at: CGPoint(x: rect.midX - size.width / 2, y: top - size.height))
            top -= size.height
        }
    }
}

extension SnapPeekView {
    /// `image` with every pixel it draws made white, for the template pictures of window actions.
    static func whitened(_ image: NSImage) -> NSImage {
        NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            NSColor.white.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}

/// A click-through window over one screen that shows that screen's peek content.
final class SnapPeekWindow: NSWindow {
    let peekView = SnapPeekView()

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        title = "Rectangle"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        level = FootprintStyle.previewLevel
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        animationBehavior = .none
        contentView = peekView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(_ content: SnapPeekContent, on screen: NSScreen) {
        setFrame(screen.frame, display: false)
        peekView.screenFrame = screen.frame
        peekView.content = content
        orderFrontRegardless()
    }
}

/// The peek windows, one per screen, made when first needed.
final class SnapPeekPresenter: SnapPeekPresenting {
    static let shared = SnapPeekPresenter()

    private(set) var windows: [NSScreen: SnapPeekWindow] = [:]

    func show(_ contents: [(screen: NSScreen, content: SnapPeekContent)]) {
        let shown = Set(contents.map(\.screen))
        for (screen, window) in windows where !shown.contains(screen) {
            window.orderOut(nil)
            // A screen that has gone takes its window with it.
            if !NSScreen.screens.contains(screen) {
                window.close()
                windows[screen] = nil
            }
        }
        for (screen, content) in contents {
            let window = windows[screen] ?? SnapPeekWindow(screen: screen)
            windows[screen] = window
            window.show(content, on: screen)
        }
    }

    func hide() {
        for window in windows.values { window.orderOut(nil) }
    }
}
