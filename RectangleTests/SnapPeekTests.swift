/// SnapPeekTests.swift

import XCTest
@testable import Rectangle

/// Holds scheduled work until a test runs it: no clock.
final class ManualPeekScheduler: SnapPeekScheduling {
    final class Scheduled: SnapPeekScheduled {
        let delay: TimeInterval
        let work: () -> Void
        var cancelled = false
        init(delay: TimeInterval, work: @escaping () -> Void) {
            self.delay = delay
            self.work = work
        }
        func cancel() { cancelled = true }
    }

    var scheduled: [Scheduled] = []

    func schedule(after delay: TimeInterval, _ work: @escaping () -> Void) -> SnapPeekScheduled {
        let item = Scheduled(delay: delay, work: work)
        scheduled.append(item)
        return item
    }

    /// Runs the work scheduled last, as when its delay has passed, unless it was cancelled.
    func fireLast() {
        guard let last = scheduled.last, !last.cancelled else { return }
        last.work()
    }
}

final class SnapPeekTriggerTests: XCTestCase {
    private typealias Effect = SnapPeekTrigger.Effect

    private let held: NSEvent.ModifierFlags = [.control, .option]
    private var config = SnapPeekTrigger.Config(enabled: true, modifiers: [.control, .option])
    private var trigger = SnapPeekTrigger()

    override func setUp() {
        super.setUp()
        config = SnapPeekTrigger.Config(enabled: true, modifiers: [.control, .option])
        trigger = SnapPeekTrigger()
    }

    private func send(_ event: SnapPeekTrigger.Event) -> [Effect] {
        trigger.handle(event, config: config)
    }

    func testHoldShowsAfterDelay() {
        XCTAssertEqual(send(.flags([.control])), [], "one of the two keys")
        XCTAssertEqual(send(.flags(held)), [.startHold(token: 1)])
        XCTAssertFalse(trigger.isShown, "not before the hold has lasted")
        XCTAssertEqual(send(.flags(held)), [], "the same flags again change nothing")
        XCTAssertEqual(send(.holdElapsed(token: 1)), [.show])
        XCTAssertTrue(trigger.isShown)
        XCTAssertEqual(send(.holdElapsed(token: 1)), [], "a hold elapses once")
    }

    func testReleaseHides() {
        _ = send(.flags(held))
        _ = send(.holdElapsed(token: 1))
        XCTAssertEqual(send(.flags([.option])), [.hide], "one key up is enough")
        XCTAssertFalse(trigger.isShown)
        XCTAssertEqual(send(.flags([])), [])
        // Released before the hold has lasted: the hold is called off and its end means nothing.
        XCTAssertEqual(send(.flags(held)), [.startHold(token: 2)])
        XCTAssertEqual(send(.flags([])), [.cancelHold])
        XCTAssertEqual(send(.holdElapsed(token: 2)), [])
        XCTAssertFalse(trigger.isShown)
        // And each press starts a hold of its own.
        XCTAssertEqual(send(.flags(held)), [.startHold(token: 3)])
        XCTAssertEqual(send(.holdElapsed(token: 2)), [], "the earlier hold cannot show it")
        XCTAssertEqual(send(.holdElapsed(token: 3)), [.show])
    }

    func testKeyOrClickCancelsHold() {
        for press in [SnapPeekTrigger.Event.keyDown, .mouseDown] {
            trigger = SnapPeekTrigger()
            // Control+Option+Left: the key comes while the hold is still being timed.
            XCTAssertEqual(send(.flags(held)), [.startHold(token: 1)])
            XCTAssertEqual(send(press), [.cancelHold])
            XCTAssertEqual(send(.holdElapsed(token: 1)), [])
            XCTAssertEqual(send(press), [], "a second shortcut on the same press of the modifiers")
            XCTAssertFalse(trigger.isShown)
            // Still held: nothing starts again until the modifiers have been let go.
            XCTAssertEqual(send(.flags(held.union(.shift))), [])
            XCTAssertEqual(send(.flags(held)), [])
            XCTAssertEqual(send(.flags([])), [])
            XCTAssertEqual(send(.flags(held)), [.startHold(token: 2)])
            XCTAssertEqual(send(.holdElapsed(token: 2)), [.show])
            // A key or click while it shows takes it down, until the next press of the modifiers.
            XCTAssertEqual(send(press), [.hide])
            XCTAssertEqual(send(.flags([.control])), [])
            XCTAssertEqual(send(.flags(held)), [], "one key back down is the same press")
            XCTAssertEqual(send(.flags([])), [])
            XCTAssertEqual(send(.flags(held)), [.startHold(token: 3)])
        }
        // With nothing held and nothing shown a key is nothing to the peek.
        trigger = SnapPeekTrigger()
        XCTAssertEqual(send(.keyDown), [])
        XCTAssertEqual(send(.flags(held)), [.startHold(token: 1)])
    }

