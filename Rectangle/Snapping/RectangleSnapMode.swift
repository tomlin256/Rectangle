/// RectangleSnapMode.swift

import SwiftUI

/// Snap areas at the screen's edges and corners, each set to a window action in the Snap Areas settings.
final class RectangleSnapMode: SnapMode {
    let id = "rectangle"

    var displayName: String { String(localized: "Snap Areas") }

    func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? {
        drag.manager.snapAreaContainingCursor(priorSnapArea: prior?.snapArea, at: cursor).map(SnapTarget.init)
    }

    func previewRect(for target: SnapTarget, window: Window, drag: SnapDrag) -> CGRect? {
        guard let snapArea = target.snapArea else { return nil }
        return drag.manager.getBoxRect(hotSpot: snapArea, currentWindow: window)
    }

    func settingsSection() -> AnyView {
        AnyView(SnapAreaModeSections())
    }
}
