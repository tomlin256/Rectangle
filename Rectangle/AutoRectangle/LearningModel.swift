/// LearningModel.swift

import Foundation

/// A way of turning observed placements into the probability of each position.
///
/// What observes windows and what places them know only this protocol, so a model is replaced without
/// either changing. A model is registered in `LearningModels.registered`.
protocol LearningModel: AnyObject {
    /// Stored in `autoRectangleLearningModel` and in the name of the model's state file; never changes
    /// once released.
    var id: String { get }

    func observe(_ observation: PlacementObservation)

    /// One prediction for each of `positions`, in their order.
    func predictions(for context: PlacementContext, among positions: [SnapPosition.ID]) -> [Prediction]

    /// Forgets everything learned about one application.
    func forget(bundleId: String)
    func forgetAll()

    /// Everything the model has learned, as JSON with a `version` at its top level.
    func encodedState() throws -> Data
}

enum LearningModelError: Error, Equatable, CustomStringConvertible {
    /// No registered model has this id.
    case unknownModel(id: String, known: [String])
    /// `name` was written by a build that is newer than this one.
    case newerVersion(name: String, found: Int, supported: Int)
    case unreadable(name: String, reason: String)

    var description: String {
        switch self {
        case .unknownModel(let id, let known):
            return "Auto-Rectangle: no learning model has the id \"\(id)\" that autoRectangleLearningModel names. "
                + "The models are: \(known.joined(separator: ", ")). Set autoRectangleLearningModel to one of them."
        case .newerVersion(let name, let found, let supported):
            return "Auto-Rectangle: \(name) has version \(found), and this build reads up to version \(supported). "
                + "It was written by a newer build and is left as it is: use that build, or move the file away to start again."
        case .unreadable(let name, let reason):
            return "Auto-Rectangle: \(name) cannot be read (\(reason)). It is left as it is: move the file away to start again."
        }
    }
}

/// JSON with a `version` at its top level, refused when the version is newer than the reader's.
enum VersionedJSON {
    private struct Header: Decodable {
        let version: Int
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    /// Decodes `data`, which `name` describes in an error. Throws `LearningModelError.newerVersion` for a
    /// version above `supported` without looking at the rest, and `.unreadable` for anything else that
    /// does not decode.
    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data, supported: Int, name: String) throws -> Value {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let header: Header
        do {
            header = try decoder.decode(Header.self, from: data)
        } catch {
            throw LearningModelError.unreadable(name: name, reason: "it has no version")
        }
        guard header.version <= supported else {
            throw LearningModelError.newerVersion(name: name, found: header.version, supported: supported)
        }
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw LearningModelError.unreadable(name: name, reason: String(describing: error))
        }
    }
}

/// A learning model as the registry knows it: its id, and how to make one.
struct LearningModelType {
    let id: String
    /// A model that has learned nothing.
    let make: () -> LearningModel
    /// A model with the state that `encodedState()` gave.
    let restore: (Data) throws -> LearningModel
}

/// The learning models this build has.
enum LearningModels {
    static let decayedCounts = LearningModelType(id: DecayedCountModel.modelId,
                                                 make: { DecayedCountModel() },
                                                 restore: { try DecayedCountModel(state: $0) })

    /// Every model. A model is added here before the app finishes launching.
    static var registered: [LearningModelType] = [decayedCounts]

    /// The model with `id` among `types`. Throws `LearningModelError.unknownModel`, which names the id
    /// and the ids there are, when there is none.
    static func type(withId id: String, among types: [LearningModelType] = registered) throws -> LearningModelType {
        guard let type = types.first(where: { $0.id == id }) else {
            throw LearningModelError.unknownModel(id: id, known: types.map(\.id))
        }
        return type
    }
}