    func testDragShowsAtOnce() {
        XCTAssertEqual(send(.dragBegan(alwaysShow: false)), [], "a drag alone shows nothing")
        XCTAssertEqual(send(.flags(held)), [.show], "no hold during a drag")
        XCTAssertEqual(send(.keyDown), [], "keys during a drag are the drag's")
        XCTAssertEqual(send(.flags([])), [.hide])
        XCTAssertEqual(send(.flags(held)), [.show])
        XCTAssertEqual(send(.dragEnded), [.hide])
        XCTAssertEqual(send(.dragEnded), [], "a drag ends once")
        // Still held after the drop: it does not come back until the modifiers are pressed again.
        XCTAssertEqual(send(.flags(held)), [])
        XCTAssertEqual(send(.flags([])), [])
        XCTAssertEqual(send(.flags(held)), [.startHold(token: 1)])

        // The modifiers go down first, then the drag starts before the hold has lasted.
        trigger = SnapPeekTrigger()
        XCTAssertEqual(send(.flags(held)), [.startHold(token: 1)])
        XCTAssertEqual(send(.mouseDown), [.cancelHold])
        XCTAssertEqual(send(.dragBegan(alwaysShow: false)), [.show])
        XCTAssertEqual(send(.holdElapsed(token: 1)), [])
        XCTAssertEqual(send(.dragEnded), [.hide])

        // Already showing when the drag starts.
        trigger = SnapPeekTrigger()
        _ = send(.flags(held))
        XCTAssertEqual(send(.holdElapsed(token: 1)), [.show])
        XCTAssertEqual(send(.mouseDown), [.hide])
        XCTAssertEqual(send(.dragBegan(alwaysShow: false)), [.show])
    }

    func testDragThatAlwaysShows() {
        XCTAssertEqual(send(.dragBegan(alwaysShow: true)), [.show])
        XCTAssertEqual(send(.flags(held)), [], "the modifiers change nothing")
        XCTAssertEqual(send(.flags([])), [], "nor does letting them go")
        XCTAssertTrue(trigger.isShown)
        XCTAssertEqual(send(.dragEnded), [.hide])
        XCTAssertEqual(send(.dragBegan(alwaysShow: true)), [.show])
        XCTAssertEqual(send(.dragEnded), [.hide])
        // A pending hold gives way to the drag.
        XCTAssertEqual(send(.flags(held)), [.startHold(token: 1)])
        XCTAssertEqual(send(.dragBegan(alwaysShow: true)), [.cancelHold, .show])
        XCTAssertEqual(send(.holdElapsed(token: 1)), [])
    }

    func testInexactModifiersDoNotShow() {
        XCTAssertEqual(send(.flags([.control])), [])
        XCTAssertEqual(send(.flags([.option])), [])
        XCTAssertEqual(send(.flags(held.union(.shift))), [])
        XCTAssertEqual(send(.flags(held.union(.command))), [])
        XCTAssertEqual(send(.flags([.command, .shift])), [])
        XCTAssertEqual(send(.flags([])), [])
        // Caps Lock, Fn and the numeric pad flag are not counted.
        XCTAssertEqual(send(.flags(held.union([.capsLock, .function, .numericPad]))), [.startHold(token: 1)])
        // A further modifier while the hold is timed, or while it shows, ends it.
        XCTAssertEqual(send(.flags(held.union(.shift))), [.cancelHold])
        XCTAssertEqual(send(.flags(held)), [.startHold(token: 2)])
        XCTAssertEqual(send(.holdElapsed(token: 2)), [.show])
        XCTAssertEqual(send(.flags(held.union(.command))), [.hide])

        // The modifiers are whatever the setting says.
        trigger = SnapPeekTrigger()
        config.modifiers = [.option]
        XCTAssertEqual(send(.flags(held)), [])
        XCTAssertEqual(send(.flags([.option])), [.startHold(token: 1)])
    }

