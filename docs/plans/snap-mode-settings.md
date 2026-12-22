# Snap modes: each mode supplies its own settings to the Snap Areas pane

Closes [tomlin256/zectangle#21](https://github.com/tomlin256/zectangle/issues/21). Status: approved 2026-12-22, implemented and installed; the check by hand is open.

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
- Open: the same switch by hand in the installed app.
