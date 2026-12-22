<img src="/docs/icon.png" width="96" alt="Zectangle's icon: a Z made of three window zones">

# Zectangle

Zectangle is a window manager for macOS: it moves and resizes windows with keyboard shortcuts and by dragging them to
snap areas or to zones you draw.

It is a fork of [Rectangle](https://github.com/rxhanson/Rectangle) by Ryan Hanson, which is based on Spectacle by Eric
Czarny. It is not affiliated with or supported by either. Upstream's changes are merged in as they come, so everything
in [Rectangle's README](/README.md) about shortcuts, snap areas and tiling holds here too.

## What it adds to Rectangle

- **Zones.** A second snap mode, with zones of your own for each display instead of the fixed snap areas. Choose it and
  edit the zones with the mouse in Settings > Snap Areas. Hold Shift as you drag to see the zones and snap to one;
  a plain drag leaves the window where you drop it. The settings can change the key, or swap the two.
- **Peek.** Hold Control and Option to see where windows can snap.
- **Auto-Zones.** In the Zones mode, learns where each app's windows come to rest. It only learns, unless you set it to
  offer the learned position (Ask) or to put new windows there (Always). What it learns stays on your Mac.
- **Control by AI assistants.** An MCP server lets an assistant list and move your windows. It is off until you
  [turn it on](/docs/mcp.md).
- **Corners below the menu bar.** A window released just below the menu bar in a top corner snaps to that corner.
- **A settings editor.** Every setting in one table, including those that have no switch.

## Install

On an Apple Silicon Mac with macOS 14 or later (it is tested on macOS 27 only):

```sh
brew install --cask tomlin256/tap/zectangle
```

or take the archive from the [releases](https://github.com/tomlin256/zectangle/releases).

Zectangle is self-signed, not notarized, so macOS blocks its first open. Try to open it once, then allow it under Open
Anyway in System Settings > Privacy & Security, and give it the Accessibility permission it asks for.

Do not run it at the same time as Rectangle: both would move your windows. It has no automatic updates;
`brew upgrade --cask zectangle` brings the next version.

## Build it yourself

`tools/own_build.py` builds, signs and installs the app. [CLAUDE.md](/CLAUDE.md) describes the build, the tests and
the branches: `own-build` is this fork's work, and `main` mirrors Rectangle's.

## Problems

Report a problem with Zectangle [here](https://github.com/tomlin256/zectangle/issues), not to Rectangle.

## Licence

[MIT](/LICENSE), as Rectangle.
