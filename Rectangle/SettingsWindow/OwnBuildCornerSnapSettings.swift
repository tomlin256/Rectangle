/// OwnBuildCornerSnapSettings.swift

#if OWN_BUILD
import SwiftUI

/// The Snap Areas pane's corner settings: `cornerSnapAreaBelowMenuBar` and `cornerSnapAreaSize`.
/// Both are read live by snapping, so a change applies to the next drag.
@Observable
final class OwnBuildCornerSnapSettingsModel {
    static let cornerSizeRange: ClosedRange<Float> = 5...200

    var belowMenuBar: Bool {
        didSet {
            guard oldValue != belowMenuBar else { return }
            Defaults.cornerSnapAreaBelowMenuBar.enabled = belowMenuBar
        }
    }

    /// Written clamped to `cornerSizeRange`; a value set outside it elsewhere reads as it is.
    var cornerSize: Float {
        didSet {
            guard oldValue != cornerSize, !reloading else { return }
            let clamped = min(max(cornerSize, Self.cornerSizeRange.lowerBound), Self.cornerSizeRange.upperBound)
            if clamped != cornerSize {
                cornerSize = clamped
                return
            }
            Defaults.cornerSnapAreaSize.value = cornerSize
        }
    }

    @ObservationIgnored private var reloading = false
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private let center: NotificationCenter

    init(center: NotificationCenter = .default) {
        self.center = center
        belowMenuBar = Defaults.cornerSnapAreaBelowMenuBar.enabled
        cornerSize = Defaults.cornerSnapAreaSize.value
        observer = Notification.Name.configImported.onPost(center: center) { [weak self] _ in
            self?.syncDefaults()
        }
    }

    deinit {
        if let observer { center.removeObserver(observer) }
    }

    /// Re-reads both settings, as after an import.
    func syncDefaults() {
        reloading = true
        defer { reloading = false }
        belowMenuBar = Defaults.cornerSnapAreaBelowMenuBar.enabled
        cornerSize = Defaults.cornerSnapAreaSize.value
    }
}

/// The section `SnapAreaSettingsView` shows for `OwnBuildCornerSnapSettingsModel`.
struct OwnBuildCornerSnapSection: View {
    @State private var model = OwnBuildCornerSnapSettingsModel()

    var body: some View {
        Section {
            Toggle("Top corners start below the menu bar", isOn: $model.belowMenuBar)
            Stepper(value: $model.cornerSize, in: OwnBuildCornerSnapSettingsModel.cornerSizeRange, step: 5) {
                Text("Corner snap area size: \(Int(model.cornerSize.rounded())) pt")
            }
        }
    }
}
#endif
