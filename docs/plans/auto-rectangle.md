# Auto-Rectangle: learn where each app's windows go, and put them there

Closes [tomlin256/Rectangle#6](https://github.com/tomlin256/Rectangle/issues/6).

Status: approved 2026-12-21; in progress, steps 1 to 6 done; step 7 begun: installed 2026-12-21, the week of Learn only ends 2026-12-28.

## Goal

- The app watches where windows come to rest and, per application and display arrangement, learns how likely
  each snap position of the active snap mode is.
- With your leave it places a window at the likeliest position: when the window opens, or during a drag that is
  heading there.
- Four settings: Off, Learn only (the default), Ask, Always.
- No LLM: that work is `docs/plans/local-llm.md` (tomlin256/Rectangle#7). Everything stays on the Mac, keyed by
  bundle identifier; no window titles are stored.

## Design

- **A layer, not a third mode.** It learns the positions of whichever mode is active (Rectangle or Zone), so it
  wraps the active mode instead of replacing it. It is not in the mode picker and has no `SnapMode` id of its
  own. Decided 2026-12-21, over a mode of its own in the picker.
- **Positions come from the interface.** `SnapMode` only answers "target at this cursor"; nothing lists the
  positions. Add a capability protocol in `Rectangle/SnapModes/`, `SnapModePositions`:
  `positions(on: NSScreen) -> [SnapPosition]`, each with a stable `id`, a `frame` and the `SnapTarget` that
  produces it. Rectangle mode lists the landing rect of each configured snap area (id: the action's name); Zone
  mode lists its zones (id: the zone's rect as fractions of the display, so an edited layout orphans old counts
  instead of mislabelling them). A mode without the protocol is not learned.
- **Observation.** A window's resting frame is read after a drag ends (`dragEnded`), after a shortcut action
  (`windowActionWillExecute`) and a short while after a window opens. Closeness to a position is the overlap
  of the two rects (intersection over union). The position that overlaps the window most is credited with its
  overlap as a soft count, with the remainder to "nowhere"; equal bests share. Sharing among every position
  that overlaps was tried on paper and dropped: Rectangle's positions overlap one another, so a window that
  fills the left half would give the left half a quarter of its count.
- **Model.** Behind a protocol, so the way of learning can change without the observer, the placement or the
  settings changing: see Learning model below. The first one is decayed counts.
- **Acting.** Only when the model's probability ≥ 0.7 and its evidence ≥ 5 observations (both hidden defaults,
  in the settings editor). At open: reuse `NewWindowActionManager`'s window-creation observer, standard
  resizable windows only.
  In a drag: a `SnapMode` decorator returns the inner mode's target when it has one, else the predicted target
  once the cursor has moved towards it and is within reach; the footprint shows it and release snaps, as now.
- **Ask.** The footprint appears at the suggested position with a small non-activating panel; Return accepts,
  Escape or a few seconds declines. Accept and decline both feed the model. (As built, step 6: the two keys
  are held with a modifier chord, and the panel has a button for each answer.)
- **Storage and settings.** JSON files in Application Support (the observation log, and each model's state
  under its id), written debounced, versioned, in the configuration export. A section in the Snap Areas pane:
  the setting, a list of what was learned (app, position, probability), Forget per app and Forget all.
- **Branches.** All on `own-build`. If the decorator needs a hook the interface lacks, that one change goes on
  `snap-modes` and is merged with `--no-ff`.

## Learning model

The part that turns observations into probabilities is one protocol with one implementation for now. A cleverer
one (Bayesian over the sequence of placements, say) is a second implementation, not a rewrite.

- **The protocol**, `LearningModel`, in `Rectangle/AutoRectangle/`:
  - `observe(_: PlacementObservation)`: one resting window. It carries the context, the soft weight per
    position id (and "nowhere"), the kind (placed by hand, suggestion accepted, suggestion declined, moved away
    after an automatic placement) and the time.
  - `predictions(for: PlacementContext, among: [SnapPosition.ID]) -> [Prediction]`: per position a
    `probability`, and one `evidence` for the context, in observations. Acting reads only these two, so the
    thresholds mean the same under any model.
  - `forget(bundleId:)`, `forgetAll()`, and a versioned `Codable` state.
- **The context is wider than the first model needs.** `PlacementContext` holds the bundle id and the display
  arrangement, and also what a sequence model would condition on: the positions the app's other windows hold
  now, the last few placements across all apps in order, and the time. Decayed counts reads the first two and
  ignores the rest. Still no window titles.
- **The first model, `DecayedCountModel`** (id `decayed-counts`). Per (bundle id, display arrangement): decayed
  counts per position plus "nowhere", with a Dirichlet prior. Probability = (count + α) / (total + α·K);
  evidence = the decayed total. Old observations fade (half-life in observations), so a changed habit wins in
  days. A decline, or a move away within a few seconds of an automatic placement, counts against that position.
  As built: α·K is fixed at 1.5 observations however many positions there are (with α fixed, fourteen
  positions would need some twenty windows in one place before 0.7 is reached; now six do, which is where
  the evidence threshold already stands). The half-life is 30 observations. A penalty moves up to 2
  observations of the position's count to "nowhere", so one decline takes six windows' worth of habit under
  0.7 and the evidence stays. Counts for ids that are not asked about play no part in the total.
- **The observation log.** Every observation is also appended to a bounded log (the newest 5,000, a hidden
  default), on the Mac only, with the same fields the model saw. It is what makes a second model possible:
  a new model starts from a replay of the log instead of from nothing, and two models are compared by replaying
  the same log through each and counting how often the top prediction was where the window came to rest.
  Forget removes an app from the log too.
- **Choosing the model.** A registry of models by id and a hidden default, `autoRectangleLearningModel`, in the
  settings editor. A stored id that no model answers to is a loud error naming the id and the ids that exist,
  never a silent fall back. Changing it rebuilds the new model's state by replay.
- **Not in this plan.** A second model. When one is wanted it gets an issue and plan of its own, and is chosen
  over decayed counts only on its replay hit rate over the log this Mac has by then.

## Steps (each: gate green, checkpoint commit, push)

0. Done 2026-12-21: the issue, this plan, linked both ways, In progress.
1. Done 2026-12-21. `SnapModePositions` and its two implementations, in
   `Rectangle/SnapModes/SnapModePositions.swift`. Tests (`SnapModePositionsTests.swift`): Rectangle mode lists
   one position per action its configured areas can give, with the frame the drag's footprint has; Zone mode
   lists its zones; ids survive a relaunch, change on edit. As built:
   - A compound area gives several actions, and two areas can give the same one, so a position is an action,
     not an area. `CompoundSnapArea.actions` lists each compound's actions; a test walks every compound's
     calculation over a grid of cursors and prior actions and fails when the list and the calculation differ.
   - An action whose result depends on the window it moves (Center, Maximize Height) is no position: it has
     no place of its own to learn.
   - An id names a position among those of its display; the observer (step 3) adds the display.
2. Done 2026-12-21, in `Rectangle/AutoRectangle/` with `AutoRectangleLearningTests.swift`. An observation
   also lists the positions the window could have gone to, which a replay needs to ask a model about it.
   `PlacementLearner` holds the model and the log; `PlacementLearner.score` is the replay comparison (how
   often a model held the right position likeliest, and how often it would have acted and been right);
   `LearningFiles` reads and writes the two files. The plan was:
   `LearningModel`, `DecayedCountModel`, the log and the registry, pure Swift. Tests: soft assignment by
   overlap, decay, prior, evidence, the penalty, a fixed observation sequence giving exact probabilities, JSON
   round trip, a file of a newer version refused loudly; the log keeps the newest N and forgets an app; a
   replay of the log rebuilds the state the live model had; an unknown model id fails naming it; a second,
   test-only model (always the last position seen) registers, replays and predicts through the same protocol.
3. Done 2026-12-21. The observer (Learn only). Tests: injected drag end, shortcut and new window each record
   once, to the model and the log, with the context's sequence fields filled; ignored apps, sheets and
   unresizable windows record nothing (`AutoRectangleObserverTests.swift`, `AutoRectangleTests.swift`). As built:
   - Two additions to the interface, made on `snap-modes` and merged with `--no-ff`: `SnapModes.decorator`
     wraps the active mode for drags, and `SnapMode.windowResized` tells a mode that the mouse let go of a
     window it resized. `dragEnded` does not fire for a resize (the self-review's assumption was wrong), so
     the second is the resize observation. `AutoRectangleSnapMode` is the decorator; step 5 adds its targets.
   - `PlacementObserver` waits until a window has kept its frame for 0.3 s with the mouse up, then records it.
     The same window at the same frame is recorded once.
   - A window that has just opened is held for 20 s. If the user moves it in that time only the move is
     recorded; otherwise where it opened is. Counting both would cap a habit of moving every new window at
     a probability of one half, under the threshold for ever.
   - New windows are found by a second `NewWindowActionManager` whose `execute` hands the window to the
     observer and runs no action. A shortcut is seen through `windowActionWillExecute`, except for the
     sources `dragToSnap` and `newWindow`, which the drag's release and the opening already record.
   - A position's id is qualified by its display's place in the arrangement (`0/leftHalf`), and an
     arrangement is named by a 12-digit hash of the displays' UUIDs and frames (`PositionMap.swift`).
   - `AutoRectangle` reads and writes the files (5 s after an observation, and on stop and quit) and holds
     the one `problem` that stops learning: a file of a newer version, an unreadable file, or an unknown
     model id. It is reported once and the files are left as they are.
   - Settings: `autoRectangle` (0 Off, 1 Learn only, 2 Ask, 3 Always), `autoRectangleLearningModel`,
     `autoRectangleLogCapacity`; all three in the settings editor and the configuration export.
4. Done 2026-12-21. Placement at open (Always). Tests: injected creation observer and clock; below threshold
   nothing moves. As built:
   - A window that has just opened is looked at once it is at rest, 0.15 s after it appears plus 0.6 s of
     keeping its frame. With Always, and a position that meets both thresholds, it is put there: by the
     position's window action, posted with the source `newWindow` and without bringing the window forward,
     or by its frame in Zone mode. A window already at the position is left.
   - A placement is not recorded, so it cannot teach the model to make it again. If the user moves the window
     elsewhere within 10 s, that is recorded as a move away and then as a placement by hand; one move away
     takes nine windows' worth of habit under 0.7 (a test).
   - The thresholds are `autoRectangleProbability` (0.7) and `autoRectangleEvidence` (5), in the settings
     editor and the export.
   - Not measured here: how windows that an application restores at launch behave, and whether the 0.75 s
     before a placement is too long or too short for some applications. Both need the installed app, so
     they are measured in step 7.
5. Done 2026-12-21. The drag decorator. Tests: inner target wins; prediction offered only when heading to it;
   `target(at:)` cost measured with `measure` and written beside the step. As built:
   - `AutoRectangleSnapMode.target(at:)` gives the inner mode's target where it has one. Elsewhere it gives
     the learned position while the window is heading for it (`DragHeading`): dragged at least 60 pt, to
     within about 37 degrees of the way from where its middle was to the middle of the position, with its
     middle now inside the position. A window that rests at the position when the drag begins is being
     taken from it and is offered nothing.
   - The offer is worked out once per drag, when the inner mode first has no target. It is made under Ask
     and Always: in a drag the footprint is the question and letting go over it the answer. Learn only
     offers nothing.
   - Letting go over the offer is recorded as a placement by hand, by the observer of step 3. Escape while
     the offer shows is recorded as a decline (a drag that ends with the button still held), and one
     decline takes nine windows' worth of habit under the threshold (a test).
   - The inner mode is never given the offer as its prior target, since a compound snap area reads the
     prior to choose among its actions.
   - Cost: 0.66 µs for each `target(at:)` with an offer to weigh, in the Debug build on this Mac (the
     mean of ten runs of 1,000 calls, `testTargetCost`), over an inner mode that costs nothing.
6. Done 2026-12-21. Ask, the settings section, Forget, export and import. Tests: accept, decline and timeout;
   the view model. As built:
   - Ask: a window that has just opened and is at rest, for which the model is sure enough of a position it
     is not at, gets the footprint at that position and a panel in its middle (`PlacementQuestion`, drawn
     by `PlacementQuestionPresenter`). Yes puts the window there and is recorded as accepted; no, or six
     seconds without an answer, leaves it and is recorded as declined. One question shows at a time, and
     moving the window by hand, Forget, or a setting that no longer asks takes the question back
     unanswered.
   - Deviation, the keys. Return and Escape answer only when held with the modifiers of
     `autoRectangleAskModifiers` (Control, Option and Command unless set), and the panel's two buttons
     answer by a click. A bare Return cannot be the answer: the panel never takes the keyboard from the new
     window, so a bare key could only be had by taking every Return from whatever is being typed there.
   - Settings: an Auto-Rectangle section under the snap mode's in the Snap Areas pane
     (`AutoRectangleSection`, model `AutoRectangleSettingsModel`): the setting, taken up at once; one row
     for each application in the log with its likeliest position, probability and evidence, and Forget;
     Forget All; whatever stands in the way of learning (`AutoRectangle.problem`). A position is named as
     the menu names its action, or "Zone N", with its display when there are several.
   - Deviation, export and import. The six settings travel in the configuration export. What was learned
     does not: it has its own Export and Import in the section, which write and read the observation log
     (the model learns afresh from an imported log by replay, cut to the log's capacity; a file that cannot
     be read or is of a newer version changes nothing and says why). The configuration import refuses a
     file over 1 MiB, which a full log exceeds, and a configuration file is a thing people pass around,
     which a record of the applications used on this Mac should not ride along in.
   - Not checked by a test: that the panel's buttons take a click while another application is frontmost,
     and that the event tap takes the chord. Both need the installed app with its Accessibility grant, so
     they are checked by hand in step 7.
7. Install, a week of Learn only on this Mac, then the plan's Outcome with the hit rate measured by replaying
   the week's log, and the log's size on disk.
   - Installed 2026-12-21 from the commit after step 6, with `autoRectangle` unset, so Learn only.
   - Still to do, by hand in the installed app: under Ask, that the panel's buttons take a click while
     another application is frontmost and that the chord answers; the burst of windows an application
     restores at launch, and how long a placement takes after a window opens.
   - Still to do, from 2026-12-28: the Outcome.

## Self-review

- Windows an app restores at launch arrive in a burst and may move themselves after: the open-time delay may
  need to be per app. Measured in step 4.
- Overlapping Rectangle positions (left half, maximize) share overlap; soft counts handle it, step 2 proves it.
- A wrong automatic move is worse than none: hence Learn only by default, high thresholds, and the penalty.
- Assumes `dragEnded` fires for resizes too; step 3 checks, and adds a resize observation if not.
- `LearningModel` is drawn from one implementation, so a second may not fit it. The wide context, the log and
  step 2's test-only model are the hedge; what a sequence model still lacks is found by replay, not by
  migration, since the log keeps the raw observations.
- The log is more data at rest than counts alone: app, position and time for up to 5,000 placements. It never
  leaves the Mac, holds no titles, and Forget clears it; step 7 measures its size.
- Two windows of one app wanting two places (two terminals) blur into one distribution. Step 7 measures how
  often; if it matters, the key gains the window's ordinal among the app's windows, still no titles.
