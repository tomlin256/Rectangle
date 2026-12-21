/// AutoRectangleLearningTests.swift

import XCTest
@testable import Rectangle

/// An observation of `bundleId` in arrangement "A" among the positions "left" and "right".
private func observation(_ weights: [SnapPosition.ID: Double], bundleId: String = "com.example.editor",
                         arrangement: String = "A", positions: [SnapPosition.ID] = ["left", "right"],
                         kind: PlacementObservation.Kind = .placedByHand, at seconds: TimeInterval = 1000,
                         recent: [PlacementContext.Placement] = []) -> PlacementObservation {
    let context = PlacementContext(bundleId: bundleId, arrangement: arrangement, siblings: [], recent: recent,
                                   time: Date(timeIntervalSince1970: seconds))
    return PlacementObservation(context: context, positions: positions, weights: weights, kind: kind)
}

private func context(_ bundleId: String = "com.example.editor", arrangement: String = "A") -> PlacementContext {
    PlacementContext(bundleId: bundleId, arrangement: arrangement, time: Date(timeIntervalSince1970: 2000))
}

/// A model that is sure of the position it saw last for an application: nothing like decayed counts.
private final class LastSeenModel: LearningModel {
    static let type = LearningModelType(id: "last-seen", make: { LastSeenModel() }, restore: { _ in LastSeenModel() })

    let id = "last-seen"
    private(set) var last: [String: SnapPosition.ID] = [:]
    private(set) var seen: [String: Double] = [:]

    func observe(_ observation: PlacementObservation) {
        seen[observation.context.bundleId, default: 0] += 1
        if !observation.isPenalty, let rested = observation.restingPosition() {
            last[observation.context.bundleId] = rested
        }
    }

    func predictions(for context: PlacementContext, among positions: [SnapPosition.ID]) -> [Prediction] {
        positions.map {
            Prediction(position: $0, probability: last[context.bundleId] == $0 ? 1 : 0, evidence: seen[context.bundleId] ?? 0)
        }
    }

    func forget(bundleId: String) {
        last.removeValue(forKey: bundleId)
        seen.removeValue(forKey: bundleId)
    }

    func forgetAll() {
        last.removeAll()
        seen.removeAll()
    }

    func encodedState() throws -> Data { Data("{\"version\":1}".utf8) }
}

final class PlacementWeightsTests: XCTestCase {

    private let left = CGRect(x: 0, y: 0, width: 50, height: 100)
    private let right = CGRect(x: 50, y: 0, width: 50, height: 100)

    func testOverlapIsSharedAreaOverCoveredArea() {
        XCTAssertEqual(PlacementWeights.overlap(left, left), 1)
        XCTAssertEqual(PlacementWeights.overlap(left, right), 0, "rects that only touch")
        XCTAssertEqual(PlacementWeights.overlap(left, CGRect(x: 500, y: 500, width: 10, height: 10)), 0)
        XCTAssertEqual(PlacementWeights.overlap(CGRect(x: 0, y: 0, width: 100, height: 100),
                                                CGRect(x: 50, y: 0, width: 100, height: 100)), 1.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(PlacementWeights.overlap(left, .zero), 0)
    }

    func testTheBestOverlapTakesItsOverlapAndTheRestIsNowhere() {
        let positions = [(id: "left", frame: left), (id: "right", frame: right)]
        XCTAssertEqual(PlacementWeights.weights(of: left, among: positions), ["left": 1])
        let narrower = PlacementWeights.weights(of: CGRect(x: 0, y: 0, width: 45, height: 100), among: positions)
        XCTAssertEqual(narrower.keys.sorted(), ["left"])
        XCTAssertEqual(narrower["left"] ?? 0, 0.9, accuracy: 1e-12)
        XCTAssertEqual(PlacementWeights.weights(of: CGRect(x: 300, y: 0, width: 45, height: 100), among: positions), [:])
        XCTAssertEqual(PlacementWeights.weights(of: left, among: []), [:])
    }

    func testEqualBestsShare() {
        let positions = [(id: "left", frame: left), (id: "right", frame: right)]
        let astride = PlacementWeights.weights(of: CGRect(x: 25, y: 0, width: 50, height: 100), among: positions)
        XCTAssertEqual(astride["left"] ?? 0, 1.0 / 6, accuracy: 1e-12)
        XCTAssertEqual(astride["right"] ?? 0, 1.0 / 6, accuracy: 1e-12)
        let seen = observation(astride)
        XCTAssertEqual(seen.nowhere, 2.0 / 3, accuracy: 1e-12)
        XCTAssertNil(seen.restingPosition(), "a window astride two positions rests at neither")
    }

    /// The Rectangle mode's positions overlap one another. A window that fills one counts for that one.
    func testAWindowOnAHalfCountsForTheHalfAloneAmongOverlappingPositions() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let savedGap = Defaults.gapSize.value
        Defaults.gapSize.value = 0
        defer { Defaults.gapSize.value = savedGap }
        let visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 870)
        let positions = RectangleSnapPositions.positions(areas: SnapAreaModel.defaultLandscape, screen: screen,
                                                         visibleFrame: visibleFrame).map { (id: $0.id, frame: $0.frame) }
        let leftHalf = CGRect(x: 0, y: 0, width: 720, height: 870)
        XCTAssertGreaterThan(PlacementWeights.overlap(leftHalf, visibleFrame), 0.4, "the half overlaps the whole")
        XCTAssertEqual(PlacementWeights.weights(of: leftHalf, among: positions), ["leftHalf": 1])
        XCTAssertEqual(PlacementWeights.weights(of: visibleFrame, among: positions), ["maximize": 1])

