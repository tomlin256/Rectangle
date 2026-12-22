/// SnapModeCapabilities.swift

import SwiftUI

/// A snap mode whose snap positions the user can edit.
protocol SnapModeEditing: SnapMode {
    /// What the menu item and buttons that start editing are called.
    var editTitle: String { get }

    /// Opens the mode's editor.
    func beginEditing()
}

/// A snap mode in which the user can choose to drop a dragged window where it is.
protocol SnapModeDroppingFree: SnapMode {
    /// Whether the user has chosen that for a window released now. While true nothing else offers the window
    /// a target either. Asked on mouse events, so it has to be cheap.
    var dropsFree: Bool { get }
}

/// A snap mode that snaps from the areas along the screen's edges and corners. The settings that only those
/// areas read are shown in the Snap Areas pane while such a mode is active.
protocol SnapModeUsingSnapAreas: SnapMode {}

extension RectangleSnapMode: SnapModeUsingSnapAreas {}

/// A snap mode with settings of its own to show in the Snap Areas pane while it is the active mode.
protocol SnapModeSettingsProviding: SnapMode {
    func settingsSection() -> AnyView
}
