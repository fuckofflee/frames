import SwiftUI
import AppKit
import FramesCore

/// One entry of the link menu: a board element, a section or a note to point a piece of text at.
struct LinkChoice {
    var title: String
    var symbol: String
    var link: NoteLink?
    var children: [LinkChoice] = []
    var isHeader = false
}

/// Writes Markdown and shows it styled as it is typed, the way Bear does: marks stay in the text,
/// faded, so nothing is hidden. Links to the board are shown as their words only and kept as
/// `[words](frames://…)` in the note.
struct NoteEditor: NSViewRepresentable {
    let noteID: UUID
    let text: String
    let accent: Color
    var focusOnLoad = false
    /// Called with the note's Markdown after each change.
    let onChange: (String) -> Void
    /// A link was clicked.
    let onOpen: (URL) -> Void
    /// Says where a link leads, or nil when that is gone.
    let describe: (NoteLink) -> NoteLinkTarget?
    /// What the link menu offers, built when it opens.
    let linkChoices: () -> [LinkChoice]
    var controller: NoteEditorController?
    /// What a dragged string such as "section:<id>" links to, and the words to write for it.
    var resolveDrop: ((String) -> (NoteLink, String)?)?
    /// A picture from the library, small enough to show in the note.
    var thumbnail: (AssetRef) -> NSImage? = { _ in nil }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = NoteTextView(usingTextLayoutManager: false)
        textView.isRichText = true
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.importsGraphics = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        textView.delegate = context.coordinator
        textView.setValue(NSAttributedString(string: String(localized: "Start writing… Type / for blocks, ⌘K to link, or drop anything from a board."), attributes: [
            .font: NSFont.systemFont(ofSize: NoteStyler.baseSize), .foregroundColor: NSColor.placeholderTextColor,
        ]), forKey: "placeholderAttributedString")

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = textView
        context.coordinator.textView = textView
        textView.coordinator = context.coordinator
        NoteDropTargets.shared.register(context.coordinator)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self
        controller?.coordinator = c
        guard let textView = c.textView else { return }
        let changedNote = c.noteID != noteID
        if changedNote || c.lastText != text {
            let selection = changedNote ? NSRange(location: 0, length: 0) : textView.selectedRange()
            c.load(text)
            c.noteID = noteID
            let length = (textView.string as NSString).length
            textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
            // Undo steps of another note, or of text replaced from outside, no longer apply.
            c.undo.removeAllActions()
            if changedNote {
                textView.scroll(.zero)
                if focusOnLoad {
                    DispatchQueue.main.async {
                        textView.window?.makeFirstResponder(textView)
                        textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
                    }
                }
            }
        } else {
            c.restyle()
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteEditor?
        weak var textView: NoteTextView?
        var noteID: UUID?
        /// The Markdown last loaded or sent, to tell outside changes (undo, another area) from ours.
        var lastText: String?
        /// The note's own undo history, apart from the window's.
        let undo = UndoManager()

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func load(_ markdown: String) {
            guard let textView, let storage = textView.textStorage else { return }
            // The text is replaced, preview and all.
            ghost = nil
            highlighted = nil
            storage.setAttributedString(NoteStyler.attributed(markdown, thumbnail: parent?.thumbnail ?? { _ in nil }))
            lastText = markdown
            restyle()
        }

        func restyle() {
            // Leave text being composed (an accent typed with a dead key) alone.
            guard let textView, !textView.hasMarkedText(), let storage = textView.textStorage, let parent else { return }
            NoteStyler.style(storage, accent: NSColor(parent.accent), describe: parent.describe, reveal: caretLines())
            if let ghost { storage.addAttributes(ghostAttributes, range: ghost) }
            textView.typingAttributes = NoteStyler.baseAttributes
        }

        /// The lines the caret or selection is on, where marks show. None when the note isn't being edited.
        private var shownLines: [NSRange] = []
        private func caretLines() -> [NSRange] {
            guard let textView, textView.window?.firstResponder === textView else { shownLines = []; return [] }
            let ns = textView.string as NSString
            shownLines = textView.selectedRanges.map { value in
                let range = value.rangeValue
                return ns.lineRange(for: NSRange(location: min(range.location, ns.length), length: min(range.length, ns.length - min(range.location, ns.length))))
            }
            return shownLines
        }

        /// Moving to another line shows its marks and hides the ones left behind.
        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView, !textView.hasMarkedText() else { return }
            let before = shownLines
            let ns = textView.string as NSString
            let now = textView.selectedRanges.map { value in
                let range = value.rangeValue
                return ns.lineRange(for: NSRange(location: min(range.location, ns.length), length: min(range.length, ns.length - min(range.location, ns.length))))
            }
            guard now != before else { return }
            DispatchQueue.main.async { [weak self] in self?.restyle() }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView, !textView.hasMarkedText(), let storage = textView.textStorage else { return }
            restyle()
            let markdown = NoteStyler.markdown(from: storage)
            guard markdown != lastText else { return }
            lastText = markdown
            parent?.onChange(markdown)
        }

