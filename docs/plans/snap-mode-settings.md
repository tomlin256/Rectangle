# Snap modes: each mode supplies its own settings to the Snap Areas pane

Closes [tomlin256/zectangle#21](https://github.com/tomlin256/zectangle/issues/21). Status: approved 2026-12-22, parts 1 and 2 implemented, installed and checked by hand; closed.

**Goal:** the pane shows the options every mode shares, plus whatever the active mode hands it. The pane holds no condition about a mode, and a new mode needs no edit to it.

## Today

- Zones already hands over its section (Edit Zones, key while dragging, what the key does), so that section is absent in Snap Areas.
- Snap Areas hands over nothing. Its options sit in the pane behind `if usesSnapAreas`, which tomlin256/zectangle#19 added in two places, plus a flag for the Auto-Zones footer. That is the mess to remove.

## Design

- **One interface, both modes.** `SnapModeSettingsProviding`, which Zones uses today, is adopted by the Snap Areas mode too. It hands over both grids, the two corner options and "Snap before reaching screen edges".
- **The Auto-Zones footer** asks the mode as well: the protocol gains `offersLearnedPositionInDrags`, true for Snap Areas and false for Zones.
- **Removed:** `SnapModeUsingSnapAreas`, `usesSnapAreas` and every `if` that reads them.
- **An unknown stored mode** runs as Snap Areas, so the pane asks that mode for its options.
- **Same place for both:** the active mode's options come right under the mode picker. In Snap Areas the grids therefore move from the bottom of the pane to the top.
- **One settings model:** the pane passes its existing `SnapAreaViewModel` down to the mode's section. A second copy would react to "Snap windows by dragging" too, and could show the macOS tiling warning twice.
- **Where it lives:** the new section goes in `Rectangle/SnapModes/`. The `snap-modes` branch is untouched, since these protocols are this fork's own.

## Decided

- **Auto-Zones stays visible in Snap Areas.** Despite its name it is not a Zones option: it learns and places windows in both modes, so hiding it would leave it running with no switch.

## Steps

Step 1 starts by copying this plan to `docs/plans/snap-mode-settings.md`, linking it from the issue, setting In progress, and marking tomlin256/zectangle#19's plan as checked by hand and closed. Steps 1 and 2 share one checkpoint, with the full gate, a commit and a push: between them the pane would show the snap area options twice.

1. **Snap Areas hands over its options.** Add the section and the footer property. Tests: both modes provide settings; an unknown mode resolves to Snap Areas; the footer follows the mode; a made-up third mode's section appears with no pane edit.
2. **Pane without conditions.** Remove the `if`s, the flag and the marker protocol; resize whenever the mode changes. Tests: the hidden settings survive a switch (existing test kept); turning dragging on changes one model only.
3. **Check and close.** Draw the pane in both modes, as for tomlin256/zectangle#19, install, and flip the picker by hand. Done when each mode shows its own options and never the other's.

## Self-review

- **Merges from upstream:** the grid views stay in upstream's file; only the lines that place them leave it. An upstream change to those lines would conflict, as it would today.
- **Not moved:** the peek, the zone editor and its menu item already ask the mode through protocols like this one.
- **[tomlin256/zectangle#20](https://github.com/tomlin256/zectangle/issues/20)** suggests a fix that uses the protocol removed here. I would reword that suggestion; the bug itself stays separate.

## Outcome

- The pane holds no condition about a mode. The full gate passed: 1222 app tests (3 skipped, as before), 72 tool tests, the build and the helper's tests.
- Two older tests stated that Snap Areas provides no settings. They state the reverse of this design, so they check the active mode and the absence of an editor instead.
- "Snap before reaching screen edges" is a section of its own, between the grids and the corner options.
- A temporary test drew the pane in Snap Areas, Zones and Snap Areas again, with a landscape and a portrait display connected. Each mode showed its own options and none of the other's, the first and last pictures were identical, and the window went from 1330 to 888 points high and back.
- The switch was then checked by hand in the installed app.

## Part 2: the settings hook on `snap-modes`, and Auto-Zones in Zones only

Status: approved 2026-12-22, implemented. It replaces the "Decided" section above: Auto-Zones is a part of Zones.

**Goal:** the interface we could offer upstream includes each mode's settings, and Snap Areas shows nothing of Auto-Zones, because it does not run there.

### Settings hook, on `snap-modes`

- **In `SnapMode` itself:** `settingsSection()` with an empty default. The separate `SnapModeSettingsProviding` protocol goes away, and with it the cast.
- **The mode picker's section draws it,** right under the picker, and resizes the window when the mode changes.
- **Snap Areas' own section goes over:** both grids and "Snap before reaching screen edges". The corner options, the peek and Zones stay on `own-build`; the corner options are one added line there.
- **`CLAUDE.md`:** a mode's settings section now counts as part of the interface. The peek and the editor still do not.

### Auto-Zones in Zones only

- **Its section moves into Zones' settings,** so the pane never decides whether to show it.
- **It does not run in Snap Areas:** no learning, no question, no placing of new windows, no offers in drags. A mode opts in through a small protocol, which only Zones adopts.
- **Changing mode takes effect at once,** from the picker, an assistant or an import. A question on screen is withdrawn.
- **Nothing is lost:** the setting and everything learned stay on disk, including what was learned in Snap Areas.
- **The footer** loses its sentence about drags for good, so `offersLearnedPositionInDrags` goes too.

### Steps

Each step ends with its tests passing, a commit and a push.

1. **Auto-Zones, on `own-build`.** Tests: in Snap Areas nothing is learned, asked, placed or offered; switching to Zones starts it and switching back stops it, with the setting and files unchanged; its section appears only in Zones. Existing tests that run it over Snap Areas move to Zones or a stand-in mode that opts in; none is dropped. Full gate.
2. **Hook, on `snap-modes`,** in a separate worktree so this checkout stays put. Tests: Snap Areas supplies its section, a made-up mode's section appears, a mode without one shows none, an unknown mode shows Snap Areas'. Upstream's own test command, without `OWN_BUILD`.
3. **Merge into `own-build`** with `--no-ff`; remove the duplicates; update `CLAUDE.md` and the README's Auto-Zones entry. Full gate.
4. **Check and close.** Draw the pane in both modes, install, and flip the picker by hand. Then close the issue.

### Self-review

- **Behavior change:** Auto-Zones is on ("Learn only") by default, so anyone using Snap Areas stops collecting data at the next update. The README will say it needs Zones.
- **Offers during a drag become unreachable:** in Zones a drag has a zone or drops free. I would keep that code and its tests for a later mode with gaps between its targets; removing it is a separate cleanup.
- **Merge conflicts are expected in step 3,** since the same options already moved on `own-build`. The tests from both branches decide whether the result is right.
- **Nothing is sent upstream.** This only keeps the branch fit to offer. It is 5 commits behind `main`, and I would leave that for a normal sync.

### Outcome of part 2

- `settingsSection()` is in `SnapMode` on `snap-modes`, where upstream's test command passed (883 app tests, 3 skipped), and is merged into `own-build`, where the full gate passed (1226 app tests, the same 3 skipped, 72 tool tests, the build and the helper's tests).
- Auto-Zones starts and stops with the mode, and reads no file until a mode it works in is active.
- The tests of the pane moved to `SnapModeSettingsTests.swift`, on both branches. SwiftUI gives no way to read a drawn view's text, so the test that only Zones shows Auto-Zones looks at the types the sections are made of.
- A temporary test drew the pane in both modes, with a landscape and a portrait display connected: Snap Areas shows nothing of Auto-Zones or Zones, Zones shows nothing of the snap areas, and the window resizes and returns.
- The switch was then checked by hand in the installed app.
