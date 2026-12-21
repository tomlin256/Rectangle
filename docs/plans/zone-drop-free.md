# Zones: hold a modifier key to drop a window without snapping

Closes [tomlin256/Rectangle#11](https://github.com/tomlin256/Rectangle/issues/11).

Status: approved 2026-12-21; steps 1 to 4 implemented and the own build installed 2026-12-21. The check by hand
in step 5 is still to do, and the issue stays open until it is.

## Goal

In the Zones mode, holding a modifier key (Shift unless changed) during a drag lets the window drop where it is.
While it is held the footprint and the drag's zones are gone, so it is plain the window will not snap.

## What is there now

- `ZoneSnapMode.target` returns a zone for every point of a display, so every release snaps.
- Escape during a drag cancels the snap (`SnappingManager.handle`, `.keyDown`).
- `snapModifiers` is the inverse (snap only while held), has no control in the app, and is unset.
- `SnappingManager`'s event mask has no `flagsChanged`: a modifier pressed with the mouse still is seen only at
  the next mouse move or at release. Release asks the mode again, so the drop itself is always right.

## Design

- `Defaults.snapZoneSkipModifiers`, an `IntDefault` stored like `snapPeekModifiers`; unless set it is 131072,
  Shift. -1 (`Defaults.noSkipModifiers`) turns it off: `IntDefault` reads a stored 0 as unset, so 0 would come
  back as Shift at the next launch. It matches when held with no other of Shift, Control, Option, Command, as
  the peek does.
- `ZoneSnapMode` takes `modifiers: () -> NSEvent.ModifierFlags` (default `NSEvent.modifierFlags`) and
  `skipModifiers: () -> NSEvent.ModifierFlags`. `target` returns nil while they match; `peekContents` returns no
  areas while they match during a drag.
- Rejected: surfacing `snapModifiers` (hold to snap). Every snap would then need a key.
- Rejected: a dead margin between zones. Zones tile the display by design; a gap to aim for is slower than a key.

## Steps

Each step ends with the gate in `CLAUDE.md` passing, then a checkpoint commit and push.

1. **The setting and the target.** `SnapZoneSettings.swift`: `snapZoneSkipModifiers`, added to the export list
   and `SettingsCatalog`. `ZoneSnapMode.target` returns nil while it matches. Done: Shift held at release leaves
   the window where it is.
   Tests (`SnapZoneTests`): `testSkipModifiersGiveNoTarget`, `testOtherModifiersStillSnap` (Shift+Option, and
   none), `testNoSkipModifiersAlwaysSnaps`, `testSkipModifiersComeFromTheSetting`, `testSettingsDefaults` and
   `testSettingsExportAndImport` extended.
2. **The peek follows the key.** `ZoneSnapMode.peekContents` gives no areas while the key is held in a drag;
   `SnapPeekManager` re-presents on `flagsChanged` while it shows for a drag. Done: zones vanish the moment Shift
   goes down and return when it comes up, mouse still or not.
   Tests (`SnapPeekTests`): `testFlagsChangeDuringDragRefreshes`, `testZonePeekEmptyWhileSkipHeld`.
3. **The footprint follows the key with the mouse still.** On `snap-modes`: `.flagsChanged` joins
   `SnappingManager`'s mask, and during a window move it is handled as a drag to where the cursor already is: a
   `leftMouseDragged` event made at the event's location with its flags goes through `handle(event:)`. This also
   makes `snapModifiers` act at once in every mode. Merged into `own-build` with `--no-ff`. Cost: one upstream
   file edited, 9 lines added and none moved, so an upstream change to the drag handling cannot conflict with it.
   Deviation: the draft moved the target refresh into a function of its own; that block is about 40 lines of
   code upstream still changes, and moving it would conflict at every such change.
   Tests (`SnapModeTests`, on `snap-modes`): `testModifierReleasedWithMouseStillWithdrawsPreview`,
   `testModifierPressedWithMouseStillShowsPreview`, with a stub mode and synthetic events. On `own-build`
   (`SnapZoneTests`): `testSkipKeyUnderAStillMouseDropsTheWindowFree`, the Zones mode through the manager and
   the peek together.
4. **The control.** `ZoneSettingsSection` gets a picker "Drop without snapping while held": None, ⇧, ⌃, ⌥, ⌘,
   and the stored set when it is none of them, from `ZoneSkipSettingsModel` in `SnapZoneSettings.swift`, which
   uses `SnapPeekSettingsModel.ModifierOption`. The footer names the key.
   Tests (`SnapZoneEditorTests`, beside the peek's settings model tests): `testSkipPickerOptionsAndCustom`,
   `testSkipPickerWritesDefault`.
5. **Install and check by hand.** `own_build.py install`; drag with and without Shift on each display; press
   and release Shift with the mouse still; Escape still cancels; the Rectangle mode is unchanged. The plan doc
   gets its Outcome, and the issue its closing comment.

## Self-review

- Risk: step 3 edits an upstream file on `snap-modes`. If its diff grows past the cost above, stop and ask;
  steps 1, 2 and 4 stand without it, leaving only a stale footprint until the mouse moves.
- Risk: Shift matches exactly, so Shift held with the peek's Control+Option does not skip. Intended, and tested.
- Assumption: no app gives Shift a meaning during a title-bar drag. If one does, the picker changes the key.
- Assumption: `NSEvent.modifierFlags` is current when `target` is called on a mouse event; the test seam
  injects it, and step 5 checks the real thing.
- The skip applies to the Zones mode only. The Rectangle mode has free space already, so it gets no such key.
- No milestone fits (the three are Auto-Rectangle and Local LLM); the issue has `enhancement` and `app`.

## Outcome

- Steps 1 to 4 are on `own-build`, step 3's edit to `SnappingManager.swift` by way of `snap-modes`. The gate
  passed at each: 1139 tests at the last, with the tool's 26 and the signed Release build. On `snap-modes`,
  upstream's test command passed with 860 tests.
- Deviations, each noted where it applies above: no key is stored as -1, not 0; step 3 hands the manager a drag
  event made from the key event, and moves no upstream code.
- The own build is installed and running with the Zones mode active.
- Left to do: step 5's check by hand, which needs a person at the keyboard and mouse. Drag with and without
  Shift on each display; press and release Shift with the mouse still; Escape still cancels; pick another key
  and None in the Snap Areas settings; the Rectangle mode is unchanged.