    func testPeekOffNeverShows() {
        config.enabled = false
        XCTAssertEqual(send(.flags(held)), [])
        XCTAssertEqual(send(.dragBegan(alwaysShow: false)), [])
        XCTAssertEqual(send(.dragEnded), [])
        XCTAssertEqual(send(.dragBegan(alwaysShow: true)), [.show], "a mode's own drag display is not the peek's to refuse")
        XCTAssertEqual(send(.dragEnded), [.hide])

        // Turned off while it shows: gone at the next change of the modifiers.
        config.enabled = true
        trigger = SnapPeekTrigger()
        _ = send(.flags(held))
        XCTAssertEqual(send(.holdElapsed(token: 1)), [.show])
        config.enabled = false
        XCTAssertEqual(send(.flags(held.union(.capsLock))), [.hide])

        // No modifiers set means no peek, not a peek that is always up.
        config = SnapPeekTrigger.Config(enabled: true, modifiers: [])
        trigger = SnapPeekTrigger()
        XCTAssertEqual(send(.flags([])), [])
        XCTAssertEqual(send(.flags([.capsLock])), [])
    }
}

final class SnapPeekManagerTests: XCTestCase {

    private final class Provider: SnapMode, SnapPeekProviding {
        let id = "test-peek"
        let displayName = "Test Peek"
        var peekFollowsCursor = false
        var willShow = 0
        var cursors: [CGPoint] = []
        var label = "one"
        func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? { nil }
        func peekWillShow() { willShow += 1 }
        func peekContents(cursor: CGPoint, snapping: SnappingManager) -> [(screen: NSScreen, content: SnapPeekContent)] {
            cursors.append(cursor)
            return NSScreen.screens.prefix(1).map {
                ($0, SnapPeekContent(areas: [.init(frame: CGRect(x: 0, y: 0, width: 10, height: 10), kind: .zone, title: label)]))
            }
        }
    }

    private final class PlainMode: SnapMode {
        let id = "test-plain"
        let displayName = "Test Plain"
        func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? { nil }
    }

    private let held: NSEvent.ModifierFlags = [.control, .option]
    private var presenter: RecordingPeekPresenter!
    private var scheduler: ManualPeekScheduler!
    private var settings = SnapPeekManager.Settings(enabled: true, modifiers: [.control, .option], holdDelay: 0.3)
    private var activeMode: SnapMode!
    private var cursor = CGPoint(x: 5, y: 6)
    private var snapping: SnappingManager!
    private var manager: SnapPeekManager!
    private var savedSnapping: Bool?

    override func setUp() {
        super.setUp()
        savedSnapping = Defaults.windowSnapping.enabled
        Defaults.windowSnapping.enabled = false
        presenter = RecordingPeekPresenter()
        scheduler = ManualPeekScheduler()
        settings = SnapPeekManager.Settings(enabled: true, modifiers: [.control, .option], holdDelay: 0.3)
        activeMode = Provider()
        cursor = CGPoint(x: 5, y: 6)
        snapping = SnappingManager()
        snapping.isFullScreen = false
        manager = SnapPeekManager(presenter: presenter, scheduler: scheduler, settings: { [unowned self] in self.settings },
                                  activeMode: { [unowned self] in self.activeMode }, cursor: { [unowned self] in self.cursor })
        manager.attach(snapping: snapping)
    }

    override func tearDown() {
        manager = nil
        snapping = nil
        Defaults.windowSnapping.enabled = savedSnapping
        super.tearDown()
    }

    private var provider: Provider { activeMode as! Provider }

    private func showByHolding() {
        manager.handle(.flags(held))
        scheduler.fireLast()
    }

