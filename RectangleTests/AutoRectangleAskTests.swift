/// AutoRectangleAskTests.swift

import XCTest
@testable import Rectangle

/// Stands in for the panel of a question, and answers when told to.
final class QuestionSpy: PlacementQuestionShowing {
    private(set) var shown: [(frame: CGRect, application: String, modifiers: NSEvent.ModifierFlags)] = []
    private(set) var hides = 0
    private(set) var isShowing = false
    private var answer: ((Bool) -> Void)?

    func show(frame: CGRect, application: String, modifiers: NSEvent.ModifierFlags, answer: @escaping (Bool) -> Void) {
        shown.append((frame, application, modifiers))
        self.answer = answer
        isShowing = true
    }

    func hide() {
        hides += 1
        isShowing = false
        answer = nil
    }

    /// The user's answer; nothing when no question shows.
    func press(_ accepted: Bool) {
        answer?(accepted)
    }
}

final class PlacementQuestionTests: XCTestCase {

    private var scheduler: ManualScheduler!
    private var spy: QuestionSpy!
    private var question: PlacementQuestion!
    private var answers: [String] = []
    private let frame = CGRect(x: 720, y: 0, width: 720, height: 870)
    private let chord: NSEvent.ModifierFlags = [.control, .option, .command]

    override func setUp() {
        super.setUp()
        scheduler = ManualScheduler()
        spy = QuestionSpy()
        answers = []
        question = PlacementQuestion(presenter: spy, schedule: { [unowned self] in self.scheduler.schedule($0, $1) },
                                     modifiers: { [unowned self] in self.chord })
    }

    private func ask(_ name: String) {
        question.ask(frame: frame, application: name) { [unowned self] in self.answers.append("\(name) \($0)") }
    }

    func testAnAnswerIsGivenOnceAndTakesTheQuestionDown() {
        ask("Editor")
        XCTAssertTrue(question.isAsking)
        XCTAssertEqual(spy.shown.map(\.frame), [frame])
        XCTAssertEqual(spy.shown.map(\.application), ["Editor"])
        XCTAssertEqual(spy.shown.map(\.modifiers), [chord])
        spy.press(true)
        XCTAssertEqual(answers, ["Editor true"])
        XCTAssertFalse(question.isAsking)
        XCTAssertFalse(spy.isShowing)
        scheduler.advance(by: PlacementQuestion.timeout * 2)
        XCTAssertEqual(answers, ["Editor true"], "the time running out afterwards says nothing more")

        ask("Editor")
        spy.press(false)
        XCTAssertEqual(answers, ["Editor true", "Editor false"])
    }

    func testLeftUnansweredItDeclinesItself() {
        ask("Editor")
        scheduler.advance(by: PlacementQuestion.timeout - 0.1)
        XCTAssertTrue(answers.isEmpty)
        XCTAssertTrue(spy.isShowing)
        scheduler.advance(by: 0.2)
        XCTAssertEqual(answers, ["Editor false"])
        XCTAssertFalse(spy.isShowing)
        XCTAssertEqual(scheduler.pending, 0)
    }

    func testANewQuestionTakesTheOldOneBackUnanswered() {
        ask("Editor")
        scheduler.advance(by: PlacementQuestion.timeout - 1)
        ask("Other")
        XCTAssertEqual(spy.shown.map(\.application), ["Editor", "Other"])
        scheduler.advance(by: 2)
        XCTAssertTrue(answers.isEmpty, "the first question's time is not the second's")
        XCTAssertTrue(spy.isShowing)
        spy.press(true)
        XCTAssertEqual(answers, ["Other true"])
    }

    func testAWithdrawnQuestionIsNeverAnswered() {
        question.withdraw()
        XCTAssertEqual(spy.hides, 0, "nothing to take back")
        ask("Editor")
        question.withdraw()
        XCTAssertFalse(question.isAsking)
        XCTAssertFalse(spy.isShowing)
        spy.press(true)
        scheduler.advance(by: PlacementQuestion.timeout * 2)
        XCTAssertTrue(answers.isEmpty)
    }

    func testReturnAndEscapeAnswerOnlyWithExactlyTheModifiers() {
        func answer(_ key: UInt16, _ flags: NSEvent.ModifierFlags, required: NSEvent.ModifierFlags? = nil) -> Bool? {
            PlacementQuestion.answer(forKeyCode: key, flags: flags, required: required ?? chord)
        }
        XCTAssertEqual(answer(36, chord), true)
        XCTAssertEqual(answer(53, chord), false)
        XCTAssertEqual(answer(36, chord.union([.capsLock, .numericPad, .function])), true, "keys that are not modifiers of a chord play no part")
        XCTAssertNil(answer(36, []), "a bare Return belongs to what is being typed")
        XCTAssertNil(answer(53, [.control, .option]))
        XCTAssertNil(answer(36, chord.union(.shift)), "more than was asked for is another shortcut")
        XCTAssertNil(answer(0, chord), "another key")
        XCTAssertNil(answer(36, [], required: []), "no modifiers set: the keys answer nothing")
        XCTAssertNil(answer(36, [.capsLock], required: [.capsLock]))
        XCTAssertEqual(answer(53, [.shift], required: [.shift]), false)
    }

