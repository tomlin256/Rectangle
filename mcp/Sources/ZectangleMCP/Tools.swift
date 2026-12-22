/// Tools.swift

import MCP

/// The tools as an assistant is told of them. `ControlRequestHandler.Tool` in the app has the same names,
/// and a test there compares the two lists.
public enum Tools {
    public static let instructions = """
        Zectangle is a window manager. Call list_windows for window ids, and list_positions or list_screens for \
        where windows can go, then move_windows. Every frame is in points, measured from the top left corner of \
        the main display with y growing downward, so a display to its left or above it has negative coordinates. \
        Displays are numbered from 0, left to right. Ids are good until the window closes. Put all the moves of \
        one layout in one move_windows call, so that undo_last_move can take them all back.
        """

    private static let none: Value = ["type": "object", "properties": [:], "additionalProperties": false]

    private static let number: Value = ["type": "number"]

    public static let all: [Tool] = [
        Tool(name: "list_screens",
             description: "Lists the displays with their numbers and frames. usable_frame leaves out the menu bar and the Dock.",
             inputSchema: none, title: "List displays", annotations: [.readOnly, .closedWorld]),
        Tool(name: "list_windows",
             description: "Lists the open windows, front to back, with their ids, applications and frames. Titles are left out when titles_hidden is true: the user has not allowed them. Windows on other Spaces may be missing.",
             inputSchema: none, title: "List windows", annotations: [.readOnly, .closedWorld]),
        Tool(name: "list_positions",
             description: "Lists where move_windows can put a window: the positions of the active snap mode with their ids and frames, and the names of the window actions. It also gives the snap modes there are.",
             inputSchema: none, title: "List positions", annotations: [.readOnly, .closedWorld]),
        Tool(name: "move_windows",
             description: "Moves one or more windows, none of which has to be in front. Each move names a window and exactly one of action, position and frame. All moves are checked first: if one is wrong, nothing moves. The result gives each window's real final frame, with status placed, adjusted (the window took another frame, as when it has a minimum size) or failed with an error.",
             inputSchema: [
                 "type": "object",
                 "properties": [
                     "moves": [
                         "type": "array", "minItems": 1, "maxItems": 50,
                         "items": [
                             "type": "object",
                             "properties": [
                                 "window_id": ["type": "integer", "description": "From list_windows."],
                                 "action": ["type": "string", "description": "A name from actions in list_positions, such as leftHalf, maximize or nextDisplay."],
                                 "position": ["type": "string", "description": "An id from positions in list_positions."],
                                 "frame": [
                                     "type": "object", "description": "In points from the top left corner of the main display.",
                                     "properties": ["x": number, "y": number, "width": number, "height": number],
                                     "required": ["x", "y", "width", "height"], "additionalProperties": false,
                                 ],
                                 "display": ["type": "integer", "description": "With action only: the number of the display to place the window on. Without it, the display the window is on."],
                             ],
                             "required": ["window_id"], "additionalProperties": false,
                         ],
                     ]
                 ],
                 "required": ["moves"], "additionalProperties": false,
             ],
             title: "Move windows", annotations: [.readOnly(false), .nonDestructive, .closedWorld]),
        Tool(name: "undo_last_move",
             description: "Puts the windows of the last move_windows call back where they were before it. It works once for each call.",
             inputSchema: none, title: "Undo the last move", annotations: [.readOnly(false), .nonDestructive, .closedWorld]),
        Tool(name: "set_snap_mode",
             description: "Chooses the snap mode, which decides where dragged windows snap and which positions list_positions gives. It changes the user's setting, so do it only when asked.",
             inputSchema: [
                 "type": "object",
                 "properties": ["snap_mode": ["type": "string", "description": "An id from snap_modes in list_positions."]],
                 "required": ["snap_mode"], "additionalProperties": false,
             ],
             title: "Set the snap mode", annotations: [.readOnly(false), .nonDestructive, .idempotent, .closedWorld]),
    ]
}