        // Six windows on the left half are enough to act on, with fourteen positions to choose from.
        let model = DecayedCountModel()
        let ids = positions.map(\.id)
        for _ in 0..<6 {
            model.observe(observation(PlacementWeights.weights(of: leftHalf, among: positions), positions: ids))
        }
        let choice = ActingThresholds().choice(among: model.predictions(for: context(), among: ids))
        XCTAssertEqual(choice?.position, "leftHalf")
    }

    func testRestingPosition() {
        XCTAssertEqual(observation(["left": 0.9]).restingPosition(), "left")
        XCTAssertNil(observation(["left": 0.4]).restingPosition())
        XCTAssertEqual(observation(["left": 0.4]).restingPosition(least: 0.3), "left")
        XCTAssertEqual(observation(["left": 0.5, "right": 0.5]).restingPosition(), "left", "of equals, the first listed")
        XCTAssertNil(observation([:]).restingPosition())
        XCTAssertNil(observation(["gone": 1]).restingPosition(), "a position that is not listed")
    }
}

final class DecayedCountModelTests: XCTestCase {

    private func model(halfLife: Double = .infinity, prior: Double = 1.5, penalty: Double = 2) -> DecayedCountModel {
        DecayedCountModel(parameters: .init(halfLife: halfLife, prior: prior, penalty: penalty))
    }

    private func probabilities(_ model: DecayedCountModel, _ positions: [SnapPosition.ID] = ["left", "right"]) -> [Double] {
        model.predictions(for: context(), among: positions).map(\.probability)
    }

    func testWithNothingSeenEveryPositionAndNowhereAreEquallyLikely() {
        let predictions = model().predictions(for: context(), among: ["a", "b", "c"])
        XCTAssertEqual(predictions.map(\.position), ["a", "b", "c"])
        XCTAssertEqual(predictions.map(\.probability), [0.25, 0.25, 0.25])
        XCTAssertEqual(predictions.map(\.evidence), [0, 0, 0])
        XCTAssertNil(ActingThresholds().choice(among: predictions))
        XCTAssertTrue(model().predictions(for: context(), among: []).isEmpty)
    }

    func testAFixedSequenceGivesExactProbabilities() {
        // With a half-life of one observation, each observation halves what was counted before it.
        let model = model(halfLife: 1)
        model.observe(observation(["left": 1]))
        model.observe(observation(["left": 1]))
        model.observe(observation(["right": 1]))
        let counts = model.state.contexts["com.example.editor"]?["A"]
        XCTAssertEqual(counts, DecayedCountModel.Counts(positions: ["left": 0.75, "right": 1], nowhere: 0))
        let predictions = model.predictions(for: context(), among: ["left", "right"])
        XCTAssertEqual(predictions.map(\.probability), [1.25 / 3.25, 1.5 / 3.25])
        XCTAssertEqual(predictions.map(\.evidence), [1.75, 1.75])
    }

