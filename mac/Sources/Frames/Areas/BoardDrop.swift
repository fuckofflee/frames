import SwiftUI
import AppKit
import FramesCore

/// Elements dragged out of a board, on their way to another area.
struct BoardDragPayload {
    let from: SectionAddress
    let ids: Set<UUID>
    /// Some of them are pictures or videos, which is all a storyboard takes.
    let hasMedia: Bool
}

/// Lets elements dragged on a board be dropped on another board shown in another area
/// (moodboard, storyboard, mind map, typography): they are copied there, where they are let go.
@MainActor
final class BoardDropTargets {
    static let shared = BoardDropTargets()

    private final class Box { weak var anchor: BoardDropAnchor.Anchor?; init(_ a: BoardDropAnchor.Anchor) { anchor = a } }
    private var boxes: [Box] = []
    private weak var hovered: BoardDropAnchor.Anchor?

    fileprivate func register(_ anchor: BoardDropAnchor.Anchor) {
        boxes.removeAll { $0.anchor == nil || $0.anchor === anchor }
        boxes.append(Box(anchor))
    }

    /// The board under the pointer, other than the one the elements come from, and the point in it.
    private func target(at screenPoint: NSPoint, _ payload: BoardDragPayload) -> (BoardDropAnchor.Anchor, CGPoint)? {
        for box in boxes {
            guard let anchor = box.anchor, anchor.section != payload.from.section, anchor.accepts(payload),
                  let window = anchor.window, window.isVisible else { continue }
            let local = anchor.convert(window.convertPoint(fromScreen: screenPoint), from: nil)
            if anchor.visibleRect.contains(local) { return (anchor, local) }
        }
        return nil
    }

    /// Follows a drag: true when it is over another board, which then shows where it would land.
    @discardableResult func hover(at screenPoint: NSPoint, _ payload: BoardDragPayload) -> Bool {
        guard let (anchor, point) = target(at: screenPoint, payload) else { end(); return false }
        if hovered !== anchor { hovered?.hover(nil) }
        hovered = anchor
        anchor.hover(point)
        return true
    }

    func end() {
        hovered?.hover(nil)
        hovered = nil
    }

    /// Copies the elements to the board under the pointer. True when one took them.
    func drop(_ payload: BoardDragPayload, at screenPoint: NSPoint) -> Bool {
        guard let (anchor, point) = target(at: screenPoint, payload) else { end(); return false }
        end()
        anchor.drop(payload, point)
        return true
    }
}

/// Put behind a board: makes it a place elements from other boards can be dropped on.
/// Points are in the view's own coordinates, top left at zero.
struct BoardDropAnchor: NSViewRepresentable {
    let section: UUID
    var accepts: (BoardDragPayload) -> Bool = { _ in true }
    /// Where a drop would land now; nil when the drag has left.
    let hover: (CGPoint?) -> Void
    let drop: (BoardDragPayload, CGPoint) -> Void

    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        update(view)
        BoardDropTargets.shared.register(view)
        return view
    }

    func updateNSView(_ view: Anchor, context: Context) { update(view) }

    private func update(_ view: Anchor) {
        view.section = section
        view.accepts = accepts
        view.hover = hover
        view.drop = drop
    }

    final class Anchor: NSView {
        var section = UUID()
        var accepts: (BoardDragPayload) -> Bool = { _ in true }
        var hover: (CGPoint?) -> Void = { _ in }
        var drop: (BoardDragPayload, CGPoint) -> Void = { _, _ in }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
