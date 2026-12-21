/// PlacementObservation.swift

import Foundation

/// One window that came to rest, as a learning model is told of it: the application and what was on
/// screen, never a window title.
struct PlacementContext: Codable, Equatable {
    /// A window that was placed before this one, of any application.
    struct Placement: Codable, Equatable {
        var bundleId: String
        /// Where it came to rest; nil for nowhere.
        var position: SnapPosition.ID?
    }

    var bundleId: String
    /// Names the displays and how they are arranged.
    var arrangement: String
    /// The positions the application's other windows hold now.
    var siblings: [SnapPosition.ID] = []
    /// The last few placements across all applications, oldest first.
    var recent: [Placement] = []
    var time: Date
}

struct PlacementObservation: Codable, Equatable {
    enum Kind: String, Codable {
        /// The user put the window there, by a drag or a shortcut, or the application opened it there.
        case placedByHand
        /// A suggested position was accepted.
        case accepted
        /// A suggested position was declined.
        case declined
        /// The window was moved away just after it was placed automatically.
        case movedAway
    }

    var context: PlacementContext
    /// Every position the window could have gone to, in the order the snap mode lists them.
    var positions: [SnapPosition.ID]
    /// How much of the observation each position has, from 0 to 1; together at most 1. For `declined`
    /// and `movedAway` these are the positions that were turned down.
    var weights: [SnapPosition.ID: Double]
    var kind: Kind

    /// What the positions leave: the share of the observation that is at no position.
    var nowhere: Double {
        max(0, 1 - weights.values.reduce(0, +))
    }

    /// Whether the observation counts against its positions instead of for them.
    var isPenalty: Bool {
        kind == .declined || kind == .movedAway
    }

    /// The position with the most weight, when that is at least `least`; of equals, the first in `positions`.
    func restingPosition(least: Double = 0.5) -> SnapPosition.ID? {
        var best: (id: SnapPosition.ID, weight: Double)?
        for id in positions {
            guard let weight = weights[id], weight >= least, weight > (best?.weight ?? -1) else { continue }
            best = (id, weight)
        }
        return best?.id
    }
}

/// What a learning model expects of one position in one context.
struct Prediction: Equatable {
    let position: SnapPosition.ID
    /// From 0 to 1; over the positions asked about and nowhere, the probabilities add up to 1.
    let probability: Double
    /// How much the model has seen of the context, in observations. The same for every position.
    let evidence: Double
}

/// How a resting window is shared out among snap positions.
enum PlacementWeights {
    /// Two overlaps closer than this are equal.
    static let tolerance = 1e-9

    /// The area two rects share over the area they cover together: 1 for the same rect, 0 for rects apart.
    static func overlap(_ first: CGRect, _ second: CGRect) -> Double {
        let shared = first.intersection(second)
        guard !shared.isNull, shared.width > 0, shared.height > 0 else { return 0 }
        let sharedArea = Double(shared.width * shared.height)
        let covered = Double(first.width * first.height) + Double(second.width * second.height) - sharedArea
        return covered > 0 ? sharedArea / covered : 0
    }

    /// The weight of each position for a window at `frame`. The position that overlaps the window most
    /// has its overlap as its weight, and positions that overlap it equally share that; every other
    /// position has none. Positions overlap one another, as a half does the whole screen, so a window that
    /// fills one would otherwise count for all of them.
    static func weights(of frame: CGRect, among positions: [(id: SnapPosition.ID, frame: CGRect)]) -> [SnapPosition.ID: Double] {
        let overlaps = positions.map { (id: $0.id, overlap: overlap(frame, $0.frame)) }
        guard let most = overlaps.map(\.overlap).max(), most > 0 else { return [:] }
        let best = overlaps.filter { most - $0.overlap <= tolerance }
        var weights: [SnapPosition.ID: Double] = [:]
        for entry in best {
            weights[entry.id, default: 0] += most / Double(best.count)
        }
        return weights
    }
}
