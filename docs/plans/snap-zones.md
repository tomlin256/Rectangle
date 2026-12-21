# Snap zones: shown on a held modifier, edited with the mouse

Closes [tomlin256/Rectangle#5](https://github.com/tomlin256/Rectangle/issues/5).

Status: planned 2026-12-21, awaiting approval.

## Goal

When the plan is done:

- Holding the zone modifier (Control+Option by default) shows the snap zones of each display: at once during a
  window drag, after a short hold otherwise.
- A window dragged with the modifier held and released over a zone fills that zone.
- From the shown zones, an edit mode opens in which the mouse drags a zone edge to any size, splits a zone in two
  and combines two zones into one. Done saves the layout, Cancel discards it.
- Each display keeps its own layout, and the layouts export and import with the configuration file.
- XCTest covers the layout model, every edit operation, the trigger and the drop.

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
- Rectangle's default shortcuts use Control+Option with a key. Control+click is a secondary click in macOS.
- Upstream has no custom zone feature and no open issue for one (`gh issue list -R rxhanson/Rectangle --search`).

## Design

### Zones are a new layer beside upstream's snap areas

A zone layout is a tiling of the display's usable frame. Upstream's edge snap areas and their settings stay as they
are and work as before when the modifier is not held. While the modifier is held during a drag, the zones take the
drag and upstream's preview is withdrawn.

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

### Showing the zones

- Settings: `snapZones` (on), `snapZoneModifiers` (Control+Option, stored like `snapModifiers`) and
  `snapZoneHoldDelay` (0.3 s).
- `ZoneTrigger` is a pure state machine. Its inputs are the modifier flags, a key press, a mouse press, drag began,
  drag ended and the hold timer firing; its output is shown or hidden. The flags must match the setting exactly.
  During a window drag a match shows the zones at once. With no drag, a match starts the hold timer, and a key or
  mouse press before it fires cancels it, so Control+Option+Left never flashes the zones.
- A fork-owned `PassiveEventMonitor` for `flagsChanged`, `keyDown` and `leftMouseDown` feeds the trigger.
  `SnappingManager`'s mask is not edited.
- `ZoneOverlayWindow`, one per display: borderless, click-through, at the footprint's level, drawing each zone's
  outline, its number and its size in points. It uses the footprint's colour, alpha and border width settings.
- The zones are not shown over a full-screen window, where upstream ignores drags as well, nor while Stage Manager
  holds the dragged window in its strip.

### Dropping a window into a zone

- Two hooks in `SnappingManager.handle(event:)`, each a few lines:
  - in `leftMouseDragged`, once `windowMoving` is true: when the trigger shows the zones, the zone under the
    cursor is highlighted, upstream's preview is withdrawn and upstream's snap detection is skipped;
  - in `leftMouseUp`: when a zone is highlighted, the window is placed in it and upstream's release handling is
    skipped.
- Placement is `AccessibilityElement.setFrame` with the zone's frame, and it records the window's restore rect and
  last action in `AppDelegate.windowHistory`, so dragging the window away restores its size as after an upstream
  snap.
- Releasing the modifier before the mouse button hides the zones and hands the drag back to upstream.
- Escape during the drag cancels the drop, as it cancels an upstream snap.

### Edit mode

- Entered from: an Edit button on the shown zones (no drag in progress; it takes a click from either mouse button,
  since Control is held), "Edit Snap Zones…" in the status menu, and a button in the Snap Areas pane.
- `ZoneEditorWindow`, one per display, takes key and mouse input and stays up with no modifier held. Each display
  edits its own layout.
- `ZoneEditorModel` holds the working copy and is what the tests drive:
  - dragging a divider moves it; it snaps to halves, thirds, quarters and to other dividers within 8 pt, and
    Command held turns that off. Each zone shows its size in points and percent while it changes;
  - a click in a zone splits it at the cursor with a vertical line, Shift+click with a horizontal one; a preview
    line follows the cursor;
  - each mergeable pair shows a button on its shared edge; a click combines the pair;
  - Command+Z undoes, Reset gives the default layout, Return or Done saves, Escape or Cancel discards.
- Saving writes `snapZoneLayouts` and posts a notification the overlay re-reads on.

### Out of scope

Keyboard shortcuts that move a window to a numbered zone, and more than one named layout per display. Each is an
issue of its own if wanted.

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

- `SnapZoneSettings.swift`: the four settings in an `extension Defaults`, added to `Defaults.extraArray` and to
  `SettingsCatalog`. `ZoneStore`: `layout(forDisplay:isLandscape:)`, `save(_:forDisplay:)`, the display UUID
  lookup, and the notification posted on save.
- Tests: `testStoreFallsBackToDefaultPerOrientation`, `testStoreSavesPerDisplay`,
  `testInvalidStoredLayoutGivesDefault`, `testSettingsExportAndImport` (through a real `Defaults.encoded()` file
  and `Defaults.load(fileUrl:)`); `SettingsCatalogTests` stays green.
- Done: the tests pass and an exported configuration holds the four keys.

### Step 4: trigger and overlay

- `ZoneTrigger.swift`, `ZoneOverlayWindow.swift`, `SnapZoneManager.swift` (owns the `PassiveEventMonitor`, the trigger, the hold
  timer through an injected scheduler, and the overlay windows), started from `AppDelegate` beside snapping and
  following the `snapZones` setting and screen changes.
- Tests: `testDragShowsAtOnce`, `testHoldShowsAfterDelay` (the injected scheduler is fired by the test, no clock),
  `testKeyOrClickCancelsHold`, `testInexactModifiersDoNotShow`, `testReleaseHides`, `testDisabledNeverShows`,
  `testOverlayContent` (the zones, numbers and sizes the overlay is given for a layout and frame).
- Done: the tests pass; on the installed build, holding Control+Option shows the zones on every display and
  Control+Option+Left still moves a window with no flash.

### Step 5: drop into a zone

- The two hooks in `SnappingManager.swift`, and `SnapZoneManager.drag(at:)` and `drop(window:)`. The mover is a
  protocol so the test injects one that records the frame.
- Tests: `testDragHighlightsZoneUnderCursor`, `testDropPlacesWindowInZoneFrame`, `testDropRecordsRestoreRect`,
  `testModifierReleasedBeforeMouseUpFallsBackToUpstream`, `testEscapeCancelsDrop`; `SnappingTests` stays green.
- Done: the tests pass; on the installed build a window dragged with the modifier held fills the zone it is
  released over, and dragging it away restores its size.

### Step 6: edit mode

- `ZoneEditorModel.swift`, `ZoneEditorWindow.swift`, the Edit button on the overlay, the status menu item and the
  Snap Areas pane's section (the three settings and the button), each added to an upstream file by one short hook.
- Tests, `RectangleTests/SnapZoneEditorTests.swift`: `testDragDividerMovesAndSnaps`, `testCommandDisablesSnap`,
  `testClickSplitsVerticallyShiftHorizontally`, `testMergeButtonsMatchMergeablePairs`, `testUndoRestoresEachEdit`,
  `testResetGivesDefault`, `testDoneSavesAndCancelDiscards`, `testEachDisplayEditsItsOwnLayout`,
  `testSettingsModelReadsWritesAndSyncs`.
- Done: the tests pass; on the installed build, Rob resizes, splits and combines zones on the Studio Display,
  saves, and a dragged window fills the new zones.

### Last step: docs and close

The outcome goes here, `CLAUDE.md` gains a line only if an invariant needs it, and tomlin256/Rectangle#5 is closed.

## Self-review

### Assumptions

- A `PassiveEventMonitor` receives `flagsChanged` while another app is active, as one receives `keyDown` for
  `SnappingManager` now. Step 4 confirms it first.
- A display's UUID is stable across reconnects and restarts.
- `AccessibilityElement.setFrame` during the release of a native drag lands the window, as upstream's snap does
  through the same call further down. Step 5 confirms it first; if it needs upstream's animated path, the drop
  goes through `WindowManager` and the plan is updated.

### Risks

- Upstream lines touched: two hooks in `SnappingManager.swift`, one line each in `AppDelegate.swift`, the status
  menu and `SnapAreaSettingsView.swift`. `SnappingManager.handle(event:)` changes often upstream, so its hooks are
  the likeliest merge conflicts; each is a guard that calls into fork code.
- Control+Option is the modifier of Rectangle's own shortcuts. The hold delay and the cancel on a key press keep
  the zones from flashing; if they still intrude, the delay setting grows or the modifier changes.
- The Edit button is clicked with Control held, which macOS treats as a secondary click; the button takes both.
- Secure input (a password field) hides key events from a `PassiveEventMonitor`, so the zones do not show on a hold
  there. A drag still shows them once the mouse moves, since mouse events carry the flags.
- A window whose minimum size exceeds its zone stays larger than the zone, as with upstream's snaps.
- A layout is in units of the usable frame, so it follows a moved Dock or a changed resolution without an edit.
- One overlay window per display is created on first show and reused; on a screen change they are rebuilt.
- Layout Helper does not open after a zone drop: it follows upstream's actions only.
- If upstream adds custom zones itself, this fork's code is dropped in its favour.

### Decisions for Rob

1. Zones as a new layer beside upstream's snap areas, rather than upstream's areas made editable.
2. Control+Option together as the default modifier, rather than either key alone.
3. The zones also show on a hold with no drag (0.3 s), which is what makes the Edit button reachable.
4. One layout per display, rather than one per orientation as upstream's snap areas have.
