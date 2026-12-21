/// ZoneStore.swift

import Cocoa

extension Notification.Name {
    /// A display's zone layout was saved or reset.
    static let snapZoneLayoutsChanged = Notification.Name("snapZoneLayoutsChanged")
}

enum ZoneStoreError: Error, Equatable, CustomStringConvertible {
    /// The display gave no UUID, so there is no key to store its layout under.
    case noDisplayId
    case invalidLayout(ZoneLayoutError)

    var description: String {
        switch self {
        case .noDisplayId: return "the display has no UUID to store a zone layout under"
        case .invalidLayout(let error): return "the zone layout is not valid: \(error)"
        }
    }
}

/// Each display's zone layout, kept in `Defaults.snapZoneLayouts`.
final class ZoneStore {
    static let shared = ZoneStore()

    private let setting: JSONDefault<[String: ZoneLayout]>
    private let center: NotificationCenter
    private let report: (String) -> Void
    /// What has been reported, so that a problem read on every mouse event is reported once.
    private var reported = Set<String>()

    init(setting: JSONDefault<[String: ZoneLayout]> = Defaults.snapZoneLayouts,
         center: NotificationCenter = .default,
         report: @escaping (String) -> Void = { NSLog("%@", $0) }) {
        self.setting = setting
        self.center = center
        self.report = report
    }

    /// The UUID of the display `screen` is on, which stays the same across restarts and reconnections.
    static func displayId(of screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    /// What is wrong with the layout stored for `displayId`; nil when it is valid or there is none.
    func problem(forDisplay displayId: String) -> ZoneLayoutError? {
        guard let stored = setting.typedValue?[displayId] else { return nil }
        do {
            try stored.validate()
            return nil
        } catch {
            return error as? ZoneLayoutError
        }
    }

    func hasLayout(forDisplay displayId: String) -> Bool {
        setting.typedValue?[displayId] != nil
    }

    /// The layout stored for `displayId`. A display with none stored, or with no id, has
    /// `ZoneLayout.standard(isLandscape:)`. So has one whose stored layout is not valid: that is reported,
    /// naming the display and the fault, and the stored layout is left as it is.
    func layout(forDisplay displayId: String?, isLandscape: Bool) -> ZoneLayout {
        let standard = ZoneLayout.standard(isLandscape: isLandscape)
        guard let displayId else {
            reportOnce("Snap zones: a display has no UUID, so it uses the standard zone layout and cannot store its own.")
            return standard
        }
        guard let stored = setting.typedValue?[displayId] else { return standard }
        if let problem = problem(forDisplay: displayId) {
            reportOnce("Snap zones: the layout stored for display \(displayId) in snapZoneLayouts is not valid (\(problem)); "
                       + "the standard layout is used. Edit the zones and save, or reset them, to replace it.")
            return standard
        }
        return stored
    }

    func layout(for screen: NSScreen) -> ZoneLayout {
        layout(forDisplay: Self.displayId(of: screen), isLandscape: screen.frame.isLandscape)
    }

    /// Stores `layout` for `displayId` and posts `.snapZoneLayoutsChanged`. Throws, storing nothing, when
    /// `displayId` is nil or `layout` is not valid.
    func save(_ layout: ZoneLayout, forDisplay displayId: String?) throws {
        guard let displayId else { throw ZoneStoreError.noDisplayId }
        do {
            try layout.validate()
        } catch let error as ZoneLayoutError {
            throw ZoneStoreError.invalidLayout(error)
        }
        var layouts = setting.typedValue ?? [:]
        layouts[displayId] = layout
        setting.typedValue = layouts
        reported.removeAll()
        center.post(name: .snapZoneLayoutsChanged, object: displayId)
    }

    /// Forgets the layout of `displayId`, which then has the standard one, and posts
    /// `.snapZoneLayoutsChanged`. Does nothing for a display with none stored.
    func reset(forDisplay displayId: String) {
        guard var layouts = setting.typedValue, layouts.removeValue(forKey: displayId) != nil else { return }
        setting.typedValue = layouts
        reported.removeAll()
        center.post(name: .snapZoneLayoutsChanged, object: displayId)
    }

    private func reportOnce(_ message: String) {
        guard reported.insert(message).inserted else { return }
        report(message)
    }
}
