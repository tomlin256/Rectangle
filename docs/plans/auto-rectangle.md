# Auto-Rectangle: learn where each app's windows go, and put them there

Closes [tomlin256/Rectangle#6](https://github.com/tomlin256/Rectangle/issues/6).

Status: drafted 2026-12-21; awaiting approval.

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
  (`windowActionWillExecute`) and a short while after a window opens. Closeness to each position is the overlap
  of the two rects (intersection over union); it is credited as a soft count, with the remainder to "nowhere".
- **Model.** Per (bundle id, display arrangement): decayed counts per position plus "nowhere", with a Dirichlet
  prior. Probability = (count + α) / (total + α·K). Old observations fade (half-life in observations), so a
  changed habit wins in days. A window moved away within a few seconds of an automatic placement counts against
  that position.
- **Acting.** Only when probability ≥ 0.7 and the effective count ≥ 5 (both hidden defaults, in the settings
  editor). At open: reuse `NewWindowActionManager`'s window-creation observer, standard resizable windows only.
  In a drag: a `SnapMode` decorator returns the inner mode's target when it has one, else the predicted target
  once the cursor has moved towards it and is within reach; the footprint shows it and release snaps, as now.
- **Ask.** The footprint appears at the suggested position with a small non-activating panel; Return accepts,
  Escape or a few seconds declines. Accept and decline both feed the model.
- **Storage and settings.** A JSON file in Application Support, written debounced, versioned, in the
  configuration export. A section in the Snap Areas pane: the setting, a list of what was learned (app, position,
  probability), Forget per app and Forget all.
- **Branches.** All on `own-build`. If the decorator needs a hook the interface lacks, that one change goes on
  `snap-modes` and is merged with `--no-ff`.

## Steps (each: gate green, checkpoint commit, push)

0. Done 2026-12-21: the issue, this plan, linked both ways, In progress.
1. `SnapModePositions` and its two implementations. Tests: Rectangle mode lists one position per configured
   area, with the frame its action computes; Zone mode lists its zones; ids survive a relaunch, change on edit.
2. The model, pure Swift. Tests: soft assignment by overlap, decay, prior, thresholds, the penalty, a fixed
   observation sequence giving exact probabilities, JSON round trip, a file of a newer version refused loudly.
3. The observer (Learn only). Tests: injected drag end, shortcut and new window each record once; ignored apps,
   sheets and unresizable windows record nothing.
4. Placement at open (Always). Tests: injected creation observer and clock; below threshold nothing moves.
5. The drag decorator. Tests: inner target wins; prediction offered only when heading to it; `target(at:)`
   cost measured with `measure` and written beside the step.
6. Ask, the settings section, Forget, export and import. Tests: accept, decline and timeout; the view model.
7. Install, a week of Learn only on this Mac, then the plan's Outcome with the measured hit rate.

## Self-review

- Windows an app restores at launch arrive in a burst and may move themselves after: the open-time delay may
  need to be per app. Measured in step 4.
- Overlapping Rectangle positions (left half, maximize) share overlap; soft counts handle it, step 2 proves it.
- A wrong automatic move is worse than none: hence Learn only by default, high thresholds, and the penalty.
- Assumes `dragEnded` fires for resizes too; step 3 checks, and adds a resize observation if not.
- Two windows of one app wanting two places (two terminals) blur into one distribution. Step 7 measures how
  often; if it matters, the key gains the window's ordinal among the app's windows, still no titles.
