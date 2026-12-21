/// SnapModeTests.swift

import XCTest
@testable import Rectangle

final class SnapModeTests: XCTestCase {

    /// A mode whose one target covers the left half of the main screen's width.
    private final class HalfMode: SnapMode {
        let id = "test-half"
        let displayName = "Test Half"
        let frame = CGRect(x: 40, y: 50, width: 600, height: 400)
        var hasPreview = true
        var cursors: [CGPoint] = []
        var priors: [SnapTarget?] = []
        var previews = 0
        var began = 0
        var ended = 0
        var resized: [CGWindowID?] = []

        func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? {
            cursors.append(cursor)
            priors.append(prior)
            guard let screen = NSScreen.screens.first, cursor.x < screen.frame.midX else { return nil }
            return SnapTarget(screen: screen, placement: .frame(frame))
        }

        func previewRect(for target: SnapTarget, window: Window, drag: SnapDrag) -> CGRect? {
            previews += 1
            guard hasPreview, case .frame(let rect) = target.placement else { return nil }
            return rect
        }

        func dragBegan(_ drag: SnapDrag) { began += 1 }
        func dragEnded() { ended += 1 }
        func windowResized(_ drag: SnapDrag) { resized.append(drag.windowId) }
    }

    private final class WindowElement: AccessibilityElement {
        var currentFrame = CGRect(x: 120, y: 120, width: 800, height: 600)
        var writes: [CGRect] = []
        override var frame: CGRect { currentFrame }
        override func setFrame(_ frame: CGRect, adjustSizeFirst: Bool = true, adjustPosition: Bool = true) {
            currentFrame = frame
            writes.append(frame)
        }
    }

    private final class Manager: SnappingManager {
        var areaLookups = 0
        override func unsnapRestore(windowId: CGWindowID, currentRect: CGRect, cursorLoc: CGPoint?) {}
        override func snapAreaContainingCursor(priorSnapArea: SnapArea?, at loc: CGPoint) -> SnapArea? {
            areaLookups += 1
            return super.snapAreaContainingCursor(priorSnapArea: priorSnapArea, at: loc)
        }
    }

    private let windowId = CGWindowID.max
    private var savedSnappingEnabled: Bool?
    private var savedMode: String?
    private var savedModifiers = 0
    private var savedHaptic: Bool?
    private var savedRegistered: [SnapMode] = []
    private var savedDecorator: ((SnapMode) -> SnapMode)?
    private var savedActions: [CGWindowID: RectangleAction] = [:]
    private var savedRestoreRects: [CGWindowID: CGRect] = [:]

    override func setUp() {
        super.setUp()
        savedSnappingEnabled = Defaults.windowSnapping.enabled
        savedMode = Defaults.snapMode.value
        savedModifiers = Defaults.snapModifiers.value
        savedHaptic = Defaults.hapticFeedbackOnSnap.enabled
        savedRegistered = SnapModes.registered
        savedActions = AppDelegate.windowHistory.lastRectangleActions
        savedRestoreRects = AppDelegate.windowHistory.restoreRects
        // The manager listens for no events of its own: the tests hand it each one.
        Defaults.windowSnapping.enabled = false
        Defaults.hapticFeedbackOnSnap.enabled = false
        Defaults.snapModifiers.value = 0
        Defaults.snapMode.value = nil
        // Each test starts from the one mode every build has, whatever else this build registers.
        SnapModes.registered = [SnapModes.rectangle]
        savedDecorator = SnapModes.decorator
        SnapModes.decorator = nil
    }

    override func tearDown() {
        Defaults.windowSnapping.enabled = savedSnappingEnabled
        Defaults.snapMode.value = savedMode
        Defaults.snapModifiers.value = savedModifiers
        Defaults.hapticFeedbackOnSnap.enabled = savedHaptic
        SnapModes.registered = savedRegistered
        SnapModes.decorator = savedDecorator
        AppDelegate.windowHistory.lastRectangleActions = savedActions
        AppDelegate.windowHistory.restoreRects = savedRestoreRects
        super.tearDown()
    }

