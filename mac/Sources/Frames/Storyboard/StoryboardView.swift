import SwiftUI
import FramesCore

/// The structured workspace: an ordered sequence in a uniform grid.
struct StoryboardView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.accent) private var accent
    let projectID: UUID
    let sectionID: UUID
    let board: Storyboard

    @State private var selection: UUID?
    /// Frames picked along with `selection` by Command- or Shift-clicking.
    @State private var extra: Set<UUID> = []
    @State private var reorder: Reorder?
    @State private var drop: DropTarget?
    @State private var sheet: BoardSheet?
    /// The dragged frame is over a note or another board: letting go links or copies it there.
    @State private var outside = false

    private let margin: CGFloat = 28
    private static let space = "storyboard"

    struct Reorder: Equatable {
        let id: UUID
        let start: Int
        var target: Int
        var translation: CGSize
    }

    var body: some View {
        GeometryReader { geo in
            let grid = GridMetrics(width: geo.size.width - margin * 2,
                                   targetWidth: board.frameSize.targetWidth,
                                   aspect: board.aspect.ratio,
                                   noteHeight: board.showsNotes ? FrameMetrics.noteHeight(board) : 0)
            let layout = BoardLayout(grid: grid, board: board)
            let height = layout.contentHeight
            ScrollViewReader { scroller in
            ScrollView {
                ZStack(alignment: .topLeading) {
                    if let target = revealed {
                        // Padding, unlike offset, moves the view in layout, so it can be scrolled to.
                        Color.clear.frame(width: 1, height: grid.cellHeight)
                            .padding(.top, layout.origin(of: target).y)
                            .id("revealed")
                    }
                    ForEach(Array(board.frames.enumerated()), id: \.element.id) { index, frame in
                        cell(frame, at: index, layout: layout)
                    }
                    ForEach(board.scenes.filter { $0.title != nil }, id: \.frames.lowerBound) { scene in
                        sceneHeader(scene, width: geo.size.width - margin * 2)
                            .offset(y: layout.headers[scene.frames.lowerBound] ?? 0)
                    }
                    addTile(layout)
                    insertionMark(layout)
                }
                .background(BoardDropAnchor(section: sectionID, accepts: \.hasMedia, hover: { point in
                    let next = point.map { DropTarget.insert(layout.insertionIndex(at: $0)) }
                    if next != drop { withAnimation(.snappy(duration: 0.18)) { drop = next } }
                }, drop: { payload, point in
                    let index = layout.insertionIndex(at: point)
                    withAnimation(.snappy) {
                        store.edit { $0.transfer(payload.ids, from: payload.from, to: address, move: false, at: .index(index)) }
                    }
                }))
                .frame(width: max(geo.size.width - margin * 2, 1), height: height, alignment: .topLeading)
                .coordinateSpace(name: Self.space)
                .padding(margin)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .top)
                .background {
                    Color.clear.contentShape(Rectangle()).onTapGesture { select(nil) }
                }
                .onDrop(of: MediaImport.dropTypes,
                        delegate: StoryboardDrop(layout: layout, margin: margin,
                                                 target: $drop, perform: receive))
                .background(OverlayScrollers())
            }
            .onChange(of: chosen) { _, ids in
                store.boardSelection = BoardSelection(project: projectID, section: sectionID, ids: Array(ids))
            }
            .task(id: store.reveal) {
                guard revealed != nil else { return }
                selection = store.reveal
                try? await Task.sleep(for: .milliseconds(100))
                scroller.scrollTo("revealed", anchor: .center)
                try? await Task.sleep(for: .milliseconds(300))
                store.reveal = nil
            }
            }
        }
        .sheet(item: $sheet) { sheetView($0) }
        .overlay { if board.frames.isEmpty { emptyHint } }
        .overlay(alignment: .bottomTrailing) { controls }
        .background(WorkspaceEvents(onKey: handle))
    }

    // MARK: Cells

    private func cell(_ frame: StoryboardFrame, at index: Int, layout: BoardLayout) -> some View {
        let grid = layout.grid
        let isDragged = reorder?.id == frame.id
        let slot = displaySlot(of: index)
        var origin = layout.origin(of: isDragged ? reorder!.start : slot)
        if isDragged {
            origin.x += reorder!.translation.width
            origin.y += reorder!.translation.height
        }
        return FrameCell(
            frame: frame, number: slot + 1, grid: grid, showsNote: board.showsNotes,
            isSelected: selection == frame.id || extra.contains(frame.id),
            isReplaceTarget: drop == .replace(index),
            note: noteBinding(frame),
            onSelect: {
                let flags = NSApp.currentEvent?.modifierFlags ?? []
                if flags.contains(.command) || flags.contains(.shift) { pickMore(frame.id, range: flags.contains(.shift)) }
                else { select(frame.id) }
            },
            onReplace: { replace(frame.id) },
            onToggleFit: {
                edit { b in
                    if let i = b.frames.firstIndex(where: { $0.id == frame.id }) { b.frames[i].showsWholeImage.toggle() }
                }
            },
            onRemove: { remove(frame.id) },
            reorderGesture: reorderGesture(frame.id, index: index, layout: layout),
            extraMenu: { AnyView(extraMenu(frame)) },
            onShot: { sheet = .shot(frame: frame.id) },
            onSketch: { select(frame.id); sheet = .sketch(frame: frame.id) })
        .frame(width: grid.cellWidth, height: grid.cellHeight, alignment: .top)
        .scaleEffect(isDragged ? (outside ? 0.9 : 1.03) : 1)
        .opacity(isDragged && outside ? 0.45 : 1)
        .shadow(color: .black.opacity(isDragged ? 0.22 : 0), radius: 14, y: 6)
        .offset(x: origin.x, y: origin.y)
        .zIndex(isDragged ? 1 : 0)
        .animation(isDragged ? nil : .snappy(duration: 0.22), value: slot)
    }

    private func payload(_ id: UUID) -> BoardDragPayload {
        BoardDragPayload(from: address, ids: [id], hasMedia: true)
    }

    /// What a note links to when a frame is dropped on it, and the words to write.
    private func noteLink(_ id: UUID) -> (NoteLink, String)? {
        guard let i = board.frames.firstIndex(where: { $0.id == id }) else { return nil }
        let note = board.frames[i].note.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return (.element(section: sectionID, element: id), note.isEmpty ? String(localized: "Frame \(String(i + 1))") : String(note.prefix(60)))
    }

    private var revealed: Int? { board.frames.firstIndex { $0.id == store.reveal } }

    private var address: SectionAddress { SectionAddress(project: projectID, section: sectionID) }

    @ViewBuilder private func extraMenu(_ frame: StoryboardFrame) -> some View {
        let many = chosen
        if many.count > 1 && many.contains(frame.id) {
            // Several picked frames: what can be done to them together.
            Button("Duplicate") { duplicate(many) }
            SendMenu(store: store, from: address, ids: many)
            Button(String(localized: "Remove \(String(many.count)) Frames"), role: .destructive) { removeAll(many) }
            Divider()
        } else {
            Button("Duplicate") { duplicate([frame.id]) }
        }
        Button("Sketch & Annotate…") { sheet = .sketch(frame: frame.id) }
        Button("Shot Details…") { sheet = .shot(frame: frame.id) }
        if frame.scene == nil {
            Button("Start a Scene Here") { setScene(frame.id, "New scene") }
        } else {
            Button("Remove Scene Heading") { setScene(frame.id, nil) }
        }
        Button("Present from Here") { present(from: frame.id) }
        // Every frame, from this one: the arrow keys step through the storyboard.
        Button("Quick Look") {
            Peek.shared.show(board.frames.map(\.asset), store: store, at: board.frames.firstIndex { $0.id == frame.id } ?? 0)
        }
        Button("Colour Palette…") { sheet = .palette(frame.asset, item: nil) }
        Button("Details & Tags…") { sheet = .info(frame.asset) }
        Divider()
        AssetActionsMenu(asset: frame.asset, store: store)
        Divider()
        NoteLinkMenu(projectID: projectID, link: .element(section: sectionID, element: frame.id))
        if OfflineCopies.canKeep(frame.asset, store: store) {
            Button("Keep a Copy on This Mac") { OfflineCopies.keep(frame.asset, store: store) }
        }
        SendMenu(store: store, from: address, ids: [frame.id])
    }

    @ViewBuilder private func sheetView(_ sheet: BoardSheet) -> some View {
        switch sheet {
        case .info(let asset): InfoSheet(asset: asset)
        case .palette(let asset, _): PaletteSheet(asset: asset) { addPalette($0) }
        case .shot(let id): ShotSheet(shot: shotBinding(id))
        case .sketch(let id): SketchSheet(projectID: projectID, sectionID: sectionID, frameID: id)
        }
    }

    private func shotBinding(_ id: UUID) -> Binding<ShotDetails> {
        Binding(get: {
            guard case .storyboard(let now) = store.section(sectionID, in: projectID)?.content else { return ShotDetails() }
            return now.frames.first { $0.id == id }?.shot ?? ShotDetails()
        }, set: { shot in
            edit(coalescing: "shot-\(id)") { b in
                if let i = b.frames.firstIndex(where: { $0.id == id }) { b.frames[i].shot = shot.isEmpty ? nil : shot }
            }
        })
    }

    /// Colours go to the project's colour palette, which is made if needed.
    private func addPalette(_ colors: [String]) {
        let name = store.addToPalette(colors, in: projectID)
        sheet = nil
        store.announce(String(localized: "Colours added to “\(name)”"))
    }

    private func present(from id: UUID? = nil) {
        Presenter.show(board, from: board.frames.firstIndex { $0.id == id } ?? 0, store: store)
    }

    /// Where a frame appears while another one is being dragged over it.
    private func displaySlot(of index: Int) -> Int {
        guard let reorder else { return index }
        if index == reorder.start { return reorder.target }
        var slot = index > reorder.start ? index - 1 : index
        if slot >= reorder.target { slot += 1 }
        return slot
    }

    private func reorderGesture(_ id: UUID, index: Int, layout: BoardLayout) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if reorder == nil { select(id); Haptics.grab() }
                reorder = Reorder(id: id, start: index, target: layout.slot(at: value.location), translation: value.translation)
                // Over a note or another board in another area.
                let mouse = NSEvent.mouseLocation
                let toNote = NoteDropTargets.shared.hover(at: mouse, link: noteLink(id))
                if toNote { BoardDropTargets.shared.end() }
                let away = toNote || BoardDropTargets.shared.hover(at: mouse, payload(id))
                if away != outside { withAnimation(.snappy(duration: 0.2)) { outside = away } }
            }
            .onEnded { _ in
                guard let finished = reorder else { return }
                Haptics.drop()
                if outside {
                    let mouse = NSEvent.mouseLocation
                    let frame = board.frames.first { $0.id == id }
                    if let (link, title) = noteLink(id),
                       !NoteDropTargets.shared.drop(link, title: title, image: frame?.asset, at: mouse) {
                        BoardDropTargets.shared.drop(payload(id), at: mouse)
                    }
                    NoteDropTargets.shared.end()
                    BoardDropTargets.shared.end()
                    // Linked or copied elsewhere: the frame goes back where it was.
                    withAnimation(.snappy(duration: 0.22)) { reorder = nil; outside = false }
                    return
                }
                withAnimation(.snappy(duration: 0.22)) {
                    edit { $0.move(finished.id, to: finished.target) }
                    reorder = nil
                }
            }
    }

    private func addTile(_ layout: BoardLayout) -> some View {
        let origin = layout.origin(of: board.frames.count)
        return AddTile(action: addFromPanel)
            .frame(width: layout.grid.cellWidth, height: layout.grid.imageHeight)
            .offset(x: origin.x, y: origin.y)
    }

    @ViewBuilder private func insertionMark(_ layout: BoardLayout) -> some View {
        if case .insert(let index) = drop {
            let grid = layout.grid
            // When the next frame starts a new row, mark the right edge of the previous one.
            let atRowEnd = index > 0 && layout.origin(of: index).y != layout.origin(of: index - 1).y
            let origin = layout.origin(of: atRowEnd ? index - 1 : index)
            let x = atRowEnd ? origin.x + grid.cellWidth + grid.spacing / 2 : origin.x - grid.spacing / 2
            Capsule().fill(accent)
                .shadow(color: .black.opacity(0.4), radius: 1)
                .frame(width: 3, height: grid.imageHeight)
                .offset(x: x - 1.5, y: origin.y)
                .allowsHitTesting(false)
        }
    }

    private func sceneHeader(_ scene: SceneRange, width: CGFloat) -> some View {
        let start = board.frames[scene.frames.lowerBound].id
        return HStack(spacing: 10) {
            TextField("Scene name", text: Binding(
                get: { scene.title ?? "" },
                set: { name in edit(coalescing: "scene-\(start)") { b in
                    if let i = b.frames.firstIndex(where: { $0.id == start }) { b.frames[i].scene = name }
                } }))
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .fixedSize()
                .frame(minWidth: 60, alignment: .leading)
            Text(verbatim: (scene.frames.count == 1 ? String(localized: "\(String(scene.frames.count)) shot")
                            : String(localized: "\(String(scene.frames.count)) shots")) + " · \(String(format: "%g", scene.duration))s")
                .font(.system(size: 11)).foregroundStyle(.tertiary)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            Button { setScene(start, nil) } label: { Image(systemName: "xmark").font(.system(size: 9)) }
                .buttonStyle(.plain).foregroundStyle(.tertiary).help("Remove this scene heading")
        }
        .frame(width: max(width, 1), height: BoardLayout.headerHeight - 10)
    }

    private func setScene(_ frame: UUID, _ title: String?) {
        withAnimation(.snappy) {
            edit { b in
                if let i = b.frames.firstIndex(where: { $0.id == frame }) { b.frames[i].scene = title }
            }
        }
    }

    private func addBlank() {
        if let id = FileActions.addBlankFrame(section: sectionID, project: projectID, aspect: board.aspect, store: store) {
            selection = id
            sheet = .sketch(frame: id)
        }
    }

    private var exportName: String { store.library.selectedProject?.name ?? "Storyboard" }

    private var emptyHint: some View {
        VStack(spacing: 6) {
            Text("Drop images or videos to begin your storyboard").font(.system(size: 14))
            Text("Or add a blank frame below and sketch it.").font(.system(size: 12)).foregroundStyle(.tertiary)
        }
        .foregroundStyle(.secondary)
        .allowsHitTesting(false)
    }

    private var controls: some View {
        FloatingBar {
            BarButton(symbol: "photo.badge.plus", help: "Add images or videos", action: addFromPanel)
            BarButton(symbol: "plus.rectangle", help: "Add a blank frame to sketch", action: addBlank)
            BarButton(symbol: "play.rectangle", help: "Present and play animatic (Space)") { present(from: selection) }
            Menu {
                if let track = board.soundtrack {
                    Text(track.title)
                    Button("Remove Soundtrack") { edit { $0.soundtrack = nil } }
                }
                Button(board.soundtrack == nil ? "Add Soundtrack…" : "Replace Soundtrack…") {
                    FileActions.chooseSoundtrack(for: sectionID, in: projectID, store: store)
                }
            } label: {
                Image(systemName: board.soundtrack == nil ? "music.note" : "music.note.list")
            }
            .hoverHighlight()
            .help("Animatic soundtrack")
            Menu {
                Button("Storyboard PDF…") { FileActions.exportSection(store: store) }
                Button("Animatic Video (MP4)…") { FileActions.exportVideo(board, name: exportName, store: store) }
                Button("Shot List (CSV)…") { FileActions.exportShotList(board, name: exportName, store: store) }
                Button("Pitch Deck…") { store.showsDeckExport = true }
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .hoverHighlight()
            .help("Export")
            Divider().frame(height: 14)
            Menu(board.aspect.label) {
                Picker("Aspect ratio", selection: setting(\.aspect)) {
                    ForEach(FrameAspect.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
            }
            .hoverHighlight()
            .help("Aspect ratio of every frame")
            Menu {
                Picker("Frame size", selection: setting(\.frameSize)) {
                    ForEach(FrameSize.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue.capitalized)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "square.grid.2x2")
            }
            .hoverHighlight()
            .help("Frame size")
            BarButton(symbol: board.showsNotes ? "text.below.photo.fill" : "text.below.photo",
                      help: board.showsNotes ? "Hide descriptions" : "Show descriptions") {
                withAnimation(.snappy) { edit { $0.showsNotes.toggle() } }
            }
        }
    }

    // MARK: Actions

    private func edit(coalescing key: String? = nil, _ change: (inout Storyboard) -> Void) {
        store.editStoryboard(sectionID, in: projectID, coalescing: key, change)
    }

    private func setting<T>(_ path: WritableKeyPath<Storyboard, T>) -> Binding<T> {
        Binding(get: { board[keyPath: path] }, set: { value in edit { $0[keyPath: path] = value } })
    }

    private func noteBinding(_ frame: StoryboardFrame) -> Binding<String> {
        Binding(get: { frame.note }, set: { text in
            edit(coalescing: "note-\(frame.id)") { b in
                if let i = b.frames.firstIndex(where: { $0.id == frame.id }) { b.frames[i].note = text }
            }
        })
    }

    private func select(_ id: UUID?) {
        endTextEditing()
        store.endCoalescing()
        selection = id
        extra = []
    }

    /// Every picked frame.
    private var chosen: Set<UUID> {
        var ids = extra
        if let selection { ids.insert(selection) }
        return ids
    }

    /// Command-click adds a frame to the selection or takes it out; Shift-click picks every frame from the last one.
    private func pickMore(_ id: UUID, range: Bool) {
        endTextEditing()
        store.endCoalescing()
        let ids = board.frames.map(\.id)
        if range, let selection, let a = ids.firstIndex(of: selection), let b = ids.firstIndex(of: id) {
            extra = Set(ids[min(a, b)...max(a, b)]).subtracting([id])
            self.selection = id
            return
        }
        var all = chosen
        if all.contains(id) { all.remove(id) } else { all.insert(id) }
        let rest = ids.filter { all.contains($0) && $0 != id }
        let primary = all.contains(id) ? id : rest.last
        selection = primary
        extra = Set(rest).subtracting(primary.map { [$0] } ?? [])
    }

    private func removeAll(_ ids: Set<UUID>) {
        withAnimation(.snappy) { edit { $0.remove(ids) } }
        selection = nil
        extra = []
    }

    /// Copies of the frames, placed right after the last of them, without scene headings; the copies are picked.
    private func duplicate(_ ids: Set<UUID>) {
        var added: [UUID] = []
        withAnimation(.snappy) {
            edit { b in
                let picked = b.frames.enumerated().filter { ids.contains($0.element.id) }
                guard let last = picked.last?.offset else { return }
                let copies = picked.map { entry -> StoryboardFrame in
                    var copy = entry.element
                    copy.id = UUID()
                    copy.scene = nil
                    return copy
                }
                b.frames.insert(contentsOf: copies, at: last + 1)
                added = copies.map(\.id)
            }
        }
        guard let newest = added.last else { return }
        selection = newest
        extra = Set(added.dropLast())
    }

    private func remove(_ id: UUID) {
        withAnimation(.snappy) { edit { $0.remove([id]) } }
        extra.remove(id)
        if selection == id { selection = nil }
    }

    private func replace(_ id: UUID) {
        let chosen = MediaImport.chooseFiles(multiple: false)
        guard !chosen.isEmpty else { return }
        MediaImport.add(chosen, store: store) { refs in
            edit { $0.replaceImage(of: id, with: refs[0]) }
        }
    }

    private func addFromPanel() { insert(MediaImport.chooseFiles(), at: nil) }

    private func insert(_ sources: [MediaSource], at index: Int?) {
        guard !sources.isEmpty else { return }
        MediaImport.add(sources, store: store) { refs in
            withAnimation(.snappy) { edit { $0.insert(refs, at: index) } }
        }
    }

    private func receive(_ providers: [NSItemProvider], target: DropTarget) {
        // Capture the frame now: the order may change while files are loading.
        let replaced: UUID? = if case .replace(let i) = target, board.frames.indices.contains(i) { board.frames[i].id } else { nil }
        MediaImport.receive(providers, store: store) { refs in
            withAnimation(.snappy) {
                edit { b in
                    if let replaced { b.replaceImage(of: replaced, with: refs[0]) }
                    else if case .insert(let index) = target { b.insert(refs, at: index) }
                }
            }
        }
    }

    private func handle(_ key: WorkspaceKey) -> Bool {
        switch key {
        case .delete:
            guard selection != nil else { return false }
            removeAll(chosen)
        case .escape:
            guard selection != nil else { return false }
            select(nil)
        case .duplicate:
            guard selection != nil else { return false }
            duplicate(chosen)
        case .copy, .cut:
            guard selection != nil, ElementClipboard.copy(chosen, from: address, store: store) else { return false }
            if case .cut = key { removeAll(chosen) }
        case .space:
            guard !board.frames.isEmpty else { return false }
            present(from: selection)
        case .paste:
            let after = board.frames.firstIndex { $0.id == selection }.map { $0 + 1 }
            // Frames or pictures copied from a board go in after the selected frame, or at the end.
            if let copied = ElementClipboard.copied {
                var added: [UUID] = []
                withAnimation(.snappy) {
                    added = ElementClipboard.paste(copied, into: address, at: .index(after ?? board.frames.count), store: store)
                }
                if let first = added.first { select(first) }
                else { store.warning = String(localized: "Text and colour chips can only go on moodboards, so they stayed here.") }
                return true
            }
            let sources = MediaImport.fromPasteboard()
            guard !sources.isEmpty else { return false }
            insert(sources, at: after)
        case .arrow(let dx, let dy):
            guard let i = board.frames.firstIndex(where: { $0.id == selection }), dy == 0 else { return false }
            select(board.frames[min(max(i + (dx > 0 ? 1 : -1), 0), board.frames.count - 1)].id)
        default:
            return false
        }
        return true
    }
}