    func testSoftWeightsCountInPartAndTheRestForNowhere() {
        let model = model()
        model.observe(observation(["left": 0.75]))
        model.observe(observation([:]))
        XCTAssertEqual(model.state.contexts["com.example.editor"]?["A"],
                       DecayedCountModel.Counts(positions: ["left": 0.75], nowhere: 1.25))
        // (0.75 + 0.5) / (2 + 1.5), with the prior shared among two positions and nowhere.
        XCTAssertEqual(probabilities(model), [1.25 / 3.5, 0.5 / 3.5])
        XCTAssertEqual(model.predictions(for: context(), among: ["left", "right"]).first?.evidence, 2)
    }

    func testAnObservationCountsForHalfAfterItsHalfLife() throws {
        let model = model(halfLife: 30)
        model.observe(observation(["left": 1]))
        for _ in 0..<30 { model.observe(observation(["right": 1])) }
        let counts = try XCTUnwrap(model.state.contexts["com.example.editor"]?["A"])
        XCTAssertEqual(counts.positions["left"] ?? 0, 0.5, accuracy: 1e-12)
    }

    func testAChangedHabitWins() {
        let model = model(halfLife: 30)
        for _ in 0..<20 { model.observe(observation(["left": 1])) }
        XCTAssertEqual(ActingThresholds().choice(among: model.predictions(for: context(), among: ["left", "right"]))?.position, "left")
        for _ in 0..<20 { model.observe(observation(["right": 1])) }
        let predictions = model.predictions(for: context(), among: ["left", "right"])
        XCTAssertEqual(PlacementLearner.top(of: predictions)?.position, "right")
        for _ in 0..<30 { model.observe(observation(["right": 1])) }
        XCTAssertEqual(ActingThresholds().choice(among: model.predictions(for: context(), among: ["left", "right"]))?.position, "right")
    }

    func testAFadedCountIsDropped() throws {
        let model = model(halfLife: 1)
        model.observe(observation(["left": 1]))
        for _ in 0..<25 { model.observe(observation(["right": 1])) }
        let counts = try XCTUnwrap(model.state.contexts["com.example.editor"]?["A"])
        XCTAssertNil(counts.positions["left"])
    }

    func testContextsAreKeptApartByApplicationAndArrangement() {
        let model = model()
        for _ in 0..<6 { model.observe(observation(["left": 1])) }
        XCTAssertEqual(model.predictions(for: context(), among: ["left", "right"]).first?.evidence, 6)
        XCTAssertEqual(model.predictions(for: context("com.example.other"), among: ["left", "right"]).map(\.evidence), [0, 0])
        XCTAssertEqual(model.predictions(for: context(arrangement: "B"), among: ["left", "right"]).map(\.evidence), [0, 0])
    }

    func testACountForAPositionThatIsNotAskedAboutPlaysNoPart() {
        let model = model()
        for _ in 0..<6 { model.observe(observation(["zone:old": 1], positions: ["zone:old"])) }
        let predictions = model.predictions(for: context(), among: ["zone:new"])
        XCTAssertEqual(predictions.map(\.evidence), [0])
        XCTAssertEqual(predictions.map(\.probability), [0.5])
        XCTAssertNil(ActingThresholds().choice(among: predictions))
    }

    func testADeclineOrAMoveAwayCountsAgainstThePosition() {
        for kind in [PlacementObservation.Kind.declined, .movedAway] {
            let model = model()
            for _ in 0..<6 { model.observe(observation(["left": 1])) }
            XCTAssertEqual(probabilities(model), [6.5 / 7.5, 0.5 / 7.5])
            XCTAssertNotNil(ActingThresholds().choice(among: model.predictions(for: context(), among: ["left", "right"])))

            model.observe(observation(["left": 1], kind: kind))
            XCTAssertEqual(model.state.contexts["com.example.editor"]?["A"],
                           DecayedCountModel.Counts(positions: ["left": 4], nowhere: 2), "\(kind)")
            XCTAssertEqual(probabilities(model), [4.5 / 7.5, 0.5 / 7.5])
            XCTAssertEqual(model.predictions(for: context(), among: ["left", "right"]).first?.evidence, 6, "the evidence stays")
            XCTAssertNil(ActingThresholds().choice(among: model.predictions(for: context(), among: ["left", "right"])))

            // No more is taken than was counted, and nothing from a position with no count.
            model.observe(observation(["left": 1], kind: kind))
            model.observe(observation(["left": 1], kind: kind))
            model.observe(observation(["right": 1], kind: kind))
            XCTAssertEqual(model.state.contexts["com.example.editor"]?["A"],
                           DecayedCountModel.Counts(positions: [:], nowhere: 6))
        }
    }

