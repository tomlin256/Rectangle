# A settings editor that shows every raw setting in one view

Closes [tomlin256/Rectangle#3](https://github.com/tomlin256/Rectangle/issues/3).

Status: done 2026-12-20. Runs before [tomlin256/Rectangle#2](corner-snap-menu-bar.md), which was
planned to go first: the catalog's source-parse test fails when that plan adds its setting, so it adds the catalog
line with it.

## Goal

When the plan is done, an "Edit…" button beside Import and Export on the General pane opens an editor that lists
every setting in `Defaults`: key, current value, default value, and whether it is set. A value can be edited, checked
against its type, and reset to the default. Settings read only at launch are marked as needing a restart.

## What the probe found

Read-only, on 2026-12-20.

- `Rectangle/Config/Defaults.swift`: every setting is a `static let` on `Defaults`. `Mirror` cannot list static
  members. Most `Default` classes take their default value in `init` and do not keep it.
- `Defaults.array` (import and export) misses about 9 keys (`showMinimumWindowSizeWarning`,
  `useCursorScreenDetection`, `lastVersion`, `installVersion`, `wasWelcomeDisplayed` and others) and lists
  `showAdditionalSizesInMenu` twice, so it cannot be the editor's list.
- `Default.load(from:)` sets the in-memory value and `UserDefaults.standard`, as import does
  (`Config.swift`); import then posts `.configImported`, which reloads window management and the settings views.
- Types: Bool, OptionalBool (0 unset, 1 on, 2 off), String, Float, Double, PositiveInt, Int, `JSONDefault<T>`,
  `IntEnumDefault<E>`, and three of their own (`SubsequentExecutionDefault`, `CycleSizesDefault`,
  `BlurMaterialPreference`).
- `FloatDefault` and `IntDefault` read a stored 0 as the default when the default is not 0.
- Import and Export are SwiftUI buttons in `AppSettingsView.swift`.
- Read only at launch: the snap edge margins (`private let` on `SnappingManager`), the margins and ignored areas the
  compound calculations capture, `ignoredSnapAreas` (otherwise read only in a migration), `fullIgnoreBundleIds`
  (`SnappingManager`), `curtainChangeSize` and `smallerShrinksMaximizedHeight` (the shared `ChangeSizeCalculation`),
  `lastVersion`, `installVersion`. The short edge size is read on every call, so it takes effect at once.
- The snap area settings are `[Directional: SnapAreaConfig]`, which JSON encodes as an array of alternating keys and
  values, not an object.
- The project uses synchronized folders: new Swift files need no `project.pbxproj` edit.
- `Defaults.swift` had 8 upstream commits in the six months to 2026-12-20.

## Design

- A fork-owned folder, `Rectangle/SettingsEditor/`, all inside `#if OWN_BUILD`.
- The only upstream edit: a 5-line fence adding the "Edit…" button after Export in `AppSettingsView.swift`.
- `SettingsCatalog` lists every setting by hand (about 125 entries) with its default and whether it needs a restart.
  A test parses `Defaults.swift` and fails when upstream adds, renames or removes a setting, so drift shows at the
  next merge. Chosen over editing upstream's declarations, which would conflict at every merge.
- Values are checked by kind. JSON must decode into the setting's type and an enum value must name a case, through
  closures that the catalog's generic helpers (`.json(_: JSONDefault<T>)`, `.intEnum(_: IntEnumDefault<E>, _:)`)
  build from the type, so the kind always matches the `Default` class at compile time. 0 is refused where the default
  is not 0, since it would read back as the default.
- The catalog is written one `.kind(Defaults.name[, default][, label: …]),` per line, its defaults spelt as
  `Defaults.swift` spells them, so the test compares the two files' text.
- Writing goes through `Default.load(from:)` and posts `.configImported`, as import does; snap area JSON also posts
  `.defaultSnapAreas`. Reset sets the default and removes the key.

## Steps

Each step ends with the gate in `CLAUDE.md` passing, a checkpoint commit and a push.

### Step 1: values and catalog

- `SettingValue.swift` (kinds bool, optionalBool, int, positiveInt, float, double, string, json, intEnum; parse and
  format, no UI) and `SettingsCatalog.swift`.
- Tests, new `RectangleTests/SettingsEditorTests.swift`: accept and reject cases for each kind,
  `testPositiveIntRejectsZero`, `testZeroRejectedWhenDefaultNonZero`, `testJSONValidatesAgainstType`,
  `testSnapAreaJSONValidatesAgainstSnapAreaConfig`, `testIntEnumRejectsUnknownRaw`, `testEnumCasesListsEveryCase`,
  `testFormatRoundTrips`, `testCatalogKeysUnique`, `testStringEntriesAreNotJSON`, `testHelperDefaultsMatchFreshSettings`,
  `testCatalogCoversDefaultsArray`, `testCatalogCoversEveryDeclaredDefault` (parses `Defaults.swift` and the fork's
  `extension Defaults` files from `#filePath`), `testCatalogDefaultsMatchSource`,
  `testSettingsCapturedInMembersNeedRestart` (every setting copied into a member `let` anywhere in `Rectangle/` is
  marked restart).
- Done: these pass.
- Outcome: done. The typed helpers make `testNoUnsupportedKinds` a compile-time check; the one hole they leave, a
  `JSONDefault` listed with `.string` (its superclass), is `testStringEntriesAreNotJSON`. `testRestartKeysExistInCatalog`
  became the source audit `testSettingsCapturedInMembersNeedRestart`, which found three launch-only settings the
  probe missed. Hand-made mutants (a wrong default, a missing line, a dropped restart flag) each failed the tests.

### Step 2: reading and writing

- `SettingsEditorModel` (`@Observable`, with the `UserDefaults` and `NotificationCenter` injected): rows, search,
  `apply`, `reset`.
- Tests: `testIsSetReadsInjectedSuite`, `testApplyUpdatesObjectAndPostsConfigImported`,
  `testApplyInvalidLeavesValueUntouched`, `testResetRemovesKeyAndRestoresDefault`, `testOptionalBoolResetToUnset`.
  Write tests use test-only keys (`ownBuild.settingsEditorTest.*`) that tearDown removes.
- Done: these pass.
- Outcome: done, with more tests than planned: `testEditorModelBuildsRowForEveryCatalogEntry` (moved from Step 3, as
  it tests the model), `testJSONResetRestoresFallback`, `testIntEnumApplyStoresRawValue`,
  `testExtraNotificationPostedAfterConfigImported`, `testRestartNeededOnlyAfterLaunchOnlyChange`,
  `testSearchFiltersByKey`, `testReloadsOnConfigImported`, `testUnknownKeyChangesNothing`. The model reloads its rows
  on `.configImported`, so an Import while the editor is open shows too. Mutants (reset keeping the key, the restart
  flag never set) failed the tests.

### Step 3: editor window and button

- `SettingsEditorView` (a SwiftUI table: key, value editor, default, set, restart badge, reset per row, search) in one
  shared window, with a "Restart Rectangle to apply" note once a launch-only setting changes. The button goes in
  `AppSettingsView`.
- Tests: `testViewHostsTheCatalog` and `testWindowControllerHostsTheEditor`, smoke tests that host the view.
- Done: these pass; by hand, editing `gapSize` takes effect at once and a margin setting shows the restart badge.
- Outcome: the code and its tests are done. The window keeps one model for the app's lifetime, so the restart note
  stays until Rectangle restarts, and reloads it on every open, since the settings panes write `Defaults` without
  posting `.configImported`. Its text is verbatim (`Text(verbatim:)`, non-literal column titles), so the build adds
  nothing to upstream's `Localizable.xcstrings`. The upstream fence is 7 lines. The check by hand waits for the
  installed build: the Debug app cannot hold the Accessibility grant, so it cannot show a gap taking effect.

### Last step: docs and close

The outcome goes here, `CLAUDE.md` gains a line only if an invariant needs it, and tomlin256/Rectangle#3 is closed.

Outcome: done. The build was installed with `own_build.py install`; Rob opened the editor in it and it looked right.
The planned checks of a live gap change and of the restart note were not run on their own: computer use had no
Accessibility grant. `CLAUDE.md` gains no line: the catalog's tests carry its one invariant, that every declared
setting is listed with the default its source gives. The corner snap plan now adds its catalog line in its Step 1.

## Self-review

### Assumptions

- The gate runs from the checkout, so a test can read `Defaults.swift` through `#filePath`.
- The launch-only list comes from an audit in Step 1 (`let` captures in long-lived objects, reads only at launch or in
  migrations); a wrong entry misleads the badge only.

### Risks

- The catalog drifts with upstream; the source-parse test turns drift into a red gate at the next merge, to be fixed
  then.
- The `Default` classes always write `UserDefaults.standard`, so write tests touch the Debug app's domain, with keys
  they remove.
- Posting `.configImported` reloads the other settings views from `Defaults`; cheap, and what import does already.
- `BlurMaterialPreference` and the footprint alpha treat a missing key as "follow blur"; reset removes the key, so
  that holds.
- One upstream line set changed (`AppSettingsView.swift`, 2 upstream commits in six months).
