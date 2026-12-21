/// AutoRectangleSnapMode.swift

import Cocoa

/// The active snap mode as a drag sees it while Auto-Rectangle is on: the same mode, with every window
/// that the mouse has moved or resized reported once the mouse lets go.
final class AutoRectangleSnapMode: SnapMode {
    let inner: SnapMode
    private let windowChanged: (AccessibilityElement) -> Void
    private var dragged: AccessibilityElement?

    init(_ inner: SnapMode, windowChanged: @escaping (AccessibilityElement) -> Void) {
        self.inner = inner
        self.windowChanged = windowChanged
    }

    var id: String { inner.id }
    var displayName: String { inner.displayName }

    func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? {
        inner.target(at: cursor, drag: drag, prior: prior)
    }

    func previewRect(for target: SnapTarget, window: Window, drag: SnapDrag) -> CGRect? {
        inner.previewRect(for: target, window: window, drag: drag)
    }

    func dragBegan(_ drag: SnapDrag) {
        dragged = drag.windowElement
        inner.dragBegan(drag)
    }

    func dragEnded() {
        inner.dragEnded()
        if let dragged { windowChanged(dragged) }
        dragged = nil
    }

    func windowResized(_ drag: SnapDrag) {
        inner.windowResized(drag)
        if let window = drag.windowElement { windowChanged(window) }
    }
}