    func testForget() {
        let model = model()
        model.observe(observation(["left": 1]))
        model.observe(observation(["left": 1], bundleId: "com.example.other"))
        model.forget(bundleId: "com.example.editor")
        XCTAssertEqual(Array(model.state.contexts.keys), ["com.example.other"])
        model.forgetAll()
        XCTAssertTrue(model.state.contexts.isEmpty)
    }

    func testStateRoundTripsThroughJSON() throws {
        let model = model(halfLife: 7)
        for index in 0..<40 {
            model.observe(observation([index % 3 == 0 ? "right" : "left": 0.1 + Double(index % 9) / 10],
                                      bundleId: index % 5 == 0 ? "com.example.other" : "com.example.editor",
                                      arrangement: index % 4 == 0 ? "B" : "A"))
        }
        let restored = try DecayedCountModel(state: model.encodedState(), parameters: model.parameters)
        XCTAssertEqual(restored.state, model.state)
        XCTAssertEqual(restored.predictions(for: context(), among: ["left", "right"]),
                       model.predictions(for: context(), among: ["left", "right"]))
        XCTAssertEqual(restored.state.version, 1)
    }

    func testStateOfANewerVersionIsRefused() {
        XCTAssertThrowsError(try DecayedCountModel(state: Data("{\"version\":2,\"contexts\":{},\"more\":1}".utf8))) { error in
            XCTAssertEqual(error as? LearningModelError,
                           .newerVersion(name: "the state of the learning model decayed-counts", found: 2, supported: 1))
            XCTAssertTrue(String(describing: error).contains("version 2"))
            XCTAssertTrue(String(describing: error).contains("up to version 1"))
        }
        for text in ["", "{}", "[1]", "{\"version\":1}", "{\"version\":1,\"contexts\":3}"] {
            XCTAssertThrowsError(try DecayedCountModel(state: Data(text.utf8)), text) { error in
                guard case .unreadable(let name, _)? = error as? LearningModelError else {
                    return XCTFail("\(text): \(error)")
                }
                XCTAssertEqual(name, "the state of the learning model decayed-counts")
            }
        }
    }
}

final class ObservationLogTests: XCTestCase {

    func testKeepsTheNewest() {
        var log = ObservationLog(capacity: 3)
        for second in 1...5 { log.append(observation(["left": 1], at: TimeInterval(second))) }
        XCTAssertEqual(log.observations.map { $0.context.time.timeIntervalSince1970 }, [3, 4, 5])
        log.capacity = 2
        XCTAssertEqual(log.observations.map { $0.context.time.timeIntervalSince1970 }, [4, 5])
        log.capacity = 0
        XCTAssertEqual(log.capacity, 1)
        XCTAssertEqual(log.observations.count, 1)
        XCTAssertEqual(ObservationLog(capacity: 2, observations: log.observations + log.observations + log.observations).observations.count, 2)
        XCTAssertEqual(ObservationLog().capacity, 5000)
    }

    func testForgettingAnApplicationRemovesItFromWhatOthersSawToo() throws {
        let editor = PlacementContext.Placement(bundleId: "com.example.editor", position: "left")
        let other = PlacementContext.Placement(bundleId: "com.example.other", position: nil)
        var log = ObservationLog()
        log.append(observation(["left": 1], at: 1))
        log.append(observation(["right": 1], bundleId: "com.example.other", at: 2, recent: [editor, other, editor]))
        log.append(observation(["left": 1], at: 3))
        log.forget(bundleId: "com.example.editor")
        XCTAssertEqual(log.observations.map(\.context.bundleId), ["com.example.other"])
        XCTAssertEqual(log.observations.first?.context.recent, [other])
        XCTAssertFalse(String(decoding: try log.encoded(), as: UTF8.self).contains("com.example.editor"))
        log.forgetAll()
        XCTAssertTrue(log.observations.isEmpty)
    }

