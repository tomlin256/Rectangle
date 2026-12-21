# Snap modes: a plug-in interface, with zones as the second mode

Closes [tomlin256/Rectangle#5](https://github.com/tomlin256/Rectangle/issues/5).

Status: approved 2026-12-21; implemented and installed 2026-12-21; open until Rob's checks by hand pass.

## Goal

When the plan is done:

- Drag snapping goes through a `SnapMode` interface. Upstream's snap areas are one mode behind it, Rectangle mode,
  and the default. A further mode is one folder and one line in a registry.
- The interface with Rectangle mode alone changes no behaviour, and is kept as a branch cut from `main` that can be
  offered to rxhanson/Rectangle as it stands.
- Zone mode is the second mode: a dragged window released over a zone fills that zone.
- In either mode, holding the peek modifier (Control+Option by default) shows the snap positions of each display:
  the zones in Zone mode, the snap areas and where each lands a window in Rectangle mode.
- In Zone mode an edit mode opens from the shown zones, in which the mouse drags a zone edge to any size, splits a
  zone in two and combines two zones into one. Done saves the layout, Cancel discards it.
- Each display keeps its own zone layout, and the layouts export and import with the configuration file.
- XCTest covers the interface, the layout model, every edit operation, the trigger, the peek and the drop.

## What the probe found

Read-only, on 2026-12-21.

- Upstream's snap areas are eight hot zones at the screen edges (`Directional`), each mapped by `SnapAreaConfig` to a
  `WindowAction` or a `CompoundSnapArea`. Where a window lands is computed by that action's `WindowCalculation`, as
  a fixed fraction of the screen. The landing rects overlap (left half, top left quarter, maximize), so they are
  not a tiling: there is no edge between two of them to drag, and nothing to split or combine.
- `SnappingManager.handle(event:)` does two jobs in one function. The first is the drag itself: the window under
  the cursor, whether it is moving or resizing, the restore of its size as it leaves a snap, Escape,
  `snapModifiers`, the haptic tap and the footprint preview. The second is the choice of target, in three calls:
  `snapAreaContainingCursor(priorSnapArea:at:)` gives a `SnapArea` (screen, `Directional`, `WindowAction`),
  `getBoxRect` gives its landing rect for the preview, and `WindowAction.postSnap` applies it on release.
  `currentSnapArea` holds the target between events. A snap mode replaces the second job only.
- `snapAreaContainingCursor` applies the edge margins, the corner size, early snapping, neighbouring displays,
  this fork's menu bar corners and the compound areas, which divide one edge among several actions by cursor
  position.
- The event mask is `leftMouseDown`, `leftMouseUp`, `leftMouseDragged` and `keyDown`. It has no `flagsChanged`, so
  a modifier pressed while the mouse is still is not seen.
- `FootprintWindow` is the preview: one borderless window at `FootprintStyle.previewLevel`, one rect at a time.
- `AccessibilityElement.setFrame(_:)` places a window in any rect; `MultiWindowManager` and `TodoManager` use it.
  `AppDelegate.windowHistory` holds the restore rect that a later drag away from a snap uses.
- `NSScreen.adjustedVisibleFrame()` is the usable frame (Dock, menu bar, screen edge gaps, Todo sidebar), and
  `GapCalculation.applyGaps` applies `gapSize` with half gaps on shared edges.
- This fork's settings are declared in an `extension Defaults`, listed in `Defaults.extraArray` for export and
  import, and listed in `SettingsCatalog`, which `SettingsCatalogTests` enforces.
- The project uses synchronized folders: a new Swift file or folder needs no `project.pbxproj` edit.
- Rectangle's default shortcuts use Control+Option with a key. Control+click is a secondary click in macOS.
- Upstream merges pull requests from contributors, features among them. `CONTRIBUTING.md` asks for a feature
  request issue first, so a feature is accepted or declined before its pull request, and for code in the existing
  style. Upstream has no snap mode or custom zone feature and no open issue for one.

## Design

### The snap mode interface

`SnappingManager` keeps the drag. It asks the active mode one question, what the target is at the cursor, and
applies the answer.

    protocol SnapMode: AnyObject {
        var id: String { get }             // stored in the snapMode setting
        var displayName: String { get }
        func target(at cursor: CGPoint, drag: SnapDrag, prior: SnapTarget?) -> SnapTarget?
        func previewRect(for target: SnapTarget, window: Window, drag: SnapDrag) -> CGRect?
        func dragBegan(_ drag: SnapDrag)   // optional: the default does nothing
        func dragEnded()                   // optional: the default does nothing
    }

    struct SnapTarget: Equatable {
        let screen: NSScreen
        let placement: Placement           // .action(WindowAction) or .frame(CGRect)
        let previewOrigin: Directional?    // the side the footprint grows from
    }

- Two targets that are equal are one target: no new preview and no new haptic tap. `target` runs on every mouse
  event of a drag, so it is cheap; `previewRect` runs once each time the target changes, since upstream's
  `getBoxRect` reads the window list.
- `SnapDrag` carries what a mode may need of the drag: the window's id, its accessibility element, and the manager
  running the drag, which Rectangle mode calls back into.
- `.action` is applied by `WindowAction.postSnap`, as now. `.frame` is applied by one new function in
  `SnappingManager`: `AccessibilityElement.setFrame`, with the restore rect recorded in `AppDelegate.windowHistory`
  so that dragging the window away restores its size as after an upstream snap.
- A mode gets from the manager, with no code of its own: window lookup, move and resize detection, the size
  restore, Escape, `snapModifiers`, the haptic tap, the footprint preview and its animation.
- `RectangleSnapMode` is upstream's behaviour: its `target` calls `snapAreaContainingCursor` and `getBoxRect`,
  which stay where they are in `SnappingManager`, and returns the `SnapArea` as the target's id with an `.action`
  placement. Layout Helper's prefetch stays on the `.action` path.
- `SnapModes` is the registry: `registered`, a list of modes in a fixed order, and `active`. The `snapMode` setting
  is a string holding the active mode's id; unset means `rectangle`. An id that no registered mode has, as from a
  configuration exported by a build with more modes, is logged as an error naming the id, shown as unavailable in
  the picker, and Rectangle mode runs; the setting is not rewritten.
- The mode picker sits at the top of the Snap Areas pane and is shown only when more than one mode is registered.

What a mode may add is a protocol of its own, adopted only by a mode that has it:

- `SnapPeekProviding`: `peekContent(for screen:)`, what the peek draws for this mode.
- `SnapModeEditing`: `beginEditing()`, for a mode whose layout the user edits.
- `SnapModeSettings`: the mode's settings for export and import, and its section of the Snap Areas pane.

Rejected: a mode that claims raw mouse events, as Layout Helper does. The seam is one line, but every mode then
repeats the drag tracking, and upstream's fixes to it reach none of them.

Rejected: zones taking the drag only while a modifier is held, with upstream's areas live otherwise. Two systems
would share one drag and hand it back and forth.

Rejected: editing upstream's snap areas in place. Their landing rects overlap and come from over a hundred
`WindowCalculation` classes, so a draggable edge would need each of them rewritten against stored sizes.

### Adding a mode, and shipping one separately

- A mode is a folder under `Rectangle/SnapModes/`, its tests, and one line in `SnapModes.registered`. Nothing else
  in the app names it. So a mode is a change of its own: a commit here, or a pull request to any repository that
  has the interface.
- Modes are compiled in. Rejected: modes loaded at run time from bundles. The hardened runtime loads only code
  signed by the app's own team, so a release build could not load a third party's mode, and a loaded mode would
  run with the app's Accessibility grant.

### The part that can go upstream

- The interface is Step 1 alone: `SnapMode.swift` (with the `SnapModes` registry), `RectangleSnapMode.swift`,
  `SnapModePicker.swift`, the `snapMode` setting in `Defaults.swift`, and the edit to `SnappingManager.swift`. It
  names nothing of this fork, follows upstream's style, changes no behaviour, and with one mode registered shows no
  new control.
- It is written on a branch, `snap-modes`, cut from `origin/main` and pushed to this fork, and tested there with
  upstream's own test command. `snap-modes` is then merged into `own-build`. Both branches hold the same commits,
  so if upstream takes them, the next merge of `origin/main` finds the same text on both sides.
- The peek, Zone mode and the editor are built on `own-build` on top of it. Each could follow as its own pull
  request if upstream wants it.
- Offering it is Rob's step, not this plan's: `CLAUDE.md` says this fork sends nothing upstream, and upstream wants
  a feature request issue before a pull request. The plan ends with the branch ready and the text of that issue
  drafted in the plan's Outcome. Opening the issue, opening the pull request and changing the rule in `CLAUDE.md`
  each wait for Rob's word.
- The fork does not depend on the answer. If upstream declines, `own-build` carries the interface as it carries
  the rest of this fork's work.

### Zone layout model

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

### Zone edit operations, all pure functions on `ZoneLayout`

- `dividers()`: each maximal straight run of edges shared between zones.
- `move(divider:to:)`: moves that run and every zone edge on it, clamped so no zone falls under the minimum side.
- `split(zone:axis:at:)`: replaces a zone by two, refused when either would be under the minimum side.
- `mergeable()`: the pairs of zones that share one whole edge, so their union is a rect. `merge(_:_:)` replaces the
  pair by that rect.
- Every operation returns a layout that passes `validate()`.

### Zone mode

- `ZoneSnapMode.target(at:drag:prior:)` returns the zone under the cursor: its frame as the preview rect and as a
  `.frame` placement. The footprint previews it and the manager places the window, as for any mode.
- `dragBegan` shows every zone of every display in the peek window, so the whole layout is visible during the drag
  with no modifier; `dragEnded` hides it.
- Upstream's edge snap areas are off in Zone mode. Keyboard shortcuts and menu actions are the same in both modes.

### Peek: showing the snap positions, common to every mode

- Settings: `snapPeek` (on), `snapPeekModifiers` (Control+Option, stored like `snapModifiers`) and
  `snapPeekHoldDelay` (0.3 s).
- `SnapPeekTrigger` is a pure state machine. Its inputs are the modifier flags, a key press, a mouse press, drag
  began, drag ended and the hold timer firing; its output is shown or hidden. The flags must match the setting
  exactly. With no drag, a match starts the hold timer, and a key or mouse press before it fires cancels it, so
  Control+Option+Left never flashes the overlay. During a window drag a match shows the overlay at once.
- A `PassiveEventMonitor` of the peek's own, for `flagsChanged`, `keyDown`, `leftMouseDown` and, while the overlay
  is shown, `mouseMoved`, feeds the trigger. `SnappingManager`'s mask is not edited.
- `SnapPeekWindow`, one per display: borderless, click-through, at the footprint's level, with the footprint's
  colour, alpha and border width settings. It draws the `SnapPeekContent` that the active mode gives through
  `SnapPeekProviding`; a mode without it has no peek.
  - Zone mode: each zone's outline, its number and its size in points.
  - Rectangle mode: along the screen's edges, one band per snap area with its action's icon and name, and the
    landing rect of the band nearest the cursor. The bands come from sampling `snapAreaContainingCursor` along the
    perimeter of the screen, 1 pt inside it, and joining neighbouring samples that give the same action. Upstream's
    own detection is what is sampled, so the view cannot disagree with a real drag, and a compound area shows as
    the several bands it really is. A band is drawn at least 12 pt deep so a 5 pt margin can be seen. The sampling
    runs once per show; Step 6 measures it on the Studio Display and coarsens the 4 pt step if it costs over 30 ms.
- The overlay is not shown over a full-screen window, where upstream ignores drags as well.

### Edit mode

- Offered when the active mode adopts `SnapModeEditing`, which Zone mode does. Entered from: an Edit button on the
  peek (no drag in progress; it takes a click from either mouse button, since Control is held), "Edit Snap Zones…"
  in the status menu, and a button in the mode's section of the Snap Areas pane. The menu item is disabled in a
  mode that has no editor.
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

Each step ends with the gate in `CLAUDE.md` passing, a checkpoint commit and a push. From Step 2 on, new code goes
in `Rectangle/SnapModes/Zones/` or `Rectangle/SnapModes/Peek/`, and new tests in `RectangleTests/SnapZoneTests.swift`
unless a step names another file.

### Step 1: the interface and Rectangle mode

- On `snap-modes`, cut from `origin/main`: `Rectangle/Snapping/SnapMode.swift` (`SnapMode`, `SnapTarget`,
  `SnapDrag`), `RectangleSnapMode.swift`, `SnapModes.swift`, the `snapMode` setting in `Defaults.swift` and its
  `array`, the picker in `SnapAreaSettingsView.swift`, and `SnappingManager.swift`: `currentSnapArea` becomes a
  `SnapTarget`, the three target calls go through `SnapModes.active`, and the `.frame` placement is added.
- Tests, `RectangleTests/SnapModeTests.swift`: `testRegistryDefaultsToRectangle`,
  `testUnknownModeIdRunsRectangleAndIsReported`, `testRectangleModeTargetsMatchSnapAreas` (at points round the
  screen's edges and in its middle, the mode's target has the action and rect that `snapAreaContainingCursor` and
  `getBoxRect` give), `testManagerPreviewsAndCommitsTheActiveModesTarget` (a test mode is registered and driven
  with mouse events), `testEqualTargetIdsAreOneTarget`, `testDragLifecycleCalls`,
  `testFramePlacementSetsFrameAndRestoreRect`, `testModifiersAndEscapeApplyToAnyMode`,
  `testPickerHiddenWithOneMode`. `SnappingTests` and `SnappedWindowFitTests` stay green unedited.
- Done on `snap-modes`: upstream's test command passes (`xcodebuild test` with `CODE_SIGN_IDENTITY=-`, no
  `OWN_BUILD`), and `git diff --stat origin/main` lists only the files above.
