/// AssistantControlSection.swift

import SwiftUI

/// The two switches for AI assistants, for the App Settings pane.
@Observable
final class AssistantControlSettingsModel {
    /// Written to `assistantControl` when it changes, and taken up at once.
    var allowsControl: Bool {
        didSet {
            guard oldValue != allowsControl, !reloading else { return }
            Defaults.assistantControl.enabled = allowsControl
            control.reload()
        }
    }

    var includesTitles: Bool {
        didSet {
            guard oldValue != includesTitles, !reloading else { return }
            Defaults.assistantWindowTitles.enabled = includesTitles
        }
    }

    var problem: String? { control.problem }

    private let control: AssistantControl
    @ObservationIgnored private let center: NotificationCenter
    @ObservationIgnored private var reloading = false
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(control: AssistantControl = .shared, center: NotificationCenter = .default) {
        self.control = control
        self.center = center
        allowsControl = Defaults.assistantControl.enabled
        includesTitles = Defaults.assistantWindowTitles.enabled
        observer = Notification.Name.configImported.onPost(center: center) { [weak self] _ in self?.syncDefaults() }
    }

    deinit {
        if let observer { center.removeObserver(observer) }
    }

    /// Re-reads both settings, as after the settings editor has changed one.
    func syncDefaults() {
        reloading = true
        defer { reloading = false }
        allowsControl = Defaults.assistantControl.enabled
        includesTitles = Defaults.assistantWindowTitles.enabled
    }
}

struct AssistantControlSection: View {
    @State private var model = AssistantControlSettingsModel()

    var body: some View {
        Section {
            Toggle("Allow AI assistants to control windows", isOn: $model.allowsControl)
            Toggle("Include window titles", isOn: $model.includesTitles)
                .disabled(!model.allowsControl)
            if let problem = model.problem {
                Text(problem).foregroundStyle(.red)
            }
        } footer: {
            Text("Lets any program you run, such as Claude Code or GitHub Copilot, list your windows and move them. What an assistant lists goes to the company that runs it, and a title can show a document's name or a message's subject.")
        }
    }
}
