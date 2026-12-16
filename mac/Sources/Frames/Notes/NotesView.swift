import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FramesCore

/// Lets buttons outside the editor act on it: marks, blocks, the link menu.
@MainActor
final class NoteEditorController {
    weak var coordinator: NoteEditor.Coordinator?

    func wrap(_ mark: String) { coordinator?.textView?.wrap(mark); focus() }
    func toggleBlock(_ prefix: String) { coordinator?.textView?.toggleBlock(prefix); focus() }
    func showLinkMenu() { focus(); coordinator?.showLinkMenu() }

    private func focus() {
        guard let textView = coordinator?.textView else { return }
        textView.window?.makeFirstResponder(textView)
    }
}

/// A project's notes: a list and the note being written. It fills whatever space it is
/// given: side by side when there is room, one at a time when narrow.
struct NotesView: View {
    let project: Project
    @Environment(LibraryStore.self) private var store
    @Environment(\.accent) private var accent

    @State private var selectedID: UUID?
    @State private var query = ""
    @State private var tag: String?
    /// Narrow: the list shows instead of the note.
    @State private var showsList = false
    @State private var focusOnLoad = false
    @State private var controller = NoteEditorController()

    private var selected: Note? { project.notes?.first { $0.id == selectedID } }

    private var filtered: [Note] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        return project.sortedNotes.filter { note in
            let text = note.text.lowercased()
            if let tag, !note.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { return false }
            return words.allSatisfy { text.contains($0) }
        }
    }

    private var allTags: [String] {
        var seen: Set<String> = []
        return project.sortedNotes.flatMap(\.tags).filter { seen.insert($0.lowercased()).inserted }.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 600
            Group {
                if wide {
                    HStack(spacing: 0) {
                        list.frame(width: min(260, geo.size.width * 0.34))
                        Divider().opacity(0.6)
                        page(wide: true)
                    }
                } else if showsList || selected == nil {
                    list
                } else {
                    page(wide: false)
                }
            }
        }
        .background(Theme.canvas)
        .onAppear {
            if selected == nil { selectedID = project.sortedNotes.first?.id }
            take(store.openNote)
        }
        .onChange(of: store.openNote) { _, id in take(id) }
    }

    private func take(_ id: UUID?) {
        guard let id, project.notes?.contains(where: { $0.id == id }) == true else { return }
        select(id)
        store.openNote = nil
    }

    // MARK: List

    private var list: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                    TextField("Search notes", text: $query).textFieldStyle(.plain).font(.system(size: 12))
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(Theme.placeholder, in: Theme.rounded(Theme.Radius.small))
                BarButton(symbol: "square.and.pencil", help: "New note", action: newNote).buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            let tags = allTags
            if !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(tags, id: \.self) { name in
                            let on = tag?.caseInsensitiveCompare(name) == .orderedSame
                            Button { withAnimation(.snappy) { tag = on ? nil : name } } label: {
                                Text("#\(name)").font(.system(size: 11, weight: .medium))
                                    .padding(.horizontal, 8).frame(height: 20)
                                    .accentSelection(on, radius: 10)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .padding(.bottom, 6)
            }
            Divider().opacity(0.6)
            let notes = filtered
            if notes.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "note.text").font(.system(size: 26, weight: .light)).foregroundStyle(.secondary)
                    Text(project.notes?.isEmpty ?? true ? "No notes yet" : "No matching notes").foregroundStyle(.secondary)
                    if project.notes?.isEmpty ?? true { Button("New Note", action: newNote) }
                }
                .font(.system(size: 12))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(notes) { note in row(note) }
                    }
                    .padding(6)
                }
            }
        }
    }

    private func row(_ note: Note) -> some View {
        let isSelected = note.id == selectedID
        return Button { select(note.id) } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if note.pinned == true { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(accent) }
                    Text(note.title.isEmpty ? String(localized: "New Note") : note.title)
                        .font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if !note.links.isEmpty { Image(systemName: "link").font(.system(size: 9)).foregroundStyle(.secondary) }
                }
                if !note.preview.isEmpty {
                    Text(note.preview).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
                }
                Text(note.modified, format: .relative(presentation: .named))
                    .font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .accentSelection(isSelected, radius: Theme.Radius.medium)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(note.pinned == true ? "Unpin" : "Pin to Top") { togglePin(note.id) }
            Button("Copy as Markdown") { copy(note.text) }
            Button("Save as Markdown…") { saveMarkdown(note) }
            Divider()
            Button("Delete Note", role: .destructive) { delete(note.id) }
        }
    }

    // MARK: Page

    @ViewBuilder private func page(wide: Bool) -> some View {
        if let note = selected {
            VStack(spacing: 0) {
                toolbar(note, wide: wide)
                Divider().opacity(0.6)
                NoteEditor(noteID: note.id, text: note.text, accent: accent, focusOnLoad: focusOnLoad,
                           onChange: { write($0, to: note.id) },
                           onOpen: open,
                           describe: { project.target(of: $0) },
                           linkChoices: { linkChoices(excluding: note.id) },
                           controller: controller,
                           resolveDrop: { dropLink($0) },
                           thumbnail: { [store] asset in
                               store.thumbnails.image(asset, bucket: ThumbnailCache.bucket(for: NoteStyler.imageWidth * 2))
                                   .map { NSImage(cgImage: $0, size: .zero) }
                           })
                    .id(note.id)
                let links = uniqueLinks(note)
                if !links.isEmpty { linkStrip(links) }
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "square.and.pencil").font(.system(size: 26, weight: .light)).foregroundStyle(.secondary)
                Button("New Note", action: newNote)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func toolbar(_ note: Note, wide: Bool) -> some View {
        HStack(spacing: 2) {
            if !wide {
                Button { withAnimation(.snappy) { showsList = true } } label: {
                    HStack(spacing: 3) { Image(systemName: "chevron.left"); Text("Notes") }
                        .font(.system(size: 12, weight: .medium)).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(accent)
                .padding(.trailing, 6)
            }
            Group {
                BarButton(symbol: "bold", help: "Bold (⌘B)") { controller.wrap("**") }
                BarButton(symbol: "italic", help: "Italic (⌘I)") { controller.wrap("*") }
                BarButton(symbol: "strikethrough", help: "Strikethrough (⇧⌘X)") { controller.wrap("~~") }
                BarButton(symbol: "highlighter", help: "Highlight (⇧⌘H)") { controller.wrap("==") }
                Menu {
                    Button("Heading 1") { controller.toggleBlock("# ") }
                    Button("Heading 2") { controller.toggleBlock("## ") }
                    Button("Heading 3") { controller.toggleBlock("### ") }
                    Divider()
                    Button("Bulleted List") { controller.toggleBlock("- ") }
                    Button("Numbered List") { controller.toggleBlock("1. ") }
                    Button("To-do List") { controller.toggleBlock("- [ ] ") }
                    Button("Quote") { controller.toggleBlock("> ") }
                } label: { Image(systemName: "textformat.size").frame(width: 22, height: 22) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Turn the line into a heading, a list or a quote (or type /)")
                BarButton(symbol: "checklist", help: "To-do (⇧⌘L)") { controller.toggleBlock("- [ ] ") }
            }
            Spacer(minLength: 4)
            Button { controller.showLinkMenu() } label: {
                HStack(spacing: 4) { Image(systemName: "link"); Text("Link") }
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10).frame(height: 24)
                    .accentSelection(true, radius: Theme.Radius.small)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Link the selected words to a picture, a group, anything on a board, or another note (⌘K)")
            BarButton(symbol: note.pinned == true ? "pin.fill" : "pin", help: note.pinned == true ? "Unpin" : "Pin to Top") {
                togglePin(note.id)
            }
            Menu {
                Button("Copy as Markdown") { copy(note.text) }
                Button("Save as Markdown…") { saveMarkdown(note) }
                Divider()
                Button("Delete Note", role: .destructive) { delete(note.id) }
            } label: { Image(systemName: "ellipsis").frame(width: 22, height: 22) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: 36)
    }

    /// What the note links to, as small cards to jump to.
    private func linkStrip(_ links: [NoteLink]) -> some View {
        VStack(spacing: 0) {
            Divider().opacity(0.6)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Text("Linked").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(links, id: \.self) { link in
                        if let target = project.target(of: link) {
                            Button { open(link.url) } label: {
                                HStack(spacing: 6) {
                                    if let asset = target.asset {
                                        AssetImage(asset: asset, size: CGSize(width: 34, height: 24), fill: true)
                                            .clipShape(Theme.rounded(4))
                                    } else {
                                        Image(systemName: target.symbol).font(.system(size: 11)).frame(width: 18)
                                    }
                                    Text(target.displayTitle).font(.system(size: 11.5)).lineLimit(1)
                                }
                                .padding(.leading, target.asset == nil ? 8 : 3).padding(.trailing, 9)
                                .frame(height: 30)
                                .background(Theme.placeholder, in: Theme.rounded(Theme.Radius.small))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(target.summary)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
            }
        }
    }

    /// A section dragged from the sidebar, or a colour from a palette, as a link.
    private func dropLink(_ string: String) -> (NoteLink, String)? {
        if string.hasPrefix("section:"), let id = UUID(uuidString: String(string.dropFirst(8))),
           let section = project.sections.first(where: { $0.id == id }) {
            return (.section(id), section.name)
        }
        if string.hasPrefix("swatch:"), let id = UUID(uuidString: String(string.dropFirst(7))) {
            for section in project.sections {
                guard case .palette(let palette) = section.content else { continue }
                for category in palette.categories {
                    if let colour = category.colors.first(where: { $0.id == id }) {
                        return (.element(section: section.id, element: id), colour.name ?? colour.hex)
                    }
                }
            }
        }
        return nil
    }

    private func uniqueLinks(_ note: Note) -> [NoteLink] {
        var seen: Set<NoteLink> = []
        return note.links.filter { seen.insert($0).inserted }
    }

    // MARK: Actions

    private func select(_ id: UUID) {
        dropIfEmpty(except: id)
        focusOnLoad = false
        selectedID = id
        withAnimation(.snappy) { showsList = false }
    }

    /// Bear's way: a new note left without words disappears.
    private func dropIfEmpty(except id: UUID?) {
        guard let current = selected, current.id != id,
              current.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.navigate { $0.updateProject(project.id) { $0.deleteNote(current.id) } }
    }

    private func newNote() {
        dropIfEmpty(except: nil)
        var id: UUID?
        store.editNotes(in: project.id) { id = $0.addNote() }
        query = ""
        tag = nil
        focusOnLoad = true
        selectedID = id
        withAnimation(.snappy) { showsList = false }
    }

    private func write(_ text: String, to id: UUID) {
        store.editNotes(in: project.id, coalescing: "note-\(id)") { $0.updateNote(id) { $0.text = text } }
    }

    private func togglePin(_ id: UUID) {
        store.editNotes(in: project.id) { $0.updateNote(id) { $0.pinned = $0.pinned == true ? nil : true } }
    }

    private func delete(_ id: UUID) {
        let next = project.sortedNotes.first { $0.id != id }?.id
        store.editNotes(in: project.id) { $0.deleteNote(id) }
        if selectedID == id { selectedID = next }
    }

    /// Writes a note to a .md file, named after its first line. Pictures in it stay as Frames links.
    private func saveMarkdown(_ note: Note) {
        let title = note.title.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(title.isEmpty ? String(localized: "New Note") : String(title.prefix(80))).md"
        if let type = UTType(filenameExtension: "md") { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            try Data(note.text.utf8).write(to: target, options: .atomic)
            store.announce(String(localized: "Saved"))
        } catch { store.warning = error.localizedDescription }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Follows a link: to a board element, a section, another note, a tag or a website.
    private func open(_ url: URL) {
        if let link = NoteLink(url: url) {
            NoteLinks.open(link, in: project.id, store: store)
            if case .note(let id) = link, project.notes?.contains(where: { $0.id == id }) == true { select(id) }
            return
        }
        let value = String(url.absoluteString.drop { $0 != ":" }.dropFirst()).removingPercentEncoding ?? ""
        switch url.scheme {
        case "frameswiki":
            if let note = project.note(titled: value) { select(note.id); return }
            var id: UUID?
            store.editNotes(in: project.id) { id = $0.addNote(text: "# \(value)\n\n") }
            if let id { focusOnLoad = true; selectedID = id; showsList = false }
        case "framestag":
            withAnimation(.snappy) { tag = value; showsList = true }
        default:
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Link menu

    private func linkChoices(excluding noteID: UUID) -> [LinkChoice] {
        var choices: [LinkChoice] = []
        if let picked = selectionChoice() {
            choices.append(LinkChoice(title: String(localized: "Selected on the Board"), symbol: "", isHeader: true))
            choices.append(picked)
            choices.append(LinkChoice(title: String(localized: "Sections"), symbol: "", isHeader: true))
        }
        for section in project.sections {
            var children = [LinkChoice(title: String(localized: "The Whole Section"), symbol: section.kind.symbol,
                                       link: .section(section.id))]
            let elements = elementLinks(in: section)
            if !elements.isEmpty { children.append(LinkChoice(title: "", symbol: "", isHeader: true)) }
            children += elements.prefix(150).compactMap { link in
                project.target(of: link).map { LinkChoice(title: $0.displayTitle, symbol: $0.symbol, link: link) }
            }
            choices.append(LinkChoice(title: section.name, symbol: section.kind.symbol, children: children))
        }
        let others = project.sortedNotes.filter { $0.id != noteID }
        if !others.isEmpty {
            choices.append(LinkChoice(title: String(localized: "Notes"), symbol: "", isHeader: true))
            choices.append(LinkChoice(title: String(localized: "Another Note"), symbol: "note.text", children: others.prefix(100).map {
                LinkChoice(title: $0.title.isEmpty ? String(localized: "New Note") : $0.title, symbol: "note.text", link: .note($0.id))
            }))
        }
        return choices
    }

    /// Groups first, then single elements.
    private func elementLinks(in section: BoardSection) -> [NoteLink] {
        switch section.content {
        case .moodboard(let board):
            var groups: [UUID] = []
            for item in board.items { if let g = item.groupID, !groups.contains(g) { groups.append(g) } }
            return groups.map { .element(section: section.id, element: $0) }
                + board.items.reversed().map { .element(section: section.id, element: $0.id) }
        case .storyboard(let board):
            return board.frames.map { .element(section: section.id, element: $0.id) }
        case .palette(let palette):
            return palette.categories.flatMap(\.colors).map { .element(section: section.id, element: $0.id) }
        }
    }

    /// What is selected on a board of this project, as one link: the element, or its group.
    private func selectionChoice() -> LinkChoice? {
        guard let picked = store.boardSelection, picked.project == project.id, !picked.ids.isEmpty,
              let section = project.sections.first(where: { $0.id == picked.section }) else { return nil }
        var target = picked.ids[0]
        if picked.ids.count > 1, case .moodboard(let board) = section.content {
            let groups = Set(picked.ids.map { id in board.items.first { $0.id == id }?.groupID })
            if groups.count == 1, let group = groups.first ?? nil { target = group }
        }
        let link = NoteLink.element(section: section.id, element: target)
        guard let described = project.target(of: link) else { return nil }
        return LinkChoice(title: described.displayTitle + " — " + section.name, symbol: described.symbol, link: link)
    }
}

/// Following links from notes, shared by the notes view and the boards.
@MainActor
enum NoteLinks {
    static func open(_ link: NoteLink, in projectID: UUID, store: LibraryStore) {
        switch link {
        case .note(let id):
            store.openNote = id
        case .section(let section):
            store.navigate { $0.updateProject(projectID) { $0.selectSection(section) } }
            AreaStore.shared.reveal(section)
        case .element(let section, let element):
            store.reveal = element
            store.navigate { $0.updateProject(projectID) { $0.selectSection(section) } }
            AreaStore.shared.reveal(section)
        }
    }

    /// Puts a link to a board element on the clipboard, to paste over words in a note.
    static func copy(_ link: NoteLink) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link.url.absoluteString, forType: .string)
    }
}

extension AreaStore {
    /// Makes sure a Notes area is on screen, opening one on the right when there is none.
    func showNotes() {
        maximized = nil
        guard !root.leaves.contains(where: { $0.kind == .notes }) else { return }
        root = .split(id: UUID(), axis: .horizontal, fraction: 0.62, first: root, second: .leaf(Area(kind: .notes)))
    }

    /// ⇧⌘N: closes every Notes area, or opens one on the right.
    func toggleNotes() {
        maximized = nil
        let notes = root.leaves.filter { $0.kind == .notes }
        guard !notes.isEmpty else { showNotes(); return }
        for area in notes {
            if let rest = root.removing(area.id) { root = rest } else { setKind(area.id, .board) }
        }
    }
}

/// The notes part of a board element's menu: copy a link to it, start a note about it,
/// and open the notes that already link to it.
struct NoteLinkMenu: View {
    @Environment(LibraryStore.self) private var store
    let projectID: UUID
    let link: NoteLink

    var body: some View {
        let project = store.library.projects.first { $0.id == projectID }
        let id: UUID? = switch link {
        case .element(_, let e): e
        case .section(let s): s
        case .note(let n): n
        }
        let linked = (project?.notes(linkingTo: id ?? UUID()) ?? []).filter { note in
            // A section link counts only for the section itself.
            if case .element = link { return note.links.contains(link) }
            return true
        }
        Menu("Notes") {
            Button("New Note About This") { newNote(project) }
            Button("Copy Link for Notes") {
                NoteLinks.copy(link)
                store.announce(String(localized: "Link copied: select words in a note or a text and paste"))
            }
            if !linked.isEmpty {
                Divider()
                ForEach(linked) { note in
                    Button(note.title.isEmpty ? String(localized: "New Note") : note.title) {
                        AreaStore.shared.showNotes()
                        store.openNote = note.id
                    }
                }
            }
        }
    }

    private func newNote(_ project: Project?) {
        let title = project?.target(of: link)?.displayTitle ?? String(localized: "link")
        let words = title.replacingOccurrences(of: "]", with: "")
        var id: UUID?
        store.editNotes(in: projectID) { id = $0.addNote(text: "# \(words)\n\n[\(words)](\(link.url.absoluteString))\n\n") }
        AreaStore.shared.showNotes()
        store.openNote = id
    }
}
