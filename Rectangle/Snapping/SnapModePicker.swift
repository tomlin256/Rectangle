/// SnapModePicker.swift

import SwiftUI

/// The choice of snap mode in the Snap Areas settings, backed by `Defaults.snapMode`.
@Observable
final class SnapModePickerModel {
    struct Option: Identifiable, Equatable {
        let id: String
        let name: String
    }

    /// The registered modes, followed by the stored id when no registered mode has it.
    private(set) var options: [Option]

    /// Writes `Defaults.snapMode` when it changes. A stored id that no registered mode has stays stored
    /// until another mode is picked.
    var selectedId: String {
        didSet {
            guard oldValue != selectedId, !reloading else { return }
            Defaults.snapMode.value = selectedId
            options = Self.currentOptions()
        }
    }

    /// With one mode there is nothing to choose.
    var isShown: Bool { options.count > 1 }

    @ObservationIgnored private var reloading = false
    @ObservationIgnored private var observer: NSObjectProtocol?

    init() {
        options = Self.currentOptions()
        selectedId = SnapModes.activeId
        observer = Notification.Name.configImported.onPost { [weak self] _ in
            self?.syncDefaults()
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Re-reads the stored mode and the registered modes, as after an import.
    func syncDefaults() {
        reloading = true
        defer { reloading = false }
        options = Self.currentOptions()
        selectedId = SnapModes.activeId
    }

    private static func currentOptions() -> [Option] {
        var options = SnapModes.registered.map { Option(id: $0.id, name: $0.displayName) }
        if !SnapModes.isActiveIdRegistered {
            let id = SnapModes.activeId
            options.append(Option(id: id, name: String(localized: "Unavailable: \(id)")))
        }
        return options
    }
}

/// The section of the Snap Areas settings that chooses the snap mode; empty when there is one mode.
struct SnapModeSection: View {
    @State private var model = SnapModePickerModel()

    var body: some View {
        if model.isShown {
            Section {
                Picker("Snap mode", selection: $model.selectedId) {
                    ForEach(model.options) { option in
                        Text(option.name).tag(option.id)
                    }
                }
            }
        }
    }
}
