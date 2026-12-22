/// SnapAreaModeSettings.swift

import SwiftUI

extension RectangleSnapMode: SnapModeSettingsProviding {
    /// Away from the edges a drag has no target, and there a learned position is offered.
    var offersLearnedPositionInDrags: Bool { true }

    func settingsSection() -> AnyView {
        AnyView(SnapAreaModeSections())
    }
}

/// The Rectangle mode's part of the Snap Areas pane: what each snap area does on a landscape and on a
/// portrait display, and where the areas start.
struct SnapAreaModeSections: View {
    @Environment(SnapAreaViewModel.self) private var viewModel

    private var landscapeHeaderTitle: String {
        viewModel.isPortraitConnected ? String(localized: "Landscape Snap Areas") : String(localized: "Snap Areas")
    }

    var body: some View {
        @Bindable var viewModel = viewModel
        Section {
            SnapAreaGridView(viewModel: viewModel, orientation: .landscape)
        } header: {
            Label(landscapeHeaderTitle, systemImage: "rectangle.inset.filled")
                .font(.headline)
        }
        // The group keeps the form's structure when a portrait display comes or goes.
        Group {
            if viewModel.isPortraitConnected {
                Section {
                    SnapAreaGridView(viewModel: viewModel, orientation: .portrait)
                } header: {
                    Label("Portrait Snap Areas", systemImage: "rectangle.portrait.inset.filled")
                        .font(.headline)
                }
            }
        }
        Section {
            Toggle("Snap before reaching screen edges", isOn: $viewModel.snapBeforeReachingEdges)
        }
        CornerSnapSection()
    }
}