    private func flagsEvent(_ flags: CGEventFlags) throws -> NSEvent {
        let cgEvent = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 58, keyDown: true))
        cgEvent.type = .flagsChanged
        cgEvent.flags = flags
        return try XCTUnwrap(NSEvent(cgEvent: cgEvent))
    }

    func testActiveModeSuppliesContent() throws {
        manager.handle(.flags(held))
        XCTAssertEqual(scheduler.scheduled.map(\.delay), [0.3], "the hold is timed for the delay in the settings")
        XCTAssertTrue(presenter.shows.isEmpty)
        scheduler.fireLast()
        XCTAssertTrue(manager.isShown)
        XCTAssertEqual(presenter.shows.count, 1)
        XCTAssertEqual(presenter.shows[0].first?.content.areas.first?.title, "one")
        XCTAssertEqual(provider.cursors, [CGPoint(x: 5, y: 6)])
        XCTAssertEqual(provider.willShow, 1)

        manager.handle(.flags([]))
        XCTAssertFalse(manager.isShown)
        XCTAssertEqual(presenter.hides, 1)

        // The mode that is active when the peek shows is the one asked.
        let other = Provider()
        other.label = "two"
        activeMode = other
        showByHolding()
        XCTAssertEqual(presenter.shows.last?.first?.content.areas.first?.title, "two")
    }

    func testHoldCancelledByAKeyNeverShows() {
        manager.handle(.flags(held))
        manager.handle(.keyDown)
        XCTAssertEqual(scheduler.scheduled.last?.cancelled, true)
        // Even if the cancelled work ran, its hold is no longer the pending one.
        scheduler.scheduled.last?.work()
        XCTAssertTrue(presenter.shows.isEmpty)
        XCTAssertFalse(manager.isShown)
    }

    func testEventsFromTheSystemReachTheTrigger() throws {
        manager.handle(event: try flagsEvent([.maskControl, .maskAlternate]))
        XCTAssertEqual(scheduler.scheduled.count, 1, "Control and Option down start the hold")
        scheduler.fireLast()
        XCTAssertTrue(manager.isShown)
        let click = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left))
        manager.handle(event: try XCTUnwrap(NSEvent(cgEvent: click)))
        XCTAssertFalse(manager.isShown, "a click takes it down")
        manager.handle(event: try flagsEvent([]))

        manager.handle(event: try flagsEvent([.maskControl, .maskAlternate]))
        let key = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 123, keyDown: true))
        manager.handle(event: try XCTUnwrap(NSEvent(cgEvent: key)))
        XCTAssertEqual(scheduler.scheduled.last?.cancelled, true, "Control+Option+Left cancels the hold")
        manager.handle(event: try flagsEvent([]))

        manager.handle(event: try flagsEvent([.maskControl]))
        XCTAssertEqual(scheduler.scheduled.count, 2, "Control alone starts nothing")
    }

    func testModeWithoutPeekShowsNothing() {
        activeMode = PlainMode()
        showByHolding()
        XCTAssertTrue(presenter.shows.isEmpty)
        manager.handle(.flags([]))
        manager.dragBegan(alwaysShow: true)
        XCTAssertTrue(presenter.shows.isEmpty)
        manager.dragEnded()
    }

    func testNothingShowsOverAFullscreenWindow() {
        snapping.isFullScreen = true
        showByHolding()
        XCTAssertTrue(presenter.shows.isEmpty)
        manager.handle(.flags([]))
        snapping.isFullScreen = false
        showByHolding()
        XCTAssertEqual(presenter.shows.count, 1)
    }

    func testNothingShowsBeforeASnappingManagerIsAttached() {
        let unattached = SnapPeekManager(presenter: presenter, scheduler: scheduler, settings: { [unowned self] in self.settings },
                                         activeMode: { [unowned self] in self.activeMode }, cursor: { .zero })
        unattached.handle(.flags(held))
        scheduler.fireLast()
        XCTAssertTrue(presenter.shows.isEmpty)
    }

    func testPeekOffInTheSettings() {
        settings.enabled = false
        manager.handle(.flags(held))
        XCTAssertTrue(scheduler.scheduled.isEmpty)
        settings.enabled = true
        settings.modifiers = [.command]
        manager.handle(.flags([]))
        manager.handle(.flags(held))
        XCTAssertTrue(scheduler.scheduled.isEmpty, "other modifiers are set")
        manager.handle(.flags([.command]))
        XCTAssertEqual(scheduler.scheduled.count, 1)
    }

    func testContentFollowsTheCursorWhenTheModeAsks() throws {
        let move = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: .zero, mouseButton: .left))
        let moved = try XCTUnwrap(NSEvent(cgEvent: move))

        showByHolding()
        manager.handle(event: moved)
        XCTAssertEqual(presenter.shows.count, 1, "a mode whose content stays put is asked once")
        manager.handle(.flags([]))

        provider.peekFollowsCursor = true
        manager.handle(event: moved)
        XCTAssertEqual(presenter.shows.count, 1, "nothing is asked while the peek is down")
        showByHolding()
        cursor = CGPoint(x: 50, y: 60)
        manager.handle(event: moved)
        XCTAssertEqual(presenter.shows.count, 3)
        XCTAssertEqual(provider.cursors.last, CGPoint(x: 50, y: 60))
        XCTAssertEqual(provider.willShow, 2, "moving the cursor is not a new showing")
        manager.handle(.flags([]))
        manager.handle(event: moved)
        XCTAssertEqual(presenter.shows.count, 3)
    }

    func testFlagsChangeDuringDragRefreshes() throws {
        manager.dragBegan(alwaysShow: true)
        XCTAssertEqual(presenter.shows.count, 1)
        provider.label = "shift"
        manager.handle(event: try flagsEvent(.maskShift))
        XCTAssertEqual(presenter.shows.count, 2, "the mode is asked again when a key goes down")
        XCTAssertEqual(presenter.shows.last?.first?.content.areas.first?.title, "shift")
        XCTAssertEqual(provider.willShow, 2)
        manager.handle(event: try flagsEvent([]))
        XCTAssertEqual(presenter.shows.count, 3, "and when it comes up")
        manager.dragEnded()
        manager.handle(event: try flagsEvent(.maskShift))
        XCTAssertEqual(presenter.shows.count, 3, "not once the drag is over")
        manager.handle(event: try flagsEvent([]))

        // A drag that shows only by the peek's keys is presented once when they go down.
        manager.dragBegan(alwaysShow: false)
        manager.handle(event: try flagsEvent([.maskControl, .maskAlternate]))
        XCTAssertEqual(presenter.shows.count, 4)
        manager.handle(event: try flagsEvent([.maskControl, .maskAlternate, .maskShift]))
        XCTAssertEqual(presenter.hides, 2, "an inexact set takes it down")
        XCTAssertEqual(presenter.shows.count, 4, "and nothing is shown again once it is down")
        manager.dragEnded()
    }

    func testDragsShowAndRefreshReshows() {
        manager.dragBegan(alwaysShow: false)
        XCTAssertTrue(presenter.shows.isEmpty)
        manager.handle(.flags(held))
        XCTAssertEqual(presenter.shows.count, 1, "at once during a drag, with no hold")
        XCTAssertTrue(scheduler.scheduled.isEmpty)
        manager.dragEnded()
        XCTAssertEqual(presenter.hides, 1)
        manager.handle(.flags([]))

        manager.dragBegan(alwaysShow: true)
        XCTAssertEqual(presenter.shows.count, 2)
        provider.label = "changed"
        manager.refresh()
        XCTAssertEqual(presenter.shows.count, 3)
        XCTAssertEqual(presenter.shows.last?.first?.content.areas.first?.title, "changed")
        manager.dragEnded()
        manager.refresh()
        XCTAssertEqual(presenter.shows.count, 3, "nothing to refresh once it is down")
    }
}