    func testRoundTripsThroughJSON() throws {
        var log = ObservationLog()
        let recent = [PlacementContext.Placement(bundleId: "com.example.other", position: nil)]
        log.append(observation(["left": 0.875], at: 1234.5, recent: recent))
        log.append(observation(["right": 1], kind: .declined, at: 1235.25))
        var context = log.observations[0].context
        context.siblings = ["right"]
        log.append(PlacementObservation(context: context, positions: ["left", "right"], weights: [:], kind: .movedAway))
        let data = try log.encoded()
        XCTAssertEqual(try ObservationLog(data: data), log)
        XCTAssertEqual(try ObservationLog(data: data, capacity: 1).observations, [log.observations[2]])
        XCTAssertTrue(String(decoding: data, as: UTF8.self).hasPrefix("{\"observations\":["))
        XCTAssertTrue(String(decoding: data, as: UTF8.self).hasSuffix(",\"version\":1}"))
    }

    func testALogOfANewerVersionIsRefused() {
        XCTAssertThrowsError(try ObservationLog(data: Data("{\"version\":9,\"observations\":[]}".utf8))) { error in
            XCTAssertEqual(error as? LearningModelError, .newerVersion(name: "the observation log", found: 9, supported: 1))
        }
        XCTAssertThrowsError(try ObservationLog(data: Data("not json".utf8))) { error in
            guard case .unreadable? = error as? LearningModelError else { return XCTFail("\(error)") }
        }
    }
}

final class PlacementLearnerTests: XCTestCase {

    private let types = [LearningModels.decayedCounts, LastSeenModel.type]

    /// Placements of two applications, some at a position, some astride, some turned down.
    private var mixed: [PlacementObservation] {
        (0..<60).map { index in
            let bundleId = index % 4 == 0 ? "com.example.other" : "com.example.editor"
            let kind: PlacementObservation.Kind = index % 11 == 0 ? .declined : (index % 13 == 0 ? .movedAway : .placedByHand)
            let weight = index % 7 == 0 ? 0.3 : 1.0
            return observation([index % 3 == 0 ? "right" : "left": weight], bundleId: bundleId, kind: kind, at: TimeInterval(index))
        }
    }

    func testTheRegistryHasDecayedCounts() throws {
        XCTAssertEqual(LearningModels.registered.map(\.id), ["decayed-counts"])
        XCTAssertEqual(try LearningModels.type(withId: "decayed-counts").make().id, "decayed-counts")
    }

    func testAnUnknownModelIdFailsNamingItAndTheModelsThereAre() throws {
        XCTAssertThrowsError(try PlacementLearner(modelId: "bayes", types: types)) { error in
            XCTAssertEqual(error as? LearningModelError, .unknownModel(id: "bayes", known: ["decayed-counts", "last-seen"]))
            let text = String(describing: error)
            XCTAssertTrue(text.contains("\"bayes\""), text)
            XCTAssertTrue(text.contains("decayed-counts, last-seen"), text)
            XCTAssertTrue(text.contains("autoRectangleLearningModel"), text)
        }
        let learner = try PlacementLearner(modelId: "decayed-counts", types: types)
        learner.record(observation(["left": 1]))
        XCTAssertThrowsError(try learner.useModel(withId: "bayes"))
        XCTAssertEqual(learner.model.id, "decayed-counts", "the model in use stays")
        XCTAssertEqual(learner.log.observations.count, 1)
    }

    func testRecordingTeachesTheModelAndFillsTheLog() throws {
        let learner = try PlacementLearner(modelId: "decayed-counts", types: types)
        for _ in 0..<6 { learner.record(observation(["left": 1])) }
        XCTAssertEqual(learner.log.observations.count, 6)
        let predictions = learner.predictions(for: context(), among: ["left", "right"])
        XCTAssertEqual(ActingThresholds().choice(among: predictions)?.position, "left")
    }

