/// ControlSettings.swift

import Foundation

/// These two stay out of `extraArray`: a configuration file that is imported, perhaps someone else's,
/// must not open this Mac's windows to an assistant.
extension Defaults {
    /// Whether AI assistants may list and move windows.
    static let assistantControl = BoolDefault(key: "assistantControl")

    /// Whether the windows an assistant lists carry their titles.
    static let assistantWindowTitles = BoolDefault(key: "assistantWindowTitles")
}
