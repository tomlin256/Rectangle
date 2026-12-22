# Zones: hide the Snap Areas options that do nothing in that mode

Closes [tomlin256/zectangle#19](https://github.com/tomlin256/zectangle/issues/19). Status: approved 2026-12-22, implemented, installed and checked by hand; closed.

**Goal:** with Zones chosen, Settings > Snap Areas shows only options that change what Zones does. I checked every option in the pane against the code that reads it.

## Hidden in Zones

- **Landscape Snap Areas** and **Portrait Snap Areas**, the two grids (the issue's example).
- **Snap before reaching screen edges**: only the edge detection reads it, and Zones never runs that.
- **Top corners start below the menu bar** and **Corner snap area size**: the same.
- **One sentence of the Auto-Zones footer**, about offering a position while a window is dragged toward it. In Zones a drag either has a zone as its target or drops free, so that offer never appears.

## Kept, because Zones uses them

- Snap windows by dragging, both restore-size options, haptic feedback, all footprint options, and the Mission Control option (shown only if it was ever changed).
- The peek options, the Auto-Zones controls and the Zones section.
- In other tabs: gaps apply to zones; Layout Helper and "Fit remaining space" still serve keyboard shortcuts. "Restore Default Shortcuts & Snap Areas" also resets shortcuts.
- The settings editor, which lists every raw setting on purpose.

## Design

- **The mode says so itself.** A small protocol in `SnapModeCapabilities.swift`, `SnapModeUsingSnapAreas`, is adopted by the Rectangle mode only. The pane never tests for "zones", so a later mode is right by default. The `snap-modes` branch is untouched.
- **An unknown stored mode** runs as Snap Areas, so it shows the options.
- **The pane follows the picker at once**, through the observer that already swaps the Zones section, and the window resizes to fit.
- **Hidden is not reset:** stored values stay and return with Snap Areas.

## Steps

Step 1 starts by copying this plan to `docs/plans/zone-hide-snap-areas.md`, linking it from the issue, adding the `app` label and setting In progress. Steps 1 and 2 each end with the full gate, a checkpoint commit and a push.

1. **Capability and model.** Tests: true for Snap Areas, false for Zones, true for an unknown mode; follows the picker and an import; changing each hidden setting leaves the zone targets the same.
2. **Pane and footer.** Edit `SnapAreaSettingsView.swift` and `AutoRectangleSection.swift`. Tests: the footer text in each mode; switching to Zones and back leaves the hidden settings unchanged.
3. **Check on screen.** Install; switch modes with the pane open, with and without a portrait display if one is to hand. Done when only the options listed above disappear, they return with their values, and the window fits. Record the outcome and close the issue.

## Self-review

- **Merge conflicts:** `SnapAreaSettingsView.swift` is upstream's, and wrapping the grids re-indents about 20 lines. Moving them to a new file would conflict more.
- **Layout is not unit tested:** the tests cover what decides visibility; step 3 covers the pane itself.
- **Assumption:** hide rather than grey out, as the issue asks. The tab keeps the name "Snap Areas", since the mode picker lives there.
- **Found nearby, not in this plan:** the check for a clash with macOS's own top-edge tiling looks at the top snap area even in Zones. I would open a separate `priority: low` bug for it.

## Outcome

- Steps 1 and 2 are done as planned, with the full gate passed: 1220 app tests (the same 3 skipped as before), 72 tool tests, the build and the helper's tests.
- The new tests restore the snap areas as stored, not only as read: writing nil stores "null", which made `testBandsFromLiveDetectionMatchDefaults` skip.
- Step 3 was checked in the test host, not in the installed app, which the screen tools could not reach. A temporary test drew the pane in Snap Areas, Zones and Snap Areas again, with a landscape and a portrait display connected. Only the options listed above disappeared, the first and last pictures were identical, and the settings window went from 1321 to 888 points high and back.
- The switch was then checked by hand in the installed app. Not checked: a Mac with no portrait display.
- `snap-mode-settings.md` ([tomlin256/zectangle#21](https://github.com/tomlin256/zectangle/issues/21)) replaces the conditions in the pane.
- The tiling check found nearby is [tomlin256/zectangle#20](https://github.com/tomlin256/zectangle/issues/20).
