/// SnapModePositions.swift

import Cocoa

/// One place a snap mode can put a window on a display.
struct SnapPosition: Equatable {
    typealias ID = String

    /// Names the position among the positions of its display. It is the same at every launch for as long
    /// as the position is the same place, and another id once the place has changed.
    let id: ID
    /// What the settings call the position.
    let name: String
    /// Where a window lands, in AppKit screen coordinates.
    let frame: CGRect
    /// The target that puts a window there.
    let target: SnapTarget

    /// A position called `name`, or by its id when no name is given.
    init(id: ID, name: String? = nil, frame: CGRect, target: SnapTarget) {
        self.id = id
        self.name = name ?? id
        self.frame = frame
        self.target = target
    }
}

/// A snap mode that can list every position it has on a display, not only the one under a cursor.
protocol SnapModePositions: SnapMode {
    /// The positions of `screen`, each id once, in an order that is the same from call to call.
    func positions(on screen: NSScreen) -> [SnapPosition]
}

extension CompoundSnapArea {
    /// Every action a drag in this area can snap to, whatever it snapped to before, with every short edge
    /// in use.
    var actions: [WindowAction] {
        let thirds: [WindowAction] = [.firstThird, .centerThird, .lastThird, .firstTwoThirds, .lastTwoThirds]
        switch self {
        case .leftTopBottomHalf: return [.leftHalf, .topHalf, .bottomHalf]
        case .rightTopBottomHalf: return [.rightHalf, .topHalf, .bottomHalf]
        case .thirds: return thirds
        case .portraitThirdsSide: return thirds + [.topHalf, .bottomHalf]
        case .halves: return [.leftHalf, .rightHalf]
        case .topSixths: return [.maximize, .topLeftSixth, .topCenterSixth, .topRightSixth]
        case .bottomSixths: return thirds + [.bottomLeftSixth, .bottomCenterSixth, .bottomRightSixth]
        case .fourths:
            return [.firstFourth, .secondFourth, .thirdFourth, .lastFourth, .firstThreeFourths, .centerHalf, .lastThreeFourths]
        case .portraitTopBottomHalves: return [.topHalf, .bottomHalf]
        case .topEighths:
            return [.maximize, .topLeftEighth, .topCenterLeftEighth, .topCenterRightEighth, .topRightEighth]
        case .bottomEighths:
            return thirds + [.bottomLeftEighth, .bottomCenterLeftEighth, .bottomCenterRightEighth, .bottomRightEighth]
        }
    }
}

/// The Rectangle mode's positions: where the actions of the configured snap areas put a window.
enum RectangleSnapPositions {
    /// The actions that `areas` can snap to, each once, with the first area that gives it. The areas are
    /// taken in the order of `Directional.cases`.
    static func actions(of areas: [Directional: SnapAreaConfig]) -> [(action: WindowAction, directional: Directional)] {
        var seen = Set<WindowAction>()
        var found: [(WindowAction, Directional)] = []
        for directional in Directional.cases {
            guard let config = areas[directional] else { continue }
            let actions = config.action.map { [$0] } ?? config.compound?.actions ?? []
            for action in actions where seen.insert(action).inserted {
                found.append((action, directional))
            }
        }
        return found
    }

    /// Where `action` puts a window on a display whose usable frame is `visibleFrame`, with the gaps
    /// between windows applied, in the coordinates of `visibleFrame`. Nil for an action that has no place
    /// of its own: one with no calculation, or whose result depends on the window it moves, as centering
    /// does.
    static func landingRect(of action: WindowAction, visibleFrame: CGRect) -> CGRect? {
        guard let calculation = WindowCalculationFactory.calculationsByAction[action] else { return nil }
        func landing(from windowRect: CGRect) -> CGRect? {
            let parameters = RectCalculationParameters(window: Window(id: nil, rect: windowRect),
                                                       visibleFrameOfScreen: visibleFrame, action: action, lastAction: nil)
            let result = calculation.calculateRect(parameters)
            guard !result.rect.isNull, !result.rect.isEmpty else { return nil }
            let gapsApplicable = action.gapsApplicable
            guard Defaults.gapSize.value > 0, gapsApplicable != .none else { return result.rect }
            return GapCalculation.applyGaps(result.rect, dimension: gapsApplicable,
                                            sharedEdges: result.subAction?.gapSharedEdge ?? action.gapSharedEdge,
                                            gapSize: Defaults.gapSize.value, skipTopGap: Defaults.skipGapTopEdge.enabled)
        }
        // Two windows that differ in place and size: an action with a place of its own puts both in it.
        let width = visibleFrame.width, height = visibleFrame.height
        let first = landing(from: CGRect(x: visibleFrame.minX + width * 0.25, y: visibleFrame.minY + height * 0.25,
                                         width: width * 0.5, height: height * 0.5))
        let second = landing(from: CGRect(x: visibleFrame.minX + width * 0.1, y: visibleFrame.minY + height * 0.45,
                                          width: width * 0.3, height: height * 0.35))
        return first == second ? first : nil
    }

    /// The positions of a display with these snap areas. A position's id is the name of its action, and
    /// its name the one the menu gives the action.
    static func positions(areas: [Directional: SnapAreaConfig], screen: NSScreen, visibleFrame: CGRect) -> [SnapPosition] {
        actions(of: areas).compactMap { action, directional in
            guard let frame = landingRect(of: action, visibleFrame: visibleFrame) else { return nil }
            return SnapPosition(id: action.name, name: action.displayName ?? action.name, frame: frame,
                                target: SnapTarget(screen: screen, placement: .action(action), previewOrigin: directional))
        }
    }
}

extension RectangleSnapMode: SnapModePositions {
    func positions(on screen: NSScreen) -> [SnapPosition] {
        let areas = screen.frame.isLandscape ? SnapAreaModel.instance.landscape : SnapAreaModel.instance.portrait
        return RectangleSnapPositions.positions(areas: areas, screen: screen, visibleFrame: screen.adjustedVisibleFrame())
    }
}

extension ZoneSnapMode: SnapModePositions {
    /// A zone's id is its rect in layout units, so a zone that is edited is another position and one that
    /// is left alone keeps its id, whatever happens to the zones round it.
    static func positionId(of zone: Zone) -> SnapPosition.ID {
        "zone:\(zone.minX),\(zone.minY),\(zone.maxX),\(zone.maxY)"
    }

    /// The zones of `display`, in the layout's order, named by the number the peek shows on each.
    func positions(of display: Display) -> [SnapPosition] {
        zip(layout(of: display).zones, zoneFrames(of: display)).enumerated().map { index, zone in
            SnapPosition(id: Self.positionId(of: zone.0), name: String(localized: "Zone \(index + 1)"), frame: zone.1,
                         target: SnapTarget(screen: display.screen, placement: .frame(zone.1)))
        }
    }

    func positions(on screen: NSScreen) -> [SnapPosition] {
        positions(of: display(showing: screen))
    }
}
