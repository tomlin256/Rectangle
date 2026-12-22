/// ControlTypes.swift

import Cocoa

/// Why a request could not be carried out, or one of its moves was not made.
struct ControlError: Error, Codable, Equatable {
    /// A fixed word a program can test for.
    let code: String
    /// What went wrong and what to do about it, for a person or a language model.
    let message: String

    static let noAccessibility = ControlError(code: "no_accessibility", message: "Zectangle does not have the Accessibility permission. Turn it on for Zectangle in System Settings > Privacy & Security.")
    static let nothingToUndo = ControlError(code: "nothing_to_undo", message: "There is no batch of moves to undo. Only the last one can be undone, once.")
    static let windowGone = ControlError(code: "window_gone", message: "The window has closed or no longer answers.")
    static let notApplied = ControlError(code: "not_applied", message: "The action has no effect on this window here, or another window action replaced it.")
    static let interrupted = ControlError(code: "interrupted", message: "The move was interrupted, as by a click, a drag or a change of Space.")
    static let timedOut = ControlError(code: "timed_out", message: "The window did not finish moving in time.")

    static func invalidArguments(_ message: String) -> ControlError {
        ControlError(code: "invalid_arguments", message: message)
    }
}

/// A rectangle in points whose origin is the top left corner of the main display, with y growing downward.
/// These are the coordinates of `AccessibilityElement.frame`.
struct ControlFrame: Codable, Equatable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    init(_ rect: CGRect) {
        x = rect.minX
        y = rect.minY
        width = rect.width
        height = rect.height
    }

    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

/// A display as the tools see it, in AppKit screen coordinates.
struct ControlScreen {
    let screen: NSScreen
    let name: String
    let frame: CGRect
    let usableFrame: CGRect
    let isMain: Bool

    /// The connected displays from left to right: a display's place here is its number in every tool, and
    /// the number before the slash in a position's id.
    static func current() -> [ControlScreen] {
        DisplayArrangement.ordered(NSScreen.screens, frame: \.frame).map {
            ControlScreen(screen: $0, name: $0.localizedName, frame: $0.frame, usableFrame: $0.adjustedVisibleFrame(),
                          isMain: $0 == NSScreen.screens.first)
        }
    }
}

/// A window as the tools see it. `frame` is in the coordinates of `AccessibilityElement.frame`.
struct ControlWindow {
    let id: CGWindowID
    let element: AccessibilityElement
    let app: String
    let bundleId: String?
    /// Nil when titles are not asked for, so that they are never even read.
    let title: String?
    let frame: CGRect
    var isFocused = false
    var isMinimized = false
    var isFullScreen = false
    var isResizable = true
}

/// Finds the ordinary windows of the running applications.
enum ControlWindowList {
    /// Cap on each Accessibility read, which runs on the main thread.
    static let probeTimeout: Float = 0.25

    /// The ordinary windows of every application but this one: those of the applications that have a window
    /// on screen first, front to back, then the rest. An application that does not answer is left out.
    static func current(includeTitles: Bool) -> [ControlWindow] {
        let applications = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated && $0.processIdentifier != getpid() }
        let byPid = Dictionary(applications.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        let onScreen = WindowUtil.getWindowList(forceRefresh: true).filter { $0.level == 0 }
        let pids = (onScreen.map(\.pid) + applications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
            .uniqueMap { $0 }
        let focusedId = AccessibilityElement.getFocusedWindowElement()?.windowId
        let stacking = Dictionary(onScreen.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })

        let windows = pids.flatMap { pid -> [ControlWindow] in
            guard let application = byPid[pid] else { return [] }
            let element = AccessibilityElement(pid)
            element.setMessagingTimeout(probeTimeout)
            return (element.windowElements ?? []).compactMap {
                read($0, of: application, includeTitle: includeTitles, focusedId: focusedId)
            }
        }
        return windows.enumerated().sorted {
            (stacking[$0.element.id] ?? .max, $0.offset) < (stacking[$1.element.id] ?? .max, $1.offset)
        }.map(\.element)
    }

    private static func read(_ window: AccessibilityElement, of application: NSRunningApplication, includeTitle: Bool,
                             focusedId: CGWindowID?) -> ControlWindow? {
        window.setMessagingTimeout(probeTimeout)
        defer { window.setMessagingTimeout(0) }
        guard window.isStandardWindow == true, let id = window.getWindowId() else { return nil }
        let frame = window.frame
        guard !frame.isNull else { return nil }
        return ControlWindow(id: id, element: window, app: application.localizedName ?? application.bundleIdentifier ?? "",
                             bundleId: application.bundleIdentifier, title: includeTitle ? window.title : nil, frame: frame,
                             isFocused: id == focusedId, isMinimized: window.isMinimized == true,
                             isFullScreen: window.isFullScreen == true, isResizable: window.isResizable())
    }
}