- Then `snap-modes` is merged into `own-build`, the setting gets its line in `SettingsCatalog`, and the gate
  passes there. Done: on the installed build, every snap area behaves as before and the Snap Areas pane shows no
  picker.
- Outcome: the code is done, on `snap-modes` (one commit over `origin/main`) and merged into `own-build`.
  - `SnapTarget` has no `id`: its fields are its identity. `previewRect` is a method of its own, for the cost
    given above. The registry lives in `SnapMode.swift` and the picker and its model in `SnapModePicker.swift`,
    so `SnapAreaSettingsView.swift` gains one line.
  - Lines changed in upstream files: `SnappingManager.swift` 80 added and 39 removed, `Defaults.swift` 2 added,
    `SnapAreaSettingsView.swift` 2 added. `currentSnapArea` stays as a view of the target, and
    `snapAreaContainingCursor(priorSnapArea:at:)` and `getBoxRect` are untouched, so upstream's tests run unedited.
    Two lookups that nothing calls any more are removed.
  - A mode also hears `dragEnded` on Escape, on a press that follows a lost release, and when listening stops.
  - `RectangleTests/SnapModeTests.swift` has 19 tests; besides those planned: `testRegisteredModeBecomesActiveById`,
    `testPickerListsSelectsAndSyncs`, `testSnapTargetRoundTripsASnapArea`, `testRectangleModePassesThePriorSnapArea`,
    `testReleaseOutsideATargetPlacesNothing`, `testTargetWithoutAPreviewStillSnaps`,
    `testModeChangeDuringADragWaitsForTheNextDrag`, `testAPressEndsADragWhoseReleaseWasLost` and
    `testCurrentSnapAreaReadsAndWritesTheTarget`. `testManagerAsksActiveMode` is
    `testManagerPreviewsAndCommitsTheActiveModesTarget`.
  - On `snap-modes`, upstream's `xcodebuild test` passes: 854 tests, 3 skipped as before. On `own-build` the gate
    passes: 899 tests.
  - The `.frame` placement is tested against a stand-in window. No mode uses it on a real window until Step 5,
    which is where a real drag confirms it.
  - Left for Rob: by hand on the installed build, the snap areas behave as before and the pane shows no picker.

