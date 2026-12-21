# Snap zones: a second snap mode, shown on a held modifier, edited with the mouse

Closes [tomlin256/Rectangle#5](https://github.com/tomlin256/Rectangle/issues/5).

Status: planned 2026-12-21, awaiting approval.

## Goal

When the plan is done:

- A snap mode setting chooses between Rectangle mode, which is upstream's snap areas and the default, and Zone
  mode, in which a dragged window released over a zone fills that zone.
- In either mode, holding the peek modifier (Control+Option by default) shows the snap positions of each display:
  the zones in Zone mode, the snap areas and where each lands a window in Rectangle mode.
- In Zone mode an edit mode opens from the shown zones, in which the mouse drags a zone edge to any size, splits a
  zone in two and combines two zones into one. Done saves the layout, Cancel discards it.
- Each display keeps its own zone layout, and the layouts export and import with the configuration file.
- XCTest covers the layout model, every edit operation, the trigger, the Rectangle mode view and the drop.

## What the probe found

Read-only, on 2026-12-21.

- Upstream's snap areas are eight hot zones at the screen edges (`Directional`), each mapped by `SnapAreaConfig` to a
  `WindowAction` or a `CompoundSnapArea`. Where a window lands is computed by that action's `WindowCalculation`, as
  a fixed fraction of the screen. The landing rects overlap (left half, top left quarter, maximize), so they are
  not a tiling: there is no edge between two of them to drag, and nothing to split or combine.
- `SnappingManager.handle(event:)` tracks the drag (`windowElement`, `windowId`, `windowMoving`) from an
  `EventMonitor` whose mask is `leftMouseDown`, `leftMouseUp`, `leftMouseDragged` and `keyDown`. It has no
  `flagsChanged`, so a modifier pressed while the mouse is still is not seen.
- `canSnap` already gates upstream snapping on `Defaults.snapModifiers`, an exact match of the modifier flags.
- `LayoutHelperManager.shared.filter(event)` is the first line of `handle(event:)`: upstream's own pattern for a
  feature that claims events before snapping sees them.
- `FootprintWindow` is the preview: one borderless window at `FootprintStyle.previewLevel`, one rect at a time.
- `AccessibilityElement.setFrame(_:)` places a window in any rect; `MultiWindowManager` and `TodoManager` use it.
  `AppDelegate.windowHistory` holds the restore rect that a later drag away from a snap uses.
- `NSScreen.adjustedVisibleFrame()` is the usable frame (Dock, menu bar, screen edge gaps, Todo sidebar), and
  `GapCalculation.applyGaps` applies `gapSize` with half gaps on shared edges.
- This fork's settings are declared in an `extension Defaults`, listed in `Defaults.extraArray` for export and
  import, and listed in `SettingsCatalog`, which `SettingsCatalogTests` enforces.
- `SnappingManager.snapAreaContainingCursor(priorSnapArea:at:)` gives the snap area at any point: it applies the
  edge margins, the corner size, early snapping, neighbouring displays, this fork's menu bar corners and the
  compound areas, which divide one edge among several actions by cursor position. `getBoxRect` gives the landing
  rect of a snap area.
- Rectangle's default shortcuts use Control+Option with a key. Control+click is a secondary click in macOS.
- Upstream has no custom zone feature and no open issue for one (`gh issue list -R rxhanson/Rectangle --search`).

## Design

### Two snap modes

A new setting, `snapMode`, is `rectangle` (the default) or `zones`, chosen by a picker at the top of the Snap Areas
pane. One mode owns every drag:

- Rectangle mode is upstream's snapping, unchanged.
- Zone mode: a window drag shows the zones at once and a release over a zone fills it. Upstream's edge snap areas
  are off. `snapModifiers`, when set, gates a zone drop as it gates an upstream snap. Keyboard shortcuts and menu
  actions are the same in both modes.

A zone layout is a tiling of the display's usable frame, stored beside upstream's snap area settings, which Zone
mode leaves untouched.

Rejected: zones taking the drag only while a modifier is held, with upstream's areas live otherwise. Two systems
would share one drag and hand it back and forth, with a hook at each handover.

Rejected: editing upstream's snap areas in place. Their landing rects overlap and come from over a hundred
`WindowCalculation` classes, so a draggable edge would need each of them rewritten against stored sizes, in
upstream files that change often.

### Model

- `Zone`: a rect in integer units, 0 to 10000 on each axis, relative to the usable frame. Integers make "these two
  edges are the same line" an exact comparison.
- `ZoneLayout`: a list of zones that covers the unit square with no overlap. `validate()` checks both, and a
  minimum zone side of 500 units (5%). A stored layout that fails it is reported in the log and the default layout
  is used; nothing is repaired silently.
- A flat list, not a split tree: a tree can only combine sibling leaves, while the list combines any two zones
  whose union is a rect, and still allows every layout a tree can express.
- Default layout: two columns on a landscape display, two rows on a portrait one.
- Stored in one setting, `snapZoneLayouts`, a `JSONDefault<[String: ZoneLayout]>` keyed by the display's UUID
  (`CGDisplayCreateUUIDFromDisplayID`). A display with no entry gets the default for its orientation.
- `frames(in:gap:)` maps the units to screen rects in the usable frame, rounded to whole points, with `gapSize`
  applied as upstream applies it: the full gap at a screen edge, half at an edge shared with another zone.

### Edit operations, all pure functions on `ZoneLayout`

- `dividers()`: each maximal straight run of edges shared between zones.
- `move(divider:to:)`: moves that run and every zone edge on it, clamped so no zone falls under the minimum side.
- `split(zone:axis:at:)`: replaces a zone by two, refused when either would be under the minimum side.
- `mergeable()`: the pairs of zones that share one whole edge, so their union is a rect. `merge(_:_:)` replaces the
  pair by that rect.
- Every operation returns a layout that passes `validate()`.

### Peek: showing the snap positions, common to both modes

- Settings: `snapPeekModifiers` (Control+Option, stored like `snapModifiers`; 0 turns the peek off) and
  `snapPeekHoldDelay` (0.3 s).
- `SnapPeekTrigger` is a pure state machine. Its inputs are the modifier flags, a key press, a mouse press, drag
  began, drag ended and the hold timer firing; its output is shown or hidden. The flags must match the setting
  exactly. With no drag, a match starts the hold timer, and a key or mouse press before it fires cancels it, so
  Control+Option+Left never flashes the overlay. During a window drag a match shows the overlay at once.
- A fork-owned `PassiveEventMonitor` for `flagsChanged`, `keyDown`, `leftMouseDown` and, while the overlay is
  shown, `mouseMoved` feeds the trigger. `SnappingManager`'s mask is not edited.
- `SnapPeekWindow`, one per display: borderless, click-through, at the footprint's level, with the footprint's
  colour, alpha and border width settings. What it draws is a `SnapPeekContent` value that the mode supplies:
  - Zone mode: each zone's outline, its number and its size in points.
  - Rectangle mode: along the screen's edges, one band per snap area with its action's icon and name, and the
    landing rect of the band nearest the cursor. The bands come from sampling `snapAreaContainingCursor` along the
    perimeter of the screen, 1 pt inside it, and joining neighbouring samples that give the same action. Upstream's
    own detection is what is sampled, so the view cannot disagree with a real drag, and a compound area shows as
    the several bands it really is. A band is drawn at least 12 pt deep so a 5 pt margin can be seen. The sampling
    runs once per show; Step 5 measures it on the Studio Display and coarsens the 4 pt step if it costs over 30 ms.
- The overlay is not shown over a full-screen window, where upstream ignores drags as well.
- In Zone mode a drag shows the zones with no modifier; the peek adds nothing to it. In Rectangle mode the
  modifier held during a drag shows the bands while upstream's snapping carries on underneath.

### Dropping a window into a zone

- One hook in `SnappingManager.handle(event:)`, after the Layout Helper line: in Zone mode `SnapZoneManager` takes
  the mouse events and returns true, so none of upstream's drag handling runs. In Rectangle mode it returns false.
- `SnapZoneManager` tracks its own drag: the window under the cursor at mouse down, through upstream's
  `AccessibilityElement.getWindowElementUnderCursor`, and whether its frame has moved without resizing, through
  upstream's `WindowDragGeometry`. Once it moves, the zones show and the one under the cursor is highlighted.
- Placement on release is `AccessibilityElement.setFrame` with the zone's frame, and it records the window's
  restore rect in `AppDelegate.windowHistory`. A later drag of that window restores its size once it moves, as
  upstream's `unsnapRestore` does in Rectangle mode.
- Escape during the drag cancels the drop, as it cancels an upstream snap. A release outside every zone, which
  only a display with no layout shown can give, leaves the window where it is.
- A switch of mode during a drag takes effect at the next mouse down.

### Edit mode

- Zone mode only. Entered from: an Edit button on the peek (no drag in progress; it takes a click from either
  mouse button, since Control is held), "Edit Snap Zones…" in the status menu, and a button in the Snap Areas pane.
  The menu item and the button are disabled in Rectangle mode.
- `ZoneEditorWindow`, one per display, takes key and mouse input and stays up with no modifier held. Each display
  edits its own layout.
- `ZoneEditorModel` holds the working copy and is what the tests drive:
  - dragging a divider moves it; it snaps to halves, thirds, quarters and to other dividers within 8 pt, and
    Command held turns that off. Each zone shows its size in points and percent while it changes;
  - a click in a zone splits it at the cursor with a vertical line, Shift+click with a horizontal one; a preview
    line follows the cursor;
  - each mergeable pair shows a button on its shared edge; a click combines the pair;
  - Command+Z undoes, Reset gives the default layout, Return or Done saves, Escape or Cancel discards.
- Saving writes `snapZoneLayouts` and posts a notification the peek re-reads on.

### Out of scope

Keyboard shortcuts that move a window to a numbered zone, more than one named layout per display, and editing
upstream's snap areas from the Rectangle mode peek (the Snap Areas pane does that). Each is an issue of its own if
wanted.

## Steps

Each step ends with the gate in `CLAUDE.md` passing, a checkpoint commit and a push. New code goes in
`Rectangle/SnapZones/`, new tests in `RectangleTests/SnapZoneTests.swift` unless a step names another file.

### Step 1: layout model

- `ZoneLayout.swift`: `Zone`, `ZoneLayout`, `validate()`, the two defaults, `zone(at:)`, `frames(in:gap:)`,
  `Codable`.
- Tests: `testDefaultsAreValid`, `testValidateRejectsGapOverlapAndTooSmall`, `testFramesCoverUsableFrame` (1440x870
  and a portrait frame, no gap: the frames tile it exactly with no rounding seam), `testFramesWithGap` (full gap at
  the screen edge, half at a shared edge), `testZoneAtPoint` (inside, on a shared edge, outside),
  `testCodableRoundTrip`.
- Done: the tests pass.

### Step 2: edit operations

- `ZoneLayoutEditing.swift`: `dividers()`, `move(divider:to:)`, `split(zone:axis:at:)`, `mergeable()`,
  `merge(_:_:)`.
- Tests: `testDividersOfGridAndOfOffsetRows` (a divider that stops at a T junction), `testMoveClampsAtMinimum`,
  `testMoveCarriesEveryZoneOnTheDivider`, `testSplitBothAxesAndRefusedWhenTooSmall`,
  `testMergeablePairsNeedAWholeSharedEdge`, `testMergeThenSplitRoundTrips`, `testPinwheelFromMerges` (a layout no
  split tree expresses stays valid and its dividers move), `testRandomEditsStayValid` (a fixed-seed sequence of 500
  operations, `validate()` after each).
- Done: the tests pass.

### Step 3: settings and store

- `SnapZoneSettings.swift`: `snapMode` (an `IntEnumDefault`), `snapPeekModifiers`, `snapPeekHoldDelay` and
  `snapZoneLayouts` in an `extension Defaults`, added to `Defaults.extraArray` and to `SettingsCatalog`.
  `ZoneStore`: `layout(forDisplay:isLandscape:)`, `save(_:forDisplay:)`, the display UUID lookup, and the
  notification posted on save.
- Tests: `testSnapModeDefaultsToRectangle`, `testStoreFallsBackToDefaultPerOrientation`,
  `testStoreSavesPerDisplay`, `testInvalidStoredLayoutGivesDefault`, `testSettingsExportAndImport` (through a real
  `Defaults.encoded()` file and `Defaults.load(fileUrl:)`); `SettingsCatalogTests` stays green.
- Done: the tests pass and an exported configuration holds the four keys.

### Step 4: peek trigger and overlay, with the zones

- `SnapPeekTrigger.swift`, `SnapPeekWindow.swift`, `SnapPeekContent.swift`, `SnapPeekManager.swift` (owns the
  `PassiveEventMonitor`, the trigger, the hold timer through an injected scheduler, and the windows), started from
  `AppDelegate` and following the settings and screen changes. This step supplies the Zone mode content; Rectangle
  mode shows nothing yet.
- Tests: `testHoldShowsAfterDelay` (the injected scheduler is fired by the test, no clock),
  `testKeyOrClickCancelsHold`, `testDragShowsAtOnce`, `testInexactModifiersDoNotShow`, `testReleaseHides`,
  `testZeroModifiersNeverShows`, `testZoneContent` (the zones, numbers and sizes for a layout and frame).
- Done: the tests pass; on the installed build in Zone mode, holding Control+Option shows the zones on every
  display and Control+Option+Left still moves a window with no flash.

### Step 5: Rectangle mode peek

- `SnapAreaBands.swift`: `bands(perimeterOf:step:areaAt:)`, pure, with the lookup passed in as a closure, and the
  content built from the bands with each action's icon, name and landing rect. `SnapPeekManager` passes
  `snapAreaContainingCursor` and `getBoxRect`, and picks the band nearest the cursor on `mouseMoved`.
- Tests, `RectangleTests/SnapPeekTests.swift`: `testBandsJoinEqualNeighbours`, `testBandsSplitWhereActionChanges`
  (a bottom edge in thirds gives three bands), `testUnsetAreaLeavesAGap`, `testBandsWrapEachCornerOnce`,
  `testNearestBand`, `testBandsFromLiveDetectionMatchDefaults` (the manager's real lookup on the test host's
  screen gives the default landscape areas), `testModeSelectsContent`.
- Done: the tests pass; the sampling time on the Studio Display is recorded here; on the installed build in
  Rectangle mode, holding Control+Option shows a band for every configured snap area and the landing rect follows
  the cursor.

### Step 6: Zone mode drag and drop

- The hook in `SnappingManager.swift`, and `SnapZoneManager.swift`. The mover is a protocol so the test injects
  one that records the frame.
- Tests: `testRectangleModeLeavesEventsToUpstream`, `testZoneModeClaimsMouseEvents`,
  `testDragShowsZonesOnceWindowMoves`, `testResizeDragShowsNothing`, `testDragHighlightsZoneUnderCursor`,
  `testDropPlacesWindowInZoneFrame`, `testDropRecordsRestoreRect`, `testNextDragRestoresSize`,
  `testSnapModifiersGateTheDrop`, `testEscapeCancelsDrop`; `SnappingTests` stays green.
- Done: the tests pass; on the installed build in Zone mode a dragged window fills the zone it is released over
  and dragging it away restores its size; in Rectangle mode snapping is as before.

### Step 7: edit mode and settings

- `ZoneEditorModel.swift`, `ZoneEditorWindow.swift`, the Edit button on the peek, the status menu item and the Snap
  Areas pane's section (the mode picker, the two peek settings and the button), each added to an upstream file by
  one short hook.
- Tests, `RectangleTests/SnapZoneEditorTests.swift`: `testDragDividerMovesAndSnaps`, `testCommandDisablesSnap`,
  `testClickSplitsVerticallyShiftHorizontally`, `testMergeButtonsMatchMergeablePairs`, `testUndoRestoresEachEdit`,
  `testResetGivesDefault`, `testDoneSavesAndCancelDiscards`, `testEachDisplayEditsItsOwnLayout`,
  `testEditUnavailableInRectangleMode`, `testSettingsModelReadsWritesAndSyncs`.
- Done: the tests pass; on the installed build, Rob switches to Zone mode, resizes, splits and combines zones on
  the Studio Display, saves, and a dragged window fills the new zones.

### Last step: docs and close

The outcome goes here, `CLAUDE.md` gains a line only if an invariant needs it, and tomlin256/Rectangle#5 is closed.

## Self-review

### Assumptions

- A `PassiveEventMonitor` receives `flagsChanged` while another app is active, as one receives `keyDown` for
  `SnappingManager` now. Step 4 confirms it first.
- `snapAreaContainingCursor` with no drag in progress gives the same areas as during one, apart from the Todo
  window case, which needs a dragged window.
- A display's UUID is stable across reconnects and restarts.
- `AccessibilityElement.setFrame` during the release of a native drag lands the window, as upstream's snap does
  through the same call further down. Step 6 confirms it first; if it needs upstream's animated path, the drop
  goes through `WindowManager` and the plan is updated.

### Risks

- Upstream lines touched: one hook in `SnappingManager.swift`, one line each in `AppDelegate.swift`, the status
  menu and `SnapAreaSettingsView.swift`. The hook sits at the top of `handle(event:)`, beside Layout Helper's.
- Zone mode keeps its own drag tracking, so a fix upstream makes to its drag detection does not reach it. It reuses
  upstream's `WindowDragGeometry` and window lookup to keep that surface small.
- In Zone mode a drag to the top edge does not maximize; a zone, a shortcut or Rectangle mode does.
- Todo mode, Layout Helper and snapped window fit follow upstream's snap actions, so they do nothing on a zone drop.
- Control+Option is the modifier of Rectangle's own shortcuts. The hold delay and the cancel on a key press keep
  the zones from flashing; if they still intrude, the delay setting grows or the modifier changes.
- The Edit button is clicked with Control held, which macOS treats as a secondary click; the button takes both.
- Secure input (a password field) hides key events from a `PassiveEventMonitor`, so the peek does not show on a
  hold there. Zone mode's drag does not depend on it.
- A window whose minimum size exceeds its zone stays larger than the zone, as with upstream's snaps.
- A layout is in units of the usable frame, so it follows a moved Dock or a changed resolution without an edit.
- One overlay window per display is created on first show and reused; on a screen change they are rebuilt.
- If upstream adds custom zones itself, this fork's code is dropped in its favour.

### Decisions

Rob's, 2026-12-21:

- A snap mode setting: Zone mode or Rectangle mode as per upstream.
- The peek on a held modifier is common to both modes.

Still open, with the plan's choice:

1. Control+Option together as the default peek modifier, rather than either key alone.
2. One zone layout per display, rather than one per orientation as upstream's snap areas have.
3. Rectangle mode stays the default mode.
