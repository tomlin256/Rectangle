/// MenuBarSnapCorners.swift

import Cocoa

extension Defaults {
    /// When on, the top corner snap areas reach down past the menu bar by its height, so a drag released
    /// just below the menu bar reaches them.
    static let cornerSnapAreaBelowMenuBar = BoolDefault(key: "cornerSnapAreaBelowMenuBar", defaultValue: true)

    /// This fork's settings that export and import with the configuration file.
    static let extraArray: [Default] = [cornerSnapAreaBelowMenuBar, snapZoneLayouts, snapZoneModifiers,
                                        snapZoneKeyAction, snapPeek, snapPeekModifiers, snapPeekHoldDelay, autoRectangle, autoRectangleLearningModel,
                                        autoRectangleLogCapacity, autoRectangleProbability, autoRectangleEvidence,
                                        autoRectangleAskModifiers]

    /// Adds `extraArray` to `array`, once however often it is called. Called at launch before the
    /// configuration file is loaded.
    static func registerExtraDefaults() {
        let listed = Set(array.map(\.key))
        array.append(contentsOf: extraArray.filter { !listed.contains($0.key) })
    }
}

/// Top corner detection that measures from the bottom of the menu bar rather than the top of the screen.
/// It runs before `SnapEdgeDetection` and gives nil wherever upstream's detection applies unchanged.
enum MenuBarSnapCorners {

    /// How far the top of `visibleFrame` sits below the top of `screenFrame`: the menu bar, plus the
    /// notch on a display that has one. Zero when the menu bar is hidden or on another display.
    static func topInset(screenFrame: CGRect, visibleFrame: CGRect) -> CGFloat {
        max(0, screenFrame.maxY - visibleFrame.maxY)
    }

    /// `.tl` or `.tr` when `point` lies in a top corner area that starts `topInset` below the top of
    /// `frame`; nil otherwise, and always nil when `topInset` is not positive.
    static func topCorner(at point: CGPoint, frame: CGRect, topInset: CGFloat,
                          margins: NSEdgeInsets, cornerSize: CGFloat) -> Directional? {
        guard topInset > 0,
              point.x >= frame.minX, point.x <= frame.maxX,
              point.y >= frame.minY, point.y <= frame.maxY,
              point.y >= frame.maxY - topInset - margins.top - cornerSize else { return nil }
        if point.x < frame.minX + margins.left + cornerSize { return .tl }
        if point.x > frame.maxX - margins.right - cornerSize { return .tr }
        return nil
    }

    /// `topCorner` for `screen` with the live settings; nil when `cornerSnapAreaBelowMenuBar` is off.
    static func topCorner(at point: CGPoint, on screen: NSScreen, margins: NSEdgeInsets) -> Directional? {
        guard Defaults.cornerSnapAreaBelowMenuBar.enabled else { return nil }
        return topCorner(at: point, frame: screen.frame,
                         topInset: topInset(screenFrame: screen.frame, visibleFrame: screen.visibleFrame),
                         margins: margins, cornerSize: Defaults.cornerSnapAreaSize.cgFloat)
    }
}
