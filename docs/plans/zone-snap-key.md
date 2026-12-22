# Zones: choose what the held key does, and snap only while Shift is held

Closes [tomlin256/zectangle#15](https://github.com/tomlin256/zectangle/issues/15).

Status: approved, implemented and installed 2026-12-22; the check by hand is open.

## Goal

In the Zones mode a setting says what holding the key (Shift unless changed) does during a drag: snap to a zone, or
drop without snapping. The default is to snap: a plain drag shows no zones and no footprint and leaves the window
where it is released, and a drag with Shift held shows them and fills the zone. This reverses the default that
`zone-drop-free.md` chose; its behavior stays as the other choice.

## Design

- A new setting, `Defaults.snapZoneKeyAction`, an `IntEnumDefault<ZoneKeyAction>`: `snap` (0, the default) or
  `dropFree` (1). It is exported, imported and listed in the settings editor.
- The key setting stays as it is, under its stored name `snapZoneSkipModifiers`, so a key someone chose is kept. It
  says which key, and no longer implies what the key does, so in the code it becomes `Defaults.snapZoneModifiers`,
  and `noSkipModifiers` becomes `noZoneModifiers`.
- What a drag does:

  | Key setting | Key does | Held | Not held |
  |---|---|---|---|
  | ⇧ (or another) | Snap (default) | snaps | drops free |
  | ⇧ (or another) | Drop free | drops free | snaps |
  | None | either | always snaps | always snaps |

- "Held" stays an exact match, with no other of Shift, Control, Option and Command. So with Snap, Shift with Option
  drops free, and the peek's Control with Option shows no zones during a drag, since a release would not snap.
- `ZoneSnapMode.dropsFree` replaces `isSkipHeld` in `target` and `peekContents`. With no drag, the peek shows the
  zones as it does today.
- Auto-Zones set to Ask offers a learned position wherever the mode has no target. Today that already happens while
  Shift is held, and with the new default it would happen on every plain drag, so a window could snap with no key
  held. A small protocol in `SnapModeCapabilities.swift`, `SnapModeDroppingFree` (`var dropsFree: Bool`), lets
  `AutoRectangleSnapMode` make no offer while the mode drops free. Learning is unchanged. The Rectangle mode does
  not adopt it and is unchanged.
- Settings > Snap Areas gets two pickers in the Zones section: "Key while dragging" (None, ⇧, ⌃, ⌥, ⌘) and "Holding
  the key" (Snaps to a zone, Drops without snapping), the second disabled when the key is None. The footer describes
  the choice made.
- Rejected: inverting the one setting with no choice, as the issue first asked. The old behavior would be lost.
- Nothing changes on `snap-modes` or in an upstream file, apart from this fork's line in `SettingsCatalog.swift`.

## Steps

Each step ends with the gate in `CLAUDE.md` passing, then a checkpoint commit and push.

1. **The setting, the drag and the pickers.** `SnapZoneSettings.swift`, `ZoneSnapMode.swift`, the export list in
   `MenuBarSnapCorners.swift`, `SettingsCatalog.swift`, and the Zones line of `.github/README.md`. They go together so
   that no commit has settings text that contradicts the drag.
   Done: every row of the table above holds, with the key pressed or released under a still mouse too.
   Tests, `SnapZoneTests`: new `testPlainDragHasNoTargetByDefault`, `testSnapKeyGivesTheZone`,
   `testOtherModifiersDoNotSnapWithSnapKey`, `testZonePeekShowsOnlyWhileSnapKeyHeld`,
   `testSnapKeyUnderAStillMouseSnaps`; `testNoSkipModifiersAlwaysSnaps` covers both actions; the existing skip tests
   keep their assertions and run with `dropFree`; `testSettingsDefaults` and `testSettingsExportAndImport` gain the
   setting. Tests of zones and drops that are not about the key run with no key set.
   `SnapZoneEditorTests`: the picker tests extended to the action, its write, its import and each footer.
2. **No Auto-Zones offer on a free drop.** `SnapModeCapabilities.swift`, `AutoRectangleSnapMode.swift`.
   Done: with Ask on, a drag that drops free toward a learned position gets no target.
   Tests, `AutoRectangleSnapModeTests` (in `AutoRectangleObserverTests.swift`): `testNoOfferWhileTheModeDropsFree`,
   `testOnlyTheZonesModeDropsFree`; the tests there of a mode without the protocol cover that it still offers.
3. **Install and check by hand.** `own_build.py install`; plain drag, Shift drag, Shift pressed and released with the
   mouse still, both choices and None, and the Rectangle mode. Then this doc's Outcome, a line in `zone-drop-free.md`
   pointing here, and the issue's closing comment. A release is a separate decision.

## Self-review

- Risk: on upgrade, everyone in the Zones mode finds that a plain drag stops snapping. That is the request; the
  footer, the README and the next release's notes say so.
- Risk: a new user picks Zones, drags, and sees nothing. The footer beside the mode picker names the key.
- Risk: an older version's exported configuration has no `snapZoneKeyAction`, so importing it leaves the action as it
  is set in the app. Nothing inverts silently on import.
- `snapModifiers`, which has no control in the app, still applies first. With it set to a different key, the two
  can never both match and Zones would not snap under the new default. It is unset unless someone set it by hand.
- Assumption: no app gives Shift a meaning during a title-bar drag; the same key has been in use for the opposite
  action.

## Outcome

- Steps 1 and 2 are on `own-build`. The gate passed at each: 1216 app tests at the last (3 skipped), the tool's 72,
  the helper's package and the signed Release build.
- Added in step 2: the Auto-Zones footer said that every drag toward a learned position is offered it. It now says
  this of the Rectangle mode, since in the Zones mode a drag either has a zone or drops free.
- Step 3: installed and running, signed with `Zectangle`, with the Accessibility grant in effect. It was first
  installed signed with another certificate, which macOS refused the grant; `install` copies the app that `build`
  made last and does not sign it again, so `RECTANGLE_SIGN_IDENTITY` has to be right at `build`.
- Open: the check by hand of step 3, and then the issue's closing comment.
