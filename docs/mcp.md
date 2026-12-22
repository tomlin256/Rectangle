# Control Zectangle from an AI assistant

Zectangle has an [MCP](https://modelcontextprotocol.io) server, so that Claude Code, GitHub Copilot and other
assistants can list your windows and move them, including windows that are not in front.

It needs macOS 15 or later. On macOS 14 the app works and this part does not.

## Turn it on

In Zectangle's settings, under App Settings:

- **Allow AI assistants to control windows** is off by default. While it is off, nothing listens.
- **Include window titles** is off by default. Without titles, windows are listed by application, id and frame.

While the first switch is on, any program you run can list and move your windows. Other users of the Mac cannot, and
no network port is opened. What an assistant lists goes to the company that runs its model, and a title can show a
document's name or a message's subject. Neither switch is part of an exported configuration.

## Set up the assistant

The server is a program inside the app, which the assistant starts itself:

    /Applications/Zectangle.app/Contents/Helpers/zectangle-mcp

**Claude Code**

    claude mcp add --scope user zectangle -- /Applications/Zectangle.app/Contents/Helpers/zectangle-mcp

**GitHub Copilot CLI**

    copilot mcp add zectangle -- /Applications/Zectangle.app/Contents/Helpers/zectangle-mcp

**GitHub Copilot in VS Code**

    code --add-mcp '{"name":"zectangle","command":"/Applications/Zectangle.app/Contents/Helpers/zectangle-mcp"}'

Another assistant takes the same path as the command of a local (stdio) server, with no arguments.

Then ask for something like "put Mail on the left half of the second display and the terminal beside it".

## Tools

| Tool | What it does |
|---|---|
| `list_screens` | The displays, numbered from 0, left to right |
| `list_windows` | The open windows, front to back, with their ids. Windows on other Spaces may be missing |
| `list_positions` | The active snap mode's positions, the window actions and the snap modes |
| `move_windows` | Moves up to 50 windows, each to an action, a position or a frame |
| `undo_last_move` | Puts the windows of the last `move_windows` call back, once |
| `set_snap_mode` | Changes the snap mode setting |

Frames are in points from the top left corner of the main display, with y growing downward.

`move_windows` checks every move before it makes any: if one is wrong, nothing moves and the error names it. Each
result has the window's real final frame and a status: `placed`, `adjusted` (the window took another frame, as when
it has a minimum size) or `failed`, with an error.

## When it does not work

| Error | What to do |
|---|---|
| `app_not_running` | Open Zectangle |
| `control_off` | Turn on the switch above; if it is on, its section in the settings says what is wrong |
| `no_accessibility` | Give Zectangle the Accessibility permission in System Settings > Privacy & Security |
| `version_mismatch` | Restart the assistant: it still runs the server of an earlier Zectangle |