final class SnapAreaBandsTests: XCTestCase {
    private typealias Band = SnapAreaBand<String>

    private let frame = CGRect(x: 100, y: 50, width: 400, height: 300)

    private func segment(_ edge: Band.Edge, _ from: CGFloat, _ to: CGFloat) -> Band.Segment {
        Band.Segment(edge: edge, from: from, to: to)
    }

    private func bands(_ areaAt: (CGPoint) -> String?) -> [Band] {
        SnapAreaBands.bands(perimeterOf: frame, step: 4, areaAt: areaAt)
    }

    /// Whether `point` is within 2 pt of the frame's top, right, bottom or left edge.
    private func top(_ point: CGPoint) -> Bool { point.y >= frame.maxY - 2 }
    private func bottom(_ point: CGPoint) -> Bool { point.y <= frame.minY + 2 }
    private func leftEdge(_ point: CGPoint) -> Bool { point.x <= frame.minX + 2 }
    private func rightEdge(_ point: CGPoint) -> Bool { point.x >= frame.maxX - 2 }

    func testBandsJoinEqualNeighbours() {
        // The top edge between 100 and 300 pt from the left.
        let found = bands { self.top($0) && $0.x >= self.frame.minX + 100 && $0.x < self.frame.minX + 300 ? "T" : nil }
        XCTAssertEqual(found, [Band(key: "T", segments: [segment(.top, 98, 298)])])
        XCTAssertEqual(found[0].rects(in: frame, depth: 12), [CGRect(x: 198, y: 338, width: 200, height: 12)])
        XCTAssertEqual(bands { _ in nil }, [])
        XCTAssertEqual(SnapAreaBands.bands(perimeterOf: frame, step: 0) { _ in "x" }, [], "no step, no walk")
        XCTAssertEqual(SnapAreaBands.bands(perimeterOf: CGRect(x: 0, y: 0, width: 2, height: 300), step: 4) { _ in "x" }, [])
    }

