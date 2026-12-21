/// AutoRectangleSettings.swift

import Foundation

/// How far Auto-Rectangle goes.
enum AutoRectangleSetting: Int, CaseIterable {
    /// Nothing is watched, learned or placed.
    case off = 0
    /// Where windows come to rest is learned, and nothing is placed.
    case learnOnly = 1
    /// A learned position is offered, and taken when accepted.
    case ask = 2
    /// A window is put at its learned position.
    case always = 3

    var learns: Bool { self != .off }
}

extension Defaults {
    /// How far Auto-Rectangle goes: the raw value of `AutoRectangleSetting`.
    static let autoRectangle = IntEnumDefault<AutoRectangleSetting>(key: "autoRectangle", defaultValue: .learnOnly)

    /// The id of the learning model in use, one of `LearningModels.registered`. Unset, it is decayed counts.
    static let autoRectangleLearningModel = StringDefault(key: "autoRectangleLearningModel")

    /// How many observations the observation log keeps.
    static let autoRectangleLogCapacity = IntDefault(key: "autoRectangleLogCapacity", defaultValue: 5000)

    /// How likely a position has to be, from 0 to 1, before a window is put there or it is offered.
    static let autoRectangleProbability = FloatDefault(key: "autoRectangleProbability", defaultValue: 0.7)

    /// How many observations of an application the learning model has to hold before a window of it is
    /// put anywhere or a position is offered.
    static let autoRectangleEvidence = FloatDefault(key: "autoRectangleEvidence", defaultValue: 5)
}

/// Auto-Rectangle's settings as they are read together.
struct AutoRectangleConfiguration: Equatable {
    var setting: AutoRectangleSetting = .learnOnly
    var modelId: String = DecayedCountModel.modelId
    var logCapacity: Int = ObservationLog.defaultCapacity
    var thresholds = ActingThresholds()

    static var stored: AutoRectangleConfiguration {
        AutoRectangleConfiguration(setting: Defaults.autoRectangle.value,
                                   modelId: Defaults.autoRectangleLearningModel.value ?? DecayedCountModel.modelId,
                                   logCapacity: Defaults.autoRectangleLogCapacity.value,
                                   thresholds: ActingThresholds(probability: Double(Defaults.autoRectangleProbability.value),
                                                                evidence: Double(Defaults.autoRectangleEvidence.value)))
    }
}
