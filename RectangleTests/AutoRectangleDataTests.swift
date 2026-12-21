/// AutoRectangleDataTests.swift

import XCTest
@testable import Rectangle

final class LearningDataModelTests: XCTestCase {

    private var data: AutoRectangle.LearningData?
    private var failure: Error?
    private var map: PositionMap?
    private var shown: [[URL]] = []
    private var files: [URL] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        let screen = try XCTUnwrap(NSScreen.screens.first)
        map = ObserverFixture.map(screen: screen)
        data = nil
        failure = nil
        shown = []
        files = []
    }

    private func observation(_ bundleId: String, at seconds: TimeInterval, _ weights: [SnapPosition.ID: Double],
                             kind: PlacementObservation.Kind = .placedByHand, arrangement: String = "arr") -> PlacementObservation {
        PlacementObservation(context: PlacementContext(bundleId: bundleId, arrangement: arrangement,
                                                       time: Date(timeIntervalSince1970: seconds)),
                             positions: ["0/left", "0/right"], weights: weights, kind: kind)
    }

    private func make() -> LearningDataModel {
        LearningDataModel(data: { [unowned self] in
                              if let failure = self.failure { throw failure }
                              return self.data
                          },
                          positions: { [unowned self] in self.map },
                          applicationName: { $0 == "com.example.editor" ? "Editor" : ($0 == "com.example.browser" ? "browser" : $0) },
                          files: { [unowned self] in self.files },
                          reveal: { [unowned self] in self.shown.append($0) },
                          timeZone: TimeZone(identifier: "UTC")!)
    }

    private func set(_ observations: [PlacementObservation], state: String = "{\"version\":1}") {
        data = AutoRectangle.LearningData(observations: observations, modelId: "decayed-counts", state: Data(state.utf8))
    }

    func testRowsAreNewestFirstWithEachColumnAsText() {
        set([observation("com.example.editor", at: 0, ["0/left": 0.92]),
             observation("com.example.browser", at: 61, ["0/right": 1], kind: .accepted),
             observation("com.example.editor", at: 3600, ["0/right": 1], kind: .declined),
             observation("com.example.editor", at: 86400, ["0/left": 0.75], kind: .movedAway)])
        let model = make()
        XCTAssertNil(model.problem)
        XCTAssertEqual(model.rows.map(\.id), [3, 2, 1, 0], "the place in the log, newest first")
        XCTAssertEqual(model.rows.map(\.time), ["1970-01-02 00:00:00", "1970-01-01 01:00:00", "1970-01-01 00:01:01", "1970-01-01 00:00:00"])
        XCTAssertEqual(model.rows.map(\.kind), ["Moved away", "Declined", "Accepted", "Placed by hand"])
        XCTAssertEqual(model.rows.map(\.application), ["Editor", "Editor", "browser", "Editor"])
        XCTAssertEqual(model.rows.map(\.bundleId), ["com.example.editor", "com.example.editor", "com.example.browser", "com.example.editor"])
        XCTAssertEqual(model.rows.map(\.restedAt), ["left", "right", "right", "left"])
        XCTAssertEqual(model.rows.map(\.weights), ["0/left 0.75", "0/right 1.00", "0/right 1.00", "0/left 0.92"])
        XCTAssertEqual(model.rows.map(\.arrangement), ["arr", "arr", "arr", "arr"])
        XCTAssertEqual(model.total, 4)
        XCTAssertEqual(model.modelId, "decayed-counts")
    }

    func testAPositionIsNamedOnlyWhenTheMapHasItInThatArrangement() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let named = PositionMap(arrangement: "arr", entries: [
            PositionMap.Entry(id: "0/leftHalf", position: SnapPosition(id: "leftHalf", name: "Left Half", frame: ObserverFixture.left,
                                                                       target: SnapTarget(screen: screen, placement: .frame(ObserverFixture.left)))),
        ])
        func rested(_ weights: [SnapPosition.ID: Double], arrangement: String = "arr", in map: PositionMap?) -> String {
            var seen = observation("com.example.editor", at: 0, weights, arrangement: arrangement)
            seen.positions = ["0/leftHalf", "0/gone"]
            return LearningDataModel.restedAt(seen, in: map)
        }
        XCTAssertEqual(rested(["0/leftHalf": 0.9], in: named), "Left Half")
        XCTAssertEqual(rested(["0/leftHalf": 0.9], arrangement: "other", in: named), "0/leftHalf", "another arrangement's position")
        XCTAssertEqual(rested(["0/gone": 0.9], in: named), "0/gone", "a position the map lacks")
        XCTAssertEqual(rested(["0/leftHalf": 0.9], in: nil), "0/leftHalf", "no map")
        XCTAssertEqual(rested(["0/leftHalf": 0.4], in: named), "Nowhere", "under half")
        XCTAssertEqual(rested([:], in: named), "Nowhere")
    }

    func testWeightsAreLargestFirstAndEqualOnesById() {
        let seen = observation("com.example.editor", at: 0, ["0/right": 0.25, "0/left": 0.25, "0/top": 0.5])
        XCTAssertEqual(LearningDataModel.weights(of: seen), "0/top 0.50, 0/left 0.25, 0/right 0.25")
        XCTAssertEqual(LearningDataModel.weights(of: observation("com.example.editor", at: 0, [:])), "")
    }

    func testTheFilterShowsOneApplication() {
        set([observation("com.example.editor", at: 0, ["0/left": 1]),
             observation("com.example.browser", at: 1, ["0/right": 1]),
             observation("com.example.editor", at: 2, ["0/left": 1]),
             observation("org.example.zed", at: 3, ["0/left": 1])])
        let model = make()
        XCTAssertEqual(model.applications, [.init(id: "com.example.browser", name: "browser"),
                                            .init(id: "com.example.editor", name: "Editor"),
                                            .init(id: "org.example.zed", name: "org.example.zed")],
                       "each once, by name whatever its case")
        XCTAssertEqual(model.countText, "4 of 4 observations")
        model.filter = "com.example.editor"
        XCTAssertEqual(model.rows.map(\.id), [2, 0])
        XCTAssertEqual(model.countText, "2 of 4 observations")
        model.filter = nil
        XCTAssertEqual(model.rows.count, 4)
    }

    func testRefreshReadsTheLearnerAgainAndDropsAFilterThatNamesNothing() {
        set([observation("com.example.editor", at: 0, ["0/left": 1]), observation("com.example.browser", at: 1, ["0/right": 1])])
        let model = make()
        model.filter = "com.example.browser"
        set([observation("com.example.editor", at: 0, ["0/left": 1]), observation("com.example.browser", at: 1, ["0/right": 1]),
             observation("com.example.browser", at: 2, ["0/right": 1])])
        XCTAssertEqual(model.rows.count, 1, "a snapshot until refreshed")
        model.refresh()
        XCTAssertEqual(model.rows.map(\.id), [2, 1])
        XCTAssertEqual(model.filter, "com.example.browser", "the filter stays while its application does")

        set([observation("com.example.editor", at: 0, ["0/left": 1])])
        model.refresh()
        XCTAssertNil(model.filter, "forgotten applications cannot be filtered on")
        XCTAssertEqual(model.rows.map(\.id), [0])
    }

    func testTheStateIsIndentedWithSortedKeysAndIsTheSameState() throws {
        let counted = DecayedCountModel()
        counted.observe(observation("com.example.editor", at: 0, ["0/left": 0.9]))
        counted.observe(observation("com.example.browser", at: 1, ["0/right": 1]))
        let state = try counted.encodedState()
        data = AutoRectangle.LearningData(observations: [], modelId: "decayed-counts", state: state)
        let model = make()
        XCTAssertGreaterThan(model.stateText.split(separator: "\n").count, 8, model.stateText)
        XCTAssertEqual(try DecayedCountModel(state: Data(model.stateText.utf8)).state, counted.state)
        let browser = try XCTUnwrap(model.stateText.range(of: "com.example.browser"))
        let editor = try XCTUnwrap(model.stateText.range(of: "com.example.editor"))
        XCTAssertLessThan(browser.lowerBound, editor.lowerBound)

        XCTAssertEqual(LearningDataModel.indented(Data("weights: not JSON".utf8)), "weights: not JSON", "shown as it is")
        XCTAssertEqual(LearningDataModel.indented(Data()), "")
    }

    func testWithNoLearnerOrAModelThatCannotEncodeItSaysWhy() {
        let empty = make()
        XCTAssertEqual(empty.problem, "Auto-Rectangle has no data in memory. Set it to learn first.")
        XCTAssertTrue(empty.rows.isEmpty)
        XCTAssertEqual(empty.modelId, "")
        XCTAssertEqual(empty.stateText, "")
        XCTAssertEqual(empty.countText, "0 of 0 observations")

        failure = LearningModelError.unreadable(name: "the state", reason: "it is broken")
        let broken = make()
        XCTAssertEqual(broken.problem, "Auto-Rectangle: the state cannot be read (it is broken). It is left as it is: move the file away to start again.")
        failure = nil
        set([])
        broken.refresh()
        XCTAssertNil(broken.problem)
    }

    func testShowFilesRevealsWhatWasWritten() {
        set([])
        let model = make()
        model.showFiles()
        XCTAssertTrue(shown.isEmpty, "nothing written, nothing to show")
        files = [URL(fileURLWithPath: "/tmp/observations.json"), URL(fileURLWithPath: "/tmp/model-decayed-counts.json")]
        model.showFiles()
        XCTAssertEqual(shown, [files])
    }

    func testRowsOfAFullLogCost() {
        set((0..<ObservationLog.defaultCapacity).map {
            observation($0 % 7 == 0 ? "com.example.browser" : "com.example.editor", at: TimeInterval($0), ["0/left": 0.9, "0/right": 0.1])
        })
        let model = make()
        XCTAssertEqual(model.rows.count, 5000)
        measure { model.refresh() }
    }
}

