/// SnapModeSettings.swift

import SwiftUI

/// The peek's settings and the id of the active snap mode, for the Snap Areas pane.
@Observable
final class SnapPeekSettingsModel {
    struct ModifierOption: Identifiable, Equatable {
        let id: Int
        let name: String
    }

    static let holdDelayRange: ClosedRange<Float> = 0.1...2

    /// The modifier sets offered, as raw values of `NSEvent.ModifierFlags`.
    static let offeredModifiers: [NSEvent.ModifierFlags] = [
        [.control, .option], [.control], [.option], [.control, .shift], [.option, .shift],
        [.control, .option, .shift], [.control, .option, .command],
    ]

    static func name(of flags: NSEvent.ModifierFlags) -> String {
        var name = ""
        if flags.contains(.control) { name += "⌃" }
        if flags.contains(.option) { name += "⌥" }
        if flags.contains(.shift) { name += "⇧" }
        if flags.contains(.command) { name += "⌘" }
        return name
    }

    var enabled: Bool {
        didSet {
            guard oldValue != enabled, !reloading else { return }
            Defaults.snapPeek.enabled = enabled
        }
    }

    var modifiers: Int {
        didSet {
            guard oldValue != modifiers, !reloading else { return }
            Defaults.snapPeekModifiers.value = modifiers
        }
    }

    /// Written clamped to `holdDelayRange`; a value set outside it elsewhere reads as it is.
    var holdDelay: Float {
        didSet {
            guard oldValue != holdDelay, !reloading else { return }
            let clamped = min(max(holdDelay, Self.holdDelayRange.lowerBound), Self.holdDelayRange.upperBound)
            if clamped != holdDelay {
                holdDelay = clamped
                return
            }
            Defaults.snapPeekHoldDelay.value = holdDelay
        }
    }

    /// The id of the active snap mode, kept current as the settings change.
    private(set) var activeModeId: String

    /// The mode that runs for `activeModeId`: the Rectangle mode for an id no registered mode has.
    var activeMode: SnapMode { SnapModes.mode(withId: activeModeId) ?? SnapModes.rectangle }

    /// The active mode as the source of its own settings; nil when it has none.
    var settingsProvider: SnapModeSettingsProviding? { activeMode as? SnapModeSettingsProviding }

    /// The offered modifier sets, followed by the stored one when it is none of them.
    var modifierOptions: [ModifierOption] {
        var options = Self.offeredModifiers.map { ModifierOption(id: Int($0.rawValue), name: Self.name(of: $0)) }
        if !options.contains(where: { $0.id == modifiers }) {
            let custom = Self.name(of: NSEvent.ModifierFlags(rawValue: UInt(modifiers)))
            options.append(ModifierOption(id: modifiers, name: custom.isEmpty ? String(localized: "Custom") : custom))
        }
        return options
    }

    var holdDelayText: String { String(format: "%.1f", holdDelay) }

    @ObservationIgnored private var reloading = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let center: NotificationCenter

    init(center: NotificationCenter = .default) {
        self.center = center
        enabled = Defaults.snapPeek.enabled
        modifiers = Defaults.snapPeekModifiers.value
        holdDelay = Defaults.snapPeekHoldDelay.value
        activeModeId = SnapModes.activeId
        observers = [
            Notification.Name.configImported.onPost(center: center) { [weak self] _ in self?.syncDefaults() },
            // The mode picker writes the snap mode with no notice of its own.
            center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
                self?.syncActiveMode()
            },
        ]
    }

    deinit {
        for observer in observers { center.removeObserver(observer) }
    }

    /// Re-reads every setting, as after an import.
    func syncDefaults() {
        reloading = true
        defer { reloading = false }
        enabled = Defaults.snapPeek.enabled
        modifiers = Defaults.snapPeekModifiers.value
        holdDelay = Defaults.snapPeekHoldDelay.value
        syncActiveMode()
    }

    func syncActiveMode() {
        let id = SnapModes.activeId
        if id != activeModeId { activeModeId = id }
    }
}

/// What the Snap Areas pane shows below the mode picker: the active mode's own section, when it has one,
/// and the peek's settings.
struct SnapModeExtraSections: View {
    @State private var model = SnapPeekSettingsModel()

    var body: some View {
        if let provider = model.settingsProvider {
            provider.settingsSection()
        }
        Section {
            Toggle("Show snap positions while modifier keys are held", isOn: $model.enabled)
            Picker("Modifier keys", selection: $model.modifiers) {
                ForEach(model.modifierOptions) { option in
                    Text(option.name).tag(option.id)
                }
            }
            .disabled(!model.enabled)
            Stepper(value: $model.holdDelay, in: SnapPeekSettingsModel.holdDelayRange, step: 0.1) {
                Text("Hold for \(model.holdDelayText) s")
            }
            .disabled(!model.enabled)
        }
        .onChange(of: model.activeModeId) { _, _ in
            Notification.Name.snapAreaSettingsNeedsResize.post()
        }
        AutoRectangleSection(offersInDrags: model.settingsProvider?.offersLearnedPositionInDrags ?? false)
    }
}

/// The status menu's item that opens the active snap mode's editor. It is hidden in a mode with no editor.
final class SnapModeMenu: NSObject {
    static let shared = SnapModeMenu()

    let item = NSMenuItem(title: "", action: #selector(edit(_:)), keyEquivalent: "")
    private let activeMode: () -> SnapMode

    init(activeMode: @escaping () -> SnapMode = { SnapModes.active }) {
        self.activeMode = activeMode
        super.init()
        item.target = self
    }

    /// Puts the item into `menu` before `anchor`, or at the end, if it is not there yet, and sets its
    /// title and visibility for the active mode. Called each time the menu opens.
    func update(in menu: NSMenu, before anchor: NSMenuItem?) {
        if item.menu == nil {
            let index = anchor.map { menu.index(of: $0) } ?? -1
            menu.insertItem(item, at: index >= 0 ? index : menu.numberOfItems)
        }
        if let editing = activeMode() as? SnapModeEditing {
            item.title = editing.editTitle
            item.isHidden = false
            item.isEnabled = true
        } else {
            item.isHidden = true
        }
    }

    @objc func edit(_ sender: Any?) {
        (activeMode() as? SnapModeEditing)?.beginEditing()
    }
}
