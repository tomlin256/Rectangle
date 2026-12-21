/// SnapZoneSettings.swift

import Cocoa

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
