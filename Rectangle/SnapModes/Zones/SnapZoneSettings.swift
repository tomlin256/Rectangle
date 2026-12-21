/// SnapZoneSettings.swift

import Cocoa

extension Defaults {
    /// The zone layout of each display that has one of its own, keyed by `ZoneStore.displayId(of:)`.
    /// Read and written through `ZoneStore`.
    static let snapZoneLayouts = JSONDefault<[String: ZoneLayout]>(key: "snapZoneLayouts")

    /// When on, holding `snapPeekModifiers` shows the snap positions of the active snap mode.
    static let snapPeek = BoolDefault(key: "snapPeek", defaultValue: true)

    /// The modifier keys that show the peek while held with no others, as the raw value of
    /// `NSEvent.ModifierFlags`, like `snapModifiers`. Unless set it is 786432, Control with Option.
    static let snapPeekModifiers = IntDefault(key: "snapPeekModifiers", defaultValue: 786432)

    /// How long, in seconds, the modifiers are held with no drag in progress before the peek shows.
    static let snapPeekHoldDelay = FloatDefault(key: "snapPeekHoldDelay", defaultValue: 0.3)
}
