# CLAUDE.md — Zectangle

This repository is a public fork of [rxhanson/Rectangle](https://github.com/rxhanson/Rectangle), the macOS window
manager (MIT License, `LICENSE`). It exists for an own build, Zectangle: Rectangle built from the `own-build` branch
under its own name, with upstream merged in as it moves. It is released as this fork's GitHub Releases and as the
cask `zectangle` in [tomlin256/homebrew-tap](https://github.com/tomlin256/homebrew-tap). It has no update feed, and
it sends nothing upstream.

This repository is public and stands alone: its files, issues and commit messages describe this fork and upstream
Rectangle, and nothing else.

`docs/plans/own-build.md` ([tomlin256/zectangle#1](https://github.com/tomlin256/zectangle/issues/1)) set up the
build, the gate and the sync with upstream below; `docs/plans/homebrew-cask.md`
([tomlin256/zectangle#12](https://github.com/tomlin256/zectangle/issues/12)) set up the identity and the releases;
`docs/plans/rebrand.md` ([tomlin256/zectangle#13](https://github.com/tomlin256/zectangle/issues/13)) the wording, the
icon and the repository's name. It was `tomlin256/Rectangle`, which older text still cites and GitHub redirects as long
as no repository of that name is made.

## Build and gate

`tools/own_build.py` (Python standard library, run with `cd tools && pipenv run python own_build.py <command>`):

- `check`, `build`, `install`: the Release build with `OWN_BUILD` into `build/release-macos-arm64`, made into
  `Own/Zectangle.app` there, signed with `RECTANGLE_SIGN_IDENTITY` (a code-signing identity's name or SHA-1 hash,
  from `security find-identity -p codesigning`; `Zectangle` for this fork's) and installed as
  `/Applications/Zectangle.app`.
- `release`: from a clean, pushed `own-build`, the next version (upstream's and a counter, `2.0.6.1`) as a GitHub
  Release and as the cask. `cask --version` publishes the cask alone when that part of a release failed.
- `sync`: on a clean `own-build`, `gh repo sync` of `main`, then a merge of `origin/main`; a conflict is left in
  progress for you.

The gate, run before every checkpoint commit:

    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
        -project Rectangle.xcodeproj -scheme Rectangle -destination 'platform=macOS' \
        -derivedDataPath build/debug-macos-arm64 CODE_SIGN_IDENTITY=- \
        SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG OWN_BUILD'
    cd tools && pipenv run python -m unittest discover -s tests && pipenv run python own_build.py build
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path mcp \
        --scratch-path build/mcp-debug-macos-arm64

The three commands use separate build trees and can run at the same time.

Invariants:

- `OWN_BUILD` is set for the own build and the gate's tests; under it the app never creates Sparkle's updater and
  shows no update controls. `RectangleTests/OwnBuildTests.swift` fails when the tests are built without it.
  `OWN_BUILD` fences only the updater and its controls; the fork's other code is unfenced.
- The Accessibility grant (on macOS 27.2, Privacy & Security, "Device Control and Data Access") belongs to the
  installed app only. Signing every build with the same certificate keeps it across rebuilds and upgrades; an ad hoc
  signature would lose it. The Debug test host (`com.knollsoft.Rectangle.debug`) must never hold it: with it, four
  upstream tests fail on every run. `tccutil reset Accessibility com.knollsoft.Rectangle.debug` removes it.
- Every release is signed with the one self-signed certificate `Zectangle` (it expires in December 2036), whose key
  is in the maintainer's keychain and never on GitHub. With another certificate, each user has to approve the app
  and give it the Accessibility grant again. An Apple certificate never signs a release: its name holds an email.
- The app's name, bundle identifier (`io.github.tomlin256.zectangle`), URL scheme and version are stamped into the
  built app by `own_build.py`; the Xcode project keeps upstream's. Changing the identifier would cost each user
  their settings and the grant.
- No upstream string table is edited: `own_build.py` renames the app in the built ones, whose keys go on saying
  Rectangle. Text written in the code takes the name from `Bundle.main.appName`. `build` stops at a text that would
  show Rectangle as the app's name; one that is meant to stay goes in `KEPT_LITERALS`.
- `mcp/` is the helper `zectangle-mcp`, a Swift package of its own that `own_build.py` puts into the app
  (`docs/mcp.md`). It only passes calls on; `Rectangle/Control/` does the work. The two share the tool names and a
  protocol version: raise `ControlRequestHandler.version` and `AppConnection.version` together when a request or a
  reply changes shape. Its SDK is pinned to an exact version and `mcp/Package.resolved` is committed.
- Control by assistants and window titles in what they list are off by default, and neither setting is in
  `Defaults.extraArray`, so that importing a configuration cannot turn them on.
- Upstream's GitHub workflow does not run in the fork, since a fork's workflows stay off until turned on in its
  Actions tab; the local gate is the only one.

## Branches

- `main` mirrors rxhanson/Rectangle's `main`. It moves only by `gh repo sync tomlin256/zectangle --branch main`, a
  fast-forward on GitHub; nothing is committed to it.
- `own-build`, the default branch, is `main` plus this fork's work: this file, `docs/`, the block at the end of
  `.gitignore`, and any change to the app. Work is committed and pushed here. Upstream arrives by merging
  `origin/main` into it, never by a rebase, since the branch is published.
- `snap-modes` is `main` plus the snap mode interface only (`Rectangle/Snapping/SnapMode.swift`,
  `RectangleSnapMode.swift`, `SnapModePicker.swift`, `SnapAreaModeSections.swift`, their tests, and the edits
  they need in upstream's files), kept fit to offer upstream. Nothing else of this fork goes on it: no `OWN_BUILD`,
  no `docs/`, no `tools/`, no mode but Rectangle's. A change to the interface is committed there, tested with upstream's own test command,
  and merged into `own-build` with `--no-ff`; it takes upstream by merging `origin/main`.
- A snap mode other than Rectangle's lives in `Rectangle/SnapModes/` on `own-build` and is registered in
  `SnapModes.registerExtraModes()`. A mode's settings are part of the interface: `settingsSection()` gives them,
  and the Snap Areas pane never asks which mode it shows. What a mode offers beyond the interface (the peek, an
  editor, Auto-Zones) is a protocol in that folder, so the interface's files stay as they are on `snap-modes`,
  but for the corner settings in `SnapAreaModeSections.swift`.
- An upstream file is edited only when a change needs it, and as little as it needs, since each edit can conflict
  at the next merge.
  `README.md` stays upstream's; this fork's is `.github/README.md`, which GitHub shows first.

## Upstream Rectangle

- A Swift app in `Rectangle.xcodeproj` with one shared scheme, `Rectangle`. Test and Run build Debug (bundle
  identifier `com.knollsoft.Rectangle.debug`); Archive builds Release (`com.knollsoft.Rectangle`). Building needs
  Xcode: the Command Line Tools have no `xcodebuild`.
- Both configurations sign with upstream's development team. Upstream's CI builds with `CODE_SIGN_IDENTITY=-` on
  the command line (`.github/workflows/build.yml`).
- Unit tests are XCTest in `RectangleTests/`, hosted in the Debug app, so the settings they set and restore are the
  Debug app's, never the Release app's.
- Updates come through Sparkle 2, whose updater `AppDelegate` creates at launch, from upstream's appcast
  (`SUFeedURL` and `SUPublicEDKey` in `Rectangle/Info.plist`).
- Swift packages: MASShortcut (pinned to a revision) and Sparkle (2.x). Their `Package.resolved` is not committed.
- Upstream's code and commit messages cite rxhanson/Rectangle's issues as a bare `#N`.

## Conventions

- A plan is `docs/plans/<name>.md`, one per non-trivial change, linked both ways with an issue of this fork; the
  issue is the index of undone work. A plan is approved before its work starts, and each step ends in a checkpoint
  commit made after the full build and the full test run pass.
- Cite this fork's issues as `tomlin256/zectangle#N` and upstream's as `rxhanson/Rectangle#N`, in files and commit
  messages alike; new text never uses a bare `#N`. A commit that serves an issue names it in its subject:
  `type(tomlin256/zectangle#N): what changed`.
- Every change comes with unit tests: XCTest in `RectangleTests/` for the app, `unittest` in `tools/tests/` for the
  tool.
- Swift follows upstream: 4-space indent, and a new file opens with `/// <FileName>.swift` and a blank line, the
  header that `Rectangle.xcodeproj/xcshareddata/IDETemplateMacros.plist` gives.