### Step 2: zone layout model

- `ZoneLayout.swift`: `Zone`, `ZoneLayout`, `validate()`, the two defaults, `zone(at:)`, `frames(in:gap:)`,
  `Codable`.
- Tests: `testDefaultsAreValid`, `testValidateRejectsGapOverlapAndTooSmall`, `testFramesCoverUsableFrame` (1440x870
  and a portrait frame, no gap: the frames tile it exactly with no rounding seam), `testFramesWithGap` (full gap at
  the screen edge, half at a shared edge), `testZoneAtPoint` (inside, on a shared edge, outside),
  `testCodableRoundTrip`.
- Done: the tests pass.
- Outcome: done, in `Rectangle/SnapModes/Zones/ZoneLayout.swift`, with the six tests in `ZoneLayoutTests`. A
  layout measures y from the top of the usable frame. `zone(at:)` is `zoneIndex(at:in:)`: a point outside the
  usable frame, as under the menu bar, counts as the nearest point inside it. `frames` also takes `skipTopGap`,
  for upstream's `skipGapTopEdge` setting.

### Step 3: zone edit operations

- `ZoneLayoutEditing.swift`: `dividers()`, `move(divider:to:)`, `split(zone:axis:at:)`, `mergeable()`,
  `merge(_:_:)`.
