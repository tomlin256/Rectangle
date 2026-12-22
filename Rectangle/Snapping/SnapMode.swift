/// SnapMode.swift

import SwiftUI

/// Where a dragged window would go if it were released now.
/// Two targets that are equal are the same target: the preview and the haptic tap are not repeated.
struct SnapTarget: Equatable {
    enum Placement: Equatable {
        /// The window action runs, as for a snap area.
        case action(WindowAction)
        /// The window takes this frame, in AppKit screen coordinates.
        case frame(CGRect)
    }

    let screen: NSScreen
    let placement: Placement
    /// The side of its rect the preview grows from when the footprint animates; nil for no direction.
    let previewOrigin: Directional?

    init(screen: NSScreen, placement: Placement, previewOrigin: Directional? = nil) {
        self.screen = screen
        self.placement = placement
        self.previewOrigin = previewOrigin
    }

    var action: WindowAction? {
        if case .action(let action) = placement { return action }
        return nil
    }
}

extension SnapTarget {
    init(_ snapArea: SnapArea) {
        self.init(screen: snapArea.screen, placement: .action(snapArea.action), previewOrigin: snapArea.directional)
    }

    /// The snap area this target was made from; nil for a target that is not a snap area's.
    var snapArea: SnapArea? {
        guard let action, let previewOrigin else { return nil }
        return SnapArea(screen: screen, directional: previewOrigin, action: action)
    }
}

/// The window being dragged, as far as it is known when a mode is asked about it.
struct SnapDrag {
    /// The manager that runs the drag.
    let manager: SnappingManager
    let windowId: CGWindowID?
    let windowElement: AccessibilityElement?
}

/// One way of choosing where a dragged window snaps.
///
/// `SnappingManager` runs the drag for every mode: it finds the window, tells a move from a resize, restores
/// the window's size as it leaves a snap, honors `snapModifiers` and Escape, taps the trackpad, shows the
/// footprint and places the window on release. A mode only answers where the window would go.
///
/// To add a mode, add its instance to `SnapModes.registered`.
protocol SnapMode: AnyObject {
    /// Stored in `Defaults.snapMode`; never changes once released.
    var id: String { get }
    var displayName: String { get }

    /// The target for a cursor at `cursor`, in AppKit screen coordinates, or nil for none. Called on every
    /// mouse event of a drag, so it has to be cheap. `prior` is the target the drag has now.
    func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget?

    /// The rect the footprint shows for `target`, in AppKit screen coordinates, or nil for no footprint.
    /// Called once each time the target changes.
    func previewRect(for target: SnapTarget, window: Window, drag: SnapDrag) -> CGRect?

    /// A window has started to move.
    func dragBegan(_ drag: SnapDrag)

    /// The drag that `dragBegan` announced is over, whether or not the window snapped.
    func dragEnded()

    /// The mouse has let go of a window it resized. `drag` is that window; no `dragBegan` announced it.
    func windowResized(_ drag: SnapDrag)

    /// The mode's own sections of the Snap Areas settings, shown below the mode picker while the mode is the
    /// one picked. The pane's `SnapAreaViewModel` is in their environment.
    func settingsSection() -> AnyView
}

extension SnapMode {
    func previewRect(for target: SnapTarget, window: Window, drag: SnapDrag) -> CGRect? {
        if case .frame(let rect) = target.placement { return rect }
        return nil
    }

    func dragBegan(_ drag: SnapDrag) {}

    func dragEnded() {}

    func windowResized(_ drag: SnapDrag) {}

    func settingsSection() -> AnyView { AnyView(EmptyView()) }
}

/// The snap modes this build has, and the one in use.
enum SnapModes {
    static let rectangle = RectangleSnapMode()

    /// Every mode, in the order the settings list them. A mode is added here before the app finishes launching.
    static var registered: [SnapMode] = [rectangle]

    /// The id in `Defaults.snapMode`, or the Rectangle mode's when none is set.
    static var activeId: String {
        Defaults.snapMode.value ?? rectangle.id
    }

    /// The mode whose id is `activeId`. When no registered mode has that id, as with a configuration from a
    /// build that has more modes, this is the Rectangle mode and `isActiveIdRegistered` is false.
    static var active: SnapMode {
        mode(withId: activeId) ?? rectangle
    }

    static var isActiveIdRegistered: Bool {
        mode(withId: activeId) != nil
    }

    static func mode(withId id: String) -> SnapMode? {
        registered.first { $0.id == id }
    }

    /// When set, a drag snaps by the mode this makes of the active mode in place of the active mode: a
    /// mode that wraps it, to offer targets of its own or to hear of drags. The settings and `active` still
    /// show the active mode. It is called on mouse events, so it has to be cheap.
    static var decorator: ((SnapMode) -> SnapMode)?

    /// The mode a drag snaps by: the active mode, or what `decorator` makes of it.
    static var forDrags: SnapMode {
        decorator?(active) ?? active
    }
}
