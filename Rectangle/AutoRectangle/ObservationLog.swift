/// ObservationLog.swift

import Foundation

/// The newest observations, as the learning model saw them, oldest first. A model that is new to this Mac
/// learns from a replay of it, and two models are compared over it.
struct ObservationLog: Equatable {
    static let fileVersion = 1
    static let defaultCapacity = 5000

    private struct File: Codable {
        var version: Int
        var observations: [PlacementObservation]
    }

    /// How many observations are kept; at least 1.
    var capacity: Int {
        didSet {
            capacity = max(1, capacity)
            trim()
        }
    }
    private(set) var observations: [PlacementObservation]

    init(capacity: Int = ObservationLog.defaultCapacity, observations: [PlacementObservation] = []) {
        self.capacity = max(1, capacity)
        self.observations = observations
        trim()
    }

    /// The log that `encoded()` gave, cut to `capacity`.
    init(data: Data, capacity: Int = ObservationLog.defaultCapacity) throws {
        let file = try VersionedJSON.decode(File.self, from: data, supported: Self.fileVersion, name: "the observation log")
        self.init(capacity: capacity, observations: file.observations)
    }

    func encoded() throws -> Data {
        try VersionedJSON.encoder().encode(File(version: Self.fileVersion, observations: observations))
    }

    mutating func append(_ observation: PlacementObservation) {
        observations.append(observation)
        trim()
    }

    /// Removes the application's observations, and its placements from what the others saw before them.
    mutating func forget(bundleId: String) {
        observations.removeAll { $0.context.bundleId == bundleId }
        for index in observations.indices {
            observations[index].context.recent.removeAll { $0.bundleId == bundleId }
        }
    }

    mutating func forgetAll() {
        observations.removeAll()
    }

    private mutating func trim() {
        if observations.count > capacity {
            observations.removeFirst(observations.count - capacity)
        }
    }
}
