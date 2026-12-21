/// SnapModeCapabilities.swift

import SwiftUI

/// A snap mode whose snap positions the user can edit.
protocol SnapModeEditing: SnapMode {
    /// What the menu item and buttons that start editing are called.
    var editTitle: String { get }

    /// Opens the mode's editor.
    func beginEditing()
}

/// A snap mode with settings of its own to show in the Snap Areas pane while it is the active mode.
protocol SnapModeSettingsProviding: SnapMode {
    func settingsSection() -> AnyView
}
