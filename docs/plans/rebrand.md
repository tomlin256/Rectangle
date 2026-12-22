# Rebrand the app as Zectangle: icon, wording and repository name

Closes [tomlin256/Rectangle#13](https://github.com/tomlin256/Rectangle/issues/13).

Status: done 2026-12-22; released as v2.0.6.3.

**Goal:** the app, its repository and its cask present themselves as Zectangle everywhere, in every language, and a
merge from upstream stays as easy as it is now.

## What I found

- **Most of the wording is in string tables.** The built app has 33 languages with 883 values that say Rectangle.
  Upstream changed `Localizable.xcstrings` in 51 commits and `Main.xcstrings` in 29 in the last six months, so
  editing them here would conflict at nearly every merge.
- **The tables have gaps.** 580 entries are missing across the languages; there macOS shows the key itself, which
  says Rectangle. Arabic translates the name as the shape, and a few other translations leave it out.
- **A few sentences are fixed in the code**, outside any table: two alerts in `AppDelegate.swift`, three in
  `Config.swift`, the front app's first name in `ApplicationToggle.swift`, and this fork's own settings editor.
- **The icons are safe to replace.** Upstream has changed the app icon in 2 commits ever and the menu bar icon not
  since 2021.
- **Zectangle does not notice Rectangle running beside it.** The app warns of four other window managers, and since
  it has its own identifier, Rectangle belongs on that list.
- GitHub shows the README of the default branch, which is `main`, upstream's mirror.

## Design

- **Wording:** `own_build.py` replaces the name in the built app's string tables before it signs, and fills each gap
  with the English text under the new name. No upstream string file is edited. Arabic gets the name in Latin letters.
- **What keeps the name Rectangle:** the credits and licences, the Rectangle snap mode, the "Rectangle" choice of
  default shortcuts (the other is Spectacle), and `RectangleConfig.json`, so a config moves between the two apps.
- **"Auto-Rectangle" becomes "Auto-Zones"** wherever the app shows it. Its settings' keys, its types and its folder
  in Application Support keep their names, so no setting or learned data moves.
- **Fixed sentences:** those few lines read the app's name from the bundle, so they are right in any build.
- **Icon:** new files in place of upstream's `AppIcon.icon` and `StatusTemplate` images. Two drawings are in
  [rebrand-icon-options.png](rebrand-icon-options.png). A, chosen, is a Z made of three zones; B is a window
  cut into two zones. Both use orange, so neither is mistaken for Rectangle's blue.
- **Repository:** renamed to `tomlin256/zectangle`, with its own description. GitHub redirects the old links,
  releases included. `own-build` becomes the default branch, and `.github/README.md`, which GitHub prefers to the
  root one, is this fork's README, so upstream's `README.md` stays untouched.

## Steps

Each code step ends with the full gate, a checkpoint commit and a push.

1. **Wording in the tables.** `build` rewrites them. Tests on real compiled tables: a value changed, a gap filled,
   a kept name left alone, format placeholders intact. Done when a scan of the built app finds Rectangle only in the
   kept places, in all 33 languages. `release` runs the same scan, so a new upstream string cannot slip through.
2. **Fixed sentences and the conflict warning.** Tests: each text carries the bundle's name; a running Rectangle is
   reported, Zectangle itself is not. Done when no user-visible literal in the code names the app.
3. **Icon.** The chosen drawing as an Icon Composer file, with the menu bar images. Test: the built app holds the new
   images. Done when it looks right in Finder, in the menu bar in light and dark, and at small sizes.
4. **Repository.** Rename, description, default branch, README, then the names in `own_build.py`, the cask template,
   the tap's README and `CLAUDE.md`. Tests: the cask text and every `gh` call use the new name. Done when the old
   v2.0.6.2 download link still works and `sync` runs.
5. **Release and close.** Drop "Its windows still say Rectangle" from the caveats, release the next version, upgrade
   this Mac through Homebrew, check by hand, record the outcome, close the issue.

## Self-review

- **Text baked in at build time:** SwiftUI may look a string up by its key, so the keys must stay as they are and
  only values change. Step 1's scan and a look at the real windows cover this.
- **Grammar:** some languages inflect the name. Replacing only the stem keeps their endings, but I cannot judge every
  language.
- **The Debug app keeps saying Rectangle** in table text, since only the release build is rewritten. That also keeps
  upstream's tests passing unchanged.
- **Upstream may redraw its icon.** That merge would conflict in those files; ours is kept.
- **A new default branch** means closing words in a pushed commit on `own-build` would close issues at once. The
  commit rules already avoid them.
- **The rename changes clone addresses.** Redirects cover them until a repository named `tomlin256/Rectangle` is
  made again, so none should be.

## Not doing

- Leaving GitHub's fork network: `sync` depends on it.
- Renaming the Xcode project, scheme, modules or executable: nobody sees them, and every merge would conflict.
- Renaming the local checkout.

## Decisions

Made on 2026-12-22:

1. **Icon:** A.
2. **Learning feature:** renamed to "Auto-Zones".
3. **Repository name:** `zectangle`.

## Outcome

**Steps 1 and 2** landed together, since the build refuses an app with a fixed sentence left.

- 903 values changed, 469 gaps filled; a separate scan of the built app's tables finds Rectangle in none of them, and
  the format placeholders are as they were.
- The check runs in `build`, not only in `release`, so the gate after a `sync` catches a new upstream text. Xcode's
  own list of the text it extracts tells a sentence that has a table from one that has not.
- No table entry needed keeping: the "Rectangle" choice of shortcuts is a literal in the code.
- Vietnamese also translated the name as the shape, in one sentence.
- Added: the log window's title, and `InternetAccessPolicy.plist` is left out, since it lists upstream's connections
  and this build makes none.

**Step 3** landed. The icon is `Rectangle/AppIcon.icon`, one layer for each zone. Xcode makes the images for macOS 14
and 15 from it as well, so upstream's `AppIcon.appiconset`, which the build does not use, is left as it is.

**Step 4** landed. The repository is `tomlin256/zectangle`, with `own-build` as its default branch, and the v2.0.6.2
download answers at its old address. The caveat about the app's windows went with the other names.

**Step 5** landed: v2.0.6.3 is released, its cask is published, and this Mac was upgraded through Homebrew. It kept
its Accessibility grant.

- `sync` ran under the new name and merged four upstream commits. They brought two settings, which the settings
  editor's test found missing from its catalog; they are listed there now.
- Checked on the installed app through macOS: the Finder icon down to 16 points, the menu bar image in light and dark,
  and the looked-up text in eight languages.
- Not checked: the open windows and menus on screen, and the icon on macOS 14 and 15.
