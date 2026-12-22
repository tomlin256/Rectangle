/// SnapZoneEditorTests.swift

import SwiftUI
import XCTest
@testable import Rectangle

final class ZoneEditorModelTests: XCTestCase {

    private let key = "snapZoneLayoutsTest"
    private var store: ZoneStore!
    private let usable = CGRect(x: 0, y: 0, width: 1000, height: 800)

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: key)
        store = ZoneStore(setting: JSONDefault<[String: ZoneLayout]>(key: key), center: NotificationCenter())
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: key)
        super.tearDown()
    }

    private func zone(_ minX: Int, _ minY: Int, _ maxX: Int, _ maxY: Int) -> Zone {
        Zone(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    /// A model of a 1000 by 800 pt display, where 1 pt across is 10 units and 1 pt down is 12.5.
    private func model(_ displayId: String? = "E", layout: ZoneLayout? = nil, isLandscape: Bool = true) throws -> ZoneEditorModel {
        if let layout { try store.save(layout, forDisplay: displayId) }
        return ZoneEditorModel(displayId: displayId, usableFrame: usable, isLandscape: isLandscape, store: store)
    }

    private func drag(_ model: ZoneEditorModel, from: CGPoint, to: CGPoint, snap: Bool = true) {
        model.mouseDown(at: from)
        model.mouseDragged(to: to, snap: snap)
        model.mouseUp(at: to, horizontal: false, snap: snap)
    }

    private func click(_ model: ZoneEditorModel, at point: CGPoint, horizontal: Bool = false, snap: Bool = false) {
        model.mouseDown(at: point)
        model.mouseUp(at: point, horizontal: horizontal, snap: snap)
    }

    func testGeometryAndLabels() throws {
        let model = try model()
        XCTAssertEqual(model.layout, .columns(2), "the display's stored layout, or the standard one")
        XCTAssertEqual(model.zoneFrames, [CGRect(x: 0, y: 0, width: 500, height: 800), CGRect(x: 500, y: 0, width: 500, height: 800)])
        XCTAssertEqual(model.x(ofUnits: 2500), 250)
        XCTAssertEqual(model.y(ofUnits: 2500), 600, "layout units count down from the top")
        XCTAssertEqual(model.units(of: CGPoint(x: 250, y: 600), across: .vertical), 2500)
        XCTAssertEqual(model.units(of: CGPoint(x: 250, y: 600), across: .horizontal), 2500)
        let line = model.line(of: ZoneDivider(axis: .vertical, position: 5000, start: 0, end: 10000))
        XCTAssertEqual(line.from, CGPoint(x: 500, y: 800))
        XCTAssertEqual(line.to, CGPoint(x: 500, y: 0))
        XCTAssertEqual(model.zoneLabels.map(\.title), ["1", "2"])
        XCTAssertEqual(model.zoneLabels.map(\.detail), ["500 × 800 · 50% × 100%", "500 × 800 · 50% × 100%"])
        XCTAssertFalse(model.isDirty)
        XCTAssertFalse(model.canUndo)

        let offset = ZoneEditorModel(displayId: "O", usableFrame: CGRect(x: 2000, y: -300, width: 1000, height: 800),
                                     isLandscape: false, store: store)
        XCTAssertEqual(offset.layout, .rows(2))
        XCTAssertEqual(offset.line(of: ZoneDivider(axis: .horizontal, position: 5000, start: 0, end: 10000)).from, CGPoint(x: 2000, y: 100))
    }

    func testHitFindsButtonThenDividerThenZone() throws {
        let model = try model()
        XCTAssertEqual(model.hit(at: CGPoint(x: 500, y: 400)), .mergeButton(ZonePair(first: 0, second: 1)), "the button, on the divider")
        XCTAssertEqual(model.hit(at: CGPoint(x: 510, y: 409)), .mergeButton(ZonePair(first: 0, second: 1)))
        let divider = ZoneDivider(axis: .vertical, position: 5000, start: 0, end: 10000)
        XCTAssertEqual(model.hit(at: CGPoint(x: 500, y: 100)), .divider(divider))
        XCTAssertEqual(model.hit(at: CGPoint(x: 506, y: 100)), .divider(divider), "within 6 pt")
        XCTAssertEqual(model.hit(at: CGPoint(x: 494, y: 700)), .divider(divider))
        XCTAssertEqual(model.hit(at: CGPoint(x: 507, y: 100)), .zone(1))
        XCTAssertEqual(model.hit(at: CGPoint(x: 493, y: 100)), .zone(0))
        XCTAssertEqual(model.hit(at: CGPoint(x: 0, y: 0)), .zone(0))
        XCTAssertNil(model.hit(at: CGPoint(x: 300, y: 820)), "above the usable frame, as in the menu bar")
        XCTAssertNil(model.hit(at: CGPoint(x: -10, y: 400)))

        // Where two dividers meet, the nearer one is taken.
        let grid = try self.model("G", layout: ZoneLayout(zones: [zone(0, 0, 5000, 5000), zone(5000, 0, 10000, 5000),
                                                                  zone(0, 5000, 5000, 10000), zone(5000, 5000, 10000, 10000)]))
        XCTAssertEqual(grid.hit(at: CGPoint(x: 504, y: 402)), .divider(ZoneDivider(axis: .horizontal, position: 5000, start: 0, end: 10000)))
        XCTAssertEqual(grid.hit(at: CGPoint(x: 502, y: 404)), .divider(ZoneDivider(axis: .vertical, position: 5000, start: 0, end: 10000)))
    }

    func testDragDividerMovesAndSnaps() throws {
        let model = try model()
        var changes = 0
        model.onChange = { changes += 1 }
        let grip = CGPoint(x: 500, y: 100)

        model.mouseDown(at: grip)
        XCTAssertEqual(model.draggedDivider?.position, 5000)
        model.mouseDragged(to: CGPoint(x: 700, y: 300), snap: true)
        XCTAssertEqual(model.layout.zones, [zone(0, 0, 7000, 10000), zone(7000, 0, 10000, 10000)], "nothing to snap to near 700")
        XCTAssertEqual(model.draggedDivider?.position, 7000)
        model.mouseDragged(to: CGPoint(x: 752, y: 300), snap: true)
        XCTAssertEqual(model.layout.zones[0].maxX, 7500, "within 8 pt of three quarters")
        model.mouseDragged(to: CGPoint(x: 759, y: 300), snap: true)
        XCTAssertEqual(model.layout.zones[0].maxX, 7590, "9 pt away is too far")
        model.mouseDragged(to: CGPoint(x: 336, y: 300), snap: true)
        XCTAssertEqual(model.layout.zones[0].maxX, 3333, "a third")
        model.mouseDragged(to: CGPoint(x: 10, y: 300), snap: true)
        XCTAssertEqual(model.layout.zones[0].maxX, 500, "no zone goes under the least width")
        model.mouseDragged(to: CGPoint(x: 5000, y: 300), snap: true)
        XCTAssertEqual(model.layout.zones[0].maxX, 9500)
        model.mouseDragged(to: CGPoint(x: 640, y: 300), snap: true)
        model.mouseUp(at: CGPoint(x: 640, y: 300), horizontal: false, snap: true)
        XCTAssertNil(model.draggedDivider)
        XCTAssertEqual(model.layout.zones, [zone(0, 0, 6400, 10000), zone(6400, 0, 10000, 10000)])
        XCTAssertNoThrow(try model.layout.validate())
        XCTAssertGreaterThanOrEqual(changes, 6)
        XCTAssertTrue(model.isDirty)

        // The whole drag is one step to undo.
        XCTAssertTrue(model.canUndo)
        model.undo()
        XCTAssertEqual(model.layout, .columns(2))
        XCTAssertFalse(model.canUndo)

        // A divider put back where it was is no edit; nor is a drag with no divider under it.
        drag(model, from: grip, to: CGPoint(x: 501, y: 100))
        XCTAssertEqual(model.layout, .columns(2), "1 pt from the half snaps back to it")
        XCTAssertFalse(model.canUndo)
        model.mouseDragged(to: CGPoint(x: 800, y: 100), snap: true)
        XCTAssertEqual(model.layout, .columns(2))

        // Another divider on the same axis is a snap position too.
        let rows = try self.model("R", layout: ZoneLayout(zones: [zone(0, 0, 4000, 5000), zone(4000, 0, 10000, 5000),
                                                                  zone(0, 5000, 6000, 10000), zone(6000, 5000, 10000, 10000)]))
        drag(rows, from: CGPoint(x: 400, y: 500), to: CGPoint(x: 596, y: 500))
        XCTAssertEqual(rows.layout.zones[0].maxX, 6000, "lines up with the divider of the row below")
        XCTAssertEqual(rows.layout.zones[2].maxX, 6000, "which did not move")
        // Taken clear of the combine button in the middle of the left column's edge.
        drag(rows, from: CGPoint(x: 100, y: 400), to: CGPoint(x: 100, y: 203))
        XCTAssertEqual(rows.layout.zones.map(\.maxY), [7500, 7500, 10000, 10000], "a horizontal divider snaps down the other axis")
    }

    func testCommandDisablesSnap() throws {
        let model = try model()
        drag(model, from: CGPoint(x: 500, y: 100), to: CGPoint(x: 752, y: 100), snap: false)
        XCTAssertEqual(model.layout.zones[0].maxX, 7520)
        XCTAssertEqual(model.snapped(7590, axis: .vertical), 7520, "the divider left at 7520 is a snap position for others")

        // On 1000 pt across, 8 pt is 80 units; on 800 pt down, 100.
        let fresh = try self.model("F")
        XCTAssertEqual(fresh.snapped(7520, axis: .vertical), 7500)
        XCTAssertEqual(fresh.snapped(7590, axis: .vertical), 7590)
        XCTAssertEqual(fresh.snapped(4900, axis: .horizontal), 5000, "exactly 8 pt away still snaps")
        XCTAssertEqual(fresh.snapped(4890, axis: .horizontal), 4890)
        XCTAssertEqual(fresh.snapped(1210, axis: .vertical, extra: [1250]), 1250)
        XCTAssertEqual(fresh.snapped(5040, axis: .vertical, excluding: ZoneDivider(axis: .vertical, position: 5000, start: 0, end: 10000)),
                       5000, "the half is a snap position whatever divider is held")
        click(fresh, at: CGPoint(x: 252, y: 300), snap: false)
        XCTAssertEqual(fresh.layout.zones[0].maxX, 2520, "a split lands where it is clicked")
    }

    func testClickSplitsVerticallyShiftHorizontally() throws {
        let model = try model()
        click(model, at: CGPoint(x: 200, y: 300))
        XCTAssertEqual(model.layout.zones, [zone(0, 0, 2000, 10000), zone(2000, 0, 5000, 10000), zone(5000, 0, 10000, 10000)])
        // With Shift the line runs across: 200 pt from the bottom of 800 is 7500 units from the top.
        click(model, at: CGPoint(x: 800, y: 200), horizontal: true)
        XCTAssertEqual(model.layout.zones, [zone(0, 0, 2000, 10000), zone(2000, 0, 5000, 10000),
                                            zone(5000, 0, 10000, 7500), zone(5000, 7500, 10000, 10000)])
        XCTAssertNoThrow(try model.layout.validate())
        XCTAssertEqual(model.zoneLabels.count, 4)

        // A split snaps to the middle of its zone and to the layout's fractions.
        let snapping = try self.model("S")
        click(snapping, at: CGPoint(x: 255, y: 300), snap: true)
        XCTAssertEqual(snapping.layout.zones[0].maxX, 2500, "the middle of the left column")
        click(snapping, at: CGPoint(x: 870, y: 300), snap: true)
        XCTAssertEqual(snapping.layout.zones.map(\.maxX), [2500, 5000, 8700, 10000], "no snap position within 8 pt of 870")

        // Too near an edge there is no room for a zone, and nothing happens.
        let tight = try self.model("T")
        XCTAssertNil(tight.splitPreview(at: CGPoint(x: 20, y: 300), horizontal: false, snap: false))
        click(tight, at: CGPoint(x: 20, y: 300))
        XCTAssertEqual(tight.layout, .columns(2))
        XCTAssertFalse(tight.canUndo)
        XCTAssertFalse(tight.split(at: CGPoint(x: 300, y: 900), horizontal: false, snap: false), "outside the usable frame")

        // The preview is the line the click would draw, the height or width of the zone.
        let preview = try XCTUnwrap(tight.splitPreview(at: CGPoint(x: 700, y: 300), horizontal: false, snap: false))
        XCTAssertEqual(preview.index, 1)
        XCTAssertEqual(preview.position, 7000)
        XCTAssertEqual([preview.from, preview.to], [CGPoint(x: 700, y: 800), CGPoint(x: 700, y: 0)])
        let across = try XCTUnwrap(tight.splitPreview(at: CGPoint(x: 700, y: 600), horizontal: true, snap: false))
        XCTAssertEqual([across.from, across.to], [CGPoint(x: 500, y: 600), CGPoint(x: 1000, y: 600)])
        XCTAssertNil(tight.splitPreview(at: CGPoint(x: 500, y: 100), horizontal: false, snap: false), "on a divider")
        XCTAssertEqual(tight.layout, .columns(2), "a preview changes nothing")
    }

    func testMergeButtonsMatchMergeablePairs() throws {
        let model = try model(layout: .columns(3))
        let buttons = model.mergeButtons
        XCTAssertEqual(buttons.map(\.pair), model.layout.mergeablePairs())
        XCTAssertEqual(buttons.map(\.pair), [ZonePair(first: 0, second: 1), ZonePair(first: 1, second: 2)])
        XCTAssertEqual(buttons.map(\.center), [CGPoint(x: 333.3, y: 400), CGPoint(x: 666.6, y: 400)], "the middle of each shared edge")

        model.mouseDown(at: buttons[1].center)
        model.mouseUp(at: buttons[1].center, horizontal: false, snap: true)
        XCTAssertEqual(model.layout.zones, [zone(0, 0, 3333, 10000), zone(3333, 0, 10000, 10000)], "combined, and not split by the release")
        XCTAssertNil(model.draggedDivider)
        model.undo()
        XCTAssertEqual(model.layout, .columns(3))

        // Zones stacked in a column have their button on the horizontal edge between them.
        let rows = try self.model("R", layout: .rows(2), isLandscape: false)
        XCTAssertEqual(rows.mergeButtons.map(\.center), [CGPoint(x: 500, y: 400)])
        rows.merge(ZonePair(first: 0, second: 1))
        XCTAssertEqual(rows.layout, .columns(1))
        XCTAssertTrue(rows.mergeButtons.isEmpty)
        rows.merge(ZonePair(first: 0, second: 1))
        XCTAssertEqual(rows.layout, .columns(1), "a pair that is not there changes nothing")
    }

    func testSelectionTogglesZonesOnly() throws {
        let model = try model(layout: .columns(3))
        var changes = 0
        model.onChange = { changes += 1 }
        XCTAssertEqual(model.selection, [])
        XCTAssertEqual(model.zonesToEven, [0, 1, 2], "with none selected, every zone")

        XCTAssertTrue(model.toggleSelection(at: CGPoint(x: 100, y: 300)))
        XCTAssertEqual(model.selection, [0])
        XCTAssertTrue(model.toggleSelection(at: CGPoint(x: 500, y: 300)))
        XCTAssertEqual(model.selection, [0, 1])
        XCTAssertEqual(model.zonesToEven, [0, 1])
        XCTAssertTrue(model.toggleSelection(at: CGPoint(x: 100, y: 700)))
        XCTAssertEqual(model.selection, [1], "a second toggle takes the zone out")
        XCTAssertEqual(changes, 3)

        XCTAssertFalse(model.toggleSelection(at: CGPoint(x: 333, y: 100)), "on a divider")
        XCTAssertFalse(model.toggleSelection(at: model.mergeButtons[0].center), "on a combine button")
        XCTAssertFalse(model.toggleSelection(at: CGPoint(x: 2000, y: 100)), "outside the display")
        XCTAssertEqual(model.selection, [1])
        XCTAssertEqual(model.layout, .columns(3), "selecting never edits the layout")
        XCTAssertFalse(model.canUndo)
        XCTAssertEqual(changes, 3)

        model.clearSelection()
        XCTAssertEqual(model.selection, [])
        XCTAssertEqual(changes, 4)
        model.clearSelection()
        XCTAssertEqual(changes, 4, "nothing changed, so nothing to redraw")
    }

    func testMakeEvenActsOnTheSelectionOrOnEveryZone() throws {
        let uneven = ZoneLayout(zones: [zone(0, 0, 2000, 10000), zone(2000, 0, 5000, 10000), zone(5000, 0, 10000, 10000)])
        let model = try model(layout: uneven)
        XCTAssertTrue(model.canMakeEven(.vertical))
        XCTAssertFalse(model.canMakeEven(.horizontal))
        XCTAssertFalse(model.makeEven(.horizontal))
        XCTAssertFalse(model.canUndo, "a refused edit leaves nothing to undo")

        XCTAssertTrue(model.makeEven(.vertical))
        XCTAssertEqual(model.layout, .columns(3))
        XCTAssertFalse(model.canMakeEven(.vertical), "already even")
        XCTAssertFalse(model.makeEven(.vertical))
        model.undo()
        XCTAssertEqual(model.layout, uneven, "one edit to undo")
        XCTAssertFalse(model.canUndo)

        model.toggleSelection(at: CGPoint(x: 100, y: 300))
        model.toggleSelection(at: CGPoint(x: 300, y: 300))
        XCTAssertEqual(model.selection, [0, 1])
        XCTAssertTrue(model.makeEven(.vertical))
        XCTAssertEqual(model.layout.zones.map(\.maxX), [2500, 5000, 10000], "the third zone is not selected and keeps its size")
        XCTAssertEqual(model.selection, [0, 1], "the selection stays, to even the other way next")
        XCTAssertTrue(model.isDirty)
        try model.save()
        XCTAssertEqual(store.layout(forDisplay: "E", isLandscape: true).zones.map(\.maxX), [2500, 5000, 10000])

        // Nothing is selected or made even while a divider is held.
        model.clearSelection()
        model.mouseDown(at: CGPoint(x: 250, y: 100))
        XCTAssertNotNil(model.draggedDivider)
        XCTAssertFalse(model.canMakeEven(.vertical))
        XCTAssertFalse(model.makeEven(.vertical))
        XCTAssertFalse(model.toggleSelection(at: CGPoint(x: 100, y: 300)))
        model.mouseUp(at: CGPoint(x: 250, y: 100), horizontal: false, snap: false)
        XCTAssertTrue(model.canMakeEven(.vertical))
        XCTAssertEqual(model.selection, [])
    }

    func testSelectionEmptiesWhenTheNumberOfZonesChanges() throws {
        let model = try model(layout: .columns(3))
        func select() {
            model.clearSelection()
            model.toggleSelection(at: CGPoint(x: 100, y: 300))
            model.toggleSelection(at: CGPoint(x: 900, y: 300))
        }
        select()
        XCTAssertEqual(model.selection, [0, model.layout.zones.count - 1])

        drag(model, from: CGPoint(x: 333, y: 100), to: CGPoint(x: 400, y: 100), snap: false)
        XCTAssertEqual(model.layout.zones[0].maxX, 4000)
        XCTAssertEqual(model.selection, [0, 2], "a moved divider leaves each zone its index")
        model.undo()
        XCTAssertEqual(model.selection, [0, 2], "and so does undoing the move")

        click(model, at: CGPoint(x: 500, y: 300))
        XCTAssertEqual(model.layout.zones.count, 4)
        XCTAssertEqual(model.selection, [], "a split")
        select()
        model.merge(ZonePair(first: 1, second: 2))
        XCTAssertEqual(model.layout.zones.count, 3)
        XCTAssertEqual(model.selection, [], "a combine")
        select()
        model.undo()
        XCTAssertEqual(model.layout.zones.count, 4)
        XCTAssertEqual(model.selection, [], "an undo that brings a zone back")
        select()
        model.reset()
        XCTAssertEqual(model.layout, .columns(2))
        XCTAssertEqual(model.selection, [], "a reset to fewer zones")
    }

    func testUndoRestoresEachEdit() throws {
        let model = try model()
        var history = [model.layout]
        click(model, at: CGPoint(x: 200, y: 300))
        history.append(model.layout)
        drag(model, from: CGPoint(x: 500, y: 100), to: CGPoint(x: 640, y: 100))
        history.append(model.layout)
        model.merge(ZonePair(first: 0, second: 1))
        history.append(model.layout)
        model.reset()
        history.append(model.layout)
        XCTAssertEqual(Set(history.map(\.zones)).count, 4, "each edit changed the layout; the reset went back to the first")

        for expected in history.dropLast().reversed() {
            XCTAssertTrue(model.canUndo)
            model.undo()
            XCTAssertEqual(model.layout, expected)
        }
        XCTAssertFalse(model.canUndo)
        XCTAssertFalse(model.isDirty)
        model.undo()
        XCTAssertEqual(model.layout, .columns(2), "nothing left to undo")

        // Undo waits for a held divider to be let go.
        model.mouseDown(at: CGPoint(x: 500, y: 100))
        model.mouseDragged(to: CGPoint(x: 640, y: 100), snap: false)
        model.undo()
        XCTAssertEqual(model.layout.zones[0].maxX, 6400)
        model.mouseUp(at: CGPoint(x: 640, y: 100), horizontal: false, snap: false)
        model.undo()
        XCTAssertEqual(model.layout, .columns(2))
    }

    func testResetGivesDefault() throws {
        let landscape = try model(layout: .columns(3))
        landscape.reset()
        XCTAssertEqual(landscape.layout, .columns(2))
        XCTAssertTrue(landscape.isDirty)
        XCTAssertTrue(landscape.canUndo, "a reset is an edit like any other")
        landscape.reset()
        landscape.undo()
        XCTAssertEqual(landscape.layout, .columns(3), "a second reset changed nothing and left nothing to undo")

        let portrait = try self.model("P", layout: .columns(3), isLandscape: false)
        portrait.reset()
        XCTAssertEqual(portrait.layout, .rows(2))
        XCTAssertEqual(store.layout(forDisplay: "P", isLandscape: false), .columns(3), "nothing is stored until it is saved")
    }

    func testDoneSavesAndCancelDiscards() throws {
        let edited = try model("A")
        click(edited, at: CGPoint(x: 200, y: 300))
        XCTAssertFalse(store.hasLayout(forDisplay: "A"), "an edit alone stores nothing: cancelling is closing without saving")
        try edited.save()
        XCTAssertEqual(store.layout(forDisplay: "A", isLandscape: true), edited.layout)
        XCTAssertEqual(store.layout(forDisplay: "A", isLandscape: true).zones.count, 3)

        // A display that was not edited gets no layout of its own.
        let untouched = try model("B")
        try untouched.save()
        XCTAssertFalse(store.hasLayout(forDisplay: "B"))
        // Edited and then undone is not edited.
        click(untouched, at: CGPoint(x: 200, y: 300))
        untouched.undo()
        try untouched.save()
        XCTAssertFalse(store.hasLayout(forDisplay: "B"))

        // A display with no id cannot store a layout, and says so.
        let nameless = try model(nil)
        try nameless.save()
        click(nameless, at: CGPoint(x: 200, y: 300))
        XCTAssertThrowsError(try nameless.save()) { XCTAssertEqual($0 as? ZoneStoreError, .noDisplayId) }
    }

    func testEachDisplayEditsItsOwnLayout() throws {
        let first = try model("A")
        let second = try model("B", layout: .rows(3), isLandscape: false)
        let session = ZoneEditorSession(models: [first, second])
        XCTAssertFalse(session.isDirty)

        click(first, at: CGPoint(x: 200, y: 300))
        XCTAssertEqual(second.layout, .rows(3), "the other display's zones do not move")
        XCTAssertTrue(session.isDirty)
        try session.save()
        XCTAssertEqual(store.layout(forDisplay: "A", isLandscape: true).zones.count, 3)
        XCTAssertEqual(store.layout(forDisplay: "B", isLandscape: false), .rows(3))

        second.merge(ZonePair(first: 0, second: 1))
        try session.save()
        XCTAssertEqual(store.layout(forDisplay: "B", isLandscape: false).zones.count, 2)
        XCTAssertEqual(store.layout(forDisplay: "A", isLandscape: true).zones.count, 3)

        // One display that cannot be saved stops the session's save.
        let nameless = try model(nil)
        click(nameless, at: CGPoint(x: 200, y: 300))
        XCTAssertThrowsError(try ZoneEditorSession(models: [nameless, first]).save())
    }
}

final class ZoneEditingEntryTests: XCTestCase {

    private final class EditingMode: SnapMode, SnapPeekProviding, SnapModeEditing {
        let id = "test-editing"
        let displayName = "Test Editing"
        let editTitle = "Edit Test…"
        var edits = 0
        func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? { nil }
        func peekContents(cursor: CGPoint, snapping: SnappingManager) -> [(screen: NSScreen, content: SnapPeekContent)] { [] }
        func beginEditing() { edits += 1 }
    }

    private final class Editor: ZoneEditing {
        var begun = 0
        func begin() { begun += 1 }
    }

    private let held: NSEvent.ModifierFlags = [.control, .option]
    private let key = "snapZoneLayoutsTest"
    private var presenter: RecordingPeekPresenter!
    private var scheduler: ManualPeekScheduler!
    private var activeMode: SnapMode!
    private var snapping: SnappingManager!
    private var peek: SnapPeekManager!
    private var savedSnapping: Bool?

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: key)
        savedSnapping = Defaults.windowSnapping.enabled
        Defaults.windowSnapping.enabled = false
        presenter = RecordingPeekPresenter()
        scheduler = ManualPeekScheduler()
        activeMode = EditingMode()
        snapping = SnappingManager()
        snapping.isFullScreen = false
        peek = SnapPeekManager(presenter: presenter, scheduler: scheduler,
                               settings: { .init(enabled: true, modifiers: [.control, .option], holdDelay: 0.3) },
                               activeMode: { [unowned self] in self.activeMode }, cursor: { .zero })
        peek.attach(snapping: snapping)
    }

    override func tearDown() {
        peek = nil
        snapping = nil
        Defaults.windowSnapping.enabled = savedSnapping
        UserDefaults.standard.removeObject(forKey: key)
        super.tearDown()
    }

    private func showByHolding() {
        peek.handle(.flags(held))
        scheduler.fireLast()
    }

    func testEditOfferedOnlyByAnEditingMode() {
        let mode = activeMode as! EditingMode
        showByHolding()
        XCTAssertEqual(presenter.editTitles, ["Edit Test…"])

        // The button opens the editor and takes the peek down.
        presenter.edit?.action()
        XCTAssertEqual(mode.edits, 1)
        XCTAssertFalse(peek.isShown)
        XCTAssertEqual(presenter.hides, 1)
        peek.handle(.flags([]))

        // During a drag the mouse is busy, so no button.
        peek.dragBegan(alwaysShow: true)
        XCTAssertEqual(presenter.editTitles, ["Edit Test…", nil])
        peek.dragEnded()

        // A mode with no editor offers none: the Rectangle mode, here.
        activeMode = SnapModes.rectangle
        XCTAssertFalse(SnapModes.rectangle is SnapModeEditing)
        showByHolding()
        XCTAssertEqual(presenter.editTitles.count, 3)
        XCTAssertNil(presenter.editTitles[2])
        peek.editRequested()
        XCTAssertTrue(peek.isShown, "with no editor a request for one does nothing")
    }

    func testAClickOnTheEditButtonIsNotAClickElsewhere() throws {
        let panel = SnapPeekEditPanel()
        defer { panel.close() }
        var clicks = 0
        panel.show(title: "Edit Test…", action: { clicks += 1 }, on: try XCTUnwrap(NSScreen.screens.first))
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertGreaterThan(panel.frame.width, 60, "wide enough for its title")

        func mouseDown(_ type: NSEvent.EventType, in window: NSWindow?) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: 5, y: 5), modifierFlags: [.control],
                                             timestamp: 1, windowNumber: window?.windowNumber ?? 0, context: nil,
                                             eventNumber: 1, clickCount: 1, pressure: 1))
        }
        // Either button counts, since Control is usually down.
        panel.button.mouseDown(with: try mouseDown(.leftMouseDown, in: panel))
        panel.button.rightMouseDown(with: try mouseDown(.rightMouseDown, in: panel))
        XCTAssertEqual(clicks, 2)

        // The peek ignores a press on the panel, so the button is still there to take it.
        showByHolding()
        peek.handle(event: try mouseDown(.leftMouseDown, in: panel))
        XCTAssertTrue(peek.isShown)
        peek.handle(event: try mouseDown(.leftMouseDown, in: nil))
        XCTAssertFalse(peek.isShown, "a press anywhere else takes the peek down")
    }

    func testSuspendedPeekShowsNothing() {
        showByHolding()
        XCTAssertTrue(peek.isShown)
        peek.isSuspended = true
        XCTAssertFalse(peek.isShown, "suspending takes it down")
        XCTAssertEqual(presenter.hides, 1)
        peek.handle(.flags([]))
        showByHolding()
        peek.dragBegan(alwaysShow: true)
        XCTAssertEqual(presenter.shows.count, 1, "nothing brings it up while suspended")
        peek.dragEnded()
        peek.isSuspended = false
        peek.handle(.flags([]))
        showByHolding()
        XCTAssertEqual(presenter.shows.count, 2)
    }

    func testMenuItemFollowsTheActiveMode() throws {
        let mode = activeMode as! EditingMode
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "First", action: nil, keyEquivalent: ""))
        let anchor = NSMenuItem(title: "Ignore", action: nil, keyEquivalent: "")
        menu.addItem(anchor)
        let snapMenu = SnapModeMenu(activeMode: { [unowned self] in self.activeMode })

        snapMenu.update(in: menu, before: anchor)
        snapMenu.update(in: menu, before: anchor)
        XCTAssertEqual(menu.items.map(\.title), ["First", "Edit Test…", "Ignore"], "added once, before the anchor")
        XCTAssertFalse(snapMenu.item.isHidden)
        XCTAssertTrue(snapMenu.item.isEnabled)
        let action = try XCTUnwrap(snapMenu.item.action)
        XCTAssertTrue(NSApp.sendAction(action, to: snapMenu.item.target, from: snapMenu.item))
        XCTAssertEqual(mode.edits, 1)

        activeMode = SnapModes.rectangle
        snapMenu.update(in: menu, before: anchor)
        XCTAssertTrue(snapMenu.item.isHidden, "no editor, no item")
        snapMenu.edit(nil)
        XCTAssertEqual(mode.edits, 1)

        // With no anchor in the menu it goes at the end.
        let other = NSMenu()
        other.addItem(NSMenuItem(title: "Only", action: nil, keyEquivalent: ""))
        let appended = SnapModeMenu(activeMode: { mode })
        appended.update(in: other, before: anchor)
        XCTAssertEqual(other.items.map(\.title), ["Only", "Edit Test…"])
    }

    func testZoneModeOpensItsEditorAndHasSettings() {
        let editor = Editor()
        let store = ZoneStore(setting: JSONDefault<[String: ZoneLayout]>(key: key), center: NotificationCenter())
        let mode = ZoneSnapMode(store: store, peek: { [unowned self] in self.peek }, editor: { editor })
        XCTAssertTrue((mode as SnapMode) is SnapModeEditing)
        XCTAssertTrue((mode as SnapMode) is SnapModeSettingsProviding)
        XCTAssertFalse((SnapModes.rectangle as SnapMode) is SnapModeEditing, "it has settings and no editor")
        XCTAssertFalse(mode.editTitle.isEmpty)
        mode.beginEditing()
        XCTAssertEqual(editor.begun, 1)
        _ = mode.settingsSection()

        // In Zone mode the held peek offers the button with the mode's title.
        activeMode = mode
        showByHolding()
        XCTAssertEqual(presenter.editTitles, [mode.editTitle])
        presenter.edit?.action()
        XCTAssertEqual(editor.begun, 2)
    }

    func testEditorOpensAWindowPerScreenSavesAndCloses() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let displayId = try XCTUnwrap(ZoneStore.displayId(of: screen))
        let store = ZoneStore(setting: JSONDefault<[String: ZoneLayout]>(key: key), center: NotificationCenter())
        let editor = ZoneEditor(store: store, peek: { [unowned self] in self.peek })
        var failures: [Error] = []
        editor.reportFailure = { failures.append($0) }
        defer { editor.cancel() }

        showByHolding()
        editor.begin(on: [screen])
        XCTAssertTrue(editor.isEditing)
        XCTAssertTrue(peek.isSuspended, "the peek stays down while the zones are edited")
        XCTAssertFalse(peek.isShown)
        XCTAssertEqual(editor.windows.count, 1)
        let window = try XCTUnwrap(editor.windows.first)
        XCTAssertEqual(window.frame, screen.frame)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(window.canBecomeKey)
        XCTAssertEqual(window.editorView.model.usableFrame, screen.adjustedVisibleFrame())
        XCTAssertEqual(window.editorView.model.displayId, displayId)
        editor.begin(on: [screen])
        XCTAssertEqual(editor.windows.count, 1, "one edit at a time")

        // Cancel closes and stores nothing.
        window.editorView.model.reset()
        window.editorView.model.merge(ZonePair(first: 0, second: 1))
        XCTAssertEqual(window.editorView.model.layout, .columns(1))
        window.editorView.onCancel?()
        XCTAssertFalse(editor.isEditing)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(peek.isSuspended)
        XCTAssertFalse(store.hasLayout(forDisplay: displayId))

        // Done stores and closes.
        editor.begin(on: [screen])
        let reopened = try XCTUnwrap(editor.windows.first)
        reopened.editorView.model.merge(ZonePair(first: 0, second: 1))
        reopened.editorView.onDone?()
        XCTAssertFalse(editor.isEditing)
        XCTAssertEqual(store.layout(forDisplay: displayId, isLandscape: true), .columns(1))
        XCTAssertTrue(failures.isEmpty)

        // A layout that cannot be saved is reported, and the editor stays open with the work in it.
        let nameless = ZoneEditorModel(displayId: nil, usableFrame: screen.adjustedVisibleFrame(), isLandscape: true, store: store)
        editor.begin(on: [screen], models: [nameless])
        nameless.merge(ZonePair(first: 0, second: 1))
        editor.done()
        XCTAssertEqual(failures.map { $0 as? ZoneStoreError }, [.noDisplayId])
        XCTAssertTrue(editor.isEditing)
        XCTAssertEqual(editor.windows.first?.isVisible, true)
        editor.begin(on: [])
        XCTAssertTrue(editor.isEditing)
    }

    func testEditorViewTurnsEventsIntoEdits() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let store = ZoneStore(setting: JSONDefault<[String: ZoneLayout]>(key: key), center: NotificationCenter())
        // The whole screen as the usable frame, so that view and layout coordinates are easy to relate.
        let model = ZoneEditorModel(displayId: "V", usableFrame: screen.frame, isLandscape: true, store: store)
        let window = ZoneEditorWindow(model: model, screen: screen)
        defer { window.close() }
        let view = window.editorView
        var done = 0, cancelled = 0
        view.onDone = { done += 1 }
        view.onCancel = { cancelled += 1 }
        let size = screen.frame.size

        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: flags, timestamp: 1,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                             clickCount: 1, pressure: 1))
        }
        func keyPress(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1,
                                           windowNumber: window.windowNumber, context: nil, characters: "",
                                           charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
        }

        XCTAssertEqual(view.screenPoint(try mouse(.leftMouseDown, 10, 20)),
                       CGPoint(x: screen.frame.minX + 10, y: screen.frame.minY + 20))

        // A click a fifth of the way across, with Command so that it lands exactly there.
        view.mouseDown(with: try mouse(.leftMouseDown, size.width * 0.2, size.height * 0.3, .command))
        view.mouseUp(with: try mouse(.leftMouseUp, size.width * 0.2, size.height * 0.3, .command))
        XCTAssertEqual(model.layout.zones.map(\.maxX), [2000, 5000, 10000])
        // Shift-click splits across.
        view.mouseDown(with: try mouse(.leftMouseDown, size.width * 0.8, size.height * 0.25, [.shift, .command]))
        view.mouseUp(with: try mouse(.leftMouseUp, size.width * 0.8, size.height * 0.25, [.shift, .command]))
        XCTAssertEqual(model.layout.zones.count, 4)
        XCTAssertEqual(model.layout.zones[2].maxY, 7500)
        // Dragging the divider at 20% to 30%.
        view.mouseDown(with: try mouse(.leftMouseDown, size.width * 0.2, size.height * 0.9))
        view.mouseDragged(with: try mouse(.leftMouseDragged, size.width * 0.3, size.height * 0.9, .command))
        view.mouseUp(with: try mouse(.leftMouseUp, size.width * 0.3, size.height * 0.9, .command))
        XCTAssertEqual(model.layout.zones[0].maxX, 3000)

        // Command+Z undoes, Return is Done, Escape is Cancel.
        view.keyDown(with: try keyPress(6, .command))
        XCTAssertEqual(model.layout.zones[0].maxX, 2000)

        // Option-click selects the zone and does not split it. The zones across the bottom end at 20%, 50% and 100%.
        func alpha(_ x: CGFloat, _ y: CGFloat) throws -> CGFloat {
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            // A bitmap's rows count down from the top.
            return try XCTUnwrap(bitmap.colorAt(x: Int(CGFloat(bitmap.pixelsWide) * x), y: Int(CGFloat(bitmap.pixelsHigh) * (1 - y)))).alphaComponent
        }
        let plain = try alpha(0.1, 0.15)
        let before = model.layout
        view.mouseDown(with: try mouse(.leftMouseDown, size.width * 0.1, size.height * 0.15, .option))
        view.mouseUp(with: try mouse(.leftMouseUp, size.width * 0.1, size.height * 0.15, .option))
        XCTAssertEqual(model.layout, before)
        XCTAssertEqual(model.selection, [0])
        XCTAssertGreaterThan(try alpha(0.1, 0.15), plain + 0.1, "a selected zone is drawn stronger")
        XCTAssertEqual(try alpha(0.3, 0.15), plain, accuracy: 0.02, "and its neighbour as before")
        view.mouseDown(with: try mouse(.leftMouseDown, size.width * 0.3, size.height * 0.15, .option))
        view.mouseUp(with: try mouse(.leftMouseUp, size.width * 0.3, size.height * 0.15, .option))
        XCTAssertEqual(model.selection, [0, 1])

        // The menu: widths of the two can be made even, their heights cannot, and there is a selection to clear.
        func items() throws -> [NSMenuItem] {
            try XCTUnwrap(view.menu(for: try mouse(.rightMouseDown, size.width * 0.1, size.height * 0.15))).items
        }
        XCTAssertEqual(try items().map(\.title), ["Make Widths Even", "Make Heights Even", "", "Clear Selection"])
        XCTAssertEqual(try items().map(\.isEnabled), [true, false, false, true], "the third is the separator")
        XCTAssertTrue(try items()[2].isSeparatorItem)
        func perform(_ index: Int) throws {
            let item = try items()[index]
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        }
        try perform(1)
        XCTAssertEqual(model.layout, before, "a disabled item's action changes nothing")
        try perform(0)
        XCTAssertEqual(model.layout.zones.map(\.maxX), [2500, 5000, 10000, 10000], "the edge between the two, half way")
        XCTAssertEqual(try items().map(\.isEnabled), [false, false, false, true])
        try perform(3)
        XCTAssertEqual(model.selection, [])
        // With none selected the menu acts on every zone: three steps across, two down.
        XCTAssertEqual(try items().map(\.isEnabled), [true, true, false, false])
        try perform(0)
        XCTAssertEqual(model.layout.zones.map(\.maxX), [3333, 6666, 10000, 10000])
        try perform(1)
        XCTAssertEqual(model.layout.zones.map(\.maxY), [10000, 10000, 5000, 10000])
        view.keyDown(with: try keyPress(6, .command))
        view.keyDown(with: try keyPress(6, .command))
        view.keyDown(with: try keyPress(6, .command))
        XCTAssertEqual(model.layout, before, "each item was one edit to undo")

        // Control-click shows the same menu and is no click on the zone.
        var shown: [NSMenu] = []
        view.showMenu = { menu, _, _ in shown.append(menu) }
        view.mouseDown(with: try mouse(.leftMouseDown, size.width * 0.1, size.height * 0.15, .control))
        view.mouseUp(with: try mouse(.leftMouseUp, size.width * 0.1, size.height * 0.15, .control))
        XCTAssertEqual(shown.map { $0.items.map(\.title) }, [["Make Widths Even", "Make Heights Even", "", "Clear Selection"]])
        XCTAssertEqual(model.layout, before)
        XCTAssertEqual(model.selection, [])
        view.keyDown(with: try keyPress(36))
        view.keyDown(with: try keyPress(76))
        XCTAssertEqual(done, 2)
        view.keyDown(with: try keyPress(53))
        XCTAssertEqual(cancelled, 1)
        XCTAssertTrue(view.acceptsFirstResponder)

        // It draws: translucent everywhere, so the desktop shows through dimmed.
        view.mouseMoved(with: try mouse(.mouseMoved, size.width * 0.6, size.height * 0.6))
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let alpha = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 3, y: bitmap.pixelsHigh / 2)).alphaComponent
        XCTAssertGreaterThan(alpha, 0.1)
        XCTAssertLessThan(alpha, 1)
    }
}