    func testBandsSplitWhereActionChanges() {
        // The bottom edge in thirds, clear of the corners.
        let found = bands { point in
            guard self.bottom(point), point.x >= self.frame.minX + 20, point.x <= self.frame.maxX - 20 else { return nil }
            let x = point.x - self.frame.minX
            return x < 140 ? "first" : x < 260 ? "second" : "third"
        }
        // The walk runs clockwise, so along the bottom from right to left.
        XCTAssertEqual(found.map(\.key), ["third", "second", "first"])
        XCTAssertEqual(found.map(\.segments), [[segment(.bottom, 18, 142)], [segment(.bottom, 142, 262)], [segment(.bottom, 262, 382)]])
        XCTAssertEqual(found.flatMap { $0.rects(in: frame, depth: 12) },
                       [CGRect(x: 358, y: 50, width: 124, height: 12), CGRect(x: 238, y: 50, width: 120, height: 12),
                        CGRect(x: 118, y: 50, width: 120, height: 12)])
    }

    func testUnsetAreaLeavesAGap() {
        // The same thing at both ends of the left edge, nothing between.
        let found = bands { point in
            guard self.leftEdge(point) else { return nil }
            let y = point.y - self.frame.minY
            return (y >= 40 && y <= 80) || (y >= 200 && y <= 240) ? "L" : nil
        }
        XCTAssertEqual(found, [Band(key: "L", segments: [segment(.left, 38, 82)]),
                               Band(key: "L", segments: [segment(.left, 198, 242)])],
                       "two bands, not one stretched over the gap")
        XCTAssertEqual(found[0].rects(in: frame, depth: 12), [CGRect(x: 100, y: 88, width: 12, height: 44)])
    }

    func testBandsWrapEachCornerOnce() {
        // A 24 pt square in each corner, and the edges between them.
        let found = bands { point in
            let x = point.x - self.frame.minX, y = point.y - self.frame.minY
            let west = x < 24, east = x > 376, south = y < 24, north = y > 276
            if north && west { return "tl" }
            if north && east { return "tr" }
            if south && east { return "br" }
            if south && west { return "bl" }
            if self.top(point) { return "t" }
            if self.rightEdge(point) { return "r" }
            if self.bottom(point) { return "b" }
            if self.leftEdge(point) { return "l" }
            return nil
        }
        XCTAssertEqual(found.map(\.key), ["tl", "t", "tr", "r", "br", "b", "bl", "l"], "clockwise from the top left, each once")
        XCTAssertEqual(found[0].segments, [segment(.left, 278, 300), segment(.top, 0, 22)], "round the corner where the walk starts")
        XCTAssertEqual(found[2].segments, [segment(.top, 378, 400), segment(.right, 0, 22)])
        XCTAssertEqual(found[4].segments, [segment(.right, 278, 300), segment(.bottom, 0, 22)])
        XCTAssertEqual(found[6].segments, [segment(.bottom, 378, 400), segment(.left, 0, 22)])
        XCTAssertEqual(found[1].segments, [segment(.top, 22, 378)])
        XCTAssertEqual(found[0].rects(in: frame, depth: 12),
                       [CGRect(x: 100, y: 328, width: 12, height: 22), CGRect(x: 100, y: 338, width: 22, height: 12)])

        // One thing all the way round is one band.
        let ring = bands { _ in "all" }
        XCTAssertEqual(ring.count, 1)
        XCTAssertEqual(ring[0].segments.map(\.edge), [.top, .right, .bottom, .left])
    }

    func testNearestBand() {
        let found = [Band(key: "top", segments: [segment(.top, 0, 400)]),
                     Band(key: "left", segments: [segment(.left, 0, 300)]),
                     Band(key: "corner", segments: [segment(.right, 280, 300), segment(.bottom, 0, 20)])]
        func nearest(_ x: CGFloat, _ y: CGFloat) -> String? {
            SnapAreaBands.nearest(to: CGPoint(x: x, y: y), among: found, in: frame, depth: 12).map { found[$0].key }
        }
        XCTAssertEqual(nearest(300, 300), "top")
        XCTAssertEqual(nearest(120, 150), "left")
        XCTAssertEqual(nearest(480, 70), "corner", "either strip of a band counts")
        XCTAssertEqual(nearest(300, 345), "top", "inside a strip")
        XCTAssertNil(SnapAreaBands.nearest(to: .zero, among: [Band](), in: frame, depth: 12))
    }