    func testAReplayOfTheLogRebuildsTheStateTheLiveModelHad() throws {
        let live = try PlacementLearner(modelId: "decayed-counts", types: types)
        mixed.forEach(live.record)
        let liveState = try XCTUnwrap(live.model as? DecayedCountModel).state

        let replayed = try PlacementLearner(modelId: "decayed-counts", log: live.log, types: types)
        XCTAssertEqual(try XCTUnwrap(replayed.model as? DecayedCountModel).state, liveState)

        let restored = try PlacementLearner(modelId: "decayed-counts", log: live.log, state: live.model.encodedState(), types: types)
        XCTAssertEqual(try XCTUnwrap(restored.model as? DecayedCountModel).state, liveState)

        XCTAssertThrowsError(try PlacementLearner(modelId: "decayed-counts", log: live.log,
                                                  state: Data("{\"version\":5}".utf8), types: types)) { error in
            guard case .newerVersion? = error as? LearningModelError else { return XCTFail("\(error)") }
        }
    }

    func testASecondModelRegistersReplaysAndPredictsThroughTheSameProtocol() throws {
        let learner = try PlacementLearner(modelId: "decayed-counts", types: types)
        for _ in 0..<6 { learner.record(observation(["left": 1])) }
        learner.record(observation(["right": 1]))
        XCTAssertEqual(PlacementLearner.top(of: learner.predictions(for: context(), among: ["left", "right"]))?.position, "left")

        try learner.useModel(withId: "last-seen")
        XCTAssertEqual(learner.model.id, "last-seen")
        let predictions = learner.predictions(for: context(), among: ["left", "right"])
        XCTAssertEqual(predictions, [Prediction(position: "left", probability: 0, evidence: 7),
                                     Prediction(position: "right", probability: 1, evidence: 7)], "taught by the replay")
        XCTAssertEqual(ActingThresholds().choice(among: predictions)?.position, "right")

        learner.record(observation(["left": 1]))
        XCTAssertEqual(PlacementLearner.top(of: learner.predictions(for: context(), among: ["left", "right"]))?.position, "left")

        try learner.useModel(withId: "decayed-counts")
        XCTAssertEqual(learner.predictions(for: context(), among: ["left", "right"]).first?.evidence ?? 0, 8, accuracy: 0.8)

        let started = try PlacementLearner(modelId: "last-seen", log: learner.log, types: types)
        XCTAssertEqual(PlacementLearner.top(of: started.predictions(for: context(), among: ["left", "right"]))?.position, "left")
    }

    func testForgetReachesTheModelAndTheLog() throws {
        for id in ["decayed-counts", "last-seen"] {
            let learner = try PlacementLearner(modelId: id, types: types)
            for _ in 0..<6 {
                learner.record(observation(["left": 1]))
                learner.record(observation(["right": 1], bundleId: "com.example.other"))
            }
            learner.forget(bundleId: "com.example.editor")
            XCTAssertEqual(Set(learner.log.observations.map(\.context.bundleId)), ["com.example.other"], id)
            XCTAssertEqual(learner.predictions(for: context(), among: ["left", "right"]).map(\.evidence), [0, 0], id)
            XCTAssertEqual(learner.predictions(for: context("com.example.other"), among: ["left", "right"]).first?.evidence ?? 0,
                           6, accuracy: 0.5, id)
            learner.forgetAll()
            XCTAssertTrue(learner.log.observations.isEmpty, id)
            XCTAssertEqual(learner.predictions(for: context("com.example.other"), among: ["left", "right"]).map(\.evidence), [0, 0], id)
        }
    }

    func testThresholdsChooseTheLikeliestWhenSureEnough() {
        func prediction(_ id: String, _ probability: Double, _ evidence: Double = 10) -> Prediction {
            Prediction(position: id, probability: probability, evidence: evidence)
        }
        let thresholds = ActingThresholds()
        XCTAssertEqual(thresholds, ActingThresholds(probability: 0.7, evidence: 5))
        XCTAssertEqual(thresholds.choice(among: [prediction("a", 0.2), prediction("b", 0.7)])?.position, "b")
        XCTAssertNil(thresholds.choice(among: [prediction("a", 0.2), prediction("b", 0.69)]))
        XCTAssertNil(thresholds.choice(among: [prediction("a", 0.9, 4.9)]))
        XCTAssertEqual(thresholds.choice(among: [prediction("a", 0.9, 5)])?.position, "a")
        XCTAssertNil(thresholds.choice(among: []))
        XCTAssertEqual(PlacementLearner.top(of: [prediction("a", 0.4), prediction("b", 0.4)])?.position, "a")
    }