final class SnapPeekSettingsModelTests: XCTestCase {

    private var saved: (peek: Bool, modifiers: Int, delay: Float, mode: String?) = (true, 0, 0, nil)

    override func setUp() {
        super.setUp()
        saved = (Defaults.snapPeek.enabled, Defaults.snapPeekModifiers.value, Defaults.snapPeekHoldDelay.value, Defaults.snapMode.value)
        Defaults.snapPeek.enabled = true
        Defaults.snapPeekModifiers.value = 786432
        Defaults.snapPeekHoldDelay.value = 0.3
        Defaults.snapMode.value = nil
    }

    override func tearDown() {
        (Defaults.snapPeek.enabled, Defaults.snapPeekModifiers.value, Defaults.snapPeekHoldDelay.value, Defaults.snapMode.value) = saved
        super.tearDown()
    }

    func testSettingsModelReadsWritesAndSyncs() {
        let center = NotificationCenter()
        let model = SnapPeekSettingsModel(center: center)
        XCTAssertTrue(model.enabled)
        XCTAssertEqual(model.modifiers, 786432)
        XCTAssertEqual(model.holdDelay, 0.3)
        XCTAssertEqual(model.holdDelayText, "0.3")
        XCTAssertEqual(model.modifierOptions.first, .init(id: 786432, name: "⌃⌥"))
        XCTAssertEqual(model.modifierOptions.count, SnapPeekSettingsModel.offeredModifiers.count)

        model.enabled = false
        model.modifiers = Int(NSEvent.ModifierFlags.option.rawValue)
        model.holdDelay = 1
        XCTAssertFalse(Defaults.snapPeek.enabled)
        XCTAssertEqual(Defaults.snapPeekModifiers.value, Int(NSEvent.ModifierFlags.option.rawValue))
        XCTAssertEqual(Defaults.snapPeekHoldDelay.value, 1)

        model.holdDelay = 5
        XCTAssertEqual(model.holdDelay, 2, "clamped to the range the stepper allows")
        XCTAssertEqual(Defaults.snapPeekHoldDelay.value, 2)
        model.holdDelay = 0
        XCTAssertEqual(Defaults.snapPeekHoldDelay.value, 0.1)

        // An import is read as it is, even outside what the controls offer, and not written back.
        Defaults.snapPeek.enabled = true
        Defaults.snapPeekModifiers.value = Int(NSEvent.ModifierFlags.command.rawValue)
        Defaults.snapPeekHoldDelay.value = 3
        center.post(name: .configImported, object: nil)
        XCTAssertTrue(model.enabled)
        XCTAssertEqual(model.holdDelay, 3)
        XCTAssertEqual(Defaults.snapPeekHoldDelay.value, 3)
        XCTAssertEqual(model.modifierOptions.last, .init(id: Int(NSEvent.ModifierFlags.command.rawValue), name: "⌘"),
                       "a stored set that is not offered is listed, so the picker can show it")
        XCTAssertEqual(model.modifierOptions.count, SnapPeekSettingsModel.offeredModifiers.count + 1)
        XCTAssertEqual(SnapPeekSettingsModel.name(of: [.control, .option, .shift, .command]), "⌃⌥⇧⌘")
    }

