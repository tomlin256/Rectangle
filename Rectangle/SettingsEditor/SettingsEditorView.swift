/// SettingsEditorView.swift

#if OWN_BUILD
import AppKit
import SwiftUI

/// The one settings editor window, opened by the "Edit…" button on the General pane. It keeps its model for the
/// app's lifetime, so the restart note stays until Rectangle restarts.
final class SettingsEditorWindowController: NSWindowController {
    private static var shared: SettingsEditorWindowController?

    private let model: SettingsEditorModel

    static func show() {
        let controller = shared ?? SettingsEditorWindowController(model: SettingsEditorModel())
        shared = controller
        // Settings panes write `Defaults` without posting `.configImported`, so read them again on every open.
        controller.model.reload()
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    init(model: SettingsEditorModel) {
        self.model = model
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsEditorView(model: model)))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.title = "Rectangle Settings Editor"
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 900, height: 600))
        window.center()
        window.setFrameAutosaveName("OwnBuildSettingsEditor")
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError("SettingsEditorWindowController is made in code only")
    }
}

/// Every setting in one table: key, value (edited as text and applied on Return), default, whether it is set, and a
/// reset. Strings are verbatim: the editor is this fork's own and has no translations.
struct SettingsEditorView: View {
    @Bindable var model: SettingsEditorModel

    private static let keyTitle = "Key"
    private static let valueTitle = "Value"
    private static let defaultTitle = "Default"
    private static let setTitle = "Set"
    private static let resetTitle = "Reset"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField(text: $model.search, prompt: Text(verbatim: "Search keys")) { Text(verbatim: "Search") }
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
                Spacer()
                if model.restartNeeded {
                    Label {
                        Text(verbatim: "Restart Rectangle to apply launch-only settings")
                    } icon: {
                        Image(systemName: "arrow.clockwise.circle.fill")
                    }
                    .foregroundStyle(.orange)
                }
            }
            Text(verbatim: "Edit a value and press Return to apply it. Settings marked ⟳ take effect after a restart.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Table(model.visibleRows) {
                TableColumn(Self.keyTitle) { row in
                    HStack(spacing: 4) {
                        Text(verbatim: row.key).textSelection(.enabled)
                        if row.needsRestart {
                            Text(verbatim: "⟳").foregroundStyle(.orange).help(Text(verbatim: "Read only at launch"))
                        }
                    }
                    .help(Text(verbatim: row.kindName))
                }
                .width(min: 200, ideal: 280)
                TableColumn(Self.valueTitle) { row in
                    SettingValueField(row: row, error: model.errors[row.key]) { model.apply($0, to: row.key) }
                }
                .width(min: 160, ideal: 300)
                TableColumn(Self.defaultTitle) { row in
                    Text(verbatim: row.defaultValue).foregroundStyle(.secondary).textSelection(.enabled)
                }
                .width(min: 60, ideal: 120)
                TableColumn(Self.setTitle) { row in
                    Image(systemName: "checkmark").opacity(row.isSet ? 1 : 0)
                }
                .width(32)
                TableColumn(Self.resetTitle) { row in
                    Button { model.reset(row.key) } label: { Text(verbatim: Self.resetTitle) }
                        .disabled(!row.isSet)
                }
                .width(60)
            }
        }
        .padding()
        .frame(minWidth: 760, minHeight: 400)
    }
}

/// A row's value as editable text. Return applies it; a refused value stays, in red, with the reason as its help.
private struct SettingValueField: View {
    let row: SettingsEditorModel.Row
    let error: String?
    let apply: (String) -> Void

    @State private var text = ""

    var body: some View {
        TextField(text: $text) { Text(verbatim: row.key) }
            .labelsHidden()
            .textFieldStyle(.plain)
            .foregroundStyle(error == nil ? Color.primary : Color.red)
            .help(Text(verbatim: error ?? hint))
            .onSubmit { apply(text) }
            .onAppear { text = row.value }
            .onChange(of: row.value) { _, value in text = value }
    }

    private var hint: String {
        row.enumCases.isEmpty ? row.kindName : "\(row.kindName): \(row.enumCases)"
    }
}
#endif
