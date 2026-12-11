import AppKit
import FramesCore

/// Lets something dragged on a board be dropped on a note in another area: on selected words it
/// links them, elsewhere in the text it writes the element's name as a link.
@MainActor
final class NoteDropTargets {
    static let shared = NoteDropTargets()

    private final class Box { weak var coordinator: NoteEditor.Coordinator?; init(_ c: NoteEditor.Coordinator) { coordinator = c } }
    private var boxes: [Box] = []
    private weak var hovered: NoteEditor.Coordinator?

    func register(_ coordinator: NoteEditor.Coordinator) {
        boxes.removeAll { $0.coordinator == nil || $0.coordinator === coordinator }
        boxes.append(Box(coordinator))
    }

    /// Where a drop at the pointer would go: the note under it, and the words it would link
    /// (its selection when the pointer is over that, else the insertion point under the pointer).
    private func target(at screenPoint: NSPoint) -> (NoteEditor.Coordinator, NSRange)? {
        for box in boxes {
            guard let c = box.coordinator, let textView = c.textView, let window = textView.window, window.isVisible,
                  let scroll = textView.enclosingScrollView else { continue }
            let inWindow = window.convertPoint(fromScreen: screenPoint)
            let inScroll = scroll.convert(inWindow, from: nil)
            guard scroll.bounds.contains(inScroll) else { continue }
            let selection = textView.selectedRange()
            if selection.length > 0 { return (c, selection) }
            let point = textView.convert(inWindow, from: nil)
            return (c, NSRange(location: c.dropLocation(at: point), length: 0))
        }
        return nil
    }

    /// Follows a drag: says whether it is over a note, and shows there what a drop would do,
    /// the words it would link lit up or the link written in faded, pushing the text aside.
    @discardableResult func hover(at screenPoint: NSPoint, link: (NoteLink, String)?) -> Bool {
        guard let (c, range) = target(at: screenPoint) else { end(); return false }
        if hovered !== c { hovered?.clearPreview() }
        hovered = c
        if let (link, title) = link { c.preview(link, title: title, in: range) }
        return true
    }

    func end() {
        hovered?.clearPreview()
        hovered = nil
    }

    /// Drops at the pointer. True when a note took it. With a picture, a menu asks whether the
    /// note gets a link to the element or the picture itself.
    func drop(_ link: NoteLink, title: String, image: AssetRef? = nil, at screenPoint: NSPoint) -> Bool {
        guard let (c, range) = target(at: screenPoint) else { end(); return false }
        guard let image, let textView = c.textView else {
            end()
            place(c, range) { $0.insertLink(link, title: title, in: range) }
            return true
        }
        // The preview stays while the menu is open, so it is clear where the drop goes.
        let menu = NSMenu()
        menu.autoenablesItems = false
        var choice: ((NoteEditor.Coordinator) -> Void)?
        menu.addItem(ClosureItem(String(localized: "Insert a Link"), symbol: "link") { choice = { $0.insertLink(link, title: title, in: range) } })
        menu.addItem(ClosureItem(String(localized: image.isVideo ? "Insert the Video’s Picture" : "Insert the Picture"), symbol: "photo") {
            choice = { $0.insertImage(image, caption: title, in: range) }
        })
        let point = textView.convert(textView.window?.convertPoint(fromScreen: screenPoint) ?? .zero, from: nil)
        DispatchQueue.main.async {
            menu.popUp(positioning: nil, at: point, in: textView)
            self.end()
            if let choice { self.place(c, range, choice) }
        }
        return true
    }

    private func place(_ c: NoteEditor.Coordinator, _ range: NSRange, _ change: (NoteEditor.Coordinator) -> Void) {
        change(c)
        if let textView = c.textView {
            textView.window?.makeFirstResponder(textView)
            if range.length > 0 { textView.showFindIndicator(for: range) }
        }
    }
}