    func testTheModifiersAreWrittenAsTheMenusWriteThem() {
        XCTAssertEqual(PlacementQuestionPresenter.chord([.command, .control, .option]), "⌃⌥⌘")
        XCTAssertEqual(PlacementQuestionPresenter.chord([.shift, .command]), "⇧⌘")
        XCTAssertEqual(PlacementQuestionPresenter.chord([]), "")
    }

    func testTheDefaultModifiersAreControlOptionCommand() {
        XCTAssertEqual(NSEvent.ModifierFlags(rawValue: UInt(AutoRectangleConfiguration().askModifiers)), chord)
        XCTAssertEqual(Defaults.autoRectangleAskModifiers.value, AutoRectangleConfiguration().askModifiers,
                       "unless it was set on this Mac's test host")
        XCTAssertTrue(Defaults.extraArray.contains { $0.key == "autoRectangleAskModifiers" })
    }

    func testThePanelShowsInsideThePositionWithoutTakingTheKeyboard() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let frame = screen.visibleFrame.insetBy(dx: 40, dy: 40)
        let presenter = PlacementQuestionPresenter()
        var answers: [Bool] = []
        presenter.show(frame: frame, application: "Editor", modifiers: chord) { answers.append($0) }
        let panel = try XCTUnwrap(presenter.panel)
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertEqual(panel.frame.midX, frame.midX, accuracy: 1)
        XCTAssertEqual(panel.frame.midY, frame.midY, accuracy: 1)
        XCTAssertGreaterThan(panel.frame.width, 100)
        XCTAssertTrue(frame.contains(panel.frame))
        presenter.hide()
        XCTAssertNil(presenter.panel)
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(answers.isEmpty)
    }
}

final class AutoRectangleSettingsModelTests: XCTestCase {

    func testTheDetailNamesThePositionHowLikelyAndOnHowMuch() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let map = ObserverFixture.map(screen: screen)
        let right = try XCTUnwrap(map.entry(withId: "0/right"))
        let learned = AutoRectangle.Learned(bundleId: "com.example.editor", position: right, probability: 0.896, evidence: 8.4)
        XCTAssertEqual(AutoRectangleSettingsModel.detail(of: learned, in: map), "right · 90% · 8 windows")
        let unseen = AutoRectangle.Learned(bundleId: "com.example.editor", position: nil, probability: 0, evidence: 0)
        XCTAssertEqual(AutoRectangleSettingsModel.detail(of: unseen, in: map), "Nothing learned with these displays and this snap mode")
        XCTAssertEqual(AutoRectangleSettingsModel.detail(of: learned, in: nil), "Nothing learned with these displays and this snap mode")
    }

    func testAPositionIsNamedWithItsDisplayOnlyWhenThereAreSeveral() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        func entry(_ index: Int, _ id: String, _ name: String?) -> PositionMap.Entry {
            PositionMap.Entry(id: "\(index)/\(id)", position: SnapPosition(id: id, name: name, frame: ObserverFixture.left,
                                                                             target: SnapTarget(screen: screen, placement: .frame(ObserverFixture.left))))
        }
        let one = PositionMap(arrangement: "one", entries: [entry(0, "leftHalf", "Left Half"), entry(0, "zone:1", nil)])
        XCTAssertEqual(one.entries.map { one.name(of: $0) }, ["Left Half", "zone:1"], "with no name, the id")
        XCTAssertEqual(one.entries.map(\.displayIndex), [0, 0])
        let two = PositionMap(arrangement: "two", entries: [entry(0, "leftHalf", "Left Half"), entry(1, "leftHalf", "Left Half")])
        XCTAssertEqual(two.entries.map { two.name(of: $0) }, ["Left Half, display 1", "Left Half, display 2"])
    }

    func testTheApplicationNameIsTheFindersOrTheIdentifier() {
        XCTAssertEqual(AutoRectangle.applicationName(bundleId: "com.apple.finder"), "Finder")
        XCTAssertEqual(AutoRectangle.applicationName(bundleId: "com.example.no-such-application"), "com.example.no-such-application")
    }
}
