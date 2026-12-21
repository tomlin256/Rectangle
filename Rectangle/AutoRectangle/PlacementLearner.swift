/// PlacementLearner.swift

import Foundation

/// How well a learning model would have done over a log, had it been learning from it all along.
struct ReplayScore: Equatable {
    /// The observations in which a window was put at a position by hand.
    var placements = 0
    /// Of `placements`, those in which the model held the right position likelier than every other.
    var topHits = 0
    /// Of `placements`, those the model was sure enough of to act on.
    var acted = 0
    /// Of `acted`, those it was right about.
    var actedRight = 0
}

/// When a prediction is sure enough to act on.
struct ActingThresholds: Equatable {
    var probability: Double = 0.7
    var evidence: Double = 5

    /// The likeliest of `predictions` when it meets both thresholds; of equals, the first.
    func choice(among predictions: [Prediction]) -> Prediction? {
        guard let top = PlacementLearner.top(of: predictions),
              top.probability >= probability, top.evidence >= evidence else { return nil }
        return top
    }
}

/// The learning model in use and the log of what it was shown.
final class PlacementLearner {
    private(set) var model: LearningModel
    private(set) var log: ObservationLog
    private let types: [LearningModelType]

    /// The model with `modelId`: restored from `state` when there is one, else taught by a replay of `log`.
    /// Throws when no model in `types` has the id, or when `state` cannot be used.
    init(modelId: String, log: ObservationLog = ObservationLog(), state: Data? = nil,
         types: [LearningModelType] = LearningModels.registered) throws {
        self.types = types
        self.log = log
        let type = try LearningModels.type(withId: modelId, among: types)
        if let state {
            model = try type.restore(state)
        } else {
            model = Self.replay(log.observations, into: type.make())
        }
    }

    func record(_ observation: PlacementObservation) {
        model.observe(observation)
        log.append(observation)
    }

    func predictions(for context: PlacementContext, among positions: [SnapPosition.ID]) -> [Prediction] {
        model.predictions(for: context, among: positions)
    }

    func setLogCapacity(_ capacity: Int) {
        log.capacity = capacity
    }

    /// Takes `observations` as the log, cut to the log's capacity, and teaches the model afresh by a
    /// replay of it.
    func replaceLog(with observations: [PlacementObservation]) throws {
        let type = try LearningModels.type(withId: model.id, among: types)
        log = ObservationLog(capacity: log.capacity, observations: observations)
        model = Self.replay(log.observations, into: type.make())
    }

    func forget(bundleId: String) {
        model.forget(bundleId: bundleId)
        log.forget(bundleId: bundleId)
    }

    func forgetAll() {
        model.forgetAll()
        log.forgetAll()
    }

    /// Changes to the model with `id`, taught by a replay of the log. Throws, changing nothing, when no
    /// model has the id.
    func useModel(withId id: String) throws {
        guard id != model.id else { return }
        let type = try LearningModels.type(withId: id, among: types)
        model = Self.replay(log.observations, into: type.make())
    }

    @discardableResult
    static func replay(_ observations: [PlacementObservation], into model: LearningModel) -> LearningModel {
        observations.forEach(model.observe)
        return model
    }

    /// The prediction with the highest probability; of equals, the first.
    static func top(of predictions: [Prediction]) -> Prediction? {
        var top: Prediction?
        for prediction in predictions where prediction.probability > (top?.probability ?? -1) {
            top = prediction
        }
        return top
    }

    /// Shows `observations` to a new model of `type` in order, asking it about each window that was put at
    /// a position by hand before it is told where the window went.
    static func score(_ type: LearningModelType, over observations: [PlacementObservation],
                      thresholds: ActingThresholds = ActingThresholds()) -> ReplayScore {
        let model = type.make()
        var score = ReplayScore()
        for observation in observations {
            if observation.kind == .placedByHand, let rested = observation.restingPosition() {
                let predictions = model.predictions(for: observation.context, among: observation.positions)
                score.placements += 1
                if let most = predictions.map(\.probability).max(),
                   predictions.filter({ $0.probability == most }).map(\.position) == [rested] {
                    score.topHits += 1
                }
                if let choice = thresholds.choice(among: predictions) {
                    score.acted += 1
                    if choice.position == rested { score.actedRight += 1 }
                }
            }
            model.observe(observation)
        }
        return score
    }
}

/// The files Auto-Rectangle keeps: the observation log, and each learning model's state under its id.
struct LearningFiles {
    let directory: URL
    private let files: FileManager

    init(directory: URL, files: FileManager = .default) {
        self.directory = directory
        self.files = files
    }

    /// `Auto-Rectangle` in the app's folder in Application Support.
    static func standardDirectory(bundleId: String = Bundle.main.bundleIdentifier ?? "com.knollsoft.Rectangle",
                                  files: FileManager = .default) throws -> URL {
        try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent(bundleId, isDirectory: true)
            .appendingPathComponent("Auto-Rectangle", isDirectory: true)
    }

    var logURL: URL { directory.appendingPathComponent("observations.json") }

    func stateURL(modelId: String) -> URL {
        directory.appendingPathComponent("model-\(modelId).json")
    }

    /// The stored log, or an empty one when none is stored.
    func loadLog(capacity: Int = ObservationLog.defaultCapacity) throws -> ObservationLog {
        guard let data = try read(logURL) else { return ObservationLog(capacity: capacity) }
        return try ObservationLog(data: data, capacity: capacity)
    }

    /// The stored state of the model, or nil when none is stored.
    func loadState(modelId: String) throws -> Data? {
        try read(stateURL(modelId: modelId))
    }

    func save(_ learner: PlacementLearner) throws {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try learner.log.encoded().write(to: logURL, options: .atomic)
        try learner.model.encodedState().write(to: stateURL(modelId: learner.model.id), options: .atomic)
    }

    private func read(_ url: URL) throws -> Data? {
        guard files.fileExists(atPath: url.path) else { return nil }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw LearningModelError.unreadable(name: url.lastPathComponent, reason: error.localizedDescription)
        }
    }
}
