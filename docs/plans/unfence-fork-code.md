# OWN_BUILD fences only the updater

Closes [tomlin256/Rectangle#4](https://github.com/tomlin256/Rectangle/issues/4).

Status: awaiting approval.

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
- Names keep their `OwnBuild` prefix (`OwnBuildSnapCorners`, `registerOwnBuildDefaults`, ...): they mark fork code
  for `git grep`, and renaming them is churn the issue does not ask for.
- Rejected: deleting upstream's updater lines outright, since every upstream change to them would then conflict.
- Rejected: a test that scans the sources for stray fences. The rule is a convention for people writing changes,
  and `git grep OWN_BUILD` checks it in a second.

## Steps

Each step ends with the gate in `CLAUDE.md` passing, a checkpoint commit and a push.

### Step 1: remove the fences, and the rule

- Remove the 12 fences listed above under whole-file and call-site.
- `CLAUDE.md`, Invariants: replace "Upstream's lines are changed only inside `#if OWN_BUILD` fences, kept as small
  as the change needs." with: `OWN_BUILD` fences only the updater and its controls; other fork code is unfenced,
  and an upstream file is edited only when a change needs it, and as little as it needs.
- Tests: none new or changed beyond the fence lines; the existing `SettingValueTests`, the catalog tests,
  `OwnBuildSnapCornerTests` and `OwnBuildTests` cover the code, which does not change.
- Done when:
  - `git grep -n "OWN_BUILD" -- Rectangle RectangleTests` lists only `AppDelegate.swift` (the updater fence),
    `AppSettingsView.swift` (two `#if !OWN_BUILD`) and `OwnBuildTests.swift`.
  - The gate passes, with the same number of XCTest cases run as before the change (counted from the
    `xcodebuild test` summary on the commit before).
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
  made fork lines easy to find. `git diff origin/main` and the `OwnBuild` names still do that.
- Losing the fences loses the option of building upstream's app plus nothing of the fork from this branch. No one
  builds that; upstream's own release is that build.
- The 8 fence lines removed from 4 upstream files (`AppDelegate.swift`, `SnappingManager.swift`,
  `SnapAreaSettingsView.swift`, `AppSettingsView.swift`) shrink the fork's diff against upstream, so the next merge
  is no harder.