final class LearningDataWindowTests: XCTestCase {

    func testTheWindowIsMadeOnceAndShowsTheLearnerAsItIsNow() throws {
        var observations: [PlacementObservation] = []
        var made = 0
        let shower = LearningDataWindow(makeModel: {
            made += 1
            return LearningDataModel(data: { AutoRectangle.LearningData(observations: observations, modelId: "decayed-counts",
                                                                        state: Data("{\"version\":1}".utf8)) },
                                     positions: { nil }, applicationName: { $0 }, files: { [] }, reveal: { _ in })
        })
        XCTAssertNil(shower.window)
        shower.show()
        let window = try XCTUnwrap(shower.window)
        defer { window.close() }
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(window.title, "Auto-Rectangle Data")
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertFalse(window.isReleasedWhenClosed)
        XCTAssertEqual(shower.model?.total, 0)

        observations = [PlacementObservation(context: PlacementContext(bundleId: "com.example.editor", arrangement: "arr",
                                                                       time: Date(timeIntervalSince1970: 0)),
                                             positions: ["0/left"], weights: ["0/left": 1], kind: .placedByHand)]
        window.close()
        XCTAssertFalse(window.isVisible)
        shower.show()
        XCTAssertTrue(shower.window === window, "the same window again")
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(made, 1)
        XCTAssertEqual(shower.model?.total, 1, "read again when shown")
    }
}