    func testKeyPickerOptionsAndCustom() {
        let saved = Defaults.snapZoneModifiers.value
        defer { Defaults.snapZoneModifiers.value = saved }
        let shift = Int(NSEvent.ModifierFlags.shift.rawValue)
        Defaults.snapZoneModifiers.value = shift
        let center = NotificationCenter()
        let model = ZoneKeySettingsModel(center: center)
        XCTAssertEqual(model.modifiers, shift)
        XCTAssertEqual(model.options.map(\.name), ["None", "⇧", "⌃", "⌥", "⌘"])
        XCTAssertEqual(model.options.first?.id, Defaults.noZoneModifiers)
        XCTAssertEqual(model.keyName, "⇧")
        XCTAssertTrue(ZoneSettingsSection.footer(keyName: model.keyName, action: .snap).contains("Without ⇧ the window stays"))

        // An import is read as it is, even a set the picker does not offer, and not written back.
        let controlShift = Int(NSEvent.ModifierFlags([.control, .shift]).rawValue)
        Defaults.snapZoneModifiers.value = controlShift
        XCTAssertEqual(model.modifiers, shift, "nothing is read until the import is announced")
        center.post(name: .configImported, object: nil)
        XCTAssertEqual(model.modifiers, controlShift)
        XCTAssertEqual(model.options.last, .init(id: controlShift, name: "⌃⇧"))
        XCTAssertEqual(model.options.count, 6)
        XCTAssertEqual(model.keyName, "⌃⇧")
        XCTAssertEqual(Defaults.snapZoneModifiers.value, controlShift)

        // Every stored value that names no key selects "None".
        for off in [Defaults.noZoneModifiers, -7] {
            Defaults.snapZoneModifiers.value = off
            center.post(name: .configImported, object: nil)
            XCTAssertEqual(model.modifiers, Defaults.noZoneModifiers)
            XCTAssertEqual(model.options.count, 5)
            XCTAssertNil(model.keyName)
            XCTAssertEqual(Defaults.snapZoneModifiers.value, off, "read, not rewritten")
        }
        let plain = ZoneSettingsSection.footer(keyName: nil, action: .snap)
        XCTAssertFalse(plain.contains("Hold"))
        XCTAssertEqual(ZoneSettingsSection.footer(keyName: nil, action: .dropFree), plain, "with no key the action is moot")
        let dropFree = ZoneSettingsSection.footer(keyName: "⇧", action: .dropFree)
        XCTAssertTrue(dropFree.hasPrefix(plain))
        XCTAssertTrue(dropFree.contains("Hold ⇧ as you drag to leave the window"))
    }

