# CLAUDE.md — Rectangle (own build)

This repository is a public fork of [rxhanson/Rectangle](https://github.com/rxhanson/Rectangle), the macOS window
manager (MIT License, `LICENSE`). It exists for an own build: Rectangle built from the `own-build` branch and run on
one Mac in place of upstream's release, with upstream merged in as it moves. It never publishes a build, a release
or an update feed, and it sends nothing upstream.

This repository is public and stands alone: its files, issues and commit messages describe this fork and upstream
Rectangle, and nothing else.

The first plan, `docs/plans/own-build.md` ([tomlin256/Rectangle#1](https://github.com/tomlin256/Rectangle/issues/1)),
picks the toolchain, the signing identity, the update path and the sync with upstream; the build, the gate and
their invariants are added here as its steps land.

## Branches

- `main` mirrors rxhanson/Rectangle's `main`. It moves only by `gh repo sync tomlin256/Rectangle --branch main`, a
  fast-forward on GitHub; nothing is committed to it.
- `own-build` is `main` plus this fork's work: this file, `docs/`, the block at the end of `.gitignore`, and any
  change to the app. Work is committed and pushed here. Upstream arrives by merging `origin/main` into it, never by
  a rebase, since the branch is published.
- An upstream file is edited only when a change needs it, since each edit can conflict at the next merge.
  `README.md` stays upstream's.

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
- Swift packages: MASShortcut (pinned to a revision) and Sparkle (2.x). `Package.resolved` is not committed.
- Upstream's code and commit messages cite rxhanson/Rectangle's issues as a bare `#N`.

## Conventions

- A plan is `docs/plans/<name>.md`, one per non-trivial change, linked both ways with an issue of this fork; the
  issue is the index of undone work. A plan is approved before its work starts, and each step ends in a checkpoint
  commit made after the full build and the full test run pass.
- Cite this fork's issues as `tomlin256/Rectangle#N` and upstream's as `rxhanson/Rectangle#N`, in files and commit
  messages alike; new text never uses a bare `#N`. A commit that serves an issue names it in its subject:
  `type(tomlin256/Rectangle#N): what changed`.
- Every change comes with unit tests: XCTest in `RectangleTests/` for the app.
- Swift follows upstream: 4-space indent, and a new file opens with `/// <FileName>.swift` and a blank line, the
  header that `Rectangle.xcodeproj/xcshareddata/IDETemplateMacros.plist` gives.
