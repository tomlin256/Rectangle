# App Intents: control Zectangle from Siri, Shortcuts and Spotlight

Closes [tomlin256/zectangle#18](https://github.com/tomlin256/zectangle/issues/18). Status: closed as not planned on 2026-12-23. Step 1 ruled this design out for a self-signed release, and a shortcut started by name was judged not worth building.

**Goal:** by voice, move a named app's window to a position and undo it, using the code the MCP server already uses.

## What decides the design

- **Sure enough to build on:** intents in the Shortcuts app. You save "Mail Left" once, then ask Siri for it by name. Step 1 confirms this by voice.
- **Doubtful:** built-in phrases with no setup. An Apple engineer is reported as saying that macOS does not offer them by voice; I could not open that thread.
- **Doubtful:** free speech ("put Mail on the left"). Apple's `@AppIntent(.tool)` needs macOS 27.3, and its docs describe it for development-signed builds. Our releases are self-signed.
- So Shortcuts is the base. Phrases and free speech are added only if step 1 shows that they work.

## Design

- **Three intents** in a new `Rectangle/Intents/`: Move Window, Undo Last Move, Set Snap Mode. The Xcode project needs no edit.
- **Move Window takes an app, not a window id**, since ids die with the window and would break saved shortcuts. It moves that app's front window; with no app given, the focused window.
- **Position** is a window action or a position of the active snap mode; an optional display goes with actions only.
- **One shared `WindowControl`** for Siri and assistants. Its queue must be shared, because two moves at once would lose the first. Undo is therefore shared too: it takes back the last move, whoever made it.
- **A switch of its own**, "Allow Siri and Shortcuts to control windows", off by default and never exported or imported.
- **No window titles** are read or shown. A List Windows intent is left out, which narrows the issue.
- If Zectangle is not running, macOS starts it in the background to run the intent.

## Steps

Steps 2 to 4 each end with the full gate (its three commands run at the same time), a checkpoint commit and a push.

1. **Trial**, on macOS 27.3.1. Build a throwaway app outside the repo, signed with the `Zectangle` certificate and renamed after its build as `own_build.py` does. Done when the plan records yes or no for: listed in Shortcuts under the new name, run by name, built-in phrase, free speech, and which window counts as focused while Siri is open. You speak the phrases.
2. **Shared control and switch.** Tests: a Siri move and an assistant move queue up, undo crosses between them, the switch is off by default, and it is absent from an exported configuration.
3. **Intents and pickers.** Tests with the stand-in environment: a named app, no app, app with no window, unknown or deleted position, display given with a position, switch off, no Accessibility permission, window that refuses the size, undo with nothing to undo, each picker's list.
4. **Packaging.** `own_build.py` stops if the intents' metadata is missing from the app or shows "Rectangle" as its name. Tests in `tools/tests/` cover both, and type names that may keep it.
5. **Try it for real.** Install; by voice, move an app's window that is not in front, then undo; run each intent in Shortcuts. Write `docs/siri.md`, update `CLAUDE.md`, record the outcome, close the issue.

## Outcome of step 1

Tried on macOS 27.3.1 with a small app that has Move Window and Undo Last Move, renamed after its build.

| Question | Result |
|---|---|
| Listed in Shortcuts | Yes. Both actions show when searching for the new name; the rename after the build does no harm. |
| Usable in Shortcuts | **No**, when signed with the `Zectangle` certificate. The app picker stays empty. |
| Run by name, built-in phrase, free speech, focused window | Not tried, since the app cannot be reached. |

**Cause:** `linkd`, which connects Siri and Shortcuts to an app, refuses an app whose signature has no Apple team
identifier: "Unable to get teamId", then "Rejecting invalid client due to requiresValidatedBundle". A copy that
differs in name, identifier and signature, signed with an Apple development certificate, was accepted at once and its
query ran. A self-signed certificate cannot carry a team identifier.

Also learned from Apple's documentation: an app with any `@AppIntent(.tool)` intent loses its built-in phrases in
Siri, and `.tool` is a developer preview for development-signed builds and internal TestFlight testers.

## Self-review

- **Renaming after the build may break the intents.** Step 1 tests exactly that. If it does, regenerate the metadata after the rename; if that fails too, I stop and come back to you.
- **The debug test app may show up in Shortcuts as a second "Rectangle".** Step 3 checks, and hides its intents if so.
- **Editing zones can break a saved shortcut**, because a zone's id is its shape. The error names the missing position; nothing moves.
- **While the switch is on, any program you run can use these intents** through Shortcuts, as with the assistant switch.
- **Upstream merges:** new files only, apart from the settings pane.

## Decided

- The Mac is updated to macOS 27.3.1 before step 1, so that free speech can be tried.

## Open

- Whether a saved shortcut run by name is good enough if step 1 rules out phrases and free speech. Assumed yes.
