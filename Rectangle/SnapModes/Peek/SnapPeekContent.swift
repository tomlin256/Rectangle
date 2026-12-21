/// SnapPeekContent.swift

import Cocoa

/// What the peek draws on one display: the snap positions of a snap mode.
struct SnapPeekContent: Equatable {
    struct Area: Equatable {
        enum Kind: Equatable {
            /// A place a window can fill, drawn as an outlined panel.
            case zone
            /// The strip of a screen edge that a drag snaps from, drawn solid.
            case band
            /// Where a window lands from the band the cursor is nearest, drawn as an outline.
            case landing
            /// A name and picture on a dark plate, with no place of its own to mark.
            case label
        }

        /// In AppKit screen coordinates.
        var frame: CGRect
        var kind: Kind
        var title: String?
        var detail: String?
        var image: NSImage?

        init(frame: CGRect, kind: Kind, title: String? = nil, detail: String? = nil, image: NSImage? = nil) {
            self.frame = frame
            self.kind = kind
            self.title = title
            self.detail = detail
            self.image = image
        }
    }

    var areas: [Area]

    init(areas: [Area] = []) {
        self.areas = areas
    }

    /// A size as the peek writes it: whole points, width first.
    static func sizeText(_ size: CGSize) -> String {
        "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
    }
}

/// Shows peek content on displays. `SnapPeekPresenter` is the one that draws; tests use their own.
protocol SnapPeekPresenting: AnyObject {
    /// When set, the next `show` also offers an Edit button with this title, which runs the action.
    var edit: (title: String, action: () -> Void)? { get set }

    /// Shows `contents`, each on its screen, and clears every other screen.
    func show(_ contents: [(screen: NSScreen, content: SnapPeekContent)])
    func hide()
}
