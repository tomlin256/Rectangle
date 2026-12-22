/// AutoRectangleSnapMode.swift

import Cocoa

/// Whether a dragged window is on its way to a position.
enum DragHeading {
    /// How far a window has to be dragged, and how far from the position it has to start, in points.
    static let minimumTravel: CGFloat = 60
    /// The cosine of the widest angle between the way the window moves and the way to the position.
    static let minimumCosine: CGFloat = 0.8

    /// True when a window whose centre was at `start` and has moved by `travel` is heading for `frame` and
    /// has reached it: it has moved at least `minimumTravel`, toward the middle of `frame` to within the
    /// angle of `minimumCosine`, and its centre is inside `frame`. Never true for a window that began
    /// within `minimumTravel` of the middle of `frame`, which is there already.
    static func isHeading(from start: CGPoint, travel: CGVector, to frame: CGRect) -> Bool {
        let toMiddle = CGVector(dx: frame.midX - start.x, dy: frame.midY - start.y)
        let travelled = hypot(travel.dx, travel.dy)
        let distance = hypot(toMiddle.dx, toMiddle.dy)
        guard travelled >= minimumTravel, distance >= minimumTravel,
              frame.contains(CGPoint(x: start.x + travel.dx, y: start.y + travel.dy)) else { return false }
        return (travel.dx * toMiddle.dx + travel.dy * toMiddle.dy) / (travelled * distance) >= minimumCosine
    }
}

/// The active snap mode as a drag sees it while Auto-Zones is on. It is the same mode with two
/// additions: every window that the mouse has moved or resized is reported once the mouse lets go, and
/// where the mode has no target of its own, the position learned for the dragged window is the target
/// while the window is heading for it and the mode is not letting it drop free.
final class AutoRectangleSnapMode: SnapMode {

    struct Hooks {
        /// The mouse has let go of a window it moved or resized.
        var windowChanged: (AccessibilityElement) -> Void
        /// The position to offer for a window that is being dragged. Asked at most once per drag.
        var offer: (AccessibilityElement) -> PlacementObserver.Offer? = { _ in nil }
        /// An offer was showing when Escape ended the drag.
        var declined: (PlacementObserver.Offer) -> Void = { _ in }
        var isPrimaryMouseButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    }

    let inner: SnapMode
    private let hooks: Hooks
    private var dragged: AccessibilityElement?
    /// Where the cursor was when the drag was first asked for a target.
    private var start: CGPoint?
    private var asked = false
    private var offer: PlacementObserver.Offer?
    /// Whether the target given last was the offer.
    private var offering = false

    init(_ inner: SnapMode, hooks: Hooks) {
        self.inner = inner
        self.hooks = hooks
    }

    convenience init(_ inner: SnapMode, windowChanged: @escaping (AccessibilityElement) -> Void) {
        self.init(inner, hooks: Hooks(windowChanged: windowChanged))
    }

    var id: String { inner.id }
    var displayName: String { inner.displayName }

    /// The inner mode's target where it has one. Elsewhere the offer, while the window heads for it,
    /// unless the user has the inner mode drop the window where it is. The inner mode is never told of the offer as the prior target, which it did not give.
    func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? {
        let wasOffering = offering
        offering = false
        if let target = inner.target(at: cursor, drag: drag, prior: wasOffering ? nil : prior) { return target }
        guard let dragged else { return nil }
        let start = self.start ?? cursor
        self.start = start
        if let inner = inner as? SnapModeDroppingFree, inner.dropsFree { return nil }
        if !asked {
            asked = true
            offer = hooks.offer(dragged)
        }
        guard let offer else { return nil }
        let middle = CGPoint(x: offer.windowFrame.midX, y: offer.windowFrame.midY)
        guard DragHeading.isHeading(from: middle, travel: CGVector(dx: cursor.x - start.x, dy: cursor.y - start.y),
                                    to: offer.entry.position.frame) else { return nil }
        offering = true
        return offer.entry.position.target
    }

    func previewRect(for target: SnapTarget, window: Window, drag: SnapDrag) -> CGRect? {
        inner.previewRect(for: target, window: window, drag: drag)
    }

    func dragBegan(_ drag: SnapDrag) {
        reset()
        dragged = drag.windowElement
        inner.dragBegan(drag)
    }

    /// A drag that ends with the button still held was ended by Escape: an offer that was showing then
    /// has been declined.
    func dragEnded() {
        inner.dragEnded()
        if offering, let offer, hooks.isPrimaryMouseButtonDown() { hooks.declined(offer) }
        if let dragged { hooks.windowChanged(dragged) }
        reset()
    }

    func windowResized(_ drag: SnapDrag) {
        inner.windowResized(drag)
        if let window = drag.windowElement { hooks.windowChanged(window) }
    }

    private func reset() {
        dragged = nil
        start = nil
        asked = false
        offer = nil
        offering = false
    }
}
