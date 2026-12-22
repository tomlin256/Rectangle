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

/// A snap mode with settings of its own. The Snap Areas pane shows them while it is the active mode, and
/// otherwise knows nothing of what a mode's settings are.
protocol SnapModeSettingsProviding: SnapMode {
    /// The mode's sections of the pane's form. The pane's `SnapAreaViewModel` is in their environment.
    func settingsSection() -> AnyView
}

/// A snap mode that Auto-Zones works in. In any other mode it learns, asks, offers and places nothing. The
/// mode shows Auto-Zones' settings among its own.
protocol SnapModeAutoPlacing: SnapMode {}