        func textView(_ textView: NSTextView, shouldChangeTypingAttributes old: [String: Any],
                      toAttributes new: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
            // Typing after a link must not make the link longer.
            var attributes = new
            attributes[.link] = nil
            attributes[.attachment] = nil
            attributes[NoteStyler.imageKey] = nil
            attributes[.toolTip] = nil
            attributes[.underlineStyle] = nil
            attributes[.strikethroughStyle] = nil
            attributes[.foregroundColor] = NSColor.labelColor
            return attributes
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:))
            guard let url else { return false }
            parent?.onOpen(url)
            return true
        }

        // MARK: Link menu

        func showLinkMenu() {
            guard let textView, let parent else { return }
            let menu = NSMenu()
            let range = textView.selectedRange()
            if range.length > 0, textView.textStorage?.attribute(.link, at: range.location, effectiveRange: nil) as? URL != nil {
                menu.addItem(ClosureItem(String(localized: "Remove Link"), symbol: "link.badge.plus") { [weak self] in
                    self?.applyLink(nil, to: range)
                })
                menu.addItem(.separator())
            }
            for choice in parent.linkChoices() { menu.addItem(item(for: choice, range: range)) }
            textView.popUp(menu, at: range)
        }

        private func item(for choice: LinkChoice, range: NSRange) -> NSMenuItem {
            if choice.isHeader && choice.title.isEmpty { return .separator() }
            if choice.isHeader {
                if #available(macOS 14, *) { return NSMenuItem.sectionHeader(title: choice.title) }
                let item = NSMenuItem(title: choice.title, action: nil, keyEquivalent: "")
                item.isEnabled = false
                return item
            }
            let item: NSMenuItem
            if let link = choice.link {
                item = ClosureItem(choice.title, symbol: choice.symbol) { [weak self] in self?.insertLink(link, title: choice.title, in: range) }
            } else {
                item = NSMenuItem(title: choice.title, action: nil, keyEquivalent: "")
                item.image = NSImage(systemSymbolName: choice.symbol, accessibilityDescription: nil)
                item.isEnabled = !choice.children.isEmpty
            }
            if !choice.children.isEmpty {
                let sub = NSMenu()
                for child in choice.children { sub.addItem(self.item(for: child, range: range)) }
                item.submenu = sub
            }
            return item
        }

        /// Links the selected words, or writes the target's name as a link when nothing is selected.
        func insertLink(_ link: NoteLink, title: String, in range: NSRange) {
            guard let textView else { return }
            if range.length > 0 {
                applyLink(link.url, to: range)
            } else {
                let text = linkText(link, title: title, at: range.location)
                guard textView.shouldChangeText(in: range, replacementString: text.string) else { return }
                textView.textStorage?.replaceCharacters(in: range, with: text)
                textView.didChangeText()
                textView.setSelectedRange(NSRange(location: range.location + text.length, length: 0))
            }
        }

        /// Puts a picture from the library on its own line at `range`.
        func insertImage(_ asset: AssetRef, caption: String, in range: NSRange) {
            guard let textView, let parent else { return }
            let markdown = NoteMarkup.image(asset, caption: caption)
            guard let found = NoteMarkup.images(in: markdown).first else { return }
            let string = textView.string as NSString
            let at = range.location + range.length
            let before = at == 0 || string.character(at: at - 1) == 0x0A ? "" : "\n"
            let after = at < string.length && string.character(at: at) == 0x0A ? "" : "\n"
            let text = NSMutableAttributedString(string: before, attributes: NoteStyler.baseAttributes)
            text.append(NoteStyler.imageText(found, markdown: markdown, thumbnail: parent.thumbnail))
            text.append(NSAttributedString(string: after, attributes: NoteStyler.baseAttributes))
            let target = NSRange(location: at, length: 0)
            guard textView.shouldChangeText(in: target, replacementString: text.string) else { return }
            textView.textStorage?.replaceCharacters(in: target, with: text)
            textView.didChangeText()
            textView.setSelectedRange(NSRange(location: at + text.length, length: 0))
        }

        /// The target's name as a link, kept apart from the words around `location` by a space outside the link.
        private func linkText(_ link: NoteLink, title: String, at location: Int) -> NSMutableAttributedString {
            let words = title.isEmpty ? String(localized: "link") : title
            let string = (textView?.string ?? "") as NSString
            let isSpace = { (i: Int) -> Bool in
                guard i >= 0, i < string.length, let scalar = UnicodeScalar(string.character(at: i)) else { return true }
                return CharacterSet.whitespacesAndNewlines.contains(scalar)
            }
            let before = isSpace(location - 1) ? "" : " "
            let after = isSpace(location) || (location < string.length
                && CharacterSet.punctuationCharacters.contains(UnicodeScalar(string.character(at: location)) ?? " ")) ? "" : " "
            let text = NSMutableAttributedString(string: before + words + after, attributes: NoteStyler.baseAttributes)
            text.addAttribute(.link, value: link.url, range: NSRange(location: (before as NSString).length, length: (words as NSString).length))
            return text
        }

        // MARK: Drop preview

        /// The faded link shown where a dragged element would land, pushing the text aside. It is
        /// in the text only while the drag hovers: not saved, not undoable.
        private(set) var ghost: NSRange?
        private var ghostKey: String?
        private var savedSelection: NSRange?
        /// Selected words a drop would link, lit up while the drag hovers.
        private var highlighted: NSRange?

        private var ghostAttributes: [NSAttributedString.Key: Any] {
            let accent = NSColor(parent?.accent ?? .accentColor)
            return [.foregroundColor: accent.withAlphaComponent(0.5),
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .underlineColor: accent.withAlphaComponent(0.35)]
        }

        /// Where a drop at `point` (in the text view) would land, as if the preview were not there.
        func dropLocation(at point: NSPoint) -> Int {
            guard let textView else { return 0 }
            let index = textView.characterIndexForInsertion(at: point)
            guard let ghost else { return index }
            if index < ghost.location { return index }
            if index <= NSMaxRange(ghost) { return ghost.location }
            return index - ghost.length
        }

        /// Shows what a drop would do: the selected words lit up, or the link written in faded.
        func preview(_ link: NoteLink, title: String, in range: NSRange) {
            guard let textView, let storage = textView.textStorage, let layout = textView.layoutManager else { return }
            if range.length > 0 {
                guard highlighted != range else { return }
                clearPreview()
                let accent = NSColor(parent?.accent ?? .accentColor)
                layout.addTemporaryAttributes([.backgroundColor: accent.withAlphaComponent(0.22),
                                               .underlineStyle: NSUnderlineStyle.single.rawValue], forCharacterRange: range)
                highlighted = range
                return
            }
            let key = "\(range.location)|\(title)"
            guard ghostKey != key else { return }
            clearPreview()
            savedSelection = textView.selectedRange()
            let text = linkText(link, title: title, at: range.location)
            text.removeAttribute(.link, range: NSRange(location: 0, length: text.length))
            text.addAttributes(ghostAttributes, range: NSRange(location: 0, length: text.length))
            storage.replaceCharacters(in: range, with: text)
            ghost = NSRange(location: range.location, length: text.length)
            ghostKey = key
        }

        /// Takes the preview away, leaving the note as it was.
        func clearPreview() {
            guard let textView else { return }
            if let highlighted, let layout = textView.layoutManager {
                let length = (textView.string as NSString).length
                let range = NSIntersectionRange(highlighted, NSRange(location: 0, length: length))
                layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
                layout.removeTemporaryAttribute(.underlineStyle, forCharacterRange: range)
            }
            highlighted = nil
            if let ghost, let storage = textView.textStorage, NSMaxRange(ghost) <= storage.length {
                storage.replaceCharacters(in: ghost, with: "")
                if let savedSelection, NSMaxRange(savedSelection) <= storage.length { textView.setSelectedRange(savedSelection) }
            }
            ghost = nil
            ghostKey = nil
            savedSelection = nil
        }

        func applyLink(_ url: URL?, to range: NSRange) {
            guard let textView, let storage = textView.textStorage, range.length > 0,
                  textView.shouldChangeText(in: range, replacementString: nil) else { return }
            storage.beginEditing()
            if let url { storage.addAttribute(.link, value: url, range: range) } else { storage.removeAttribute(.link, range: range) }
            storage.endEditing()
            textView.didChangeText()
        }

        // MARK: Blocks

        /// The "/" menu, as in Notion: turns the line into a heading, a list, a quote…
        func showBlockMenu() {
            guard let textView else { return }
            let slash = textView.selectedRange().location - 1
            guard slash >= 0 else { return }
            let menu = NSMenu()
            let blocks: [(String, String, String)] = [
                (String(localized: "Heading 1"), "textformat.size.larger", "# "),
                (String(localized: "Heading 2"), "textformat.size", "## "),
                (String(localized: "Heading 3"), "textformat.size.smaller", "### "),
                (String(localized: "Bulleted List"), "list.bullet", "- "),
                (String(localized: "Numbered List"), "list.number", "1. "),
                (String(localized: "To-do List"), "checklist", "- [ ] "),
                (String(localized: "Quote"), "text.quote", "> "),
            ]
            for (title, symbol, prefix) in blocks {
                menu.addItem(ClosureItem(title, symbol: symbol) { [weak self] in self?.replaceSlash(at: slash, with: prefix, block: true) })
            }
            menu.addItem(ClosureItem(String(localized: "Code Block"), symbol: "chevron.left.forwardslash.chevron.right") { [weak self] in
                self?.replaceSlash(at: slash, with: "```\n\n```", block: true, caretOffset: 4)
            })
            menu.addItem(ClosureItem(String(localized: "Divider"), symbol: "minus") { [weak self] in
                self?.replaceSlash(at: slash, with: "---\n", block: true)
            })
            menu.addItem(.separator())
            menu.addItem(ClosureItem(String(localized: "Link to the Board…"), symbol: "link") { [weak self] in
                self?.replaceSlash(at: slash, with: "", block: false)
                DispatchQueue.main.async { self?.showLinkMenu() }
            })
            textView.popUp(menu, at: NSRange(location: slash, length: 1))
        }

        private func replaceSlash(at slash: Int, with insert: String, block: Bool, caretOffset: Int? = nil) {
            guard let textView else { return }
            let ns = textView.string as NSString
            guard slash < ns.length, ns.character(at: slash) == 0x2F else { return }
            var range = NSRange(location: slash, length: 1)
            if block {
                // A block mark replaces the whole start of the line: "/", or "- /" typed in a list.
                let line = ns.lineRange(for: NSRange(location: slash, length: 0))
                let before = ns.substring(with: NSRange(location: line.location, length: slash - line.location))
                if before.trimmingCharacters(in: .whitespaces).isEmpty || NoteStyler.blockPrefix(before) == before {
                    range = NSRange(location: line.location, length: slash - line.location + 1)
                }
            }
            guard textView.shouldChangeText(in: range, replacementString: insert) else { return }
            textView.textStorage?.replaceCharacters(in: range, with: NSAttributedString(string: insert, attributes: NoteStyler.baseAttributes))
            textView.didChangeText()
            textView.setSelectedRange(NSRange(location: range.location + (caretOffset ?? (insert as NSString).length), length: 0))
        }
    }
}