    // MARK: - Helpers

    private func use(_ mode: HalfMode) {
        SnapModes.registered.append(mode)
        Defaults.snapMode.value = mode.id
    }

    /// A manager holding a window that has moved since the press, as after a mouse down on its title bar.
    private func managerMidDrag() -> (Manager, WindowElement) {
        let manager = Manager()
        manager.beginNativeDrag()
        let element = WindowElement(AXUIElementCreateSystemWide())
        manager.windowElement = element
        manager.windowId = windowId
        manager.initialWindowRect = element.currentFrame.offsetBy(dx: -30, dy: -20)
        return (manager, element)
    }

    private func mouse(_ type: CGEventType, at point: CGPoint, flags: CGEventFlags = []) throws -> NSEvent {
        let cgEvent = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type,
                                            mouseCursorPosition: point, mouseButton: .left))
        cgEvent.flags = flags
        return try XCTUnwrap(NSEvent(cgEvent: cgEvent))
    }

    /// A modifier key going down or up with the cursor at `point`, leaving `flags` held.
    private func modifiers(_ flags: CGEventFlags, at point: CGPoint) throws -> NSEvent {
        let cgEvent = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 58, keyDown: !flags.isEmpty))
        cgEvent.type = .flagsChanged
        cgEvent.flags = flags
        cgEvent.location = point
        return try XCTUnwrap(NSEvent(cgEvent: cgEvent))
    }

    private func escape() throws -> NSEvent {
        let cgEvent = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true))
        return try XCTUnwrap(NSEvent(cgEvent: cgEvent))
    }

    /// Event locations, measured from the top left of the main screen: inside the test mode's target and
    /// outside it.
    private func points() throws -> (inside: CGPoint, alsoInside: CGPoint, outside: CGPoint) {
        let frame = try XCTUnwrap(NSScreen.screens.first).frame
        return (CGPoint(x: frame.width * 0.25, y: frame.height * 0.5),
                CGPoint(x: frame.width * 0.3, y: frame.height * 0.4),
                CGPoint(x: frame.width * 0.75, y: frame.height * 0.5))
    }

    // MARK: - Registry

    func testRegistryDefaultsToRectangle() {
        XCTAssertEqual(SnapModes.registered.map(\.id), ["rectangle"])
        XCTAssertEqual(SnapModes.activeId, "rectangle")
        XCTAssertTrue(SnapModes.active === SnapModes.rectangle)
        XCTAssertTrue(SnapModes.isActiveIdRegistered)
        XCTAssertTrue(Defaults.array.contains { $0.key == "snapMode" }, "the mode exports and imports")
    }

    func testRegisteredModeBecomesActiveById() {
        let mode = HalfMode()
        SnapModes.registered.append(mode)
        XCTAssertTrue(SnapModes.active === SnapModes.rectangle, "registering a mode does not select it")
        Defaults.snapMode.value = mode.id
        XCTAssertTrue(SnapModes.active === mode)
        XCTAssertTrue(SnapModes.mode(withId: "rectangle") === SnapModes.rectangle)
    }

    func testUnknownModeIdRunsRectangleAndIsReported() {
        Defaults.snapMode.value = "from-another-build"
        XCTAssertTrue(SnapModes.active === SnapModes.rectangle)
        XCTAssertFalse(SnapModes.isActiveIdRegistered)
        XCTAssertEqual(SnapModes.activeId, "from-another-build")
        XCTAssertEqual(Defaults.snapMode.value, "from-another-build", "the stored id is left alone")

        let model = SnapModePickerModel()
        XCTAssertTrue(model.isShown, "the picker appears so the unknown id can be seen and replaced")
        XCTAssertEqual(model.options.map(\.id), ["rectangle", "from-another-build"])
        XCTAssertEqual(model.selectedId, "from-another-build")
        model.selectedId = "rectangle"
        XCTAssertEqual(Defaults.snapMode.value, "rectangle")
        XCTAssertEqual(model.options.map(\.id), ["rectangle"])
        XCTAssertFalse(model.isShown)
    }

    // MARK: - Picker

    func testPickerHiddenWithOneMode() {
        let model = SnapModePickerModel()
        XCTAssertFalse(model.isShown)
        XCTAssertEqual(model.options, [.init(id: "rectangle", name: SnapModes.rectangle.displayName)])
        XCTAssertEqual(model.selectedId, "rectangle")
        XCTAssertNil(Defaults.snapMode.value, "showing the picker writes nothing")
    }

    func testPickerListsSelectsAndSyncs() {
        let mode = HalfMode()
        SnapModes.registered.append(mode)
        let model = SnapModePickerModel()
        XCTAssertTrue(model.isShown)
        XCTAssertEqual(model.options.map(\.name), [SnapModes.rectangle.displayName, "Test Half"])
        model.selectedId = mode.id
        XCTAssertEqual(Defaults.snapMode.value, mode.id)
        XCTAssertTrue(SnapModes.active === mode)

        Defaults.snapMode.value = "rectangle"
        NotificationCenter.default.post(name: .configImported, object: nil)
        XCTAssertEqual(model.selectedId, "rectangle", "an import is read back")
        XCTAssertEqual(Defaults.snapMode.value, "rectangle")
    }

    // MARK: - Targets

    func testSnapTargetRoundTripsASnapArea() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let area = SnapArea(screen: screen, directional: .l, action: .leftHalf)
        let target = SnapTarget(area)
        XCTAssertEqual(target.placement, .action(.leftHalf))
        XCTAssertEqual(target.action, .leftHalf)
        XCTAssertEqual(target.previewOrigin, .l)
        XCTAssertEqual(target.snapArea, area)

        let frameTarget = SnapTarget(screen: screen, placement: .frame(CGRect(x: 1, y: 2, width: 3, height: 4)))
        XCTAssertNil(frameTarget.action)
        XCTAssertNil(frameTarget.snapArea)
        XCTAssertNotEqual(frameTarget, SnapTarget(screen: screen, placement: .frame(CGRect(x: 1, y: 2, width: 3, height: 5))))
    }

    func testRectangleModeTargetsMatchSnapAreas() throws {
        let manager = Manager()
        let drag = SnapDrag(manager: manager, windowId: nil, windowElement: nil)
        let window = Window(id: nil, rect: CGRect(x: 100, y: 100, width: 800, height: 600))
        let frame = try XCTUnwrap(NSScreen.screens.first).frame
        var matched = 0
        // Every edge and corner, and the middle, where there is no snap area.
        for x in [frame.minX, frame.minX + 1, frame.midX, frame.maxX - 1, frame.maxX] {
            for y in [frame.minY, frame.minY + 1, frame.midY, frame.maxY - 1, frame.maxY] {
                let point = CGPoint(x: x, y: y)
                let area = manager.snapAreaContainingCursor(priorSnapArea: nil, at: point)
                let target = SnapModes.rectangle.target(at: point, drag: drag, prior: nil)
                XCTAssertEqual(target?.snapArea, area, "at \(point)")
                XCTAssertEqual(target?.action, area?.action, "at \(point)")
                guard let area, let target else { continue }
                matched += 1
                XCTAssertEqual(SnapModes.rectangle.previewRect(for: target, window: window, drag: drag),
                               manager.getBoxRect(hotSpot: area, currentWindow: window), "at \(point)")
            }
        }
        XCTAssertGreaterThanOrEqual(matched, 8, "the default snap areas cover the edges and corners")
        XCTAssertNil(SnapModes.rectangle.target(at: CGPoint(x: frame.midX, y: frame.midY), drag: drag, prior: nil))
    }

    func testRectangleModePassesThePriorSnapArea() throws {
        final class PriorManager: SnappingManager {
            var priors: [SnapArea?] = []
            override func snapAreaContainingCursor(priorSnapArea: SnapArea?, at loc: CGPoint) -> SnapArea? {
                priors.append(priorSnapArea)
                return nil
            }
        }
        let manager = PriorManager()
        let drag = SnapDrag(manager: manager, windowId: nil, windowElement: nil)
        let area = SnapArea(screen: try XCTUnwrap(NSScreen.screens.first), directional: .b, action: .firstThird)
        _ = SnapModes.rectangle.target(at: .zero, drag: drag, prior: SnapTarget(area))
        _ = SnapModes.rectangle.target(at: .zero, drag: drag, prior: nil)
        XCTAssertEqual(manager.priors, [area, nil])
    }

    // MARK: - The manager and the active mode

    func testManagerPreviewsAndCommitsTheActiveModesTarget() throws {
        let mode = HalfMode()
        use(mode)
        let (manager, element) = managerMidDrag()
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let at = try points()

        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        XCTAssertTrue(manager.windowMoving)
        XCTAssertEqual(manager.currentSnapTarget, SnapTarget(screen: screen, placement: .frame(mode.frame)))
        XCTAssertNil(manager.currentSnapArea, "a frame target is no snap area")
        XCTAssertEqual(mode.cursors.last, at.inside.screenFlipped, "the mode gets AppKit screen coordinates")
        XCTAssertEqual(manager.box?.realIsVisible, true)
        XCTAssertEqual(manager.areaLookups, 0, "snap areas are not consulted in another mode")
        XCTAssertTrue(element.writes.isEmpty, "nothing moves before the release")

        manager.handle(event: try mouse(.leftMouseUp, at: at.inside))
        XCTAssertEqual(element.writes, [mode.frame.screenFlipped])
        XCTAssertNil(manager.currentSnapTarget)
        XCTAssertNil(manager.windowElement)
        XCTAssertEqual(manager.areaLookups, 0)
    }

    func testEqualTargetsAreOneTarget() throws {
        let mode = HalfMode()
        use(mode)
        let (manager, _) = managerMidDrag()
        let at = try points()

        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        manager.handle(event: try mouse(.leftMouseDragged, at: at.alsoInside))
        XCTAssertEqual(mode.cursors.count, 2)
        XCTAssertEqual(mode.previews, 1, "the preview is asked for once per target")
        XCTAssertEqual(mode.priors.count, 2)
        XCTAssertNil(mode.priors[0])
        XCTAssertEqual(mode.priors[1], manager.currentSnapTarget)

        manager.handle(event: try mouse(.leftMouseDragged, at: at.outside))
        XCTAssertNil(manager.currentSnapTarget)
        XCTAssertEqual(manager.box?.realIsVisible, false, "leaving the target withdraws the preview")
        manager.handle(event: try mouse(.leftMouseUp, at: at.outside))
    }

    func testReleaseOutsideATargetPlacesNothing() throws {
        let mode = HalfMode()
        use(mode)
        let (manager, element) = managerMidDrag()
        let at = try points()

        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        manager.handle(event: try mouse(.leftMouseUp, at: at.outside))
        XCTAssertTrue(element.writes.isEmpty, "the release position decides, not the last drag")
        XCTAssertEqual(manager.box?.realIsVisible, false)
    }

    func testTargetWithoutAPreviewStillSnaps() throws {
        let mode = HalfMode()
        mode.hasPreview = false
        use(mode)
        let (manager, element) = managerMidDrag()
        let at = try points()

        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        XCTAssertNotEqual(manager.box?.realIsVisible, true)
        XCTAssertNotNil(manager.currentSnapTarget)
        manager.handle(event: try mouse(.leftMouseUp, at: at.inside))
        XCTAssertEqual(element.writes, [mode.frame.screenFlipped])
    }

    func testDragLifecycleCalls() throws {
        let mode = HalfMode()
        use(mode)
        let (manager, _) = managerMidDrag()
        let at = try points()

        XCTAssertEqual(mode.began, 0)
        manager.handle(event: try mouse(.leftMouseDragged, at: at.outside))
        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        XCTAssertEqual(mode.began, 1, "once per drag, when the window starts to move")
        XCTAssertEqual(mode.ended, 0)
        manager.handle(event: try mouse(.leftMouseUp, at: at.inside))
        XCTAssertEqual(mode.ended, 1)

        manager.handle(event: try mouse(.leftMouseUp, at: at.inside))
        XCTAssertEqual(mode.ended, 1, "a release with no drag ends nothing")
    }

    func testModeChangeDuringADragWaitsForTheNextDrag() throws {
        let mode = HalfMode()
        use(mode)
        let (manager, element) = managerMidDrag()
        let at = try points()

        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        Defaults.snapMode.value = "rectangle"
        manager.handle(event: try mouse(.leftMouseUp, at: at.inside))
        XCTAssertEqual(element.writes, [mode.frame.screenFlipped], "the drag ends in the mode it began in")
        XCTAssertEqual(mode.ended, 1)
        XCTAssertEqual(manager.areaLookups, 0)
    }

    func testAPressEndsADragWhoseReleaseWasLost() throws {
        let mode = HalfMode()
        use(mode)
        let (manager, _) = managerMidDrag()
        manager.handle(event: try mouse(.leftMouseDragged, at: try points().inside))
        XCTAssertEqual(mode.began, 1)
        manager.beginNativeDrag()
        XCTAssertEqual(mode.ended, 1)
        XCTAssertNil(manager.currentSnapTarget)
    }

    func testFramePlacementSetsFrameAndRestoreRect() throws {
        let mode = HalfMode()
        use(mode)
        let (manager, element) = managerMidDrag()
        let at = try points()

        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        manager.handle(event: try mouse(.leftMouseUp, at: at.inside))
        XCTAssertEqual(element.currentFrame, mode.frame.screenFlipped)
        let recorded = try XCTUnwrap(AppDelegate.windowHistory.lastRectangleActions[windowId])
        XCTAssertEqual(recorded.rect, element.currentFrame,
                       "the next drag finds the window where a snap left it, and restores its size")
        XCTAssertEqual(recorded.action, .specified)
    }

    func testModifiersAndEscapeApplyToAnyMode() throws {
        let mode = HalfMode()
        use(mode)
        let at = try points()

        Defaults.snapModifiers.value = Int(NSEvent.ModifierFlags.option.rawValue)
        var (manager, element) = managerMidDrag()
        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        XCTAssertNil(manager.currentSnapTarget, "no snap without the modifier")
        XCTAssertTrue(mode.cursors.isEmpty)
        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside, flags: .maskAlternate))
        XCTAssertNotNil(manager.currentSnapTarget)
        manager.handle(event: try mouse(.leftMouseUp, at: at.inside))
        XCTAssertTrue(element.writes.isEmpty, "released without the modifier")
        Defaults.snapModifiers.value = 0

        (manager, element) = managerMidDrag()
        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        XCTAssertNotNil(manager.currentSnapTarget)
        let ended = mode.ended
        manager.handle(event: try escape())
        XCTAssertNil(manager.currentSnapTarget)
        XCTAssertEqual(manager.box?.realIsVisible, false)
        XCTAssertEqual(mode.ended, ended + 1, "Escape ends the drag for the mode")
        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        XCTAssertNil(manager.currentSnapTarget, "the rest of the gesture stays cancelled")
        manager.handle(event: try mouse(.leftMouseUp, at: at.inside))
        XCTAssertTrue(element.writes.isEmpty)
        XCTAssertEqual(mode.ended, ended + 1)
    }

    func testModifierReleasedWithMouseStillWithdrawsPreview() throws {
        let mode = HalfMode()
        use(mode)
        let at = try points()
        Defaults.snapModifiers.value = Int(NSEvent.ModifierFlags.option.rawValue)
        let (manager, element) = managerMidDrag()

        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside, flags: .maskAlternate))
        XCTAssertNotNil(manager.currentSnapTarget)
        XCTAssertEqual(manager.box?.realIsVisible, true)
        manager.handle(event: try modifiers([], at: at.inside))
        XCTAssertNil(manager.currentSnapTarget, "Option is let go and the mouse has not moved")
        XCTAssertEqual(manager.box?.realIsVisible, false)
        manager.handle(event: try mouse(.leftMouseUp, at: at.inside))
        XCTAssertTrue(element.writes.isEmpty)
    }

    func testModifierPressedWithMouseStillShowsPreview() throws {
        let mode = HalfMode()
        use(mode)
        let at = try points()
        Defaults.snapModifiers.value = Int(NSEvent.ModifierFlags.option.rawValue)
        var (manager, element) = managerMidDrag()

        manager.handle(event: try modifiers(.maskAlternate, at: at.inside))
        XCTAssertNil(manager.currentSnapTarget, "the window has not started to move")
        XCTAssertFalse(manager.windowMoving, "a key alone starts no drag")
        XCTAssertTrue(mode.cursors.isEmpty)
        XCTAssertEqual(mode.began, 0)

        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        XCTAssertNil(manager.currentSnapTarget)
        manager.handle(event: try modifiers(.maskAlternate, at: at.inside))
        XCTAssertNotNil(manager.currentSnapTarget, "Option goes down and the mouse has not moved")
        XCTAssertEqual(manager.box?.realIsVisible, true)
        XCTAssertEqual(mode.cursors.count, 1, "asked where the cursor already is")
        manager.handle(event: try modifiers(.maskAlternate, at: at.inside))
        XCTAssertEqual(mode.previews, 1, "the same target is not previewed again")
        manager.handle(event: try mouse(.leftMouseUp, at: at.inside, flags: .maskAlternate))
        XCTAssertEqual(element.writes, [mode.frame.screenFlipped])

        // With no gesture in progress a modifier key does nothing.
        let idle = Manager()
        idle.handle(event: try modifiers(.maskAlternate, at: at.inside))
        XCTAssertNil(idle.currentSnapTarget)
        XCTAssertEqual(mode.began, 1)

        // After Escape the gesture stays cancelled whatever keys follow.
        Defaults.snapModifiers.value = 0
        (manager, element) = managerMidDrag()
        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        manager.handle(event: try escape())
        manager.handle(event: try modifiers(.maskShift, at: at.inside))
        XCTAssertNil(manager.currentSnapTarget)
        XCTAssertEqual(manager.box?.realIsVisible, false)
    }

    // MARK: - Resizes

    func testAResizeIsToldToTheModeOnReleaseAndIsNoDrag() throws {
        let mode = HalfMode()
        use(mode)
        let manager = Manager()
        manager.beginNativeDrag()
        let element = WindowElement(AXUIElementCreateSystemWide())
        manager.windowElement = element
        manager.windowId = windowId
        // The bottom right corner has been pulled out: the size differs and two edges stay where they were.
        manager.initialWindowRect = CGRect(origin: element.currentFrame.origin, size: CGSize(width: 700, height: 500))
        let at = try points()

        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        XCTAssertFalse(manager.windowMoving)
        XCTAssertTrue(mode.resized.isEmpty, "nothing until the release")
        manager.handle(event: try mouse(.leftMouseDragged, at: at.alsoInside))
        manager.handle(event: try mouse(.leftMouseUp, at: at.alsoInside))
        XCTAssertEqual(mode.resized, [windowId])
        XCTAssertEqual([mode.began, mode.ended], [0, 0], "a resize is no drag")
        XCTAssertTrue(mode.cursors.isEmpty, "and asks for no target")
        XCTAssertTrue(element.writes.isEmpty)

        // The next gesture starts clean: a click that changes nothing is no resize.
        manager.beginNativeDrag()
        manager.windowElement = element
        manager.windowId = windowId
        manager.initialWindowRect = element.currentFrame
        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        manager.handle(event: try mouse(.leftMouseUp, at: at.inside))
        XCTAssertEqual(mode.resized, [windowId])
    }

    func testAMoveIsNoResize() throws {
        let mode = HalfMode()
        use(mode)
        let (manager, _) = managerMidDrag()
        let at = try points()
        manager.handle(event: try mouse(.leftMouseDragged, at: at.outside))
        manager.handle(event: try mouse(.leftMouseUp, at: at.outside))
        XCTAssertEqual([mode.began, mode.ended], [1, 1])
        XCTAssertTrue(mode.resized.isEmpty)
    }

    // MARK: - The decorator

    /// A mode over another: the inner mode's target where it has one, and its own everywhere else.
    private final class Layer: SnapMode {
        let inner: SnapMode
        let frame = CGRect(x: 700, y: 60, width: 500, height: 300)
        var began = 0
        var ended = 0

        init(_ inner: SnapMode) { self.inner = inner }

        var id: String { inner.id }
        var displayName: String { inner.displayName }

        func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? {
            if let target = inner.target(at: cursor, drag: drag, prior: prior) { return target }
            return NSScreen.screens.first.map { SnapTarget(screen: $0, placement: .frame(frame)) }
        }

        func previewRect(for target: SnapTarget, window: Window, drag: SnapDrag) -> CGRect? {
            inner.previewRect(for: target, window: window, drag: drag)
        }

        func dragBegan(_ drag: SnapDrag) {
            began += 1
            inner.dragBegan(drag)
        }

        func dragEnded() {
            ended += 1
            inner.dragEnded()
        }

        func windowResized(_ drag: SnapDrag) {
            inner.windowResized(drag)
        }
    }

    func testWithoutADecoratorDragsSnapByTheActiveMode() {
        let mode = HalfMode()
        use(mode)
        XCTAssertNil(SnapModes.decorator)
        XCTAssertTrue(SnapModes.forDrags === mode)
    }

    func testADecoratedModeRunsTheDragAndTheActiveModeStays() throws {
        let mode = HalfMode()
        use(mode)
        var layers: [Layer] = []
        SnapModes.decorator = { inner in
            if let layer = layers.first(where: { $0.inner === inner }) { return layer }
            layers.append(Layer(inner))
            return layers[layers.count - 1]
        }
        XCTAssertTrue(SnapModes.active === mode, "the settings still see the active mode")
        let (manager, element) = managerMidDrag()
        let at = try points()

        manager.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        let layer = try XCTUnwrap(layers.first)
        XCTAssertEqual(layers.count, 1)
        XCTAssertTrue(layer.inner === mode)
        XCTAssertEqual([layer.began, mode.began], [1, 1])
        XCTAssertEqual(manager.currentSnapTarget?.placement, .frame(mode.frame), "the inner mode's target where it has one")

        manager.handle(event: try mouse(.leftMouseDragged, at: at.outside))
        XCTAssertEqual(manager.currentSnapTarget?.placement, .frame(layer.frame), "the decorator's own elsewhere")
        XCTAssertEqual(manager.box?.realIsVisible, true)

        manager.handle(event: try mouse(.leftMouseUp, at: at.outside))
        XCTAssertEqual(element.writes, [layer.frame.screenFlipped])
        XCTAssertEqual([layer.ended, mode.ended], [1, 1])

        // The decorator that was told the drag began is the one told it ended, whatever is set meanwhile.
        let (second, _) = managerMidDrag()
        second.handle(event: try mouse(.leftMouseDragged, at: at.inside))
        SnapModes.decorator = nil
        second.handle(event: try mouse(.leftMouseUp, at: at.inside))
        XCTAssertEqual([layer.began, layer.ended], [2, 2])
        XCTAssertTrue(SnapModes.forDrags === mode)
    }

    func testCurrentSnapAreaReadsAndWritesTheTarget() throws {
        let manager = Manager()
        let area = SnapArea(screen: try XCTUnwrap(NSScreen.screens.first), directional: .tl, action: .topLeft)
        manager.currentSnapArea = area
        XCTAssertEqual(manager.currentSnapTarget, SnapTarget(area))
        XCTAssertEqual(manager.currentSnapArea, area)
        manager.currentSnapArea = nil
        XCTAssertNil(manager.currentSnapTarget)
    }
}
