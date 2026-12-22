# Distribute the own build through Homebrew, as Zectangle

Closes [tomlin256/Rectangle#12](https://github.com/tomlin256/Rectangle/issues/12).

Status: approved, released and closed 2026-12-22.

**Goal:** `brew install --cask tomlin256/tap/zectangle` installs this fork under its own name, `brew upgrade`
updates it, and one local command publishes a release.

## What I found

- **An Apple Development signature would publish an email address.** The certificate's name contains its owner's
  Apple ID, and every copy of the app would carry it.
- Ad hoc signing (Brew Manager's way) would lose the Accessibility grant and need a new Gatekeeper approval at each
  upgrade.
- A self-signed certificate gives a stable signature with no email (probed). Homebrew 7 carries your "Open Anyway"
  approval to an upgrade when the signature's requirement still matches (read in its source).
- With such a certificate, the hardened runtime refuses embedded frameworks such as Sparkle unless the app has the
  `disable-library-validation` entitlement (probed both ways).
- **Zectangle looks free:** no Homebrew cask, no app in a web search, and one unrelated 0-star GitHub repo called
  "Zectangles". This is not a trademark search.

## Design

- **Name: Zectangle.** Z for zones, short, and still close to its origin. "Auto-Rectangle" reads as an edition of
  Rectangle and is already the name of the learning feature.
- **Take the identity now, the look later.** The app name, cask name and bundle identifier
  (`io.github.tomlin256.zectangle`) change before the first release, because changing the identifier later would
  cost every user their settings and grant. The icon, the "Rectangle" wording inside the app and its translations,
  and the repo name wait for the rebrand.
- **How:** `own_build.py` stamps the name, identifier and version into the built app before signing, so upstream's
  project file is untouched and merges stay easy.
- **Acknowledgement:** the About panel, release notes, cask caveats and tap README say "A fork of Rectangle by Ryan
  Hanson, based on Spectacle; not affiliated with or supported by either", and the app carries Rectangle's,
  Sparkle's and MASShortcut's licences.
- **Signing (decided):** a 10-year self-signed certificate named "Zectangle", for local installs and releases
  alike. The key stays in your keychain.
- **Version:** upstream's plus a counter, `2.0.6.1`, tagged `v2.0.6.1` on `own-build`. `CFBundleVersion` stays
  upstream's, because the app reads it.
- **Release:** `own_build.py release` runs on this Mac, so the key never goes to GitHub. The cask downloads a zip
  from this fork's GitHub Release; arm64, macOS 14 or later.

## Steps

Each code step ends with the full gate, a checkpoint commit and a push.

1. **Issue and plan doc.** Raise "Distribute the own build through a Homebrew cask, as Zectangle" (`enhancement`,
   `build`; no milestone fits), set it In progress, and add `docs/plans/homebrew-cask.md`, linked both ways. Raise
   a second issue for the full rebrand (`enhancement`, `app`), left in Backlog. Done when all are public and pass
   the leak audit.
2. **Identity and signing.** You approve the new certificate and back up its key. `build` makes a signed
   `Zectangle.app` with the entitlement, licences and credits, and gives it its own URL scheme, `zectangle://`, so
   it does not take over Rectangle's links. Tests: stamped values, licences and entitlement present, untrusted
   identity accepted, missing or expired one refused.
3. **Move this Mac over.** `install` copies your Rectangle settings and learned Auto-Rectangle data to the new
   identifier once, leaves the originals, and retires `Rectangle.app`. Tests: settings copied, a second run
   overwrites nothing, a failed copy leaves the old app in place. Done when your settings are intact and a rebuild
   keeps the grant.
4. **`release` command.** It refuses a dirty or unpushed `own-build`, an existing tag, an ad hoc identity, a
   certificate name containing `@`, or a built app that holds an Apple certificate's name. It then builds, zips,
   creates the GitHub Release and writes the cask using the checksum of the downloaded zip. Tests: each refusal,
   exact cask text, and nothing published after a failure, using a fake `gh` and real git and `codesign`.
5. **Tap publishing.** `release` runs `brew style` and `brew audit --cask --strict --online`, then commits the cask
   to `homebrew-tap`. Add a README section there. Tests: only our cask file changes, a rerun changes nothing, and a
   failed audit pushes nothing.
6. **First releases.** Publish `2.0.6.1`, replace your installed copy through Homebrew, then publish `2.0.6.2` and
   upgrade. Done when the upgrade needs no new approval or grant and the tap's CI passes.
7. **Docs and close.** Update `CLAUDE.md`, which now says this fork "never publishes a build, a release" and names
   the old identifier, record the outcome, and close the issue.

## Self-review

- **Not yet measured:** macOS keeping the grant, and Homebrew carrying the approval, for a self-signed app. Step 3
  tests the first before anything is published; step 6 tests the second.
- **Cost to you:** one new Accessibility grant, and turning on launch at login again if you use it.
- **Mixed naming until the rebrand:** macOS lists "Zectangle" while the app's own windows still say "Rectangle".
  The caveats say so.
- **Running it beside Rectangle:** both can be installed, but they would compete for shortcuts and snapping. The
  caveats say to run one.
- **Losing the key** means a new approval and grant for every user, hence the backup.
- **The entitlement** lets the app load libraries signed by others, which weakens an app that holds Accessibility.
  Only notarized signing avoids it.
- **`gh` can target upstream from a fork**, so every call names `tomlin256/Rectangle`; a test checks this.
- **Code that names the old identifier or URL scheme** may need small edits; step 2 checks each use.

## Outcome

Filled in as the steps land.

### Step 2 (2026-12-22)

- `build` makes `build/release-macos-arm64/Own/Zectangle.app` from Xcode's product: stamped, with credits and
  licences, signed with a self-signed certificate that expires in December 2036. Its designated requirement is the
  bundle identifier and the certificate's hash. No Swift file needed an edit: the app does not check the scheme of
  the URLs it is given.
- Found on the way: the first build signed this way still held the earlier certificate's name, email address
  included, in every binary. The tool had signed Xcode's product in place, `codesign` leaves the longer signature's
  tail in the file, and Xcode does not relink an unchanged app. `build` now deletes Xcode's product first, and
  `release` (step 4) refuses an app that holds an Apple certificate's name.
- `build` strips the executable, whose debug symbols held this checkout's paths; it goes from 14.5 MB to 6.8 MB.

### Step 3 (2026-12-22)

- `install` brings Rectangle's settings and learned data over once and moves `Rectangle.app` to the Trash. On this
  Mac the settings of both identifiers compared identical afterwards, and Zectangle started with Sparkle loaded.
- The first real install stopped before changing anything: AppleScript does not compile a script that names an app
  macOS has never seen, which a fake `osascript` cannot show. The tool now asks `lsappinfo` whether the app runs
  before it sends a quit, and tests use the real `lsappinfo` and `osacompile` for this.
- The Accessibility grant, given once by hand, was kept by a build with another code hash and by the one after it:
  `zectangle://` moved the same window to the left, to the right and back under each.

### Steps 4 and 5 (2026-12-22)

- Landed as one commit, since `release` ends by publishing the cask. A `cask --version` command publishes a cask
  alone, for when that part of a release fails after the release is made.
- `release` chooses the counter itself, one above the highest tag of upstream's version, and refuses a commit that is
  released already. It runs Homebrew's audit twice: before the release on the local archive, and after it with
  `--online` on the archive as downloaded.
- 60 tool tests. Homebrew's own style and strict audit pass the cask.

### Step 6 (2026-12-22)

- v2.0.6.1 released and its cask published by `own_build.py release`; the tap's README documents it. `brew install
  --cask tomlin256/tap/zectangle` put it in `/Applications` on this Mac, quarantined, as expected of an app that is
  not notarized.
- After one Open Anyway for v2.0.6.1, `brew upgrade --cask zectangle` to v2.0.6.2 kept the approval (the quarantine
  flag stayed `01c1`) and the grant: Homebrew reopened the app, and `zectangle://` moved a window with no prompt.
- A published cask reaches `brew update` some seconds after the push.

### Last step (2026-12-22)

- `CLAUDE.md` describes the identity, the certificate and the release commands.

Left for later: the tap's CI for these casks, still queued for a macOS runner when this closed. The same style and
strict audit, and the online audit, passed on this Mac before each cask was pushed. The rebrand of the app's own
windows and icon is tomlin256/Rectangle#13.
