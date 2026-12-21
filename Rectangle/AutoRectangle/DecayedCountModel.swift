/// DecayedCountModel.swift

import Foundation

/// Counts of where each application's windows came to rest, per display arrangement, in which an
/// observation counts for less with each one that follows it.
///
/// It reads the application and the arrangement of a context and nothing else of it.
final class DecayedCountModel: LearningModel {
    static let modelId = "decayed-counts"
    static let stateVersion = 1

    struct Parameters: Equatable {
        /// After this many further observations of an application in an arrangement, an observation
        /// counts for half.
        var halfLife: Double = 30
        /// What the positions asked about and nowhere count for together before anything is seen, shared
        /// equally among them, in observations.
        var prior: Double = 1.5
        /// How many observations' worth of a position's count a decline or a move away takes from it.
        var penalty: Double = 2
    }

    struct Counts: Codable, Equatable {
        var positions: [SnapPosition.ID: Double] = [:]
        var nowhere: Double = 0
    }

    struct State: Codable, Equatable {
        var version = DecayedCountModel.stateVersion
        /// By bundle identifier, then by display arrangement.
        var contexts: [String: [String: Counts]] = [:]
    }

    /// A count under this is dropped.
    static let negligible = 1e-6

    let id = DecayedCountModel.modelId
    var parameters: Parameters
    private(set) var state: State

    init(parameters: Parameters = Parameters()) {
        self.parameters = parameters
        state = State()
    }

    convenience init(state data: Data, parameters: Parameters = Parameters()) throws {
        self.init(parameters: parameters)
        state = try VersionedJSON.decode(State.self, from: data, supported: Self.stateVersion,
                                         name: "the state of the learning model \(Self.modelId)")
    }

    func encodedState() throws -> Data {
        try VersionedJSON.encoder().encode(state)
    }

    /// Fades what was counted before, then counts the observation: its weights for their positions and
    /// the rest for nowhere. A decline or a move away instead moves up to `penalty` times its weight of a
    /// position's count to nowhere, so the position becomes less likely and the evidence stays.
    func observe(_ observation: PlacementObservation) {
        let context = observation.context
        var counts = state.contexts[context.bundleId]?[context.arrangement] ?? Counts()
        let fade = parameters.halfLife > 0 ? pow(0.5, 1 / parameters.halfLife) : 0
        counts.nowhere *= fade
        counts.positions = counts.positions.mapValues { $0 * fade }.filter { $0.value >= Self.negligible }
        if observation.isPenalty {
            for (id, weight) in observation.weights {
                let moved = min(counts.positions[id] ?? 0, parameters.penalty * weight)
                guard moved > 0 else { continue }
                counts.positions[id, default: 0] -= moved
                counts.nowhere += moved
            }
        } else {
            for (id, weight) in observation.weights where weight > 0 {
                counts.positions[id, default: 0] += weight
            }
            counts.nowhere += observation.nowhere
        }
        state.contexts[context.bundleId, default: [:]][context.arrangement] = counts
    }

    /// The probability of a position is its count plus its share of the prior, over the counts of
    /// `positions` and nowhere plus the prior. A count for a position that is not asked about, as of a
    /// zone that has been edited away, plays no part. The evidence is the counts of `positions` and nowhere
    /// together.
    func predictions(for context: PlacementContext, among positions: [SnapPosition.ID]) -> [Prediction] {
        let counts = state.contexts[context.bundleId]?[context.arrangement] ?? Counts()
        let evidence = positions.reduce(counts.nowhere) { $0 + (counts.positions[$1] ?? 0) }
        let share = parameters.prior / Double(positions.count + 1)
        let total = evidence + parameters.prior
        return positions.map { id in
            let probability = total > 0 ? ((counts.positions[id] ?? 0) + share) / total : 0
            return Prediction(position: id, probability: probability, evidence: evidence)
        }
    }

    func forget(bundleId: String) {
        state.contexts.removeValue(forKey: bundleId)
    }

    func forgetAll() {
        state.contexts.removeAll()
    }
}
