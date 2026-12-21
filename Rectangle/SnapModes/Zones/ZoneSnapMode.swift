/// ZoneSnapMode.swift

import SwiftUI

/// Zones that tile each display: a window dragged over a zone fills it when released. While a window is
/// dragged, every zone of every display is shown in the peek. While `Defaults.snapZoneSkipModifiers` are
/// held the drag has no target, so the window drops where it is.
final class ZoneSnapMode: SnapMode, SnapPeekProviding, SnapModeEditing, SnapModeSettingsProviding {
    static let shared = ZoneSnapMode()

    /// A display as the mode needs it. `usableFrame` is what the zones tile.
    struct Display {
        let screen: NSScreen
        let frame: CGRect
        let usableFrame: CGRect
        let displayId: String?

        init(screen: NSScreen, frame: CGRect, usableFrame: CGRect, displayId: String?) {
            self.screen = screen
            self.frame = frame
            self.usableFrame = usableFrame
            self.displayId = displayId
        }

        init(_ screen: NSScreen) {
            self.init(screen: screen, frame: screen.frame, usableFrame: screen.adjustedVisibleFrame(),
                      displayId: ZoneStore.displayId(of: screen))
        }
    }

    struct Gap {
        let size: CGFloat
        let skipTop: Bool

        static var current: Gap {
            Gap(size: CGFloat(Defaults.gapSize.value), skipTop: Defaults.skipGapTopEdge.enabled)
        }
    }

    let id = "zones"
    var displayName: String { String(localized: "Zones") }

    private let store: ZoneStore
    private let displays: () -> [Display]
    private let gap: () -> Gap
    private let peek: () -> SnapPeekDragListening
    private let editor: () -> ZoneEditing
    private let modifiers: () -> NSEvent.ModifierFlags
    private let skipModifiers: () -> NSEvent.ModifierFlags
    private var dragging = false

    init(store: ZoneStore = .shared,
         displays: @escaping () -> [Display] = { NSScreen.screens.map(Display.init) },
         gap: @escaping () -> Gap = { .current },
         peek: @escaping () -> SnapPeekDragListening = { SnapPeekManager.shared },
         editor: @escaping () -> ZoneEditing = { ZoneEditor.shared },
         modifiers: @escaping () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags },
         skipModifiers: @escaping () -> NSEvent.ModifierFlags = { ZoneSnapMode.storedSkipModifiers }) {
        self.store = store
        self.displays = displays
        self.gap = gap
        self.peek = peek
        self.editor = editor
        self.modifiers = modifiers
        self.skipModifiers = skipModifiers
    }

    /// `Defaults.snapZoneSkipModifiers` as modifier keys; none for `Defaults.noSkipModifiers`.
    static var storedSkipModifiers: NSEvent.ModifierFlags {
        let stored = Defaults.snapZoneSkipModifiers.value
        return stored > 0 ? NSEvent.ModifierFlags(rawValue: UInt(stored)) : []
    }

    /// Whether the keys that let a window drop without snapping are held, with no other of Shift, Control,
    /// Option and Command. Never true when no such keys are set.
    var isSkipHeld: Bool {
        let skip = skipModifiers().intersection(SnapPeekTrigger.relevant)
        return !skip.isEmpty && modifiers().intersection(SnapPeekTrigger.relevant) == skip
    }

    var editTitle: String { String(localized: "Edit Zones…") }

    func beginEditing() {
        editor().begin()
    }

    func settingsSection() -> AnyView {
        AnyView(ZoneSettingsSection(mode: self))
    }

    func layout(of display: Display) -> ZoneLayout {
        store.layout(forDisplay: display.displayId, isLandscape: display.frame.isLandscape)
    }

    /// The frame of each zone of `display`, with the gaps between windows applied.
    func zoneFrames(of display: Display) -> [CGRect] {
        let gap = gap()
        return layout(of: display).frames(in: display.usableFrame, gap: gap.size, skipTopGap: gap.skipTop)
    }

    /// The display whose frame holds `point`, its far edges included.
    func display(at point: CGPoint) -> Display? {
        displays().first {
            point.x >= $0.frame.minX && point.x <= $0.frame.maxX && point.y >= $0.frame.minY && point.y <= $0.frame.maxY
        }
    }

    /// The display that is on `screen`.
    func display(showing screen: NSScreen) -> Display {
        displays().first { $0.screen == screen } ?? Display(screen)
    }

    func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? {
        guard !isSkipHeld, let display = display(at: cursor),
              let index = layout(of: display).zoneIndex(at: cursor, in: display.usableFrame) else { return nil }
        return SnapTarget(screen: display.screen, placement: .frame(zoneFrames(of: display)[index]))
    }

    /// The zones of `display`, numbered in the layout's order, each with its size in points.
    func peekContent(of display: Display) -> SnapPeekContent {
        SnapPeekContent(areas: zoneFrames(of: display).enumerated().map { index, frame in
            SnapPeekContent.Area(frame: frame, kind: .zone, title: "\(index + 1)",
                                 detail: SnapPeekContent.sizeText(frame.size))
        })
    }

    /// Every display's zones; nothing while a drag has no target because the skip keys are held.
    func peekContents(cursor: CGPoint, snapping: SnappingManager) -> [(screen: NSScreen, content: SnapPeekContent)] {
        if dragging, isSkipHeld { return [] }
        return displays().map { ($0.screen, peekContent(of: $0)) }
    }

    func dragBegan(_ drag: SnapDrag) {
        dragging = true
        peek().dragBegan(alwaysShow: true)
    }

    func dragEnded() {
        dragging = false
        peek().dragEnded()
    }
}

/// Zone mode's part of the Snap Areas pane: the way into the editor, and the key that drops a window
/// without snapping.
struct ZoneSettingsSection: View {
    let mode: ZoneSnapMode
    @State private var model = ZoneSkipSettingsModel()

    var body: some View {
        Section {
            Button(mode.editTitle) { mode.beginEditing() }
            Picker("Drop without snapping while held", selection: $model.modifiers) {
                ForEach(model.options) { option in
                    Text(option.name).tag(option.id)
                }
            }
        } footer: {
            Text(Self.footer(keyName: model.keyName))
        }
    }

    static func footer(keyName: String?) -> String {
        let zones = String(localized: "Each display has its own zones. Drag a window to see them, and release it over a zone to fill it.")
        guard let keyName else { return zones }
        return zones + " " + String(localized: "Hold \(keyName) as you drag to leave the window where you drop it.")
    }
}

extension SnapModes {
    /// Registers the modes this build has besides the Rectangle mode, once however often it is called.
    /// Called at launch.
    static func registerExtraModes() {
        if mode(withId: ZoneSnapMode.shared.id) == nil {
            registered.append(ZoneSnapMode.shared)
        }
    }
}