- Tests: `testDividersOfGridAndOfOffsetRows` (a divider that stops at a T junction), `testMoveClampsAtMinimum`,
  `testMoveCarriesEveryZoneOnTheDivider`, `testSplitBothAxesAndRefusedWhenTooSmall`,
  `testMergeablePairsNeedAWholeSharedEdge`, `testMergeThenSplitRoundTrips`, `testPinwheelFromMerges` (a layout no
  split tree expresses stays valid and its dividers move), `testRandomEditsStayValid` (a fixed-seed sequence of 500
  operations, `validate()` after each).
- Done: the tests pass.
- Outcome: done, with the eight tests in `ZoneLayoutEditingTests`. The operations return a new layout and are
  named for that: `moving(_:to:)`, `splitting(zoneAt:axis:at:)`, `mergeablePairs()` and `merging(_:)`, with
  `range(of:)` giving how far a divider can go. Two lines that cross are one divider each, running through the
  crossing, so moving one moves all four zones round it. The random walk made over 50 moves, 20 splits and 20
  merges and reached layouts of more than five zones.

### Step 4: zone store and settings

- `SnapZoneSettings.swift`: `snapZoneLayouts`, `snapPeekModifiers` and `snapPeekHoldDelay` in an
  `extension Defaults`, added to `Defaults.extraArray` and to `SettingsCatalog`. `ZoneStore`:
  `layout(forDisplay:isLandscape:)`, `save(_:forDisplay:)`, the display UUID lookup, and the notification posted
  on save.