    func testContentHasStripsLabelsAndTheLanding() {
        let found = [Band(key: "top", segments: [segment(.top, 100, 300)]),
                     Band(key: "corner", segments: [segment(.right, 280, 300), segment(.bottom, 0, 20)]),
                     Band(key: "plain", segments: [segment(.left, 100, 200)])]
        let landing = CGRect(x: 100, y: 50, width: 200, height: 300)
        let content = SnapAreaBands.content(bands: found, in: frame, depth: 12, nearest: 0, landing: landing) {
            $0 == "plain" ? (nil, nil) : ($0.uppercased(), nil)
        }
        XCTAssertEqual(content.areas.map(\.kind), [.landing, .band, .band, .band, .band, .label, .label])
        XCTAssertEqual(content.areas[0].frame, landing)
        XCTAssertEqual(content.areas[1].frame, CGRect(x: 200, y: 338, width: 200, height: 12))
        XCTAssertEqual(content.areas[5].title, "TOP")
        XCTAssertEqual(content.areas[6].title, "CORNER")
        // A label sits beside its strip, toward the middle, and inside the screen.
        let topLabel = content.areas[5].frame
        XCTAssertEqual(topLabel.size, SnapAreaBands.labelSize)
        XCTAssertEqual(topLabel.midX, 300)
        XCTAssertEqual(topLabel.maxY, 338 - 8, "below the strip on the top edge")
        XCTAssertTrue(frame.contains(content.areas[6].frame), "a corner's label stays on the screen")
        XCTAssertFalse(content.areas[6].frame.intersects(CGRect(x: 488, y: 50, width: 12, height: 20)))

        let none = SnapAreaBands.content(bands: found, in: frame, depth: 12, nearest: nil, landing: landing) { ($0, nil) }
        XCTAssertFalse(none.areas.contains { $0.kind == .landing }, "no landing when the cursor is on another screen")
        XCTAssertEqual(none.areas.filter { $0.kind == .label }.count, 3)
    }
}

final class SnapAreaPeekTests: XCTestCase {

    private final class Listener: SnapPeekDragListening {
        var began: [Bool] = []
        var ended = 0
        func dragBegan(alwaysShow: Bool) { began.append(alwaysShow) }
        func dragEnded() { ended += 1 }
    }

    private var savedSnapping: Bool?
    private var snapping: SnappingManager!
    private var screen: NSScreen!

    override func setUpWithError() throws {
        try super.setUpWithError()
        savedSnapping = Defaults.windowSnapping.enabled
        Defaults.windowSnapping.enabled = false
        snapping = SnappingManager()
        screen = try XCTUnwrap(NSScreen.screens.first)
    }

    override func tearDown() {
        snapping = nil
        Defaults.windowSnapping.enabled = savedSnapping
        super.tearDown()
    }

    func testBandsFromLiveDetectionMatchDefaults() throws {
        let peek = SnapAreaPeek()
        let clock = ContinuousClock()
        var found: [SnapAreaBand<SnapArea>] = []
        let elapsed = clock.measure { found = peek.bands(of: screen, snapping: snapping) }
        print("SnapAreaPeek sampled \(Int(screen.frame.width)) x \(Int(screen.frame.height)) at \(SnapAreaPeek.step) pt in \(elapsed)")
        XCTAssertFalse(found.isEmpty)
        // Each strip of each band lies where a drag snaps to that band's area.
        for band in found {
            for rect in band.rects(in: screen.frame, depth: 2) {
                let middle = CGPoint(x: min(max(rect.midX, screen.frame.minX + 1), screen.frame.maxX - 1),
                                     y: min(max(rect.midY, screen.frame.minY + 1), screen.frame.maxY - 1))
                XCTAssertEqual(snapping.snapAreaContainingCursor(priorSnapArea: nil, at: middle), band.key, "at \(middle)")
            }
            XCTAssertEqual(band.key.screen, screen)
        }
        try XCTSkipUnless(Defaults.landscapeSnapAreas.value == nil && Defaults.portraitSnapAreas.value == nil,
                          "the test host has snap areas of its own")
        XCTAssertEqual(Set(found.map(\.key.directional)), Set(Directional.cases), "every edge and corner has a band")
        for corner in [WindowAction.topLeft, .topRight, .bottomLeft, .bottomRight] {
            XCTAssertEqual(found.filter { $0.key.action == corner && $0.segments.count == 2 }.count, 1,
                           "\(corner.name) is one band round its corner")
        }
        XCTAssertGreaterThan(found.count, 8, "an edge that several actions share shows as several bands")

        // Kept until reset, then looked up afresh.
        XCTAssertEqual(peek.bands(of: screen, snapping: snapping), found)
        peek.reset()
        XCTAssertEqual(peek.bands(of: screen, snapping: snapping), found)
    }

