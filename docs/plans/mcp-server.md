# MCP server: control Zectangle from Claude or Copilot

Closes [tomlin256/Rectangle#14](https://github.com/tomlin256/Rectangle/issues/14). Status: approved and done 2026-12-22.

**Goal:** Claude Code and GitHub Copilot can list windows and screens, and move any window, including one that is not
in front. Each move reports where the window ended up.

## Design

- **Two parts.** A small helper, `zectangle-mcp`, ships inside `Zectangle.app` and speaks MCP over stdio. It passes
  each call to the running app, which does the work because it holds the Accessibility grant.
- **Link between them:** a Unix socket in the app's Application Support folder, readable by you only, with the
  caller's user id checked. No network port.
- **Helper:** its own Swift package in `mcp/`, built by `own_build.py`, so upstream's Xcode project is untouched. It
  uses the official Swift SDK (decided), pinned to 1.0.0.
- **Moves reuse existing code:** window actions run through `ExecutionParameters` with a named window; zones go
  through `PlacementObserver.place`, as Auto-Rectangle does.
- **Read tools:** `list_screens`, `list_windows`, `list_positions` (actions, plus the active mode's zones).
- **Move tools:** `move_windows` takes one or more moves, each to an action, a position or a frame. It checks every
  move before making any, then returns each final frame or a named error. `undo_last_move` puts that batch back.
- **Mode tool:** `set_snap_mode`. Other settings, and editing zone layouts, stay out of this version.
- **Off by default**, with two switches in Settings: "Allow AI assistants to control windows" and "Include window
  titles". With titles off, windows are listed by app, id and frame.

## Steps

Each code step ends with the full gate, a checkpoint commit and a push.

1. **Plan doc.** Add `docs/plans/mcp-server.md`, link it with the issue, set the issue In progress. Done when it is
   pushed and passes the leak audit.
2. **Window control in the app** (`Rectangle/Control/`): the tools above as plain Swift, with no socket. Tests:
   unknown window, action or position; no grant; one bad move stops the batch; a window that refuses the size reports
   its real frame; undo; titles hidden when off.
3. **Socket and switches.** Tests over a real socket: a round trip, malformed and oversized requests, file
   permissions, a stale socket after a crash, and nothing listening when off.
4. **Helper.** Tests start the real binary against a stub socket: tool list, a call, app not running, switch off,
   version mismatch. The gate gains `swift test` for `mcp/`.
5. **Packaging.** `own_build.py` builds, strips and signs the helper and adds the SDK's and its dependencies'
   licences. Tests: helper present, signed, licences included, no checkout paths in it.
6. **Try it for real.** Install, set up Claude Code and Copilot, and have each move a window that is behind another.
   Write the setup in `docs/mcp.md`, update `CLAUDE.md`, record the outcome and close the issue.

## Self-review

- **Any program you run could use it while it is on.** Checking the caller's signature would not help, since any
  program can start the helper. The limits are the off switch and tools that only move windows.
- **Window titles go to the assistant's model provider** when that switch is on, hence off by default.
- **The SDK needs macOS 15**, while the cask allows 14: on 14 the app works and the helper does not. The SDK's 1.0.0
  is also only six days old. Accepted: the pin keeps updates deliberate, and `docs/mcp.md` states the macOS 15
  requirement.
- **Not yet checked:** windows on other Spaces may be missing from the list, and moves are animated, so results must
  wait for the window to settle. Step 2 measures both before the tools are fixed.
- **Overlap:** the rebrand (tomlin256/Rectangle#13) may touch the same settings text and packaging code.
  tomlin256/Rectangle#7 can reuse step 2.

## Decided

- Titles are off by default. Off is more private, but two windows of one app are harder to tell apart.

## Outcome

Done 2026-12-22, all six steps. The setup is in `docs/mcp.md`.

- **Tried for real:** with the installed app, Claude Code 2.1.355 and Copilot CLI 1.0.128 each listed the windows and
  moved a TextEdit window that was not in front; the frames they reported matched a separate listing. Copilot in
  VS Code was not tried.
- **Measured:** listing 13 windows took 92 ms and a move 0.15 to 0.4 s, settling included. Every window on screen was
  listed. With the switch off there was no socket, and the helper said that control is off.
- **The Accessibility grant** was kept when the installed release was replaced by the new build, since both are signed
  with the same certificate.

Changed from the plan:

- **Order of measuring.** The grant belongs to the installed app, so the measurements planned for step 2 were made in
  step 6, through the finished tools.
- **Two defects found in step 6 and fixed there, with tests.** A frame or an undo that took a window to a taller
  display left it short, because macOS holds its size to that of the display it leaves: the frame is now set again.
  Position names said "display 1" for the display the tools number 0: a name no longer carries the display.
- **Repeats do not cycle.** The same action asked for twice gives the same place, and the frame `restore` returns to
  stays the one the user gave the window.
- **Neither switch is exported or imported** with a configuration file.
- **The release check** also refuses an app that holds the checkout's path.

Not measured: windows on another Space, since each display of the test Mac had one Space, so the tool says that they
may be missing; and moves with the experimental animations on, which are waited for but were only tested with
stand-ins.