- Tests: `testStoreFallsBackToDefaultPerOrientation`, `testStoreSavesPerDisplay`,
  `testInvalidStoredLayoutGivesDefault`, `testSettingsExportAndImport` (through a real `Defaults.encoded()` file
  and `Defaults.load(fileUrl:)`); `SettingsCatalogTests` stays green.
- Done: the tests pass and an exported configuration holds the three keys.
- Outcome: done, with the seven tests in `ZoneStoreTests`.
  - Four keys, not three: `snapPeek`, a switch that is on by default, turns the peek off. A stored 0 cannot,
    because upstream's `IntDefault` and `FloatDefault` read 0 as "not set" and give the default; for the same
    reason the hold delay cannot be 0.
  - `ZoneStore` is in `ZoneStore.swift`, apart from the settings: `SettingsCatalogTests` reads every `static let`
    in a file that extends `Defaults` as a setting, and wants each default written as a literal.
  - `save` throws on a layout that is not valid and on a display with no UUID, storing nothing. `reset` forgets a
    display's layout. A fault in a stored layout is reported once through `NSLog`, naming the display, the
    setting and the fault, and the stored text is left as it is.
  - Also tested: `testSaveRefusesAnInvalidLayoutAndAMissingDisplay`, `testDisplayIdOfARealScreen`,
    `testSettingsDefaults`.

### Step 5: Zone mode

- `ZoneSnapMode.swift`, registered in `SnapModes.registered`; `SnapPeekWindow.swift` and `SnapPeekContent.swift`,
  used here for the zones shown during a drag.
- Tests: `testZoneModeIsRegisteredAndPickerShows`, `testTargetIsZoneUnderCursor`, `testTargetIdChangesOnlyAcrossZones`,
  `testDropPlacesWindowInZoneFrame` (through the manager, with mouse events), `testDragShowsEveryZoneAndEndHides`,
  `testZoneContent` (the zones, numbers and sizes for a layout and frame), `testRectangleModeUnaffected`.
- Done: the tests pass; on the installed build in Zone mode a dragged window fills the zone it is released over
  and dragging it away restores its size; in Rectangle mode snapping is as before.
- Outcome: the code is done and the build is installed.
  - `ZoneSnapMode` is registered at launch by `SnapModes.registerExtraModes()`, one line in `AppDelegate.swift`, so
    the Snap Areas pane now shows the mode picker. The peek's types are in `Rectangle/SnapModes/Peek/`:
    `SnapPeekContent`, the `SnapPeekPresenting` protocol a mode shows through, and `SnapPeekWindow` with its view
    and `SnapPeekPresenter`.
  - Tests: seven in `ZoneSnapModeTests` (`testTargetIdChangesOnlyAcrossZones` is
    `testTargetChangesOnlyAcrossZones`) and two in `SnapPeekWindowTests`, one of which draws the view into a bitmap
    and reads its pixels. `testDropPlacesWindowInZoneFrame` runs on the real screen through the manager with mouse
    events and a stand-in window.
  - On `snap-modes`, `SnapModeTests` now starts each test from the one built-in mode, since this build registers a
    second at launch; merged into `own-build`.
  - Left for Rob, by hand on the installed build: pick Zones in the Snap Areas pane, drag a window and release it
    over a zone; it fills the zone, and dragging it away restores its size. This is the first real window placed
    by the `.frame` path.

