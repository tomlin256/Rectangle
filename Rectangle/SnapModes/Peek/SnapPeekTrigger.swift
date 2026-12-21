/// SnapPeekTrigger.swift

import Cocoa

/// Decides when the peek is shown, from the events it is told of. It keeps no clock: it asks for a hold
/// to be timed and is told when that time is up.
///
/// The peek shows when the peek modifiers, and no others, have been held for the hold delay with no key or
/// mouse button pressed meanwhile, so a keyboard shortcut that uses the same modifiers never shows it. During
/// a window drag it shows as soon as the modifiers are held, or for the whole drag when the snap mode asks.
struct SnapPeekTrigger {
    struct Config: Equatable {
        var enabled: Bool
        var modifiers: NSEvent.ModifierFlags
    }

    enum Event: Equatable {
        case flags(NSEvent.ModifierFlags)
        case keyDown
        case mouseDown
        /// A window has started to move. With `alwaysShow` the peek stays up for the whole drag.
        case dragBegan(alwaysShow: Bool)
        case dragEnded
        /// The hold that `Effect.startHold` asked for with this token has lasted the hold delay.
        case holdElapsed(token: Int)
    }

    enum Effect: Equatable {
        case show
        case hide
        case startHold(token: Int)
        case cancelHold
    }

    /// The modifier keys that count; Caps Lock, Fn and the numeric pad flag do not.
    static let relevant: NSEvent.ModifierFlags = [.shift, .control, .option, .command]

    private(set) var isShown = false
    private var matched = false
    private var dragging = false
    private var showsForDrag = false
    private var pendingHold: Int?
    private var nextToken = 0
    /// Set when a key, a click or the end of a drag used up this press of the modifiers; cleared when
    /// every modifier key is up.
    private var spent = false

    mutating func handle(_ event: Event, config: Config) -> [Effect] {
        var effects: [Effect] = []
        switch event {
        case .flags(let flags):
            let matches = config.enabled && !config.modifiers.isEmpty
                && flags.intersection(Self.relevant) == config.modifiers.intersection(Self.relevant)
            if flags.intersection(Self.relevant).isEmpty { spent = false }
            guard matches != matched else { return [] }
            matched = matches
            if matches {
                if dragging {
                    show(&effects)
                } else if !spent {
                    nextToken += 1
                    pendingHold = nextToken
                    effects.append(.startHold(token: nextToken))
                }
            } else {
                cancelHold(&effects)
                if !(dragging && showsForDrag) { hide(&effects) }
            }
        case .keyDown, .mouseDown:
            guard !dragging else { return [] }
            if pendingHold != nil || isShown { spent = true }
            cancelHold(&effects)
            hide(&effects)
        case .dragBegan(let alwaysShow):
            dragging = true
            showsForDrag = alwaysShow
            cancelHold(&effects)
            if alwaysShow || matched { show(&effects) }
        case .dragEnded:
            guard dragging else { return [] }
            dragging = false
            showsForDrag = false
            if matched { spent = true }
            hide(&effects)
        case .holdElapsed(let token):
            guard token == pendingHold else { return [] }
            pendingHold = nil
            if matched, !dragging { show(&effects) }
        }
        return effects
    }

    private mutating func show(_ effects: inout [Effect]) {
        guard !isShown else { return }
        isShown = true
        effects.append(.show)
    }

    private mutating func hide(_ effects: inout [Effect]) {
        guard isShown else { return }
        isShown = false
        effects.append(.hide)
    }

    private mutating func cancelHold(_ effects: inout [Effect]) {
        guard pendingHold != nil else { return }
        pendingHold = nil
        effects.append(.cancelHold)
    }
}