    func testKeyActionPickerReadsAndWritesDefault() {
        let saved = Defaults.snapZoneKeyAction.value
        defer { Defaults.snapZoneKeyAction.value = saved }
        Defaults.snapZoneKeyAction.value = .snap
        let center = NotificationCenter()
        let model = ZoneKeySettingsModel(center: center)
        XCTAssertEqual(model.action, .snap)
        model.action = .dropFree
        XCTAssertEqual(Defaults.snapZoneKeyAction.value, .dropFree)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "snapZoneKeyAction"), 1)
        Defaults.snapZoneKeyAction.value = .snap
        XCTAssertEqual(model.action, .dropFree, "nothing is read until the import is announced")
        center.post(name: .configImported, object: nil)
        XCTAssertEqual(model.action, .snap)
    }

    func testKeyPickerWritesDefault() {
        let saved = Defaults.snapZoneModifiers.value
        defer { Defaults.snapZoneModifiers.value = saved }
        Defaults.snapZoneModifiers.value = Int(NSEvent.ModifierFlags.shift.rawValue)
        let model = ZoneKeySettingsModel(center: NotificationCenter())
        model.modifiers = Int(NSEvent.ModifierFlags.option.rawValue)
        XCTAssertEqual(Defaults.snapZoneModifiers.value, Int(NSEvent.ModifierFlags.option.rawValue))
        XCTAssertEqual(ZoneSnapMode.storedModifiers, .option)
        model.modifiers = Defaults.noZoneModifiers
        XCTAssertEqual(Defaults.snapZoneModifiers.value, -1)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "snapZoneSkipModifiers"), -1,
                       "stored as a value that is not read as unset at the next launch")
        XCTAssertEqual(ZoneSnapMode.storedModifiers, [])
    }

    /// A mode the pane has never heard of, whose section says when it is drawn.
    private final class MadeUpMode: SnapMode, SnapModeSettingsProviding {
        let id = "made-up"
        let displayName = "Made Up"
        var drawn = 0

        func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget? { nil }

        func settingsSection() -> AnyView {
            AnyView(Section { Text("Made up").onAppear { self.drawn += 1 } })
        }
    }

    /// Shows the pane in a window that is on no screen's front, tall enough for all of it.
    private func showPane() -> NSWindow {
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

    func testEachModeProvidesItsOwnSettings() {
        let center = NotificationCenter()
        let model = SnapPeekSettingsModel(center: center)
        XCTAssertTrue(model.settingsProvider === SnapModes.rectangle, "the Rectangle mode, when none is set")

        Defaults.snapMode.value = "zones"
        center.post(name: UserDefaults.didChangeNotification, object: nil)
        XCTAssertTrue(model.settingsProvider === ZoneSnapMode.shared, "follows the picker")
        XCTAssertTrue(SnapPeekSettingsModel(center: center).settingsProvider === ZoneSnapMode.shared,
                      "read when the pane opens")

        Defaults.snapMode.value = "from-another-build"
        center.post(name: .configImported, object: nil)
        XCTAssertTrue(model.settingsProvider === SnapModes.rectangle,
                      "the Rectangle mode runs for an id this build does not have")
    }

    func testThePaneShowsTheSettingsOfAModeItDoesNotKnow() {
        let registered = SnapModes.registered
        defer { SnapModes.registered = registered }
        restoreSnapAreaSettingsAfterTest()
        let mode = MadeUpMode()
        SnapModes.registered.append(mode)
        let window = showPane()
        defer { window.close() }
        XCTAssertEqual(mode.drawn, 0, "another mode is active")
        Defaults.snapMode.value = mode.id
        layOut(window)
        XCTAssertEqual(mode.drawn, 1)
    }

    /// A second view model in the pane would answer the setting too, and could ask about macOS's tiling twice.
    func testThePaneHasOneViewModel() {
        let saved = Defaults.windowSnapping.enabled
        defer {
            Defaults.windowSnapping.enabled = saved
            Notification.Name.windowSnapping.post(object: saved != false)
        }
        restoreSnapAreaSettingsAfterTest()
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

    /// SwiftUI gives no way to read what a view shows, so this looks at the types the views are made of.
    func testOnlyTheZonesModeShowsAutoZones() {
        let section = String(describing: AutoRectangleSection.self)
        XCTAssertTrue(String(describing: ZoneSnapMode.shared.settingsSection()).contains(section))
        XCTAssertTrue(String(describing: SnapModes.rectangle.settingsSection()).contains("SnapAreaModeSections"))
        for body in [String(reflecting: SnapAreaModeSections.Body.self), String(reflecting: SnapModeExtraSections.Body.self),
                     String(reflecting: SnapAreaSettingsView.Body.self)] {
            XCTAssertTrue(body.contains("Section"), "the type is spelled out")
            XCTAssertFalse(body.contains(section))
        }
    }

    /// Lays the pane out in each mode, as an open window does when the picker changes.
    func testSwitchingModesKeepsTheHiddenSettings() {
        restoreSnapAreaSettingsAfterTest()
        Defaults.snapBeforeReachingEdges.value = 35
        Defaults.cornerSnapAreaBelowMenuBar.enabled = false
        Defaults.cornerSnapAreaSize.value = 45
        let areas: [Directional: SnapAreaConfig] = [.t: SnapAreaConfig(action: .leftHalf), .l: SnapAreaConfig(compound: .thirds)]
        Defaults.landscapeSnapAreas.typedValue = areas
        Defaults.portraitSnapAreas.typedValue = areas

        let window = showPane()
        for mode in ["rectangle", "zones", "rectangle"] {
            Defaults.snapMode.value = mode
            layOut(window)
            XCTAssertEqual(Defaults.snapBeforeReachingEdges.value, 35, mode)
            XCTAssertFalse(Defaults.cornerSnapAreaBelowMenuBar.enabled, mode)
            XCTAssertEqual(Defaults.cornerSnapAreaSize.value, 45, mode)
            for stored in [Defaults.landscapeSnapAreas.typedValue, Defaults.portraitSnapAreas.typedValue] {
                XCTAssertEqual(stored?.count, 2, mode)
                XCTAssertEqual(stored?[.t]?.action, .leftHalf, mode)
                XCTAssertEqual(stored?[.l]?.compound, .thirds, mode)
            }
        }
        window.close()
    }

    func testActiveModeFollowsTheSetting() {
        let center = NotificationCenter()
        let model = SnapPeekSettingsModel(center: center)
        XCTAssertEqual(model.activeModeId, "rectangle")
        Defaults.snapMode.value = "zones"
        center.post(name: UserDefaults.didChangeNotification, object: nil)
        XCTAssertEqual(model.activeModeId, "zones", "the mode's own section follows the picker")
        XCTAssertTrue(model.activeMode === ZoneSnapMode.shared)
        Defaults.snapMode.value = nil
        center.post(name: .configImported, object: nil)
        XCTAssertEqual(model.activeModeId, "rectangle")
        XCTAssertTrue(model.activeMode === SnapModes.rectangle)
    }
}
