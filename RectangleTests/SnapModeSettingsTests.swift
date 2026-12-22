/// SnapModeSettingsTests.swift

import SwiftUI
import XCTest
@testable import Rectangle

extension XCTestCase {
    /// Puts back the settings that only the snap areas read once the test is over. The areas are restored as
    /// stored too: setting `typedValue` to nil stores "null", which other tests take for areas of the user's.
    func restoreSnapAreaSettingsAfterTest() {
        let edges = Defaults.snapBeforeReachingEdges.value
        let belowMenuBar = Defaults.cornerSnapAreaBelowMenuBar.enabled
        let cornerSize = Defaults.cornerSnapAreaSize.value
        let areas = [Defaults.landscapeSnapAreas, Defaults.portraitSnapAreas].map { ($0, $0.typedValue, $0.value) }
        addTeardownBlock {
            Defaults.snapBeforeReachingEdges.value = edges
            Defaults.cornerSnapAreaBelowMenuBar.enabled = belowMenuBar
            Defaults.cornerSnapAreaSize.value = cornerSize
            for (setting, typed, stored) in areas {
                setting.typedValue = typed
                setting.value = stored
            }
        }
    }
}

final class SnapModeSettingsTests: XCTestCase {

    /// A mode the pane knows nothing of, whose section tells when it comes and goes.
    private final class SectionMode: SnapMode {
        let id = "test-section"
        let displayName = "Test Section"
        var shown = 0
        var hidden = 0

        func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? { nil }

        func settingsSection() -> AnyView {
            AnyView(Section {
                Text("Test").onAppear { self.shown += 1 }.onDisappear { self.hidden += 1 }
            })
        }
    }

    /// A mode that says nothing of settings.
    private final class PlainMode: SnapMode {
        let id = "test-plain"
        let displayName = "Test Plain"
        func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? { nil }
    }

    private var savedSnappingEnabled: Bool?
    private var savedMode: String?
    private var savedRegistered: [SnapMode] = []

    override func setUp() {
        super.setUp()
        savedSnappingEnabled = Defaults.windowSnapping.enabled
        savedMode = Defaults.snapMode.value
        savedRegistered = SnapModes.registered
        Defaults.snapMode.value = nil
        SnapModes.registered = [SnapModes.rectangle]
    }

    override func tearDown() {
        SnapModes.registered = savedRegistered
        Defaults.snapMode.value = savedMode
        Defaults.windowSnapping.enabled = savedSnappingEnabled
        Notification.Name.windowSnapping.post(object: savedSnappingEnabled != false)
        super.tearDown()
    }

    /// Shows the Snap Areas pane in a window of its own, tall enough for all of it.
    private func showPane() -> NSWindow {
        restoreSnapAreaSettingsAfterTest()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 500, height: 2000), styleMask: [.titled],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SnapAreaSettingsView())
        layOut(window)
        return window
    }

    private func layOut(_ window: NSWindow) {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date())
        window.contentView?.layoutSubtreeIfNeeded()
    }

    /// Changes the mode from outside the pane, as an import does.
    private func select(_ id: String) {
        Defaults.snapMode.value = id
        NotificationCenter.default.post(name: .configImported, object: nil)
    }

    func testThePickedModeSuppliesTheSettings() {
        let mode = SectionMode()
        SnapModes.registered.append(mode)
        let model = SnapModePickerModel()
        XCTAssertTrue(model.selectedMode === SnapModes.rectangle)
        model.selectedId = mode.id
        XCTAssertTrue(model.selectedMode === mode)
        select("from-another-build")
        XCTAssertTrue(model.selectedMode === SnapModes.rectangle, "the mode that runs for an id nobody has")

        let areas = String(describing: SnapAreaModeSections.self)
        XCTAssertTrue(String(describing: SnapModes.rectangle.settingsSection()).contains(areas))
        XCTAssertFalse(String(reflecting: SnapAreaSettingsView.Body.self).contains(areas), "the pane names no mode's sections")
        XCTAssertTrue(String(describing: PlainMode().settingsSection()).contains("EmptyView"))
    }

    func testThePaneShowsThePickedModesSectionsAndResizes() {
        let mode = SectionMode()
        SnapModes.registered.append(mode)
        let window = showPane()
        defer { window.close() }
        XCTAssertEqual(mode.shown, 0, "another mode is picked")
        var resizes = 0
        let observer = NotificationCenter.default.addObserver(forName: .snapAreaSettingsNeedsResize, object: nil, queue: nil) { _ in resizes += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }

        select(mode.id)
        layOut(window)
        XCTAssertEqual(mode.shown, 1)
        XCTAssertEqual(mode.hidden, 0)
        XCTAssertEqual(resizes, 1)

        select("rectangle")
        layOut(window)
        XCTAssertEqual(mode.hidden, 1)
        XCTAssertEqual(resizes, 2)
    }

    func testSwitchingModesKeepsTheSnapAreaSettings() {
        let mode = SectionMode()
        SnapModes.registered.append(mode)
        restoreSnapAreaSettingsAfterTest()
        Defaults.snapBeforeReachingEdges.value = 35
        let areas: [Directional: SnapAreaConfig] = [.t: SnapAreaConfig(action: .leftHalf), .l: SnapAreaConfig(compound: .thirds)]
        Defaults.landscapeSnapAreas.typedValue = areas
        Defaults.portraitSnapAreas.typedValue = areas
        let window = showPane()
        defer { window.close() }
        for id in ["rectangle", mode.id, "rectangle"] {
            select(id)
            layOut(window)
            XCTAssertEqual(Defaults.snapBeforeReachingEdges.value, 35, id)
            for stored in [Defaults.landscapeSnapAreas.typedValue, Defaults.portraitSnapAreas.typedValue] {
                XCTAssertEqual(stored?.count, 2, id)
                XCTAssertEqual(stored?[.t]?.action, .leftHalf, id)
                XCTAssertEqual(stored?[.l]?.compound, .thirds, id)
            }
        }
    }

    /// A second view model in the pane would answer the setting too, and could ask about macOS's tiling twice.
    func testThePaneHasOneViewModel() {
        Defaults.windowSnapping.enabled = nil
        let window = showPane()
        defer { window.close() }
        var posts = 0
        let observer = NotificationCenter.default.addObserver(forName: .windowSnapping, object: nil, queue: nil) { _ in posts += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        Defaults.windowSnapping.enabled = false
        Notification.Name.windowSnapping.post(object: false)
        XCTAssertEqual(posts, 2, "the one above, and the pane's model passing it on once")
    }
}
