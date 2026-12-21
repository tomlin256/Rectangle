# OWN_BUILD fences only the updater

Closes [tomlin256/Rectangle#4](https://github.com/tomlin256/Rectangle/issues/4).

Status: done 2026-12-21.

## Goal

When the plan is done:

- `#if OWN_BUILD` / `#if !OWN_BUILD` appear only around Sparkle's updater in `Rectangle/AppDelegate.swift`, around
  the update controls in `Rectangle/SettingsWindow/AppSettingsView.swift`, and in `RectangleTests/OwnBuildTests.swift`.
- All other fork code compiles in every configuration, `OWN_BUILD` or not.
- `CLAUDE.md` states that rule in place of the one that every change sits inside a fence.

## What the probe found

Read-only, on 2026-12-21 (`git grep -n OWN_BUILD`).

- Whole-file fences (one `#if OWN_BUILD` after the header or imports, one `#endif` at the end):
  `Rectangle/SettingsEditor/{SettingValue,SettingsCatalog,SettingsEditorModel,SettingsEditorView}.swift`,
  `Rectangle/Snapping/OwnBuildSnapCorners.swift`, `Rectangle/SettingsWindow/OwnBuildCornerSnapSettings.swift`,
  `RectangleTests/SettingsEditorTests.swift`, `RectangleTests/OwnBuildSnapCornerTests.swift`.
- Call-site fences: `AppDelegate.swift:49` (`Defaults.registerOwnBuildDefaults()`), `SnappingManager.swift:825`
  (the fork's top corner check), `SnapAreaSettingsView.swift:263` (`OwnBuildCornerSnapSection()`),
  `AppSettingsView.swift:80` (the "Edit…" button).
- Update fences, kept: `AppDelegate.swift:82` (`#if OWN_BUILD` / `#else` around the updater) and
  `AppSettingsView.swift:47,57` (`#if !OWN_BUILD` around the update button and toggle).
- No code comment refers to the fences. The done plans (`own-build.md`, `settings-editor.md`,
  `corner-snap-menu-bar.md`) describe them as they were built; plans are records and are not edited.

## Design

- Delete each fence's `#if OWN_BUILD` and `#endif` lines; the code between them stays as it is.
- Fork code drops `OwnBuild` from its names (added at Rob's request after the plan was written):

  | Was | Becomes |
  |---|---|
  | `Rectangle/Snapping/OwnBuildSnapCorners.swift`, `enum OwnBuildSnapCorners` | `MenuBarSnapCorners.swift`, `enum MenuBarSnapCorners` |
  | `Defaults.ownBuildArray`, `Defaults.registerOwnBuildDefaults()` | `Defaults.extraArray`, `Defaults.registerExtraDefaults()` |
  | `Rectangle/SettingsWindow/OwnBuildCornerSnapSettings.swift` | `CornerSnapSettings.swift` |
  | `OwnBuildCornerSnapSettingsModel`, `OwnBuildCornerSnapSection` | `CornerSnapSettingsModel`, `CornerSnapSection` |
  | `RectangleTests/OwnBuildSnapCornerTests.swift`, `class OwnBuildSnapCornerTests` | `MenuBarSnapCornerTests.swift`, `class MenuBarSnapCornerTests` |
  | window autosave name `"OwnBuildSettingsEditor"` | `"SettingsEditor"` |
  | test key prefix `"ownBuild.settingsEditorTest."` | `"settingsEditorTest."` |

  None of these collides with an upstream name (`git grep` on `origin/main`). The project uses synchronized
  folders, so a renamed file needs no `project.pbxproj` edit. The settings editor window forgets its saved frame
  once, at the first launch after the rename.
- Two names keep `OwnBuild`, since each names the `OWN_BUILD` build itself rather than fork code:
  `RectangleTests/OwnBuildTests.swift` tests that the build with `OWN_BUILD` has no updater, and `OwnBuildError` is
  the error of `tools/own_build.py`.
- Rejected: deleting upstream's updater lines outright, since every upstream change to them would then conflict.
- Rejected: a test that scans the sources for stray fences. The rule is a convention for people writing changes,
  and `git grep OWN_BUILD` checks it in a second.

## Steps

Each step ends with the gate in `CLAUDE.md` passing, a checkpoint commit and a push.

### Step 1: remove the fences and the `OwnBuild` names, and the rule

- Remove the 12 fences listed above under whole-file and call-site.
- Rename as in the table above (`git mv` for the files).
- `CLAUDE.md`, Invariants: replace "Upstream's lines are changed only inside `#if OWN_BUILD` fences, kept as small
  as the change needs." with: `OWN_BUILD` fences only the updater and its controls; other fork code is unfenced,
  and an upstream file is edited only when a change needs it, and as little as it needs.
- Tests: none new; the test files change only by the fence lines and the renames; the existing `SettingValueTests`, the catalog tests,
  `OwnBuildSnapCornerTests` and `OwnBuildTests` cover the code, which does not change.
- Done when:
  - `git grep -n "OWN_BUILD" -- Rectangle RectangleTests` lists only `AppDelegate.swift` (the updater fence),
    `AppSettingsView.swift` (two `#if !OWN_BUILD`) and `OwnBuildTests.swift`.
  - `git grep -n -i ownbuild -- Rectangle RectangleTests` lists only `OwnBuildTests` and comments that name the
    `OWN_BUILD` build.
  - The gate passes, with the same number of XCTest cases run as before the change: 881 (3 skipped), measured on
    the plan's commit.
  - `xcodebuild build-for-testing` without `OWN_BUILD` (`SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG`,
    `-derivedDataPath build/debug-nofence-macos-arm64`) succeeds, showing the unfenced code compiles in upstream's
    configuration. Its tests are not run: `OwnBuildTests` fails there by design.

### Last step: outcome and close

- This doc gets its Outcome and `Status: done`; issue closing comment; issue closed by hand.

## Self-review

### Assumptions

- Nothing in the fenced code depends on a symbol that exists only under `OWN_BUILD`. The fork code calls
  `updaterController` nowhere; the no-`OWN_BUILD` build in Step 1 checks this.
- The XCTest count stays the same, since every fenced test already ran under the gate's `OWN_BUILD`.

### Risks

- A merge conflict on a call site is as likely after as before: the fences never kept a conflict away, they only
  made fork lines easy to find. `git diff origin/main` still does that.
- Losing the fences loses the option of building upstream's app plus nothing of the fork from this branch. No one
  builds that; upstream's own release is that build.
- The 8 fence lines removed from 4 upstream files (`AppDelegate.swift`, `SnappingManager.swift`,
  `SnapAreaSettingsView.swift`, `AppSettingsView.swift`) shrink the fork's diff against upstream, so the next merge
  is no harder.

## Outcome

- Step 1 done as planned, with the renames Rob asked for after the plan was written (the table under Design).
- `git grep OWN_BUILD -- Rectangle RectangleTests` lists the updater fence in `AppDelegate.swift`, the two
  `#if !OWN_BUILD` in `AppSettingsView.swift`, and `OwnBuildTests.swift`; `git grep -i ownbuild` lists only
  `OwnBuildTests.swift`.
- Gate: 881 XCTest cases, 3 skipped, 0 failures, as before; 26 tool tests pass; `own_build.py build` succeeds.
- `xcodebuild build-for-testing` without `OWN_BUILD` succeeds.
- Not done: `own_build.py install`. The installed app's behaviour does not change; it picks the change up at the next
  install.
