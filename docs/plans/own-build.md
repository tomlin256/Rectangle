# Build, sign and run an own build of Rectangle from the `own-build` branch

Closes [tomlin256/Rectangle#1](https://github.com/tomlin256/Rectangle/issues/1).

Status: done on 2026-12-20.

## Goal

When the plan is done:

- This Mac runs Rectangle built from `own-build`, installed as `/Applications/Rectangle.app` and signed with one
  stable identity, so the Accessibility grant given once survives every later rebuild and install.
- Nothing replaces the own build with upstream's release: Sparkle never starts in it.
- One command builds, signs and installs it; another syncs `main` with rxhanson/Rectangle and merges it into
  `own-build`.
- A local gate (the full Debug build and upstream's unit tests, plus the tool's own tests) passes before every
  checkpoint commit.

It never notarises, packages, publishes or distributes a build, serves an update feed, or opens a pull request
upstream.

## What the probe found

Measured on 2026-12-19, read-only, on this Mac and on GitHub.

| Item | Fact |
|---|---|
| Host | macOS 27.2.1, arm64 (`sw_vers`, `uname -m`) |
| Xcode | Not installed: no Xcode app, and the active developer directory is the Command Line Tools, where `xcodebuild` stops with "requires Xcode" (`xcode-select -p`, `xcodebuild -version`, Spotlight for `com.apple.dt.Xcode`) |
| Swift | 6.4.2, from the Command Line Tools (`swift --version`) |
| Project | `Rectangle.xcodeproj` (objectVersion 70), one shared scheme `Rectangle`: Test and Run build Debug, Profile and Archive build Release; `SWIFT_VERSION = 5.0`; the app icon is an Icon Composer `AppIcon.icon` (`project.pbxproj`, `Rectangle.xcscheme`) |
| Configurations | Debug: `com.knollsoft.Rectangle.debug`, hardened runtime off. Release: `com.knollsoft.Rectangle`, "Apple Development", hardened runtime on. Both: automatic signing with upstream's team. Both entitlements files are empty (`project.pbxproj`, `Rectangle/*.entitlements`) |
| Tests | 23 Swift files in `RectangleTests/`, 837 `func test` declarations, hosted in the Debug app (`TEST_HOST`); several set and restore `UserDefaults.standard` keys, which in that host are `com.knollsoft.Rectangle.debug`'s (`grep` over `RectangleTests/`) |
| Packages | MASShortcut (rxhanson's fork, pinned to a revision) and Sparkle (up to the next major from 2.0.0); `Package.resolved` is not committed, since `.gitignore` keeps only `project.pbxproj` and `xcshareddata/` of the project (`project.pbxproj`, `.gitignore`) |
| Updates | Sparkle 2: `AppDelegate.swift:79` creates an `SPUStandardUpdaterController` at launch; `Info.plist` names upstream's appcast (`https://rectangleapp.com/downloads/updates.xml`), upstream's `SUPublicEDKey` and a 172800 s check interval; automatic checks follow the `SUEnableAutomaticChecks` default (`AppDelegate.swift:138`), which Settings toggles (`AppSettingsView.swift:55`) |
| Upstream CI | `build.yml` archives Release with `CODE_SIGN_IDENTITY="-"`, re-signs ad hoc and makes a DMG, on every push and pull request, on the runner label `xcode-27` (`.github/workflows/build.yml`) |
| Code-signing identities | None: 0 valid (`security find-identity -v -p codesigning`) |
| Rectangle on this Mac | None: no `Rectangle.app` in `/Applications` or `~/Applications`, no defaults domain for either bundle identifier, not running; Homebrew's `rectangle` cask (2.0.6, `auto_updates`) is not installed (`ls`, `defaults read`, `pgrep`, `brew info --cask rectangle`) |
| Fork | Public, identical to rxhanson/Rectangle `main` at 1ddb1db (ahead 0, behind 0); issues turned on 2026-12-19; Actions enabled, with no workflow registered and no run yet (`gh api .../compare`, `.../actions/permissions`, `.../actions/workflows`, `.../actions/runs`) |
| Upstream's pace | 203 commits in the six months to 2026-12-19, 26 of them in the last 30 days; 288 of its 1583 commits are merges; latest release v2.0.6 on 2026-12-16 (`git log`, `gh release view -R rxhanson/Rectangle`) |
| Upstream edits to files this plan touches | In those six months: `README.md` 15 commits, `AppDelegate.swift` 15, `AppSettingsView.swift` 2, `Info.plist` 0; `.gitignore` 1 commit ever, on 2019-06-23 (`git log --since=2026-06-19 -- <file>`) |
| Swift style | 4-space indent; a file opens with `/// <FileName>.swift`, the header `IDETemplateMacros.plist` gives |

## Design

### Branches and upstream

- `main` mirrors rxhanson/Rectangle's `main` and moves only by `gh repo sync tomlin256/Rectangle --branch main`, a
  fast-forward on GitHub; nothing is committed to it. Chosen on 2026-12-19 over committing this fork's work to
  `main`, so that `main` stays a clean copy of upstream.
- `own-build` is `main` plus this fork's work. Upstream arrives by `git fetch origin` and `git merge origin/main`: a
  merge, never a rebase, because `own-build` is published.
- This fork's files are new paths (`CLAUDE.md`, `docs/`, `tools/`) except one block appended to `.gitignore`, which
  upstream has changed once, in 2019. `README.md` stays upstream's.

### Toolchain

- Xcode, which you install (Decision 1). Upstream's CI asks for the `xcode-27` runner and the icon needs Icon
  Composer support, so Xcode 26 at the least; Step 1 records the version that builds `main`.
- The tool runs Xcode by setting `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` for each command and
  leaves the selected developer directory on the Command Line Tools, so nothing else on this Mac changes compiler.
- Build trees are Xcode's derived data under `build/<kind>-macos-arm64`, which upstream's `build/` line ignores:
  `build/debug-macos-arm64` for the gate, `build/release-macos-arm64` for the own build.

### Signing and the Accessibility grant

- macOS keeps the Accessibility grant against the app's designated requirement. An ad hoc signature's requirement
  is the build's code hash, which every build changes, so each install would ask for the grant again; a
  certificate's requirement names the certificate, so a rebuild signed by it keeps the grant. This is recalled, not
  measured here: Step 2 measures it.
- The tool builds Release with `CODE_SIGN_IDENTITY=-`, as upstream's CI does, and then signs the bundle with the
  identity in `RECTANGLE_SIGN_IDENTITY` (`codesign --force --deep --options runtime`), checking it with
  `codesign --verify --deep --strict`. A missing variable, or an identity the keychain lacks, stops the tool with
  a message that names the variable and how to set it. The identity is never committed.
- Steps written to an Apple Development certificate that Xcode makes from your Apple ID (Decision 2).
- The bundle identifier stays upstream's `com.knollsoft.Rectangle` (Decision 4).

### Updates

- Upstream's appcast and EdDSA key ship in every build of this tree, so the own build's Sparkle can offer
  upstream's release, and one install of it replaces the own build.
- Steps written to a compile-time condition, `OWN_BUILD`, that the tool sets for its Release build
  (`SWIFT_ACTIVE_COMPILATION_CONDITIONS`) and the gate sets for its test run. Under it `AppDelegate` never creates
  the updater, and the status menu and Settings show no update controls (Decision 3). It edits `AppDelegate.swift`
  and `AppSettingsView.swift`, which 15 and 2 upstream commits changed in six months, with as few lines as the
  change needs, each inside `#if OWN_BUILD`.

### The tool

`tools/own_build.py`, Python 3's standard library under pipenv (`tools/Pipfile`) (Decision 5), with:

- `check`: Xcode is present at `DEVELOPER_DIR`, and from Step 2 the signing identity is in the keychain.
- `build`: the Release build with `OWN_BUILD` into `build/release-macos-arm64`, then the signature and its check.
- `install`: quits a running Rectangle, replaces `/Applications/Rectangle.app` with the build, and opens it. It
  refuses a bundle whose identifier is not `com.knollsoft.Rectangle` or whose signature fails the check, and leaves
  the installed app as it was when the copy fails.
- `sync`: on a clean `own-build`, `gh repo sync tomlin256/Rectangle --branch main`, `git fetch origin` and
  `git merge origin/main`; a conflict stops it with the conflicted paths named and the merge left for you.

Its tests in `tools/tests/` use `unittest` against real files and real git repositories in temporary directories.
`xcodebuild` and `gh` are replaced by fakes on `PATH` that do the observable part of their work: the fake
`xcodebuild` writes a minimal app bundle, and the fake `gh` moves a temporary origin's `main`. `codesign` is the
real one, with the ad hoc identity `-`, and `install` writes into a temporary Applications directory.

### Area labels

Made in Step 1 in color c2e0c6:

- `build`: Xcode, signing, the tool and the gate that build and install the own build.
- `upstream`: keeping `main` in step with rxhanson/Rectangle and merging it into `own-build`.
- `app`: changes to Rectangle's own behaviour in `own-build`.

## Steps

The gate every checkpoint runs, from Step 1 (Step 1 settles the exact flags by measurement):

    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
        -project Rectangle.xcodeproj -scheme Rectangle -destination 'platform=macOS' \
        -derivedDataPath build/debug-macos-arm64 CODE_SIGN_IDENTITY=- \
        SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG OWN_BUILD'
    cd tools && pipenv run python -m unittest discover -s tests

and from Step 2 also `cd tools && pipenv run python own_build.py build`.

### Before Step 1: Xcode (you)

Install Xcode from the App Store and open it once, to accept its licence and install its components.

**Done when:** `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -version` prints a version.

### Step 1: labels, the gate and the tool's skeleton

- The three area labels above, with `gh label create`.
- `tools/Pipfile` (Python 3, no packages), `tools/own_build.py` with `check`, and `tools/tests/test_own_build.py`.
- The gate measured on this Mac on upstream's code: the time and result of the Debug build and of the 837 tests,
  and the resolved package versions, recorded in the Outcome. A failing upstream test is fixed, or raised as an
  issue and agreed with you, before Step 2.
- Upstream's Build workflow disabled in the fork with `gh workflow disable` once GitHub lists it (Decision 6).
- Unit tests: `check` passes with a fake Xcode tree at `DEVELOPER_DIR`, and stops naming `DEVELOPER_DIR` when the
  tree is missing.

**Done when:** both gate commands pass, the labels exist, and each command's time is in the Outcome. Checkpoint
commit `build(tomlin256/Rectangle#1): the gate and the tool's skeleton`.

### Step 2: a signed Release build, installed

- You make the Apple Development certificate in Xcode (Settings, Accounts) and set `RECTANGLE_SIGN_IDENTITY`.
- `build` and `install` as in the Design, and `check` gains the identity.
- Unit tests: `build` with the fake `xcodebuild` yields a bundle that the real `codesign` signs and verifies; a
  missing `RECTANGLE_SIGN_IDENTITY` stops it naming the variable; `install` replaces an older bundle in a temporary
  Applications directory, refuses a wrong bundle identifier and an unsigned bundle, and leaves the old bundle in
  place when the copy fails.

**Done when:** `/Applications/Rectangle.app` is the own build (`codesign -dv` names your identity), the grant is
given once, and after a second `build` and `install` Rectangle moves a window with ⌃⌥← and no grant is asked for.
That measures the signing assumption. Checkpoint commit
`feat(tomlin256/Rectangle#1): build, sign and install the own build`.

### Step 3: no update path

- `OWN_BUILD` in `AppDelegate.swift` and `AppSettingsView.swift`, as in the Design.
- Unit tests: an XCTest in `RectangleTests/` that, under `OWN_BUILD`, the app delegate has no updater and the update
  menu item is hidden; a tool test that `build` passes the condition to `xcodebuild` (landed in Step 2).

**Done when:** the gate passes, and the installed own build shows no update controls in the status menu or in
Settings. Checkpoint commit `feat(tomlin256/Rectangle#1): the own build never updates itself`.

### Step 4: merging upstream

- `sync` as in the Design.
- Unit tests, against a temporary origin with `main` and `own-build`: new upstream commits are merged; a dirty tree
  or another branch is refused; a conflict stops with the paths named and the merge left in progress.

**Done when:** a real `sync` merges what upstream has added since 1ddb1db, or reports that nothing is new, and the
gate, `build` and `install` then pass. Checkpoint commit `feat(tomlin256/Rectangle#1): merge upstream into own-build`.

### Last step: live acceptance, docs and close

- Acceptance on this Mac: the shortcuts and snap areas work, settings survive a rebuild, the grant is kept, and no
  update is offered.
- `CLAUDE.md` gains the tool's commands, the gate and their invariants; the Outcome is filled in.
- The issue is closed by hand after its closing comment.

**Done when:** the acceptance list passes and the issue is closed.

## Self-review

### Assumptions

- The Xcode that the App Store offers builds upstream's `main` on macOS 27.2.1 with the Command Line Tools left
  selected. Step 1 measures it.
- Upstream's tests pass on this Mac and need no Accessibility grant of their own. Step 1 measures it.
- A rebuild signed by the same certificate keeps the Accessibility grant. Step 2 measures it.
- Command-line build settings (`CODE_SIGN_IDENTITY`, `SWIFT_ACTIVE_COMPILATION_CONDITIONS`) override the project's,
  as upstream's CI relies on for the first. Step 1 measures it.
- `gh repo sync` fast-forwards `main` because nothing is ever committed to it.

### Risks

- A merge from upstream conflicts with the `OWN_BUILD` lines (15 upstream commits changed `AppDelegate.swift` in six
  months). `sync` stops with the paths named, and the fenced lines keep the conflict small.
- `Package.resolved` is not committed, so a new Sparkle 2.x can change a build. Step 1 records the versions, and a
  build that breaks after a resolve is compared against them.
- The test run launches the Debug app, a menu bar app, beside the installed own build. Their settings are separate
  (`.debug` identifier), and Step 1 notes any prompt the run raises.
- An Apple Development certificate expires after a year; `check` then stops with the identity named, before a build.
- The Accessibility grant given to the Debug test host makes four upstream tests fail (Step 1's Outcome); the gate
  runs with the host ungranted.

### Not doing

- Pull requests to rxhanson/Rectangle, notarisation, a DMG, a release, an update feed, or distribution of any kind.
- Changes to Rectangle's behaviour: each is a plan of its own under `app`.
- `README.md`, which stays upstream's.

## Decisions for you

1. **Xcode.** Steps written to: you install Xcode from the App Store before Step 1, and the tool reaches it through
   `DEVELOPER_DIR` while the Command Line Tools stay selected. Alternative: `sudo xcode-select -s` to select Xcode
   for everything on this Mac.
2. **Signing identity.** Steps written to: an Apple Development certificate made by Xcode from your Apple ID; a free
   account is enough. Alternatives: a self-signed code-signing certificate made in Keychain Access, with no Apple
   ID, which Step 2 then measures the grant with; or ad hoc signing and a fresh grant after every install.
3. **Updates.** Steps written to: the `OWN_BUILD` condition, so Sparkle never starts, at the cost of a few fenced
   lines in two upstream files. Alternative: the tool sets `SUEnableAutomaticChecks` to NO in the built bundle's
   `Info.plist` before signing, editing no upstream file, but a manual check can still install upstream's release.
4. **Bundle identifier.** Steps written to: upstream's `com.knollsoft.Rectangle`, so the own build and upstream's
   release share settings and cannot be installed side by side. Alternative: an identifier of your own, with
   settings of its own.
5. **Tool language.** Steps written to: Python 3's standard library under pipenv, with `unittest`. Alternative: a
   zsh script with shell tests.
6. **CI.** Steps written to: upstream's Build workflow disabled in the fork, so the local gate is the only one.
   Alternative: leave it to run on every push of `own-build`.
7. **Branch name.** Steps written to: `own-build`.

## Outcome

Filled in as the steps land.

### Step 1 (2026-12-19)

- Xcode 27.3 (27C47) from the App Store, at `/Applications/Xcode.app`. Installing it also pointed `xcode-select -p`
  at it, so the Command Line Tools are no longer the selected developer directory; the tool still sets
  `DEVELOPER_DIR` for each command, so its builds do not depend on that selection.
- The gate's `xcodebuild test`, exactly as written under Steps, on upstream's code at 1ddb1db: passed. 836 tests ran
  (the plan's 837 `func test` count from `grep` includes one that is not a test), 0 failures, 3 skipped by upstream's
  own `XCTSkip`: two that upstream marks flaky (`ConfigImportTests.testImportClearsInvalidActiveShortcut`,
  `testImportClearsOmittedActiveShortcut`) and `TodoSideLocalizationTests.testTodoSideTitlesKeepTheirEnglishText`,
  which needs the test host's first localization to be `en` and this Mac's is `en-GB`. The command-line
  `SWIFT_ACTIVE_COMPILATION_CONDITIONS` and `CODE_SIGN_IDENTITY` overrides were accepted; no prompt appeared during
  the run.
- Time: 9 min 34 s from cold (package resolution and a full Debug build), 7.1 s warm with nothing changed; the tests
  themselves take 4.7 s.
- Resolved packages: MASShortcut at 30e95b6 (rxhanson's fork), Sparkle 2.11.0.
- Warnings from upstream's code: three `UnnecessaryEffectMarker` in `RectangleTests/ShortcutTests.swift`. Left as
  upstream's.
- `cd tools && pipenv run python -m unittest discover -s tests`: 6 tests, passed, 0.06 s. `own_build.py check`
  prints Xcode 27.3.
- Labels `build`, `upstream` and `app` made; tomlin256/Rectangle#1 carries `build`.
- Upstream's Build workflow: GitHub lists no workflow and no run for the fork, although the seed push carried
  `.github/workflows/build.yml`. GitHub does not run a fork's workflows until they are turned on in its Actions tab,
  so there is nothing to disable, and Decision 6 holds as long as nobody turns them on.
- The gate needs the Debug test host (`com.knollsoft.Rectangle.debug`) to lack the Accessibility grant. With the
  grant, given by hand during a run, the host starts Rectangle's window management at launch, and four upstream
  tests fail on every run (`LayoutHelperTests.testWindowAdmissionAndMinimizedPreviewFallback`,
  `ShortcutRecordingObserverTests.testRecordingAMouseButtonEndsRecording`, and two
  `WindowActionShortcutViewTests` mouse-button tests). `tccutil reset Accessibility com.knollsoft.Rectangle.debug`
  removed it and the gate passed again. The grant belongs to the installed Release app only; CLAUDE.md records this
  in the last step.

### Step 2 (2026-12-19 to 2026-12-20)

- `build` and `install` written as in the Design, with 19 tool tests. The fake `xcodebuild` lives in a fake
  `DEVELOPER_DIR`, where `check` and `build` look for it, rather than on `PATH`; `osascript` and `open` are fakes on
  `PATH`, while `codesign`, `ditto` and `security` are the real ones. The test that `build` passes `OWN_BUILD` to
  `xcodebuild`, planned for Step 3, landed here with `build`.
- The real Release build (`-destination 'platform=macOS,arch=arm64'`) takes 34 s from cold. `own_build.py build`
  with `RECTANGLE_SIGN_IDENTITY=-` signs it ad hoc with hardened runtime and `codesign --verify --deep --strict`
  passes; the bundle identifier is `com.knollsoft.Rectangle`.
- The Apple Development certificate that Xcode made was not a valid identity at first: its issuer is Apple's
  Worldwide Developer Relations G3 intermediate, and the keychain held only the G1 one, expired in 2023.
  `AppleWWDRCAG3.cer` from apple.com/certificateauthority, checked to chain to Apple Root CA, imported into the login
  keychain, made it valid.
- `RECTANGLE_SIGN_IDENTITY` names the identity by its SHA-1 hash. The signed build's designated requirement is
  `identifier "com.knollsoft.Rectangle" and anchor apple generic and certificate leaf[subject.CN] = <the identity>`,
  so it names the certificate, not the build.
- On this Mac (macOS 27.2.1) the Accessibility list is "Device Control and Data Access" in Privacy & Security.
  Rectangle's own window names "System & App Protection Override", macOS 27.3's name. The Debug test host had
  asked again during a test run, so two Rectangle entries showed; `tccutil reset Accessibility
  com.knollsoft.Rectangle.debug` left the installed app's alone.
- Measured: the grant given once to the first install was kept by the next `build` and `install`, whose code
  differed (Step 3's change): no prompt, and ⌃⌥← moved a window.

### Step 3 (2026-12-20)

- `OWN_BUILD` hides `updatesMenuItem` and creates no `SPUStandardUpdaterController` (`AppDelegate.swift`), and
  Settings shows the version without the update button and toggle (`AppSettingsView.swift`). Outside the fences,
  `checkAutoCheckForUpdates` and `checkForUpdates` reach the updater through `updaterController?`, since a config
  import and the action can still call them; that is two characters, and correct in both builds.
- `RectangleTests/OwnBuildTests.swift` (the test folder is a synchronised group, so the project file is unchanged):
  three tests under `OWN_BUILD`, and without it one test that fails, so the gate cannot lose the condition unseen.
- Gate: 839 tests, 0 failures, 3 skipped. The build without `OWN_BUILD` (upstream's) still compiles. Live: no
  update item in the status menu, no update controls in Settings.

### Step 4 (2026-12-20)

- `sync` as in the Design, with 7 tool tests against a temporary upstream, the fork's bare origin and a checkout,
  where a fake `gh` pushes upstream's `main` to origin's: new commits merged (a merge commit, never a rebase),
  nothing new reported, a dirty tree, an untracked file and another branch refused before `gh` runs, a conflict
  stopped with its path named and `MERGE_HEAD` left, a failing `gh` stopped before the merge. 26 tool tests in all.
- The real `sync` reported nothing new: rxhanson/Rectangle's `main` is still 1ddb1db (ahead 0, behind 0). The gate
  (839 tests, 0 failures), `build` and `install` then passed.

### Last step (2026-12-20)

- Acceptance on this Mac, by Rob: ⌃⌥←, ⌃⌥→ and ⌃⌥↩ move windows; dragging to the left edge and to a corner snaps;
  a changed setting survived a rebuild and install; no permission prompt after any reinstall; no update controls in
  the status menu or Settings.
- `CLAUDE.md` gained the tool's commands, the gate and their invariants.

Left for later: nothing.
