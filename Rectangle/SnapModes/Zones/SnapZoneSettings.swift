/// SnapZoneSettings.swift

import SwiftUI

extension Defaults {
    /// The zone layout of each display that has one of its own, keyed by `ZoneStore.displayId(of:)`.
    /// Read and written through `ZoneStore`.
    static let snapZoneLayouts = JSONDefault<[String: ZoneLayout]>(key: "snapZoneLayouts")

    /// The modifier keys that, held with no others while a window is dragged in the Zones mode, let it drop
    /// where it is, as the raw value of `NSEvent.ModifierFlags`, like `snapModifiers`. Unless set it is
    /// 131072, Shift. `noSkipModifiers` means no key does; a stored 0 reads as unset.
    static let snapZoneSkipModifiers = IntDefault(key: "snapZoneSkipModifiers", defaultValue: 131072)

    /// The value of `snapZoneSkipModifiers` for no key.
    static let noSkipModifiers = -1

    /// When on, holding `snapPeekModifiers` shows the snap positions of the active snap mode.
    static let snapPeek = BoolDefault(key: "snapPeek", defaultValue: true)

    /// The modifier keys that show the peek while held with no others, as the raw value of
    /// `NSEvent.ModifierFlags`, like `snapModifiers`. Unless set it is 786432, Control with Option.
    static let snapPeekModifiers = IntDefault(key: "snapPeekModifiers", defaultValue: 786432)

    /// How long, in seconds, the modifiers are held with no drag in progress before the peek shows.
    static let snapPeekHoldDelay = FloatDefault(key: "snapPeekHoldDelay", defaultValue: 0.3)
}

/// The key that drops a dragged window without snapping, for Zone mode's part of the Snap Areas pane.
@Observable
final class ZoneSkipSettingsModel {
    typealias Option = SnapPeekSettingsModel.ModifierOption

    /// The modifier sets offered after "None".
    static let offeredModifiers: [NSEvent.ModifierFlags] = [.shift, .control, .option, .command]

    /// `Defaults.snapZoneSkipModifiers`, with every value that means no key read as `Defaults.noSkipModifiers`.
    var modifiers: Int {
        didSet {
            guard oldValue != modifiers, !reloading else { return }
            Defaults.snapZoneSkipModifiers.value = modifiers
        }
    }

    /// "None", the offered modifier sets, and the stored one when it is none of them.
    var options: [Option] {
        var options = [Option(id: Defaults.noSkipModifiers, name: String(localized: "None"))]
        options += Self.offeredModifiers.map { Option(id: Int($0.rawValue), name: SnapPeekSettingsModel.name(of: $0)) }
        if !options.contains(where: { $0.id == modifiers }) {
            let custom = SnapPeekSettingsModel.name(of: NSEvent.ModifierFlags(rawValue: UInt(modifiers)))
            options.append(Option(id: modifiers, name: custom.isEmpty ? String(localized: "Custom") : custom))
        }
        return options
    }

    /// The name of the keys set, as the picker shows it; nil when no key is set.
    var keyName: String? {
        modifiers == Defaults.noSkipModifiers ? nil : options.first { $0.id == modifiers }?.name
    }

    @ObservationIgnored private var reloading = false
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private let center: NotificationCenter

    init(center: NotificationCenter = .default) {
        self.center = center
        modifiers = Self.stored
        observer = Notification.Name.configImported.onPost(center: center) { [weak self] _ in self?.syncDefaults() }
    }

    deinit {
        if let observer { center.removeObserver(observer) }
    }

    /// Re-reads the setting, as after an import.
    func syncDefaults() {
        reloading = true
        defer { reloading = false }
        modifiers = Self.stored
    }

    private static var stored: Int {
        let stored = Defaults.snapZoneSkipModifiers.value
        return stored > 0 ? stored : Defaults.noSkipModifiers
    }
}