### Step 6: peek

- `SnapPeekTrigger.swift`, `SnapPeekManager.swift` (owns the `PassiveEventMonitor`, the trigger, the hold timer
  through an injected scheduler, and the windows), started from `AppDelegate` and following the settings and
  screen changes. `SnapPeekProviding`, adopted by `ZoneSnapMode`, and by `RectangleSnapMode` in an extension:
  `SnapAreaBands.swift` has `bands(perimeterOf:step:areaAt:)`, pure, with the lookup passed in as a closure, and
  builds the content with each action's icon, name and landing rect.
- Tests, `RectangleTests/SnapPeekTests.swift`: `testHoldShowsAfterDelay` (the injected scheduler is fired by the
  test, no clock), `testKeyOrClickCancelsHold`, `testDragShowsAtOnce`, `testInexactModifiersDoNotShow`,
  `testReleaseHides`, `testPeekOffNeverShows`, `testModeWithoutPeekShowsNothing`,
  `testActiveModeSuppliesContent`, `testBandsJoinEqualNeighbours`, `testBandsSplitWhereActionChanges` (a bottom
  edge in thirds gives three bands), `testUnsetAreaLeavesAGap`, `testBandsWrapEachCornerOnce`, `testNearestBand`,
  `testBandsFromLiveDetectionMatchDefaults` (the real lookup on the test host's screen gives the default landscape
  areas).
- Done: the tests pass; the sampling time on the Studio Display is recorded here; on the installed build, holding
  Control+Option shows the zones in Zone mode and a band for every configured snap area in Rectangle mode, with
  the landing rect following the cursor, and Control+Option+Left still moves a window with no flash.
- Outcome: the code is done and the build is installed.
  - `SnapPeekManager` is the only user of the presenter. A mode tells it of a drag through
    `SnapPeekDragListening`: Zone mode with `alwaysShow`, so its zones are up for the whole drag, and Rectangle
    mode without, so its bands show during a drag only while the modifiers are held. Step 5's direct use of the
    presenter by `ZoneSnapMode` is replaced by this.
  - `RectangleSnapMode` gets its peek and its drag calls in an extension in `SnapAreaBands.swift`; its own file,
    which is on `snap-modes`, is untouched.
  - After a key, a click or a drop uses up a press of the modifiers, the peek waits until every modifier key is
    up before it can start again.
  - A band's name and picture sit on a plate beside it (`SnapPeekContent.Area.Kind.label`), since a band is 12 pt
    deep. The landing rect is that of a window in the middle of the screen, as `getBoxRect` wants a window.
  - Sampling: 3.2 ms for a 2880 by 1620 pt screen at the 4 pt step, measured in
    `testBandsFromLiveDetectionMatchDefaults`. The step stays at 4 pt.
  - Tests in `SnapPeekTests.swift`: 7 on the trigger, 9 on the manager, 6 on the bands and 4 on the Rectangle
    mode's peek. Besides those planned: `testDragThatAlwaysShows`, `testHoldCancelledByAKeyNeverShows`,
    `testEventsFromTheSystemReachTheTrigger`, `testNothingShowsOverAFullscreenWindow`,
    `testNothingShowsBeforeASnappingManagerIsAttached`, `testPeekOffInTheSettings`,
    `testContentFollowsTheCursorWhenTheModeAsks`, `testDragsShowAndRefreshReshows`,
    `testContentHasStripsLabelsAndTheLanding`, `testRectangleModeContentFollowsTheCursor`,
    `testRectangleModeTellsThePeekOfItsDrags` and `testWhitenedImageKeepsShapeAndTurnsWhite`.
  - Left for Rob, by hand on the installed build: hold Control+Option in each mode and see the zones or the
    bands; Control+Option+Left moves a window with no flash.

### Step 7: edit mode and settings