/// A menu item that runs a closure.
final class ClosureItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, symbol: String? = nil, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}

/// The text view: keyboard shortcuts for marks, lists that continue on Return, ticking boxes.
final class NoteTextView: NSTextView {
    weak var coordinator: NoteEditor.Coordinator?

    /// What a dragged section from the sidebar or colour from a palette would link to.
    private func dropLink(_ sender: any NSDraggingInfo) -> (NoteLink, String)? {
        sender.draggingPasteboard.string(forType: .string).flatMap { coordinator?.parent?.resolveDrop?($0) }
    }

    /// Where a drop would go: the selected words, or the point under the pointer.
    private func dropRange(_ sender: any NSDraggingInfo) -> NSRange {
        let selection = selectedRange()
        if selection.length > 0 { return selection }
        let point = convert(sender.draggingLocation, from: nil)
        return NSRange(location: coordinator?.dropLocation(at: point) ?? characterIndexForInsertion(at: point), length: 0)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let (link, title) = dropLink(sender) else { return super.draggingEntered(sender) }
        coordinator?.preview(link, title: title, in: dropRange(sender))
        return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let (link, title) = dropLink(sender) else { return super.draggingUpdated(sender) }
        coordinator?.preview(link, title: title, in: dropRange(sender))
        return .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        coordinator?.clearPreview()
        super.draggingExited(sender)
    }

    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
        coordinator?.clearPreview()
        super.concludeDragOperation(sender)
    }

    /// A section from the sidebar or a colour from a palette dropped here becomes a link: on the
    /// selected words, or written out where it is dropped.
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if let (link, title) = dropLink(sender) {
            let range = dropRange(sender)
            coordinator?.clearPreview()
            coordinator?.insertLink(link, title: title, in: range)
            window?.makeFirstResponder(self)
            if range.length > 0 { showFindIndicator(for: range) }
            return true
        }
        return super.performDragOperation(sender)
    }

    /// Text keeps a readable width in a wide area.
    private static let readableWidth: CGFloat = 680

    override func layout() {
        super.layout()
        let side = max(22, (bounds.width - Self.readableWidth) / 2)
        let inset = NSSize(width: side, height: 18)
        if textContainerInset != inset { textContainerInset = inset }
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        guard (string as? String) == "/" else { return }
        let ns = self.string as NSString
        let at = selectedRange().location - 1
        let line = ns.lineRange(for: NSRange(location: max(at, 0), length: 0))
        let before = ns.substring(with: NSRange(location: line.location, length: max(at - line.location, 0)))
        guard before.trimmingCharacters(in: .whitespaces).isEmpty || before.hasSuffix(" ") else { return }
        DispatchQueue.main.async { [weak self] in self?.coordinator?.showBlockMenu() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command {
            switch key {
            case "b": wrap("**"); return true
            case "i": wrap("*"); return true
            case "k": coordinator?.showLinkMenu(); return true
            default: break
            }
        }
        // ⇧⌘V and ⌥⇧⌘V paste the words only, without their look.
        if key == "v", flags == [.command, .shift] || flags == [.command, .shift, .option] {
            pasteAsPlainText(nil)
            return true
        }
        if flags == [.command, .shift] {
            switch key {
            case "x": wrap("~~"); return true
            case "h": wrap("=="); return true
            case "c": wrap("`"); return true
            case "l": toggleBlock("- [ ] "); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Puts marks around the selection, or takes them off when they are there.
    func wrap(_ mark: String) {
        let range = selectedRange()
        let ns = string as NSString
        let m = (mark as NSString).length
        if range.location >= m, NSMaxRange(range) + m <= ns.length,
           ns.substring(with: NSRange(location: range.location - m, length: m)) == mark,
           ns.substring(with: NSRange(location: NSMaxRange(range), length: m)) == mark {
            let outer = NSRange(location: range.location - m, length: range.length + 2 * m)
            let inner = ns.substring(with: range)
            replace(outer, with: inner, select: NSRange(location: outer.location, length: range.length))
            return
        }
        let inner = ns.substring(with: range)
        replace(range, with: mark + inner + mark, select: NSRange(location: range.location + m, length: range.length))
    }

    /// Adds a block mark to the start of the line, or removes it.
    func toggleBlock(_ prefix: String) {
        let ns = string as NSString
        let line = ns.lineRange(for: NSRange(location: selectedRange().location, length: 0))
        let text = ns.substring(with: line)
        let caret = selectedRange().location
        if text.hasPrefix(prefix) {
            replace(NSRange(location: line.location, length: (prefix as NSString).length), with: "",
                    select: NSRange(location: max(line.location, caret - (prefix as NSString).length), length: 0))
        } else {
            replace(NSRange(location: line.location, length: 0), with: prefix,
                    select: NSRange(location: caret + (prefix as NSString).length, length: 0))
        }
    }

    private func replace(_ range: NSRange, with text: String, select: NSRange) {
        guard shouldChangeText(in: range, replacementString: text) else { return }
        // Keeps links on the words that stay.
        textStorage?.replaceCharacters(in: range, with: text)
        didChangeText()
        setSelectedRange(select)
    }

    /// Return continues a list; on an empty item it ends the list.
    override func insertNewline(_ sender: Any?) {
        let ns = string as NSString
        let caret = selectedRange().location
        let line = ns.lineRange(for: NSRange(location: caret, length: 0))
        let head = ns.substring(with: NSRange(location: line.location, length: caret - line.location))
        guard selectedRange().length == 0, let prefix = NoteStyler.blockPrefix(head), !prefix.hasPrefix("#") else {
            super.insertNewline(sender); return
        }
        let rest = ns.substring(with: NSRange(location: caret, length: NSMaxRange(line) - caret)).trimmingCharacters(in: .newlines)
        if head == prefix && rest.isEmpty {
            replace(NSRange(location: line.location, length: (prefix as NSString).length), with: "",
                    select: NSRange(location: line.location, length: 0))
            return
        }
        let next = NoteStyler.nextPrefix(after: prefix)
        insertText("\n" + next, replacementRange: selectedRange())
    }

    /// Tab moves a list item in; Shift-Tab moves it out.
    override func insertTab(_ sender: Any?) {
        guard indentList(by: 1) else { super.insertTab(sender); return }
    }

    override func insertBacktab(_ sender: Any?) {
        guard indentList(by: -1) else { super.insertBacktab(sender); return }
    }

    private func indentList(by step: Int) -> Bool {
        let ns = string as NSString
        let caret = selectedRange().location
        let line = ns.lineRange(for: NSRange(location: caret, length: 0))
        let text = ns.substring(with: line)
        guard NoteStyler.blockPrefix(text) != nil, !text.hasPrefix("#"), !text.hasPrefix(">") else { return false }
        if step > 0 {
            replace(NSRange(location: line.location, length: 0), with: "    ", select: NSRange(location: caret + 4, length: 0))
        } else {
            let spaces = text.prefix(4).prefix { $0 == " " }.count
            guard spaces > 0 else { return true }
            replace(NSRange(location: line.location, length: spaces), with: "",
                    select: NSRange(location: max(line.location, caret - spaces), length: 0))
        }
        return true
    }

    /// A click on a to-do's box ticks it.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let box = checkbox(at: point) {
            let ns = string as NSString
            let ticked = ns.substring(with: NSRange(location: box.location + 1, length: 1)) != " "
            replace(NSRange(location: box.location + 1, length: 1), with: ticked ? " " : "x", select: selectedRange())
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        if checkbox(at: convert(event.locationInWindow, from: nil)) != nil { NSCursor.pointingHand.set(); return }
        super.mouseMoved(with: event)
    }

    /// The "[ ]" under a point, when it begins a to-do.
    private func checkbox(at point: NSPoint) -> NSRange? {
        guard let layoutManager, let textContainer else { return nil }
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        var fraction: CGFloat = 0
        let index = layoutManager.characterIndex(for: local, in: textContainer, fractionOfDistanceBetweenInsertionPoints: &fraction)
        let ns = string as NSString
        guard index < ns.length else { return nil }
        let line = ns.lineRange(for: NSRange(location: index, length: 0))
        let text = ns.substring(with: line)
        let indent = text.prefix { $0 == " " }.count
        let body = text.dropFirst(indent)
        guard body.hasPrefix("- [ ] ") || body.hasPrefix("- [x] ") || body.hasPrefix("- [X] ") else { return nil }
        let box = NSRange(location: line.location + indent + 2, length: 3)
        // Only the box itself, with a little room around it.
        let glyphs = layoutManager.glyphRange(forCharacterRange: box, actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer).insetBy(dx: -4, dy: -2)
        return rect.contains(local) ? box : nil
    }

    /// Shows a menu just under a piece of text.
    func popUp(_ menu: NSMenu, at range: NSRange) {
        guard let layoutManager, let textContainer else { return }
        let length = (string as NSString).length
        let safe = NSRange(location: min(range.location, max(length - 1, 0)), length: length == 0 ? 0 : max(min(range.length, length - range.location), 1))
        var rect = length == 0 ? NSRect(x: 0, y: 0, width: 1, height: 18)
            : layoutManager.boundingRect(forGlyphRange: layoutManager.glyphRange(forCharacterRange: safe, actualCharacterRange: nil), in: textContainer)
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        menu.popUp(positioning: nil, at: NSPoint(x: rect.minX, y: rect.maxY + 4), in: self)
    }

    /// Pasting a Frames link over selected words links them.
    override func paste(_ sender: Any?) {
        let range = selectedRange()
        if range.length > 0, let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           let url = URL(string: text), NoteLink(url: url) != nil || ["http", "https"].contains(url.scheme ?? "") {
            if NoteLink(url: url) != nil { coordinator?.applyLink(url, to: range) } else {
                let words = (string as NSString).substring(with: range)
                replace(range, with: "[\(words)](\(text))", select: NSRange(location: range.location, length: 0))
            }
            return
        }
        if let text = NSPasteboard.general.string(forType: .string), let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
           let link = NoteLink(url: url) {
            coordinator?.insertLink(link, title: coordinator?.parent?.describe(link)?.displayTitle ?? "", in: range)
            return
        }
        // Styled text keeps its look, written as Markdown: headings, bold, italic, links, lists.
        if let styled = RichPaste.styledText() {
            let markdown = RichPaste.markdown(from: styled)
            if !markdown.isEmpty {
                replace(range, with: markdown, select: NSRange(location: range.location + (markdown as NSString).length, length: 0))
                return
            }
        }
        pasteAsPlainText(sender)
    }

    /// Leaving the note hides the marks of the line the caret was on.
    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { DispatchQueue.main.async { [weak self] in self?.coordinator?.restyle() } }
        return resigned
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { DispatchQueue.main.async { [weak self] in self?.coordinator?.restyle() } }
        return became
    }

    /// Paste without the look: the words only, which the note then styles as Markdown.
    override func pasteAsPlainText(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string) else { return super.pasteAsPlainText(sender) }
        let range = selectedRange()
        let clean = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        replace(range, with: clean, select: NSRange(location: range.location + (clean as NSString).length, length: 0))
    }

    /// Copied text leaves as the note's Markdown, so it pastes back the same, links and pictures included.
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let storage = textStorage else { return super.writeSelection(to: pboard, type: type) }
        let ranges = selectedRanges.map(\.rangeValue).filter { $0.length > 0 && NSMaxRange($0) <= storage.length }
        guard !ranges.isEmpty else { return false }
        let text = ranges.map { NoteStyler.markdown(from: storage.attributedSubstring(from: $0)) }.joined(separator: "\n")
        return pboard.setString(text, forType: .string)
    }

    /// The right-click menu offers both ways of pasting.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        guard !menu.items.contains(where: { $0.action == #selector(pasteAsPlainText(_:)) }) else { return menu }
        let index = menu.items.firstIndex { $0.action == #selector(paste(_:)) }.map { $0 + 1 } ?? menu.items.count
        let plain = NSMenuItem(title: String(localized: "Paste without Formatting"), action: #selector(pasteAsPlainText(_:)), keyEquivalent: "v")
        plain.keyEquivalentModifierMask = [.command, .shift]
        plain.target = self
        menu.insertItem(plain, at: index)
        if index > 0, menu.items[index - 1].action == #selector(paste(_:)) {
            menu.items[index - 1].title = String(localized: "Paste with Formatting")
        }
        return menu
    }
}