    func testRectangleModeContentFollowsTheCursor() throws {
        let mode = SnapModes.rectangle
        XCTAssertTrue((mode as SnapMode) is SnapPeekProviding)
        XCTAssertTrue(mode.peekFollowsCursor)
        mode.peekWillShow()
        let frame = screen.frame
        let atLeft = CGPoint(x: frame.minX + 2, y: frame.midY + frame.height / 4)
        let contents = mode.peekContents(cursor: atLeft, snapping: snapping)
        XCTAssertEqual(contents.count, NSScreen.screens.count)
        let content = try XCTUnwrap(contents.first { $0.screen == screen }).content
        XCTAssertTrue(content.areas.contains { $0.kind == .band })
        XCTAssertEqual(content.areas.filter { $0.kind == .landing }.count, 1)
        XCTAssertEqual(content.areas.first?.kind, .landing, "drawn first, under the bands")

        let area = try XCTUnwrap(snapping.snapAreaContainingCursor(priorSnapArea: nil, at: atLeft))
        let window = Window(id: nil, rect: frame.insetBy(dx: frame.width / 4, dy: frame.height / 4))
        XCTAssertEqual(content.areas.first?.frame, snapping.getBoxRect(hotSpot: area, currentWindow: window),
                       "the landing is where a window dragged there would go")
        let labels = content.areas.filter { $0.kind == .label }
        XCTAssertFalse(labels.isEmpty)
        XCTAssertTrue(labels.allSatisfy { $0.title?.isEmpty == false })
        XCTAssertTrue(labels.contains { $0.image != nil })

        // Another place on the screen, another landing; the bands are the same.
        let atBottomRight = CGPoint(x: frame.maxX - 2, y: frame.minY + 2)
        let moved = try XCTUnwrap(mode.peekContents(cursor: atBottomRight, snapping: snapping).first { $0.screen == screen }).content
        XCTAssertNotEqual(moved.areas.first?.frame, content.areas.first?.frame)
        XCTAssertEqual(moved.areas.filter { $0.kind == .band }, content.areas.filter { $0.kind == .band })
        // Off every screen there is no landing.
        let off = try XCTUnwrap(mode.peekContents(cursor: CGPoint(x: -99999, y: -99999), snapping: snapping).first { $0.screen == screen })
        XCTAssertFalse(off.content.areas.contains { $0.kind == .landing })
    }

    func testRectangleModeTellsThePeekOfItsDrags() {
        let listener = Listener()
        let saved = SnapAreaPeek.shared.peek
        SnapAreaPeek.shared.peek = { listener }
        defer { SnapAreaPeek.shared.peek = saved }
        // Through the protocol, as the snapping manager calls it.
        let mode: SnapMode = SnapModes.rectangle
        mode.dragBegan(SnapDrag(manager: snapping, windowId: nil, windowElement: nil))
        XCTAssertEqual(listener.began, [false], "shown during a drag only while the modifiers are held")
        mode.dragEnded()
        XCTAssertEqual(listener.ended, 1)
    }

    func testWhitenedImageKeepsShapeAndTurnsWhite() throws {
        let image = WindowAction.leftHalf.image
        let white = SnapPeekView.whitened(image)
        XCTAssertEqual(white.size, image.size)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(white.tiffRepresentation)))
        var opaque = 0
        for x in 0..<bitmap.pixelsWide {
            for y in 0..<bitmap.pixelsHigh {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.9 else { continue }
                opaque += 1
                XCTAssertGreaterThan(color.redComponent, 0.95)
                XCTAssertGreaterThan(color.blueComponent, 0.95)
            }
        }
        XCTAssertGreaterThan(opaque, 0, "the picture is still there")
    }
}