- `SnapModeEditing` and `SnapModeSettings`, adopted by `ZoneSnapMode`; `ZoneEditorModel.swift`,
  `ZoneEditorWindow.swift`, the Edit button on the peek, the status menu item, and the Snap Areas pane's sections
  (the two peek settings, and the active mode's own section).
- Tests, `RectangleTests/SnapZoneEditorTests.swift`: `testDragDividerMovesAndSnaps`, `testCommandDisablesSnap`,
  `testClickSplitsVerticallyShiftHorizontally`, `testMergeButtonsMatchMergeablePairs`, `testUndoRestoresEachEdit`,
  `testResetGivesDefault`, `testDoneSavesAndCancelDiscards`, `testEachDisplayEditsItsOwnLayout`,
  `testEditOfferedOnlyByAnEditingMode`, `testModeSettingsExportAndShowForActiveMode`,
  `testSettingsModelReadsWritesAndSyncs`.
- Done: the tests pass; on the installed build, Rob switches to Zone mode, resizes, splits and combines zones on
  the Studio Display, saves, and a dragged window fills the new zones.
- Outcome: the code is done and the build is installed.
  - The two capabilities are `SnapModeEditing` (`editTitle`, `beginEditing()`) and `SnapModeSettingsProviding`
    (`settingsSection()`), in `SnapModes/SnapModeCapabilities.swift`. Like the peek's, they are this fork's and
    not part of the interface on `snap-modes`.
  - `ZoneEditorModel` holds one display's working copy, the hit test, the snap positions and undo; a whole drag of
    a divider is one step of undo. `ZoneEditorSession` saves every display's changed layout on Done. `ZoneEditor`
    opens one `ZoneEditorWindow` per screen; a layout that cannot be saved is reported in an alert and the editor
    stays open.
  - In the editor: drag an edge to resize, click to split with an upright line, Shift-click to split across,
    click the ⊕ on a shared edge to combine, Command held to place without snapping. Undo is Command+Z, Done is
    Return, Cancel is Escape, and Reset puts back the standard layout.
  - The peek is suspended while the editor is open (`SnapPeekManager.isSuspended`), and offers no Edit button
    during a drag, when the mouse is busy.
  - The status menu item is `SnapModeMenu`, placed before "Ignore frontmost.app" when the menu opens, hidden in a
    mode with no editor. The pane's sections are `SnapModeExtraSections`, and there are three peek settings, not
    two: the switch, the modifier keys and the hold delay.
  - Upstream files edited: one line each in `AppDelegate.swift` and `SnapAreaSettingsView.swift`.
  - Tests, 19 in `SnapZoneEditorTests.swift`. `testModeSettingsExportAndShowForActiveMode` became
    `testActiveModeFollowsTheSetting` and `testZoneModeOpensItsEditorAndHasSettings`; the export of the settings
    is `SettingsCatalogTests`' from Step 4. Besides those planned: `testGeometryAndLabels`,
    `testHitFindsButtonThenDividerThenZone`, `testAClickOnTheEditButtonIsNotAClickElsewhere`,
    `testSuspendedPeekShowsNothing`, `testMenuItemFollowsTheActiveMode`,
    `testEditorOpensAWindowPerScreenSavesAndCloses` and `testEditorViewTurnsEventsIntoEdits`.
  - Left for Rob, by hand on the installed build: the "Done" line above.

### Last step: docs and close

- The doc comment on `SnapMode` says what a mode must do and what the manager does for it, and the one on
  `SnapModes.registered` says how a mode is added.
- `CLAUDE.md` gains the `snap-modes` branch and its rule: it holds the interface only, and nothing of this fork's
  other work.
- The Outcome holds the drafted text of the upstream feature request, for Rob to send or not.
- tomlin256/Rectangle#5 is closed.
- Outcome:
  - The doc comments on `SnapMode` and `SnapModes.registered` have said both things since Step 1; `snap-modes`
    is unchanged at its Step 5 state.
  - `CLAUDE.md` has the `snap-modes` branch rule and where a mode's files go.
  - tomlin256/Rectangle#5 stays open, against the line above: Steps 1, 5, 6 and 7 each end in a check by hand on
    the installed build that is Rob's, and none has been made. The issue's comment lists them. It is closed when
    they pass.
  - Nothing was sent upstream. The feature request, as drafted for rxhanson/Rectangle:

    > **Title:** A small interface for alternative drag-to-snap behaviours ("snap modes")
    >
    > Rectangle decides where a dragged window snaps in one place, `SnappingManager`, with the snap areas built
    > in. I would like to propose a small interface that lets another way of choosing the target sit beside it,
    > with today's behaviour as the default and only mode.
    >
    > What it is:
    >
    > - A `SnapMode` protocol with one required method: given the cursor position during a drag, return the
    >   target (a window action, or a frame) or nothing. `SnappingManager` keeps doing everything else: finding
    >   the window, telling a move from a resize, restoring the size on leaving a snap, the modifier keys, Escape,
    >   the haptic tap, the footprint and placing the window.
    > - `RectangleSnapMode`, which calls the existing `snapAreaContainingCursor` and `getBoxRect`, so the snap
    >   areas behave exactly as they do now.
    > - A `snapMode` setting, and a picker at the top of the Snap Areas pane that is hidden while there is only
    >   one mode, so nothing changes for anyone.
    >
    > Size: 716 lines added and 39 removed over 7 files, of which 421 are tests and 211 are three new files.
    > `SnappingManager.swift` changes by 80 lines added and 39 removed. The existing tests pass unedited, and new
    > tests compare the mode's answers with `snapAreaContainingCursor` at the same points.
    >
    > Why: it would let ideas such as user-drawn zones be built and maintained outside the core, as one folder
    > and one line that registers the mode, without further changes to `SnappingManager`. I have a zones mode
    > built on it in my fork as a working example.
    >
    > The branch is `snap-modes` in tomlin256/Rectangle, cut from `main`. I know features are taken only by
    > prior agreement, so I am asking before opening a pull request. I am glad to change the shape of it.

## Self-review

### Assumptions

- `handle(event:)` can hold a `SnapTarget` where it holds a `SnapArea` with no change in behaviour. Step 1's
  tests compare the two at the same points, and upstream's own tests run unedited.
- A `PassiveEventMonitor` receives `flagsChanged` while another app is active, as one receives `keyDown` for
  `SnappingManager` now. Step 6 confirms it first.
- `snapAreaContainingCursor` with no drag in progress gives the same areas as during one, apart from the Todo
  window case, which needs a dragged window.
- A display's UUID is stable across reconnects and restarts.
- `AccessibilityElement.setFrame` during the release of a native drag lands the window. Step 5 confirms it first;
  if it needs upstream's animated path, the `.frame` placement goes through `WindowManager` and the plan is
  updated.

### Risks

- Step 1 edits `SnappingManager.handle(event:)` where `currentSnapArea` is read and written, about a dozen lines
  in a function upstream changes often. Until upstream holds the same change, each merge of `origin/main` can
  conflict there. Step 1 records the count of lines changed in upstream files.
- Upstream may decline the interface: it accepts a feature only by prior agreement. Then `own-build` keeps it and
  bears those merges.
- If upstream takes the interface but changes it in review, `own-build` takes upstream's form at the next merge
  and the modes are adjusted to it.
- The interface fits a mode that maps a cursor position to a target rect. An idea that needs more, such as moving
  other windows on a drop, needs the interface widened first; that is a change to Step 1's files and to the
  upstream offer.
- `snap-modes` is a second published branch that must stay free of this fork's other work; the last step puts
  that rule in `CLAUDE.md`.
- In Zone mode a drag to the top edge does not maximize; a zone, a shortcut or Rectangle mode does.
- Todo mode, Layout Helper and snapped window fit follow upstream's snap actions, so they do nothing on a zone drop.
- Control+Option is the modifier of Rectangle's own shortcuts. The hold delay and the cancel on a key press keep
  the peek from flashing; if it still intrudes, the delay setting grows or the modifier changes.
- The Edit button is clicked with Control held, which macOS treats as a secondary click; the button takes both.
- Secure input (a password field) hides key events from a `PassiveEventMonitor`, so the peek does not show on a
  hold there. Zone mode's drag does not depend on it.
- A window whose minimum size exceeds its zone stays larger than the zone, as with upstream's snaps.
- A layout is in units of the usable frame, so it follows a moved Dock or a changed resolution without an edit.
- One peek window per display is created on first show and reused; on a screen change they are rebuilt.

### Decisions

Rob's, 2026-12-21:

- A snap mode setting: Zone mode or Rectangle mode as per upstream.
- The peek on a held modifier is common to every mode.
- Modes plug in through an interface, and the change that enables them is fit to offer upstream.

Still open, with the plan's choice:

1. Modes are compiled in, one folder and one registry line each, rather than loaded at run time.
2. The plan readies the `snap-modes` branch and drafts the upstream feature request; sending anything upstream,
   and changing the `CLAUDE.md` rule against it, wait for Rob.
3. Control+Option together as the default peek modifier, rather than either key alone.
4. One zone layout per display, rather than one per orientation as upstream's snap areas have.
5. Rectangle mode stays the default mode.