    func testScoreAsksBeforeItTells() {
        var observations = (0..<5).map { observation(["left": 1], at: TimeInterval($0)) }
        observations.append(observation(["right": 1], at: 5))
        // Neither of these is a window put at a position by hand, so neither is asked about.
        observations.append(observation(["left": 0.2], at: 6))
        observations.append(observation(["left": 1], kind: .declined, at: 7))

        let steady = LearningModelType(id: "steady", make: { DecayedCountModel(parameters: .init(halfLife: .infinity)) },
                                       restore: { try DecayedCountModel(state: $0) })
        // Left is (n + 0.5) / (n + 1.5) after n windows there: likelier than right from the second window
        // on, and sure enough from the third.
        let score = PlacementLearner.score(steady, over: observations, thresholds: ActingThresholds(probability: 0.7, evidence: 2))
        XCTAssertEqual(score, ReplayScore(placements: 6, topHits: 4, acted: 4, actedRight: 3))

        // The last position seen is right from the second window on, and wrong once the habit breaks.
        let lastSeen = PlacementLearner.score(LastSeenModel.type, over: observations, thresholds: ActingThresholds(probability: 0.7, evidence: 2))
        XCTAssertEqual(lastSeen, ReplayScore(placements: 6, topHits: 4, acted: 4, actedRight: 3))
        XCTAssertEqual(PlacementLearner.score(steady, over: []), ReplayScore())
    }
}

final class LearningFilesTests: XCTestCase {

    private var directory: URL!
    private var files: LearningFiles!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearningFilesTests-\(UUID().uuidString)")
        files = LearningFiles(directory: directory.appendingPathComponent("Auto-Rectangle"))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    func testNothingStoredReadsAsAnEmptyLogAndNoState() throws {
        XCTAssertEqual(try files.loadLog(capacity: 7), ObservationLog(capacity: 7))
        XCTAssertNil(try files.loadState(modelId: "decayed-counts"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path), "reading creates nothing")
    }

    func testSaveThenLoadGivesTheSameLearner() throws {
        let learner = try PlacementLearner(modelId: "decayed-counts")
        for index in 0..<9 { learner.record(observation([index % 2 == 0 ? "left" : "right": 1], at: TimeInterval(index))) }
        try files.save(learner)
        XCTAssertEqual(files.logURL.lastPathComponent, "observations.json")
        XCTAssertEqual(files.stateURL(modelId: "decayed-counts").lastPathComponent, "model-decayed-counts.json")

        let log = try files.loadLog()
        XCTAssertEqual(log, learner.log)
        let restored = try PlacementLearner(modelId: "decayed-counts", log: log, state: files.loadState(modelId: "decayed-counts"))
        XCTAssertEqual(try XCTUnwrap(restored.model as? DecayedCountModel).state,
                       try XCTUnwrap(learner.model as? DecayedCountModel).state)

        learner.forgetAll()
        try files.save(learner)
        XCTAssertTrue(try files.loadLog().observations.isEmpty, "a save replaces what was stored")
    }

    func testAFileOfANewerVersionIsRefusedAndLeftAsItIs() throws {
        try FileManager.default.createDirectory(at: files.directory, withIntermediateDirectories: true)
        let newer = Data("{\"version\":2,\"observations\":[],\"extra\":true}".utf8)
        try newer.write(to: files.logURL)
        XCTAssertThrowsError(try files.loadLog()) { error in
            XCTAssertEqual(error as? LearningModelError, .newerVersion(name: "the observation log", found: 2, supported: 1))
        }
        XCTAssertEqual(try Data(contentsOf: files.logURL), newer)
    }

    func testTheStandardDirectoryIsInTheAppsApplicationSupportFolder() throws {
        let url = try LearningFiles.standardDirectory(bundleId: "com.example.app")
        XCTAssertEqual(Array(url.pathComponents.suffix(4)), ["Library", "Application Support", "com.example.app", "Auto-Rectangle"])
    }
}
