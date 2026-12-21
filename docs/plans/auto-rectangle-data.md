# Auto-Rectangle: a window that shows the raw learning data

Closes [tomlin256/Rectangle#10](https://github.com/tomlin256/Rectangle/issues/10).

Status: approved 2026-12-21; steps 1 to 3 done; step 4 begun: installed 2026-12-21, the check by hand is still to do. Nothing touches `snap-modes` or an upstream file: every edit is
in `Rectangle/AutoRectangle/` and `RectangleTests/`.

## Goal

Auto-Rectangle (`docs/plans/auto-rectangle.md`, tomlin256/Rectangle#6) shows one line per application. This adds
a way to see what that line rests on, from the app: every observation in the log, and the state of the learning
model in use. Read-only.

## Design

- **The button.** "Show Data…" in the button row of the Auto-Rectangle section, beside Export and Import.
  Enabled when there is a learner (so also with a log but the setting Off, never while `AutoRectangle.problem`
  stands in the way: then no file was read).
- **The window.** One ordinary titled, resizable window, "Auto-Rectangle Data", made once and brought forward
  on a second click (`LearningDataWindow`, SwiftUI in an `NSHostingView`, as `PlacementQuestionPresenter`
  hosts its panel). Two tabs:
  - **Observations.** A `Table`, newest first, one row per observation in the log: time, application (the
    Finder's name, the bundle identifier as its tooltip), kind (Placed by hand, Accepted, Declined, Moved
    away), rested at, weights, arrangement. An application picker above it ("All Applications" first) and the
    count of rows shown out of the log's total.
  - **Model.** The id of the model in use and its `encodedState()`, indented with sorted keys, in a
    selectable monospaced text view. It is the model's own JSON, so a second model
    (tomlin256/Rectangle#9) shows without this window changing.
  - Below both: "Refresh" and "Show Files in Finder" (selects `observations.json` and the model's state file).
- **A snapshot, not a live view.** The window reads the learner when it opens and on Refresh. The files on
  disk can be up to 5 s behind the learner (`AutoRectangle.saveDelay`), so the window reads memory, and
  "Show Files in Finder" calls `saveNow()` first.
- **Naming a position.** "Rested at" is `restingPosition()` of the observation: named by the current
  `PositionMap` when the observation's arrangement is the current one and the map has the id (`Left Half`,
  `Zone 2`), else the raw id (`0/leftHalf`); "Nowhere" for none. For a decline or a move away the column
  names the position turned down. Weights are written `0/leftHalf 0.92`, largest first, raw ids always: this
  is the raw view.
- **Where the code goes.**
  - `AutoRectangle.learningData() -> LearningData?`: the log's observations, the model's id and its encoded
    state; nil without a learner. `AutoRectangle.revealFiles()` saves and returns the two URLs.
  - `LearningDataModel` (`@Observable`, in `LearningDataWindow.swift`): the rows, the filter, the state text,
    with the same injected `positions` and `applicationName` closures as `AutoRectangleSettingsModel`.
  - `LearningDataView` and `LearningDataWindow`: the view and the one window.
- **Not in this plan.** Editing or deleting single observations (Forget is per application), charts, and
  comparing models over the log.

## Steps

Each step ends with the gate in `CLAUDE.md` passing, a checkpoint commit and a push.

1. **Plan doc.** Commit this file; the issue names its path. Done 2026-12-21.
2. Done 2026-12-21, in one checkpoint with step 3. **The snapshot and the view model.** `AutoRectangle.learningData()`, `revealFiles()`, `LearningDataModel`.
   Tests (`AutoRectangleDataTests.swift`):
   - a learner with three recorded observations gives them, the model's id and a state that decodes to what
     the model holds; no learner gives nil;
   - rows are newest first, and each column's text for each of the four kinds;
   - "rested at" is the map's name in the current arrangement, the raw id in another arrangement or for an
     id the map lacks, "Nowhere" for an observation under the least weight;
   - weights are ordered largest first, equal weights by id;
   - the filter shows one application's rows and the count reads "n of m"; the picker lists each application
     once, by name;
   - the state text is indented, has sorted keys, and decodes to the same state; a state that is not JSON is
     shown as it is, never dropped;
   - `revealFiles()` writes unwritten observations before it returns the URLs, and both files exist;
   - building the rows for a full log (5,000 observations) with `measure`, the figure written beside this
     step.

   As built:
   - `AutoRectangle.learningData()` throws when the model cannot encode its state, and the window says why.
   - `revealFiles()` is `writtenFiles()`: it writes both files whether or not a save was pending, so a learner
     that has seen nothing yet still has files to show.
   - With the setting Off since launch there is no learner (the files are read only by a setting that
     learns), so the button is disabled until the setting is changed; a test states it.
   - Cost: 47 ms to build the rows of a full log, in the Debug build on this Mac (the mean of ten runs,
     `testRowsOfAFullLogCost`). It is paid when the window opens and on Refresh.
3. Done 2026-12-21. **The window and the button.** `LearningDataView`, `LearningDataWindow`, the button in
   `AutoRectangleSection`, `canShowData` on `AutoRectangleSettingsModel`. Tests: `canShowData` is false with a
   problem and true with a learner under Off; the window is made once, a second `show()` gives the same window
   and refreshes its model; the window does not release itself on close and reopens; Refresh picks up an
   observation recorded since.
4. **Install and close.** `own_build.py install`; by hand: open the window from the pane, filter, switch tabs,
   Refresh after moving a window, Show Files in Finder. Then the Outcome here, a closing comment, and the issue
   closed by hand. The note in `docs/plans/auto-rectangle.md` step 7 gains one line naming this window as the
   way to look at the week's log.

## Self-review

- Assumption: a SwiftUI `Table` is lazy enough for 5,000 rows. The row build is measured in step 2; if
  scrolling is slow in the installed app (step 4), the table shows the newest 1,000 with the count saying so.
- Assumption: `Table` and `@Observable` are available at the app's deployment target, as `@Observable` is
  already used by `AutoRectangleSettingsModel`. Checked in step 3 by the build.
- Risk: the data names the applications used on this Mac. It is shown only in this window, on this Mac, and
  nothing here writes it anywhere new; Export already exists and is unchanged.
- Risk: a position's id from an old zone layout or another display arrangement cannot be named. It is shown
  raw, which is the truth of what is stored.
- Risk: the window is opened from a SwiftUI settings pane; it must stay open when the settings window closes,
  so `LearningDataWindow` owns it, not the pane.
- The window is hosted in the Debug app under test, with no Accessibility grant: nothing here needs one.
