# Top corner snap areas start below the menu bar

Closes [tomlin256/Rectangle#2](https://github.com/tomlin256/Rectangle/issues/2).

Status: done 2026-12-21.

## Goal

When the plan is done:

- A window dragged to a top corner and released just below the menu bar snaps to that corner with the default
  settings, on any display whose menu bar is visible.
- One setting in the Snap Areas pane turns this off, with the corner snap area size beside it.
- XCTest covers top corner detection with a menu bar inset.

## What the probe found

Read-only, on 2026-12-20.

- `Rectangle/Snapping/SnapEdgeDetection.swift`: `direction(at:in:screens:margins:cornerSize:earlyDistance:)` is a pure
  function of `CGRect` frames. It checks corners before edges, and gives `.tl`/`.tr` when
  `y >= frame.maxY - margins.top - cornerSize`. With the defaults (5 + 20 pt) the whole area lies inside a 30 pt
  menu bar.
- Its one caller is `SnappingManager.directionalLocationOfCursor` (`SnappingManager.swift:824`), which passes
  `screen.frame` and reads `Defaults.cornerSnapAreaSize` live.
- `RectangleTests/SnappingTests.swift` (`EarlySnapEdgeTests`) tests it with injected frames.
- `Defaults.cornerSnapAreaSize` is a `FloatDefault` (20); `Defaults.array` (import and export) is a `static var`.
- The Snap Areas pane is SwiftUI, `Rectangle/SettingsWindow/SnapAreaSettingsView.swift`.
- The project uses synchronized folders: a new Swift file needs no `project.pbxproj` edit.
- Upstream changes snapping, `Defaults.swift` and settings often; it has no issue or fix for this
  (`gh issue list -R rxhanson/Rectangle --search`).

## Design

- Under `OWN_BUILD`, only the top corners reach further down, by
  `topInset = max(0, screen.frame.maxY - screen.visibleFrame.maxY)`: the menu bar, plus the notch on a MacBook. The
  Dock is never at the top, so nothing else sets it.
- An auto-hidden menu bar, or a display without one, gives an inset of 0 and upstream's behaviour.
- The top edge, the bottom corners, the side edges and early snapping do not change. `SnapEdgeDetection.swift` is not
  edited: the fork's check runs first in `directionalLocationOfCursor` and falls through to upstream's.
- New setting `cornerSnapAreaBelowMenuBar`, a `BoolDefault`, default `true`, declared in a fork-owned
  `extension Defaults`.
- Rejected: growing `cornerSnapAreaSize` by the menu bar height. It also widens the corners sideways, into the side
  edge areas.

## Steps

Each step ends with the gate in `CLAUDE.md` passing, a checkpoint commit and a push.

### Step 1: detection

- New `Rectangle/Snapping/OwnBuildSnapCorners.swift`, all inside `#if OWN_BUILD`: the setting, a pure
  `topCorner(at:frame:topInset:margins:cornerSize:)`, a pure `topInset(screenFrame:visibleFrame:)`, and a wrapper
  that reads the screen and the settings live.
- A 3-line fence at the top of `directionalLocationOfCursor` that returns the fork's corner when there is one.
- The setting is a `static let` in an `extension Defaults`, and gets its line in
  `Rectangle/SettingsEditor/SettingsCatalog.swift`, since `SettingsCatalogTests` fails on any declared setting the
  catalog does not list (tomlin256/Rectangle#3).
- Tests, new `RectangleTests/OwnBuildSnapCornerTests.swift` (frame 1440x900, margins 5, corner 20, inset 30):
  `testTopCornersReachBelowMenuBar`, `testZeroInsetFallsBackToUpstream`, `testBottomAndEdgesUnaffected`,
  `testTopInsetDerivation` (30, 0 for an auto-hidden menu bar, clamped at 0, side Dock, notch),
  `testOffFlagAndOutsideFrame`, `testManagerUsesBelowMenuBarCorner` (skips on a screen with no inset).
- Done: these pass, `EarlySnapEdgeTests` stays green, `git diff main -- Rectangle/Snapping/SnapEdgeDetection.swift`
  is empty.
- Outcome: done. The test host has a menu bar, so `testManagerUsesBelowMenuBarCorner` ran rather than skipped.

### Step 2: export and import

- `Defaults.registerOwnBuildDefaults()` appends the setting to `Defaults.array` once; a fence calls it before
  `Defaults.loadFromSupportDir()` in `AppDelegate.swift`.
- Test: `testDefaultsRegisteredOnce` (called twice, the key is listed once and round-trips through `toCodable` and
  `load`).
- Done: an exported config holds the key and an import loads it.
- Outcome: done. The test also checks that the test host's launch registered the key, which covers the
  `AppDelegate.swift` fence, and it round-trips through a real `Defaults.encoded()` file and `Defaults.load(fileUrl:)`.

### Step 3: settings

- New `Rectangle/SettingsWindow/OwnBuildCornerSnapSettings.swift`: a section with a toggle, "Top corners start below
  the menu bar", and a corner snap area size stepper (5 to 200 pt), with its own small model that re-reads on
  `.configImported`. A 3-line fence adds it to `SnapAreaSettingsView`.
- Test: the model reads and writes both settings.
- Done: on the Studio Display, the controls show and a drag released just below the menu bar snaps top left.
- Outcome: the code and `testSettingsModelReadsWritesAndSyncs` are done (reads, writes, clamping to 5 to 200 pt, and
  a value from an import read as it is and never written back). The build is installed, and Rob confirmed by hand
  on 2026-12-21 that a drag released just below the menu bar snaps top left. The `defaults write` workaround (`cornerSnapAreaSize` 60) is still set on this
  Mac; the Stepper sets it back to 20.

### Last step: docs and close

The outcome goes here, `CLAUDE.md` gains a line only if an invariant needs it, and tomlin256/Rectangle#2 is closed.

- Outcome: done. `CLAUDE.md` is unchanged: no new invariant. The `#if OWN_BUILD` fences this plan added are to go
  with tomlin256/Rectangle#4.

## Self-review

### Assumptions

- `visibleFrame` excludes the menu bar on the display that shows it and equals `frame` at the top elsewhere.
- The Dock cannot sit at the top of a screen.

### Risks

- Each upstream line changed can conflict at the next merge: three small fences (`SnappingManager.swift`,
  `AppDelegate.swift`, `SnapAreaSettingsView.swift`). `Defaults.swift` and `SnapEdgeDetection.swift` are not edited.
- An app that hides the menu bar while macOS keeps its strip makes the corner 30 pt taller. Harmless.
- `visibleFrame` is read on every drag event; the wrapper reads it only when the setting is on.
- On by default changes behaviour on every display with a visible menu bar; the toggle turns it off.
- `LeftTopBottomHalfCalculation`'s top-half short-edge zone still measures from `frame.maxY`, so it is 30 pt shorter
  under the menu bar. Not changed here; an issue if it matters.
- If upstream fixes this itself, this fork's code is dropped.
