import SwiftUI
import UniformTypeIdentifiers
import FramesCore

/// The freeform workspace: an unbounded canvas where everything is placed by hand.
struct MoodboardView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.accent) private var accent
    let projectID: UUID
    let sectionID: UUID
    let board: Moodboard

    @State private var camera: Viewport
    @State private var size: CGSize = .zero
    @State private var selection: Set<UUID> = []
    /// Where the last right-click landed, for the menu of an empty spot.
    @State private var menuPoint: CGPoint?
    @State private var editing: Editing?
    /// How far the text or note being written runs below its element, on screen.
    @State private var editingOverflow: CGFloat = 0
    /// The width of the bar above the selection, with its margin, to know whether it fits beside it.
    @State private var selectionBarWidth: CGFloat = 0
    @State private var interaction: Interaction?
    @State private var marquee: CGRect?
    @State private var marqueeBase: Set<UUID> = []
    @State private var panStart: CGPoint?
    @State private var isDropTarget = false
    @State private var sheet: BoardSheet?
    @State private var sketching = false
    @State private var showsInstalledFonts = false
    @State private var sampleText = ""
    /// The points of the stroke in progress.
    @State private var points: [CGPoint] = []
    @State private var guides = CanvasGeometry.Snap()
    /// Everything a drag carries: the selection and, on a mind map, the branches below it.
    @State private var movingIDs: Set<UUID> = []
    /// Mind map: the item a dragged one would hang from if dropped now.
    @State private var dropTarget: UUID?
    /// Mind map: a branch being pulled out of the selected item.
    @State private var linkDrag: LinkDrag?
    /// A branch picked by clicking its line, named by the idea that hangs from it: Delete removes it.
    @State private var chosenLink: UUID?
    /// Mind map mode: the element a drag pulls a string out of, because it began on its edge.
    @State private var stringFrom: UUID?
    /// Mind map: where dragged ideas will end up if let go now, when that differs from under the pointer.
    @State private var dragPreview: [UUID: CGRect] = [:]
    /// Where just-dropped items are shown until the board catches up, so they never jump back
    /// for a frame and then glide again.
    @State private var pendingFrames: [UUID: CGRect] = [:]
    /// The pointer is over a note or another board in another area: letting go links or copies the element there.
    @State private var draggingToNote = false
    /// Items just moved a layer with + or -, for a short pop up or dip down.
    @State private var layerNudge: (ids: Set<UUID>, up: Bool)?
    /// One press of + or -, so holding it on to the very top or bottom undoes as one step.
    @State private var layerPress = ""
    @State private var layerHeld = false
    /// The bar above the selection: its colour and text settings panels.
    @State private var showsColours = false
    @State private var showsGroupColours = false
    @State private var showsTextSettings = false
    /// Words chosen in the text being written.
    @State private var picked: PickedWords?

    private static let lift = Animation.spring(response: 0.28, dampingFraction: 0.72)
    private static let settleSpring = Animation.spring(response: 0.38, dampingFraction: 0.78)

    private static let space = "moodboard"

    enum Editing: Equatable { case text(UUID), note(UUID), group(UUID) }

    struct LinkDrag: Equatable {
        var from: UUID
        var to: CGPoint
        var moved: Bool
    }

    /// A move or resize in progress. Committed to the model on release.
    enum Interaction: Equatable {
        case move(CGSize)
        case resize(UUID, Corner, CGSize)
        case rotate(UUID, Double)
    }

    init(projectID: UUID, sectionID: UUID, board: Moodboard) {
        self.projectID = projectID
        self.sectionID = sectionID
        self.board = board
        _camera = State(initialValue: board.viewport)
    }

    /// The stored offset is relative to the middle of the window, so resizing
    /// keeps the same part of the board centred.
    private var viewport: Viewport {
        Viewport(offset: CGPoint(x: camera.offset.x + size.width / 2, y: camera.offset.y + size.height / 2),
                 scale: camera.scale)
    }

    private var center: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }

    private func show(_ v: Viewport) {
        camera = Viewport(offset: CGPoint(x: v.offset.x - size.width / 2, y: v.offset.y - size.height / 2),
                          scale: v.scale)
    }

    var body: some View {
        GeometryReader { geo in canvas(geo) }
        .overlay { if board.items.isEmpty { board.isMindMap ? AnyView(mindHint) : AnyView(emptyHint) } }
        .overlay { if isDropTarget { Rectangle().strokeBorder(accent, lineWidth: 2).allowsHitTesting(false) } }
        .overlay(alignment: .bottomTrailing) { if !sketching { controls } }
        .overlay(alignment: .bottom) { if sketching { DrawBar { stopSketching() } } }
        .overlay(alignment: .top) {
            if !sketching {
                VStack(spacing: 0) {
                    if board.purpose == .typography { typographyBar }
                }
            }
        }
        .sheet(isPresented: $showsInstalledFonts) {
            InstalledFontsSheet { addSpecimens($0) }
        }
        .sheet(item: $sheet) { sheetView($0) }
        .task(id: "\(store.reveal?.uuidString ?? "")-\(size.width > 0)") {
            // An item, or a group (from a link in a note).
            guard size.width > 0, let wanted = store.reveal else { return }
            let targets = board.items.filter { $0.id == wanted || $0.groupID == wanted }
            guard let first = targets.first else { return }
            let box = targets.dropFirst().reduce(first.frame) { $0.union($1.frame) }
            selection = Set(targets.map(\.id))
            withAnimation(.snappy) {
                camera.offset = CGPoint(x: -box.midX * camera.scale, y: -box.midY * camera.scale)
            }
            store.reveal = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification), perform: noteSelection)
        .onChange(of: selection) { _, ids in
            if let words = picked, !ids.contains(words.item) { picked = nil }
            store.boardSelection = BoardSelection(project: projectID, section: sectionID, ids: Array(ids))
            Peek.shared.follow(selectedAssets, store: store)
        }
        .task(id: camera) {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { saveCamera() }
        }
        .onDisappear {
            finishEditing()
            saveCamera()
            if store.boardSelection?.section == sectionID { store.boardSelection = nil }
        }
    }

    // MARK: Items

    private func displayedFrame(_ item: CanvasItem) -> CGRect {
        let frame = pendingFrames[item.id] ?? item.frame
        switch interaction {
        case .move(let d) where movingIDs.contains(item.id):
            return frame.offsetBy(dx: d.width, dy: d.height)
        case .resize(let id, let corner, let delta) where id == item.id:
            return resized(item, corner: corner, delta: delta).frame
        default:
            return item.frame
        }
    }

    /// The item with the text size, crop and shape it has while a corner is being dragged.
    private func displayed(_ item: CanvasItem) -> CanvasItem {
        guard case .resize(let id, let corner, let delta) = interaction, id == item.id else { return item }
        let result = resized(item, corner: corner, delta: delta)
        var copy = item
        if let scale = result.fontScale { copy.fontScale = scale }
        if let crop = result.crop { copy.crop = crop }
        if let stretch = result.stretch { copy.stretch = stretch }
        return copy
    }

    struct Resized {
        var frame: CGRect
        var fontScale: Double?
        /// Set when the drag crops: the part of the picture shown, nil inside for all of it.
        var crop: CGRect??
        var stretch: Bool?
    }

    /// The frame an item gets from dragging a corner. Dragging a corner of text makes the
    /// writing bigger or smaller, the way it does a picture, and gives its new `fontScale`.
    /// Holding Shift changes width and height apart: a picture is pulled out of shape, text
    /// keeps its size and flows into the new width. Holding Option crops a picture instead.
    private func resized(_ item: CanvasItem, corner: Corner, delta: CGSize) -> Resized {
        let keys = NSEvent.modifierFlags
        let rotation = item.rotation ?? 0
        guard case .text = item.content else {
            if item.asset != nil, keys.contains(.option) {
                let cut = CanvasGeometry.cropResize(item.frame, corner: corner, by: delta, rotation: rotation, crop: item.crop)
                return Resized(frame: cut.frame, crop: .some(cut.crop))
            }
            if item.asset != nil, keys.contains(.shift) {
                return Resized(frame: CanvasGeometry.resize(item.frame, corner: corner, by: delta, rotation: rotation, free: true),
                               stretch: true)
            }
            return Resized(frame: CanvasGeometry.resize(item.frame, corner: corner, by: delta, rotation: rotation))
        }
        let delta = CanvasGeometry.rotate(delta, degrees: -rotation)
        let dragged = max(item.frame.width + (corner.isLeft ? -delta.width : delta.width), 40)
        if keys.contains(.shift) {
            // The box changes shape; the writing stays the size it is and wraps to fit.
            var measured = item
            measured.frame.size.width = dragged
            return Resized(frame: CGRect(x: corner.isLeft ? item.frame.maxX - dragged : item.frame.minX, y: item.frame.minY,
                                         width: dragged, height: TextMetrics.height(measured)))
        }
        let before = item.fontScale ?? 1
        let next = min(max(before * Double(dragged / max(item.frame.width, 1)), Moodboard.fontScaleRange.lowerBound),
                       Moodboard.fontScaleRange.upperBound)
        let width = item.frame.width * CGFloat(next / before)
        var measured = item
        measured.fontScale = next
        measured.frame.size.width = width
        let frame = CGRect(x: corner.isLeft ? item.frame.maxX - width : item.frame.minX, y: item.frame.minY, width: width,
                           height: TextMetrics.height(measured))
        return Resized(frame: frame, fontScale: next)
    }

    private func displayedRotation(_ item: CanvasItem) -> Double {
        if case .rotate(let id, let angle) = interaction, id == item.id { return angle }
        return item.rotation ?? 0
    }

    private func itemView(_ item: CanvasItem) -> some View {
        let rect = viewport.toScreen(displayedFrame(item))
        let isEditing = editing == .text(item.id) || editing == .note(item.id)
        return CanvasItemView(
            item: displayed(item), screenSize: rect.size, scale: viewport.scale,
            isSelected: selection.contains(item.id),
            showsHandles: selection == [item.id] && editing == nil,
            editing: editing,
            text: textBinding(item),
            note: noteBinding(item),
            onResize: { corner, translation, ended in
                let delta = CGSize(width: translation.width / viewport.scale, height: translation.height / viewport.scale)
                if ended {
                    Haptics.drop()
                    let result = resized(item, corner: corner, delta: delta)
                    edit { $0.update(item.id) {
                        $0.frame = result.frame
                        if let scale = result.fontScale { $0.fontScale = abs(scale - 1) < 0.005 ? nil : (scale * 1000).rounded() / 1000 }
                        if let crop = result.crop { $0.crop = crop }
                        if let stretch = result.stretch { $0.stretch = stretch }
                    } }
                    interaction = nil
                } else {
                    if case .resize(let id, _, _) = interaction, id == item.id {} else { Haptics.grab() }
                    interaction = .resize(item.id, corner, delta)
                }
            },
            onRotate: { location, ended in
                let middle = viewport.toScreen(item.frame)
                var angle = atan2(location.y - middle.midY, location.x - middle.midX) * 180 / .pi + 90
                // Settle onto multiples of 45 degrees when close.
                let nearest = (angle / 45).rounded() * 45
                if abs(angle - nearest) < 4 { angle = nearest }
                angle = (angle + 360).truncatingRemainder(dividingBy: 360)
                // Settled onto a multiple of 45°: a tap as it clicks in.
                if !ended, angle.truncatingRemainder(dividingBy: 45) == 0 {
                    if case .rotate(let id, let previous) = interaction, id == item.id, previous == angle {} else { Haptics.align() }
                }
                if ended {
                    edit { $0.update(item.id) { $0.rotation = angle == 0 ? nil : angle } }
                    interaction = nil
                } else {
                    interaction = .rotate(item.id, angle)
                }
            },
            onFinishEditing: {
                if editing == .text(item.id) || editing == .note(item.id) { finishEditing() }
            },
            space: Self.space,
            node: nodeLook(item),
            onTab: board.isMindMap ? { addMindChild(of: item.id) } : nil,
            // Mind map mode: the edge of the hovered element thickens; pulling from it draws a string.
            onLink: board.isMindMap && editing == nil && !sketching ? { _, _ in } : nil)
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        // Extends past the edges so the corner and rotate handles can be grabbed.
        // While writing, the text with its marks, or the note, runs below the element: clicks there
        // place the caret or pick words instead of falling through to the board and ending the editing.
        .contentShape(HandleArea(active: selection == [item.id], reach: board.isMindMap ? EdgeBand.outside : 0,
                                 below: isEditing ? editingOverflow : 0))
        .gesture(moveGesture(item), including: isEditing ? .subviews : .all)
        .contextMenu { menu(for: item) }
        .rotationEffect(.degrees(displayedRotation(item)))
        // Picked up: a little larger, with a shadow, so it reads as held above the board.
        .scaleEffect(isLifted(item) ? 1.04 : 1)
        // Moved a layer: a small pop toward you when it comes up, a small dip when it goes down.
        .scaleEffect(layerNudge?.ids.contains(item.id) == true ? (layerNudge!.up ? 1.035 : 0.965) : 1)
        .shadow(color: .black.opacity(isLifted(item) ? 0.35 : 0), radius: isLifted(item) ? 10 : 0, y: isLifted(item) ? 6 : 0)
        .opacity(dragPreview[item.id] != nil ? 0.75 : 1)
        // Over a note in another area: the element shrinks back, it will be linked, not moved.
        .opacity(draggingToNote && movingIDs.contains(item.id) ? 0.45 : 1)
        .animation(Self.lift, value: isLifted(item))
        .offset(x: rect.minX, y: rect.minY)
    }

    /// Whether a point on screen is on the thin band along an element's edge: a little outside it,
    /// a hair inside. Anywhere else inside grabs the element.
    private func isOnEdge(_ point: CGPoint, of item: CanvasItem) -> Bool {
        let rect = viewport.toScreen(displayedFrame(item))
        return rect.insetBy(dx: -EdgeBand.outside, dy: -EdgeBand.outside).contains(point)
            && !rect.insetBy(dx: EdgeBand.inside, dy: EdgeBand.inside).contains(point)
    }

    private func isLifted(_ item: CanvasItem) -> Bool {
        if case .move = interaction { return movingIDs.contains(item.id) }
        return false
    }

    /// The top of a drag: the dragged items not hanging from another dragged one.
    private var dragTops: Set<UUID> {
        selection.filter { board.parent(of: $0).map { !selection.contains($0) } ?? true }
    }

    /// What letting go now would do: dragged items moved by `delta`, hung from the target, or nudged off others.
    private func landing(_ delta: CGSize, target: UUID?) -> Moodboard {
        var copy = board
        let ids = movingIDs
        for i in copy.items.indices where ids.contains(copy.items[i].id) {
            copy.items[i].frame = copy.items[i].frame.offsetBy(dx: delta.width, dy: delta.height)
        }
        if let target {
            for id in dragTops where copy.link(id, to: target) { copy.place(id, under: target) }
        } else if copy.keepsLayout {
            copy.settle(ids)
        }
        return copy
    }

    /// Outlines where dragged ideas will land, so the outcome is clear before letting go.
    private var ghosts: some View {
        ForEach(dragPreview.keys.sorted { $0.uuidString < $1.uuidString }, id: \.self) { id in
            if let rect = dragPreview[id] {
                let screen = viewport.toScreen(rect)
                let look = MindShape.node(CGRect(origin: .zero, size: screen.size), scale: viewport.scale)
                RoundedRectangle(cornerRadius: look.radius, style: .continuous)
                    .fill(accent.opacity(0.10))
                    .overlay(RoundedRectangle(cornerRadius: look.radius, style: .continuous)
                        .strokeBorder(accent.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                    .frame(width: look.rect.width, height: look.rect.height)
                    .offset(x: screen.minX + look.rect.minX, y: screen.minY + look.rect.minY)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .animation(Self.lift, value: rect)
            }
        }
    }

    private func moveGesture(_ item: CanvasItem, onDoubleClick: (() -> Void)? = nil) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                // Mind map mode: a drag that starts on the thin band along the edge pulls a string;
                // anywhere inside, it moves the element as usual.
                if interaction == nil, stringFrom == nil, linkDrag == nil, board.isMindMap, editing == nil, onDoubleClick == nil,
                   isOnEdge(value.startLocation, of: item) {
                    stringFrom = item.id
                }
                if stringFrom == item.id {
                    let moved = abs(value.translation.width) > 3 || abs(value.translation.height) > 3
                    pullString(from: item.id, to: value.location, moved: moved, ended: false)
                    return
                }
                let extending = !NSEvent.modifierFlags.isDisjoint(with: [.shift, .command])
                if interaction == nil {
                    finishEditing()
                    let group = board.expandingGroups([item.id])
                    if extending { selection.formSymmetricDifference(group) }
                    else if !selection.contains(item.id) { selection = group }
                    movingIDs = board.isMindMap ? selection.union(board.descendants(of: selection)) : selection
                }
                let t = value.translation
                if case .move(let d) = interaction, d == .zero, abs(t.width) <= 2, abs(t.height) <= 2 { return }
                if interaction == nil && abs(t.width) <= 2 && abs(t.height) <= 2 {
                    interaction = .move(.zero)
                    return
                }
                var delta = CGSize(width: t.width / viewport.scale, height: t.height / viewport.scale)
                // Picked up: the first real move after the press.
                if interaction == nil || interaction == .move(.zero) { Haptics.grab() }
                let before = guides
                guides = CanvasGeometry.Snap()
                // Hold Control to move without snapping.
                if !NSEvent.modifierFlags.contains(.control) {
                    let moving = CanvasGeometry.union(board.items.filter { movingIDs.contains($0.id) }.map(\.visibleBounds))
                    let snap = CanvasGeometry.snap(moving.offsetBy(dx: delta.width, dy: delta.height),
                                                   to: shownItems.filter { !movingIDs.contains($0.id) }.map(\.visibleBounds),
                                                   threshold: 6 / viewport.scale)
                    delta.width += snap.offset.width
                    delta.height += snap.offset.height
                    guides = snap
                    // Caught by a guide: a tap each time a new line appears.
                    if (snap.vertical != nil && snap.vertical != before.vertical)
                        || (snap.horizontal != nil && snap.horizontal != before.horizontal) {
                        Haptics.align()
                    }
                }
                if board.isMindMap {
                    let target = node(at: viewport.toCanvas(value.location), excluding: movingIDs)
                    if target != dropTarget { withAnimation(Self.lift) { dropTarget = target } }
                    let landed = landing(delta, target: target)
                    var preview: [UUID: CGRect] = [:]
                    for item in landed.items where movingIDs.contains(item.id) {
                        guard let start = board.items.first(where: { $0.id == item.id })?.frame else { continue }
                        let held = start.offsetBy(dx: delta.width, dy: delta.height)
                        if abs(held.minX - item.frame.minX) > 1 || abs(held.minY - item.frame.minY) > 1 { preview[item.id] = item.frame }
                    }
                    if preview.keys.sorted(by: { $0.uuidString < $1.uuidString }) != dragPreview.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
                        withAnimation(Self.lift) { dragPreview = preview }
                    } else {
                        dragPreview = preview
                    }
                }
                interaction = .move(delta)
                // Over a note in another area, or another board: dropping there links or copies.
                let toNote = NoteDropTargets.shared.hover(at: NSEvent.mouseLocation, link: noteLink(for: movingIDs))
                if toNote { BoardDropTargets.shared.end() }
                let overNote = toNote || BoardDropTargets.shared.hover(at: NSEvent.mouseLocation, dragPayload)
                if overNote != draggingToNote { withAnimation(Self.lift) { draggingToNote = overNote } }
            }
            .onEnded { value in
                if stringFrom == item.id {
                    stringFrom = nil
                    if linkDrag?.moved == true {
                        pullString(from: item.id, to: value.location, moved: true, ended: true)
                    } else {
                        linkDrag = nil
                        withAnimation(Self.lift) { dropTarget = nil }
                    }
                    return
                }
                // Let go after a move, wherever it lands.
                if case .move(let d) = interaction, d != .zero { Haptics.drop() }
                if case .move = interaction, draggingToNote, let link = noteLink(for: movingIDs),
                   NoteDropTargets.shared.drop(link.0, title: link.1, image: droppedPicture, at: NSEvent.mouseLocation) {
                    // Linked from a note: the element goes back where it was.
                    withAnimation(Self.settleSpring) { interaction = nil }
                } else if case .move = interaction, draggingToNote,
                          BoardDropTargets.shared.drop(dragPayload, at: NSEvent.mouseLocation) {
                    // Copied to another board: the element goes back where it was.
                    withAnimation(Self.settleSpring) { interaction = nil }
                } else if case .move(let d) = interaction, d != .zero {
                    // Stays where it was let go, unless dropped on another idea or on top of one:
                    // then it glides to the outline shown during the drag.
                    let landed = board.isMindMap ? landing(d, target: dropTarget) : nil
                    let ids = movingIDs
                    // Held where they were let go, then glide to where they land; the board is
                    // changed underneath without animating.
                    var held: [UUID: CGRect] = [:]
                    for item in board.items where ids.contains(item.id) { held[item.id] = item.frame.offsetBy(dx: d.width, dy: d.height) }
                    var final = held
                    if let landed { for item in landed.items where ids.contains(item.id) { final[item.id] = item.frame } }
                    var still = Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) {
                        pendingFrames = held
                        interaction = nil
                        edit { b in
                            if let landed { b = landed } else {
                                for id in ids { b.update(id) { $0.frame = $0.frame.offsetBy(dx: d.width, dy: d.height) } }
                            }
                        }
                    }
                    if final != held { withAnimation(Self.settleSpring) { pendingFrames = final } }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        if pendingFrames == final { withTransaction(still) { pendingFrames = [:] } }
                    }
                } else if onDoubleClick == nil, NSApp.currentEvent?.clickCount == 1,
                          NSEvent.modifierFlags.isDisjoint(with: [.shift, .command]), followLink(at: value.location, in: item) {
                    // A click on linked words follows the link.
                } else if NSApp.currentEvent?.clickCount == 2, let onDoubleClick {
                    onDoubleClick()
                } else if NSApp.currentEvent?.clickCount == 2 {
                    selection = [item.id]
                    switch item.content {
                    case .text: editing = .text(item.id)
                    case .image: editing = .note(item.id)
                    case .swatch(let hex): copyText(hex)
                    case .drawing, .font: break
                    }
                }
                interaction = nil
                guides = CanvasGeometry.Snap()
                movingIDs = []
                NoteDropTargets.shared.end()
                BoardDropTargets.shared.end()
                withAnimation(Self.lift) {
                    dropTarget = nil
                    dragPreview = [:]
                    draggingToNote = false
                }
            }
    }

    private var address: SectionAddress { SectionAddress(project: projectID, section: sectionID) }

    private var dragPayload: BoardDragPayload {
        BoardDragPayload(from: address, ids: movingIDs, hasMedia: board.items.contains { movingIDs.contains($0.id) && $0.asset != nil })
    }

    /// The picture a note can show when one picture is dropped on it.
    private var droppedPicture: AssetRef? {
        let items = board.items.filter { movingIDs.contains($0.id) }
        return items.count == 1 ? items[0].asset : nil
    }

    /// What a note links to when these are dropped on it: their group when they make one up,
    /// else the first of them; and the words to write when no words are selected.
    private func noteLink(for ids: Set<UUID>) -> (NoteLink, String)? {
        let items = board.items.filter { ids.contains($0.id) }
        guard let first = items.first else { return nil }
        if let group = first.groupID, items.allSatisfy({ $0.groupID == group }),
           Set(board.items.filter { $0.groupID == group }.map(\.id)).isSubset(of: ids) {
            let name = board.groupStyles?.first { $0.id == group }?.name ?? ""
            return (.element(section: sectionID, element: group), name.isEmpty ? String(localized: "group") : name)
        }
        let title: String = switch first.content {
        case .text(let s, _): s
        case .swatch(let hex): hex
        case .font(let f): f.title
        case .image(let asset): first.note.isEmpty ? (asset.isVideo ? String(localized: "video") : String(localized: "image")) : first.note
        case .drawing: first.note.isEmpty ? String(localized: "sketch") : first.note
        }
        let words = title.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return (.element(section: sectionID, element: first.id), words.isEmpty ? String(localized: "link") : String(words.prefix(60)))
    }

    @ViewBuilder private func menu(for item: CanvasItem) -> some View {
        let targets: Set<UUID> = selection.contains(item.id) ? selection : board.expandingGroups([item.id])
        if board.isMindMap {
            Button("Add Branch") { addMindChild(of: item.id) }
            Button("Add Sibling") { addMindSibling(of: item.id) }
            if board.hasChildren(item.id) {
                Button(board.collapsed?.contains(item.id) == true ? "Expand Branch" : "Collapse Branch") {
                    withAnimation(Self.settleSpring) { edit { $0.toggleCollapsed(item.id) } }
                }
            }
            if targets.contains(where: { board.parent(of: $0) != nil }) {
                Button("Detach from Branch") { withAnimation(Self.settleSpring) { edit { $0.unlink(targets) } } }
            }
            Divider()
        } else if targets.contains(where: { board.parent(of: $0) != nil }) {
            Button("Detach from Branch") { withAnimation(Self.settleSpring) { edit { $0.unlink(targets) } } }
            Divider()
        }
        if case .text = item.content {
            Button("Edit Text") { selection = [item.id]; editing = .text(item.id) }
        } else {
            Button(item.note.isEmpty ? "Add Note" : "Edit Note") { selection = [item.id]; editing = .note(item.id) }
        }
        if case .swatch(let hex) = item.content { Button("Copy \(hex)") { copyText(hex) } }
        if let asset = item.asset {
            Button("Quick Look") {
                let chosen = assets(of: targets)
                Peek.shared.show(chosen.isEmpty ? [asset] : chosen, store: store, at: chosen.firstIndex(of: asset) ?? 0)
            }
            Button("Replace…") { replace(item.id) }
            if item.crop != nil || item.stretch == true {
                Button("Show Whole Image") { showWhole(item.id) }
            }
            if OfflineCopies.canKeep(asset, store: store) {
                Button("Keep a Copy on This Mac") { OfflineCopies.keep(asset, store: store) }
            }
            Button("Colour Palette…") { sheet = .palette(asset, item: item.id) }
            Button("Details & Tags…") { sheet = .info(asset) }
            Divider()
            AssetActionsMenu(asset: asset, store: store)
        }
        Divider()
        arrangeMenu(targets)
        Menu("Rotate") {
            Button("15° Left") { rotate(targets, by: -15) }
            Button("15° Right") { rotate(targets, by: 15) }
            Button("90° Right") { rotate(targets, by: 90) }
            Button("Straighten") { edit { b in for id in targets { b.update(id) { $0.rotation = nil } } } }
        }
        SendMenu(store: store, from: SectionAddress(project: projectID, section: sectionID), ids: targets)
        NoteLinkMenu(projectID: projectID, link: .element(section: sectionID, element: linkTarget(item, targets)))
        Divider()
        Button("Bring to Front") { edit { $0.bringToFront(targets) } }
        Button("Send to Back") { edit { $0.sendToBack(targets) } }
        Button("Duplicate") { duplicate(targets) }
        Divider()
        Button("Delete", role: .destructive) { delete(targets) }
    }

    // MARK: Canvas

    private var backgroundGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if marquee == nil && panStart == nil {
                    finishEditing()
                    chosenLink = nil
                    if NSEvent.modifierFlags.contains(.option) {
                        panStart = camera.offset
                    } else {
                        marqueeBase = NSEvent.modifierFlags.contains(.shift) ? selection : []
                        selection = marqueeBase
                    }
                }
                if let panStart {
                    camera.offset = CGPoint(x: panStart.x + value.translation.width, y: panStart.y + value.translation.height)
                } else {
                    let r = CGRect(x: min(value.startLocation.x, value.location.x),
                                   y: min(value.startLocation.y, value.location.y),
                                   width: abs(value.translation.width), height: abs(value.translation.height))
                    marquee = r
                    if r.width > 2 || r.height > 2 {
                        selection = board.expandingGroups(marqueeBase.union(
                            shownItems.filter { viewport.toScreen($0.visibleBounds).intersects(r) }.map(\.id)))
                    }
                }
            }
            .onEnded { value in
                let isClick = abs(value.translation.width) < 3 && abs(value.translation.height) < 3
                if isClick && panStart == nil && NSApp.currentEvent?.clickCount == 2 {
                    addText(at: viewport.toCanvas(value.location))
                } else if isClick && panStart == nil {
                    chosenLink = link(at: value.location)
                }
                marquee = nil
                panStart = nil
            }
    }

    private func scroll(_ delta: CGSize, at point: CGPoint, zooming: Bool) {
        if zooming {
            zoomFeedback(to: viewport.zoomed(to: viewport.scale * exp(delta.height * 0.006), anchor: point))
        } else {
            camera.offset.x += delta.width
            camera.offset.y += delta.height
        }
    }

    private func magnify(_ amount: CGFloat, at point: CGPoint) {
        zoomFeedback(to: viewport.zoomed(to: viewport.scale * (1 + amount), anchor: point))
    }

    /// Shows a zoomed view, with a tap on the trackpad as it passes 25, 50, 100 or 200%, or hits
    /// the end of the range.
    private func zoomFeedback(to next: Viewport) {
        Haptics.zoomed(from: viewport.scale, to: next.scale, range: CanvasGeometry.scaleRange)
        show(next)
    }

    private func zoom(to scale: CGFloat) {
        withAnimation(.snappy(duration: 0.2)) { show(viewport.zoomed(to: scale, anchor: center)) }
    }

    private func fit() {
        guard !board.items.isEmpty else { return withAnimation(.snappy) { camera = Viewport() } }
        withAnimation(.snappy) { show(.fitting(CanvasGeometry.union(board.items.map(\.visibleBounds)), in: size)) }
    }

    // MARK: Canvas (split out of body, which is long for the type checker)

    private func canvas(_ geo: GeometryProxy) -> some View {
        canvasLayers(geo)
        .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        .coordinateSpace(name: Self.space)
        .clipped()
        .contentShape(Rectangle())
        .onDrop(of: MediaImport.dropTypes, isTargeted: $isDropTarget) { providers, location in
            let point = viewport.toCanvas(location)
            // On a mind map, pictures dropped on an idea hang from it as new branches.
            let target = board.isMindMap ? node(at: point, excluding: []) : nil
            MediaImport.receive(providers, store: store) { refs in
                if let target { hang(refs, from: target) } else { place(refs, around: point) }
            }
            return true
        }
        .background(BoardDropAnchor(section: sectionID, hover: { point in
            let over = point != nil
            if over != isDropTarget { withAnimation(Self.lift) { isDropTarget = over } }
            let hovered = board.isMindMap ? point.flatMap { self.node(at: viewport.toCanvas($0), excluding: []) } : nil
            if hovered != dropTarget { withAnimation(Self.lift) { dropTarget = hovered } }
        }, drop: { payload, point in
            let spot = viewport.toCanvas(point)
            let parent = board.isMindMap ? node(at: spot, excluding: []) : nil
            withAnimation(Self.settleSpring) {
                store.edit { $0.transfer(payload.ids, from: payload.from, to: address, move: false, at: .point(spot, parent: parent)) }
            }
        }))
        .contextMenu(menuItems: emptySpotMenuView)
        .background(canvasEvents)
        .onChange(of: selection) { _, chosen in if !chosen.isEmpty { chosenLink = nil } }
        .onAppear { size = geo.size }
        .onChange(of: geo.size) { _, new in size = new }
    }

    private func canvasLayers(_ geo: GeometryProxy) -> some View {
        ZStack(alignment: .topLeading) {
            Theme.canvas
                .contentShape(Rectangle())
                .gesture(backgroundGesture)
            DotGrid(viewport: viewport)
            if size != .zero {
                ForEach(board.groupStyles ?? []) { style in groupFrame(style) }
                if board.links != nil || linkDrag != nil { branches }
                if !dragPreview.isEmpty { ghosts }
                ForEach(shownItems) { item in
                    itemView(item)
                        .transition(.scale(scale: 0.6, anchor: .center).combined(with: .opacity))
                }
                // Added from the browser and still arriving.
                ForEach(ImportProgress.shared.items(in: sectionID)) { pending in
                    let rect = viewport.toScreen(pending.frame)
                    PendingImportView(stage: pending.stage)
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                        .transition(.opacity)
                }
                if board.isMindMap { mindHandles }
                if !sketching, interaction == nil, marquee == nil, linkDrag == nil { selectionBar }
            }
            if let x = guides.vertical {
                Rectangle().fill(accent).frame(width: 1, height: geo.size.height)
                    .offset(x: x * viewport.scale + viewport.offset.x).allowsHitTesting(false)
            }
            if let y = guides.horizontal {
                Rectangle().fill(accent).frame(width: geo.size.width, height: 1)
                    .offset(y: y * viewport.scale + viewport.offset.y).allowsHitTesting(false)
            }
            if sketching { sketchSurface }
            if let marquee {
                Rectangle()
                    .fill(accent.opacity(0.1))
                    .overlay(Rectangle().strokeBorder(accent, lineWidth: 1))
                    .frame(width: marquee.width, height: marquee.height)
                    .offset(x: marquee.minX, y: marquee.minY)
                    .allowsHitTesting(false)
            }
        }
        .onPreferenceChange(EditingOverflowKey.self) { editingOverflow = $0 }
    }

    /// Kept out of `body`, which is already long for the type checker.
    private var canvasEvents: WorkspaceEvents {
        WorkspaceEvents(onKey: handle, onScroll: scroll, onMagnify: magnify, onRightClick: noteRightClick, onTextKey: textKey)
    }

    private func noteRightClick(_ point: CGPoint) { menuPoint = point }

    private func emptySpotMenuView() -> AnyView { AnyView(emptySpotMenu) }

    /// Right-click on an empty spot: what the bar offers, where the click was.
    @ViewBuilder private var emptySpotMenu: some View {
        if board.purpose != .typography && !sketching {
            let point = viewport.toCanvas(menuPoint ?? center)
            if let child = menuPoint.flatMap({ link(at: $0) }) {
                Button("Delete Link", role: .destructive) { deleteLink(child) }
                Divider()
            }
            Button("Add Images or Videos…") {
                let chosen = MediaImport.chooseFiles()
                if !chosen.isEmpty { MediaImport.add(chosen, store: store) { place($0, around: point) } }
            }
            Button("Add Text") { addText(at: point) }
            Divider()
            Button("Select All") { selection = Set(shownItems.map(\.id)) }
                .disabled(board.items.isEmpty)
            Button("Show Everything", action: fit)
                .disabled(board.items.isEmpty)
            Button("Actual size") { zoom(to: 1) }
        }
    }

    /// ⇧2: the selection fills the view, zoomed in up to 4×.
    private func fitSelection() {
        let chosen = board.items.filter { selection.contains($0.id) }
        guard !chosen.isEmpty else { return }
        withAnimation(.snappy) {
            show(.fitting(CanvasGeometry.union(chosen.map(\.visibleBounds)), in: size, maxScale: 4))
        }
    }

    private func saveCamera() { store.setViewport(camera, section: sectionID, in: projectID) }

    private var emptyHint: some View {
        VStack(spacing: 6) {
            Text("Drop images or videos anywhere").font(.system(size: 14))
            Text("Double-click to write. Scroll to pan, pinch to zoom.").font(.system(size: 12)).foregroundStyle(.tertiary)
        }
        .foregroundStyle(.secondary)
        .allowsHitTesting(false)
    }

    private var controls: some View {
        FloatingBar {
            BarButton(symbol: "photo.badge.plus", help: "Add images or videos") {
                let point = viewport.toCanvas(center)
                let chosen = MediaImport.chooseFiles()
                if !chosen.isEmpty { MediaImport.add(chosen, store: store) { place($0, around: point) } }
            }
            BarButton(symbol: "textformat", help: "Add text") { addText(at: viewport.toCanvas(center)) }
            BarButton(symbol: "scribble.variable", help: "Sketch on the board") {
                finishEditing()
                selection = []
                sketching = true
            }
            BarButton(symbol: "eyedropper", help: "Pick a colour from anywhere on screen", action: pickColour)
            if board.isMindMap { mindTools } else {
                BarButton(symbol: "rectangle.3.group", help: "Tidy up (selection, or everything)") {
                    let ids = selection.count > 1 ? selection : Set(board.items.map(\.id))
                    withAnimation(.snappy) { edit { $0.autoArrange(ids) } }
                }
            }
            if board.purpose != .typography {
                Button(action: toggleMindMapMode) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .frame(width: 26, height: 22)
                        .accentSelection(board.isMindMap, radius: 6)
                }
                .help(board.isMindMap ? "Mind map mode on: ideas as bubbles, with branch tools"
                                      : "Mind map mode: ideas as bubbles, with branch tools")
            }
            Menu {
                Button("Moodboard Image (PNG)…") { FileActions.exportSection(store: store) }
                Button("Pitch Deck…") { store.showsDeckExport = true }
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .hoverHighlight()
            .help("Export")
            Divider().frame(height: 14)
            BarButton(symbol: "minus", help: "Zoom out") { zoom(to: camera.scale / 1.25) }
            Button("\(Int((camera.scale * 100).rounded()))%") { zoom(to: 1) }
                .monospacedDigit()
                .help("Actual size")
            BarButton(symbol: "plus", help: "Zoom in") { zoom(to: camera.scale * 1.25) }
            BarButton(symbol: "arrow.up.left.and.down.right.magnifyingglass", help: "Fit everything", action: fit)
        }
    }

    // MARK: Editing

    /// What a note links to from this item's menu: its group when the whole group is chosen.
    private func linkTarget(_ item: CanvasItem, _ targets: Set<UUID>) -> UUID {
        guard let group = item.groupID else { return item.id }
        let members = Set(board.items.filter { $0.groupID == group }.map(\.id))
        return targets == members && members.count > 1 ? group : item.id
    }

    private func edit(coalescing key: String? = nil, _ change: (inout Moodboard) -> Void) {
        store.editMoodboard(sectionID, in: projectID, coalescing: key, change)
    }

    private func textBinding(_ item: CanvasItem) -> Binding<String> {
        Binding(get: {
            if case .text(let s, _) = item.content { return s }
            return ""
        }, set: { string in
            guard case .text(_, let textSize) = item.content else { return }
            let isMindMap = board.isMindMap
            edit(coalescing: "text-\(item.id)") { b in
                b.update(item.id) { $0.content = .text(string, textSize) }
                guard let points = b.items.first(where: { $0.id == item.id })?.textPoints else { return }
                if isMindMap { b.resizeNode(item.id, toWidth: TextMetrics.nodeWidth(string, points: points)) }
                b.update(item.id) { $0.frame.size.height = TextMetrics.height($0) }
            }
        })
    }

    private func noteBinding(_ item: CanvasItem) -> Binding<String> {
        Binding(get: { item.note }, set: { text in
            edit(coalescing: "note-\(item.id)") { $0.update(item.id) { $0.note = text } }
        })
    }

    // MARK: Sketching and colour

    private var sketchSurface: some View {
        let live: [Stroke] = {
            guard case .tool(let tool) = DrawTools.shared.mode, !points.isEmpty else { return [] }
            return [Stroke(tool: tool, color: DrawTools.shared.color, width: DrawTools.shared.width, points: points)]
        }()
        let view = viewport
        return Canvas { context, _ in
            context.withCGContext { cg in
                cg.translateBy(x: view.offset.x, y: view.offset.y)
                cg.scaleBy(x: view.scale, y: view.scale)
                StrokePainter.draw(live, in: cg, scale: CGSize(width: 1, height: 1))
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                let p = viewport.toCanvas(value.location)
                if DrawTools.shared.mode == .eraser {
                    edit(coalescing: "erase") { $0.erase(at: p, radius: DrawTools.eraserRadius / viewport.scale) }
                } else {
                    points.append(p)
                }
            }
            .onEnded { _ in
                if case .tool(let tool) = DrawTools.shared.mode, !points.isEmpty {
                    let stroke = Stroke(tool: tool, color: DrawTools.shared.color, width: DrawTools.shared.width, points: points)
                    edit { $0.draw(stroke) }
                }
                points = []
                store.endCoalescing()
            })
    }

    private func stopSketching() {
        sketching = false
        points = []
    }

    // MARK: The bar above the selection

    /// Settings appear where they are useful: just above what is selected, with only what fits it.
    /// Text gets colour, size, weight, alignment, style and a gear for everything else; sketches get
    /// colour and size; a picture gets its own tools; several elements get arranging and grouping.
    @ViewBuilder private var selectionBar: some View {
        let chosen = shownItems.filter { selection.contains($0.id) }
        if !chosen.isEmpty, size.width > 0 {
            let union = viewport.toScreen(CanvasGeometry.union(chosen.map { displayedFrame($0) }))
            // A whole group: the bar keeps clear of its frame and of the name on top of it.
            let frame = selectedGroup(chosen) == nil ? union
                : viewport.toScreen(MindShape.groupFrame(chosen.map { displayedFrame($0) })).insetBy(dx: 0, dy: -14).offsetBy(dx: 0, dy: -14)
            // While writing, the text shows its marks and grows past the element, or a note hangs below
            // it: the bar keeps clear of all of it, never in front of what is being written.
            let writing = chosen.count == 1 && (editing == .text(chosen[0].id) || editing == .note(chosen[0].id))
            let box = writing ? CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height + editingOverflow) : frame
            let spot = selectionBarSpot(box, single: chosen.count == 1, writing: writing)
            FloatingBar { selectionControls(chosen) }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { selectionBarWidth = $0 }
                .position(x: spot.x, y: spot.y)
                .transition(.opacity)
        }
    }

    /// Where the bar goes: above the selection, clear of a single element's rotate handle; below it
    /// when there is no room above; beside it when it fills the height. Only when what is being
    /// written fills the whole board does it sit at the top, over the text.
    private func selectionBarSpot(_ box: CGRect, single: Bool, writing: Bool) -> CGPoint {
        let lift: CGFloat = single ? 66 : 44
        let x = min(max(box.midX, 220), max(size.width - 220, 220))
        if box.minY - lift >= 44 { return CGPoint(x: x, y: box.minY - lift) }
        // The bar is 32 high inside a 16 margin: its centre sits 44 below, so it starts 12 under the text.
        if box.maxY + 44 <= size.height - 70 { return CGPoint(x: x, y: box.maxY + 44) }
        guard writing else { return CGPoint(x: x, y: min(box.maxY + 44, size.height - 70)) }
        let width = selectionBarWidth
        let y = min(max(box.minY + 16, 44), size.height - 70)
        if width > 0, box.maxX + width - 8 <= size.width { return CGPoint(x: box.maxX - 8 + width / 2, y: y) }
        if width > 0, box.minX - width + 8 >= 0 { return CGPoint(x: box.minX + 8 - width / 2, y: y) }
        return CGPoint(x: x, y: 44)
    }

    @ViewBuilder private func selectionControls(_ chosen: [CanvasItem]) -> some View {
        let ids = Set(chosen.map(\.id))
        let texts = chosen.filter { if case .text = $0.content { true } else { false } }
        let sketches = chosen.filter { if case .drawing = $0.content { true } else { false } }
        let colourable = texts + sketches
        let allText = !texts.isEmpty && texts.count == chosen.count
        if !colourable.isEmpty {
            Button { showsColours.toggle() } label: {
                Circle().fill(colourable.first?.color.map { Color.accent(from: $0) } ?? Color.primary)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.3)))
                    .frame(width: 20, height: 22)
                    .contentShape(Rectangle())
            }
            .help(allText ? "Text colour" : "Colour")
            .popover(isPresented: $showsColours, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 10) {
                    ColorRow(selected: colourable.first?.color) { hex in recolour(Set(colourable.map(\.id)), hex) }
                    if colourable.contains(where: { $0.color != nil }) {
                        Button("Theme colour") { edit { b in for item in colourable { b.update(item.id) { $0.color = nil; $0.textStyle = nil } } } }
                            .buttonStyle(.link)
                    }
                }
                .padding(12)
            }
            BarButton(symbol: "textformat.size.smaller", help: "Smaller") { resize(Set(colourable.map(\.id)), by: 1 / 1.15) }
            if let points = texts.first?.textPoints, allText {
                Text("\(Int(points.rounded()))").monospacedDigit().frame(minWidth: 20)
            }
            BarButton(symbol: "textformat.size.larger", help: "Larger") { resize(Set(colourable.map(\.id)), by: 1.15) }
        }
        if allText {
            let first = texts[0]
            Divider().frame(height: 14)
            barToggle("bold", help: "Bold", on: first.bold == true) { on in restyle(ids) { $0.bold = on ? true : nil } }
            barToggle("italic", help: "Italic", on: first.italic == true) { on in restyle(ids) { $0.italic = on ? true : nil } }
            let align = first.align ?? .left
            let next: TextAlign = align == .left ? .center : align == .center ? .right : .left
            BarButton(symbol: TextSettingsPanel.symbol(align), help: "Alignment") {
                restyle(ids) { $0.align = next == .left ? nil : next }
            }
            Menu {
                ForEach(store.library.styles) { style in
                    Toggle(LocalizedStringKey(style.name), isOn: Binding(get: { first.textStyle == style.id }, set: { _ in applyStyle(style, to: ids) }))
                }
            } label: {
                Text(LocalizedStringKey(store.library.styles.first { $0.id == first.textStyle }?.name ?? "Style")).lineLimit(1)
            }
            .hoverHighlight()
            .help("Text style")
            if texts.count == 1 {
                BarButton(symbol: "link", help: "Link words to a note or another element (⌘K)") { linkFromBar(first) }
            }
            BarButton(symbol: "slider.horizontal.3", help: "Font, styles and more") { showsTextSettings.toggle() }
                .popover(isPresented: $showsTextSettings, arrowEdge: .top) {
                    TextSettingsPanel(
                        items: texts, styles: store.library.styles,
                        change: { change in restyle(ids, change) },
                        setPoints: { points in
                            edit(coalescing: "points-\(ids.hashValue)") { $0.setTextPoints(ids, points) { TextMetrics.height($0) } }
                        },
                        applyStyle: { applyStyle($0, to: ids) },
                        saveStyle: { style in store.edit { $0.saveStyle(style) { TextMetrics.height($0) } } },
                        deleteStyle: { id in store.edit { $0.deleteStyle(id) } })
                }
        }
        if chosen.count == 1, let item = chosen.first, let asset = item.asset {
            if !colourable.isEmpty { Divider().frame(height: 14) }
            if item.crop != nil || item.stretch == true {
                BarButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Show Whole Image") { showWhole(item.id) }
            }
            BarButton(symbol: "swatchpalette", help: "Colour palette") { sheet = .palette(asset, item: item.id) }
            BarButton(symbol: "note.text", help: item.note.isEmpty ? "Add note" : "Edit note") { editing = .note(item.id) }
            BarButton(symbol: "info.circle", help: "Details & tags") { sheet = .info(asset) }
        }
        if chosen.count == 1, case .swatch(let hex) = chosen[0].content {
            BarButton(symbol: "doc.on.doc", help: "Copy \(hex)") { copyText(hex) }
        }
        if let group = selectedGroup(chosen) {
            if !colourable.isEmpty { Divider().frame(height: 14) }
            groupControls(group)
        }
        if chosen.count > 1 {
            if !colourable.isEmpty || selectedGroup(chosen) != nil { Divider().frame(height: 14) }
            Menu { arrangeMenu(selection) } label: { Image(systemName: "align.horizontal.left") }
                .hoverHighlight()
                .help("Align, distribute and group")
            if selectedGroup(chosen) == nil {
                BarButton(symbol: "rectangle.dashed", help: "Group the selection (⌘G)") { frameGroup(selection) }
            }
        } else if selectedGroup(chosen) == nil, chosen.count == 1, chosen[0].groupID == nil {
            BarButton(symbol: "rectangle.dashed", help: "Group the selection (⌘G)") { frameGroup(selection) }
        }
        if chosen.contains(where: { board.parent(of: $0.id) != nil }) {
            BarButton(symbol: "scissors", help: "Detach from Branch") {
                withAnimation(Self.settleSpring) { edit { $0.unlink(ids) } }
            }
        }
    }

    private func barToggle(_ symbol: String, help: String, on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Button { set(!on) } label: {
            Image(systemName: symbol).frame(width: 22, height: 22).accentSelection(on, radius: 6)
        }
        .help(LocalizedStringKey(help))
    }

    /// A direct change to the look of text; it no longer follows its style.
    private func restyle(_ ids: Set<UUID>, _ change: @escaping (inout CanvasItem) -> Void) {
        edit(coalescing: "restyle-\(ids.hashValue)") { $0.restyleText(ids, measure: { TextMetrics.height($0) }, change) }
    }

    private func applyStyle(_ style: TextStyle, to ids: Set<UUID>) {
        edit { b in
            b.restyleText(ids, keepsStyle: true, measure: { TextMetrics.height($0) }) { item in
                let before = item.textPoints ?? 1
                item.take(style)
                let after = item.textPoints ?? before
                item.frame.size.width = max(item.frame.width * after / max(before, 1), 40)
            }
        }
    }

    private func resize(_ ids: Set<UUID>, by factor: Double) {
        edit(coalescing: "size-\(ids.hashValue)") { b in
            b.scale(ids, by: factor) { TextMetrics.height($0, points: $1, width: $2) }
            // Measured again in each text's own typeface.
            for id in ids { b.update(id) { if case .text = $0.content { $0.frame.size.height = TextMetrics.height($0) } } }
        }
    }

    private func recolour(_ ids: Set<UUID>, _ hex: String) {
        edit(coalescing: "colour-\(ids.hashValue)") { $0.recolor(ids, hex) }
    }

    // MARK: Typography

    private var specimens: [(id: UUID, specimen: FontSpecimen)] {
        board.items.compactMap { if case .font(let f) = $0.content { ($0.id, f) } else { nil } }
    }

    private var typographyBar: some View {
        let size = specimens.first?.specimen.points ?? 40
        let lines = board.lineMode == true
        return FloatingBar {
            BarButton(symbol: "folder.badge.plus", help: "Add every font in a folder", action: addFontFolder)
            BarButton(symbol: "doc.badge.plus", help: "Add font files", action: addFontFiles)
            BarButton(symbol: "textformat", help: "Add installed fonts") { showsInstalledFonts = true }
            Divider().frame(height: 14)
            TextField("Sample text", text: $sampleText)
                .textFieldStyle(.plain)
                .frame(width: 150)
                .onSubmit { applyToSpecimens(sample: sampleText.isEmpty ? nil : sampleText, points: nil) }
                .help("Press Return to use this text for every font")
            Slider(value: Binding(get: { size }, set: { applyToSpecimens(sample: nil, points: $0) }), in: 12...160)
                .frame(width: 90)
                .help("Size of the sample text")
            Button { toggleLines() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "text.alignleft")
                    Text(lines ? "Lines on" : "Lines off")
                }
                .padding(.horizontal, 8)
                .frame(height: 22)
                .accentSelection(lines, radius: 8)
            }
            .help("Keep fonts in full-width lines, one under another")
        }
        .padding(.top, 8)
    }

    private func addFontFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = String(localized: "Choose a folder of fonts. Fonts in the folders inside it are included.")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let found = FontCatalog.scan(folder)
        guard !found.isEmpty else { store.warning = String(localized: "No font files (TTF, OTF, TTC) were found in that folder."); return }
        let chosen = Array(found.prefix(200))
        if found.count > chosen.count { store.warning = String(localized: "The folder has \(String(found.count)) fonts. The first \(String(chosen.count)) were added.") }
        addSpecimens(FontCatalog.specimens(chosen, sample: sampleText.isEmpty ? nil : sampleText))
    }

    private func addFontFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = ["ttf", "otf", "ttc", "otc"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK else { return }
        let found = panel.urls.flatMap(FontCatalog.faces)
        guard !found.isEmpty else { store.warning = String(localized: "Those files couldn't be read as fonts."); return }
        addSpecimens(FontCatalog.specimens(found, sample: sampleText.isEmpty ? nil : sampleText))
    }

    private func addSpecimens(_ list: [FontSpecimen]) {
        let spot = board.openSpot
        edit { selection = $0.addSpecimens(list, at: CGPoint(x: spot.x - 260, y: spot.y - 100)) }
        fit()
    }

    private func applyToSpecimens(sample: String?, points: CGFloat?) {
        edit(coalescing: "specimens") { b in
            for entry in specimens {
                b.update(entry.id) { item in
                    guard case .font(var f) = item.content else { return }
                    if let sample { f.sample = sample }
                    if let points { f.points = points }
                    item.content = .font(f)
                    item.frame.size.height = CanvasItem.specimenHeight(f, width: item.frame.width)
                }
            }
            if b.lineMode == true { b.arrangeLines() }
        }
    }

    private func toggleLines() {
        edit { b in
            b.lineMode = b.lineMode == true ? nil : true
            if b.lineMode == true { b.arrangeLines() }
        }
        fit()
    }

    @ViewBuilder private func arrangeMenu(_ ids: Set<UUID>) -> some View {
        Menu("Arrange") {
            ForEach(Alignment2D.allCases, id: \.self) { edge in
                Button(Self.name(edge)) { withAnimation(.snappy) { edit { $0.align(ids, edge) } } }
            }
            .disabled(ids.count < 2)
            Divider()
            Button("Distribute Horizontally") { withAnimation(.snappy) { edit { $0.distribute(ids, .horizontal) } } }
                .disabled(ids.count < 3)
            Button("Distribute Vertically") { withAnimation(.snappy) { edit { $0.distribute(ids, .vertical) } } }
                .disabled(ids.count < 3)
            Button("Tidy Up") { withAnimation(.snappy) { edit { $0.autoArrange(ids) } } }.disabled(ids.count < 2)
            Divider()
            Button("Group  ⌘G") { frameGroup(ids) }.disabled(ids.isEmpty)
            Button("Ungroup  ⇧⌘G") { edit { $0.ungroup(ids) } }
        }
    }

    private static func name(_ edge: Alignment2D) -> String {
        switch edge {
        case .left: String(localized: "Align Left")
        case .centerX: String(localized: "Align Centres")
        case .right: String(localized: "Align Right")
        case .top: String(localized: "Align Top")
        case .centerY: String(localized: "Align Middles")
        case .bottom: String(localized: "Align Bottom")
        }
    }

    private func rotate(_ ids: Set<UUID>, by degrees: Double) {
        edit { b in
            for id in ids {
                b.update(id) {
                    let angle = (($0.rotation ?? 0) + degrees + 360).truncatingRemainder(dividingBy: 360)
                    $0.rotation = angle == 0 ? nil : angle
                }
            }
        }
    }

    private func pickColour() {
        let project = projectID
        let point = viewport.toCanvas(center)
        NSColorSampler().show { picked in
            guard let picked else { return }
            Task { @MainActor in
                guard let hex = Color(nsColor: picked).hexString else { return }
                copyText(hex)
                // A chip where you're looking, and a place in the palette.
                edit { selection = $0.addSwatches([hex], at: point) }
                let palette = store.addToPalette([hex], in: project)
                store.announce(String(localized: "\(hex) copied and added to “\(palette)”"))
            }
        }
    }

    @ViewBuilder private func sheetView(_ sheet: BoardSheet) -> some View {
        switch sheet {
        case .info(let asset): InfoSheet(asset: asset)
        case .palette(let asset, let id):
            PaletteSheet(asset: asset, crop: board.items.first { $0.id == id }?.crop) { colors in
                // Chips beside the picture show where they came from; the palette keeps them.
                let below = board.items.first { $0.id == id }?.visibleBounds
                let point = below.map { CGPoint(x: $0.midX, y: $0.maxY + 80) } ?? viewport.toCanvas(center)
                edit { selection = $0.addSwatches(colors, at: point) }
                let palette = store.addToPalette(colors, in: projectID)
                self.sheet = nil
                store.announce(String(localized: "Colours added next to the picture and to “\(palette)”"))
            }
        case .shot, .sketch: EmptyView()
        }
    }

    private func finishEditing() {
        guard let current = editing else { return }
        editing = nil
        endTextEditing()
        if case .group(let id) = current, board.groupStyles?.first(where: { $0.id == id })?.name
            .trimmingCharacters(in: .whitespaces).isEmpty == true {
            edit(coalescing: "group-\(id)") { $0.updateGroupStyle(id) { $0.name = String(localized: "New group") } }
        }
        // A text element left empty is removed.
        if case .text(let id) = current,
           let section = store.section(sectionID, in: projectID), case .moodboard(let now) = section.content,
           let item = now.items.first(where: { $0.id == id }), case .text(let string, _) = item.content,
           string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            edit(coalescing: "text-\(id)") { $0.remove([id]); $0.removeTextLinks(to: id) }
            selection.remove(id)
        } else if case .text(let id) = current, board.keepsLayout {
            // Writing may have widened the idea onto a neighbour.
            withAnimation(.snappy) {
                edit(coalescing: "text-\(id)") { $0.settle($0.descendants(of: [id]).union([id])) }
            }
        }
        store.endCoalescing()
    }

    private func hang(_ assets: [AssetRef], from parent: UUID) {
        let items = assets.map { asset -> CanvasItem in
            let width: CGFloat = 160
            return CanvasItem(content: .image(asset), frame: CGRect(x: 0, y: 0, width: width, height: width / max(asset.aspectRatio, 0.1)))
        }
        withAnimation(Self.settleSpring) { edit { b in for item in items { b.addChild(item, to: parent) } } }
        selection = Set(items.map(\.id))
        if let last = items.last { keepVisible(last.id) }
    }

    private func place(_ assets: [AssetRef], around point: CGPoint) {
        let frames = CanvasGeometry.placement(for: assets, around: point)
        let items = zip(assets, frames).map { CanvasItem(content: .image($0), frame: $1) }
        withAnimation(.snappy) { edit { $0.items.append(contentsOf: items) } }
        selection = Set(items.map(\.id))
    }

    private func addText(at point: CGPoint) {
        finishEditing()
        if board.isMindMap {
            var item = makeNode(central: true)
            item.frame.origin = CGPoint(x: point.x - item.frame.width / 2, y: point.y - item.frame.height / 2)
            edit(coalescing: "text-\(item.id)") { $0.items.append(item) }
            selection = [item.id]
            editing = .text(item.id)
            return
        }
        let width: CGFloat = 260
        let height = TextMetrics.height("", points: TextSize.medium.points, width: width)
        let item = CanvasItem(content: .text("", .medium),
                              frame: CGRect(x: point.x, y: point.y - height / 2, width: width, height: height))
        // Shares the typing key, so one undo removes the new element and its text.
        edit(coalescing: "text-\(item.id)") { $0.items.append(item) }
        selection = [item.id]
        editing = .text(item.id)
    }

    /// Words on the pasteboard become a text element in the middle of the view. With their look,
    /// it keeps their typeface, weight, slant, colour and, for large titles, their size.
    private func pasteText(plain: Bool) -> Bool {
        let pasteboard = NSPasteboard.general
        guard (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ?? []).isEmpty,
              let words = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty,
              URL(string: words)?.scheme == nil || words.contains(" ") else { return false }
        finishEditing()
        let point = viewport.toCanvas(center)
        var item = CanvasItem(content: .text(words, .medium), frame: CGRect(x: point.x, y: point.y, width: 200, height: 40))
        if !plain, let styled = RichPaste.styledText(on: pasteboard) {
            let look = RichPaste.look(of: styled)
            item.font = look.font
            item.color = look.color
            let markdown = RichPaste.markdown(from: styled)
            if BoardText.hasMarks(markdown) {
                // Mixed looks (a title, bold words, a list) are kept word by word, written as Markdown.
                item.content = .text(markdown, .medium)
                let body = Double(RichPaste.bodySize(of: styled))
                if body > Double(TextSize.medium.points) {
                    item.fontScale = min(body / Double(TextSize.medium.points), Moodboard.fontScaleRange.upperBound)
                }
            } else {
                item.bold = look.bold ? true : nil
                item.italic = look.italic ? true : nil
                if let points = look.points, points > Double(TextSize.medium.points) {
                    item.fontScale = min(points / Double(TextSize.medium.points), Moodboard.fontScaleRange.upperBound)
                }
            }
        }
        if case .text(let shown, _) = item.content {
            item.frame.size.width = min(max(TextMetrics.nodeWidth(shown, points: TextSize.medium.points) * 1.6, 200), 420)
        }
        item.frame.origin.x = point.x - item.frame.width / 2
        item.frame.size.height = TextMetrics.height(item)
        item.frame.origin.y = point.y - item.frame.height / 2
        withAnimation(.snappy) { edit { $0.items.append(item) } }
        selection = [item.id]
        return true
    }

    private func delete(_ ids: Set<UUID>) {
        editing = nil
        withAnimation(.easeOut(duration: 0.15)) { edit { $0.remove(ids) } }
        selection.subtract(ids)
    }

    private func duplicate(_ ids: Set<UUID>) {
        var groups: [UUID: UUID] = [:]
        var map: [UUID: UUID] = [:]
        let copies = board.items.filter { ids.contains($0.id) }.map { original in
            var copy = original
            copy.id = UUID()
            map[original.id] = copy.id
            copy.frame = original.frame.offsetBy(dx: 24, dy: 24)
            copy.groupID = original.groupID.map { old in
                let new = groups[old] ?? UUID()
                groups[old] = new
                return new
            }
            return copy
        }
        edit {
            $0.items.append(contentsOf: copies)
            $0.copyLinks(map)
        }
        selection = Set(copies.map(\.id))
    }

    /// Undoes cropping and stretching: the whole picture in its own proportions, at the same width.
    private func showWhole(_ id: UUID) {
        edit { $0.update(id) {
            $0.crop = nil
            $0.stretch = nil
            if let aspect = $0.contentAspect { $0.frame.size.height = $0.frame.width / aspect }
        } }
    }

    private func replace(_ id: UUID) {
        let chosen = MediaImport.chooseFiles(multiple: false)
        guard !chosen.isEmpty else { return }
        MediaImport.add(chosen, store: store) { refs in
            edit { $0.update(id) {
                // Same place and width; height follows the new proportions.
                $0.content = .image(refs[0])
                $0.crop = nil
                $0.stretch = nil
                $0.frame.size.height = $0.frame.width / refs[0].aspectRatio
            } }
        }
    }

    // MARK: Mind map

    /// The pictures and videos chosen, in the order they sit on the board.
    private var selectedAssets: [AssetRef] { assets(of: selection) }

    private func assets(of ids: Set<UUID>) -> [AssetRef] {
        shownItems.filter { ids.contains($0.id) }.compactMap(\.asset)
    }

    /// Everything not folded away inside a branch.
    private var shownItems: [CanvasItem] {
        let hidden = board.hiddenIDs
        return hidden.isEmpty ? board.items : board.items.filter { !hidden.contains($0.id) }
    }

    private func nodeLook(_ item: CanvasItem) -> NodeLook? {
        guard board.isMindMap else { return nil }
        if case .text = item.content {} else if board.parent(of: item.id) == nil && !board.hasChildren(item.id) { return nil }
        let central = board.parent(of: item.id) == nil
        return NodeLook(color: board.branchColor(of: item.id).map { Color.accent(from: $0) }
                            ?? (central ? item.color.map { Color.accent(from: $0) } : nil),
                        isCentral: central, isDropTarget: dropTarget == item.id)
    }

    /// The topmost shown item under a canvas point.
    private func node(at point: CGPoint, excluding: Set<UUID>) -> UUID? {
        shownItems.last { !excluding.contains($0.id) && $0.frame.insetBy(dx: -6, dy: -4).contains(point) }?.id
    }

    /// Arrow keys walk the map: across to a parent or child, up and down between siblings.
    private func neighbour(of id: UUID, dx: CGFloat, dy: CGFloat) -> UUID? {
        let parent = board.parent(of: id)
        let side = board.side(of: id)
        let folded = board.collapsed?.contains(id) == true
        if dx != 0 {
            let outward = dx > 0
            if parent == nil {
                let kids = folded ? [] : board.children(of: id).filter { (board.side(of: $0) > 0) == outward }
                let me = board.items.first { $0.id == id }?.frame.midY ?? 0
                return kids.min { a, b in
                    abs((board.items.first { $0.id == a }?.frame.midY ?? 0) - me)
                        < abs((board.items.first { $0.id == b }?.frame.midY ?? 0) - me)
                }
            }
            if outward == (side > 0) { return folded ? nil : board.children(of: id).first }
            return parent
        }
        guard let parent else { return nil }
        let siblings = board.children(of: parent).filter { board.side(of: $0) == side }
        guard let i = siblings.firstIndex(of: id) else { return nil }
        let j = i + (dy > 0 ? 1 : -1)
        return siblings.indices.contains(j) ? siblings[j] : nil
    }

    /// A text node sized for its writing. Central ideas are larger.
    private func makeNode(_ text: String = "", central: Bool = false) -> CanvasItem {
        let size: TextSize = central ? .medium : .small
        let scale = central ? 1.3 : 1.2
        let points = size.points * CGFloat(scale)
        let width = TextMetrics.nodeWidth(text, points: points)
        return CanvasItem(content: .text(text, size),
                          frame: CGRect(x: 0, y: 0, width: width, height: TextMetrics.height(text, points: points, width: width)),
                          fontScale: scale)
    }

    /// Glides the board just enough to bring an idea fully into view.
    private func keepVisible(_ id: UUID) {
        // Read from the store: a just-added idea isn't in this view's copy of the board yet.
        guard size.width > 0, let section = store.section(sectionID, in: projectID), case .moodboard(let now) = section.content,
              let item = now.items.first(where: { $0.id == id }) else { return }
        let rect = viewport.toScreen(item.frame).insetBy(dx: -60, dy: -60)
        let visible = CGRect(origin: CGPoint(x: 0, y: 70), size: CGSize(width: size.width, height: size.height - 130))
        var dx: CGFloat = 0, dy: CGFloat = 0
        if rect.minX < visible.minX { dx = visible.minX - rect.minX } else if rect.maxX > visible.maxX { dx = visible.maxX - rect.maxX }
        if rect.minY < visible.minY { dy = visible.minY - rect.minY } else if rect.maxY > visible.maxY { dy = visible.maxY - rect.maxY }
        guard dx != 0 || dy != 0 else { return }
        withAnimation(Self.settleSpring) {
            camera.offset.x += dx
            camera.offset.y += dy
        }
    }

    private func addMindChild(of id: UUID) {
        finishEditing()
        guard board.items.contains(where: { $0.id == id }) else { return }
        let item = makeNode()
        withAnimation(Self.settleSpring) { edit(coalescing: "text-\(item.id)") { $0.addChild(item, to: id) } }
        selection = [item.id]
        editing = .text(item.id)
        keepVisible(item.id)
    }

    private func addMindSibling(of id: UUID) {
        finishEditing()
        guard board.items.contains(where: { $0.id == id }) else { return }
        let item = makeNode()
        withAnimation(Self.settleSpring) { edit(coalescing: "text-\(item.id)") { $0.addSibling(item, after: id) } }
        selection = [item.id]
        editing = .text(item.id)
        keepVisible(item.id)
    }

    /// Adds a branch to the selection, or to the central idea when nothing is chosen.
    private func addFromBar(sibling: Bool) {
        if selection.count == 1, let id = selection.first {
            return sibling ? addMindSibling(of: id) : addMindChild(of: id)
        }
        let central = board.items.first { board.parent(of: $0.id) == nil && board.hasChildren($0.id) }
            ?? board.items.first { if case .text = $0.content { true } else { false } }
        if let central { addMindChild(of: central.id) } else { addText(at: viewport.toCanvas(center)) }
    }

    private func frameGroup(_ ids: Set<UUID>) {
        let used = Set((board.groupStyles ?? []).map(\.color))
        let color = Moodboard.branchColors.first { !used.contains($0) } ?? Moodboard.branchColors[0]
        var group: UUID?
        edit { group = $0.frameGroup(ids, name: String(localized: "New group"), color: color) }
        if let group {
            selection = board.expandingGroups(ids)
            editing = .group(group)
        }
    }

    @ViewBuilder private func groupFrame(_ style: GroupStyle) -> some View {
        let members = shownItems.filter { $0.groupID == style.id }
        if let first = members.first {
            let box = viewport.toScreen(MindShape.groupFrame(members.map { displayedFrame($0) }))
            let color = Color.accent(from: style.color)
            let shape = RoundedRectangle(cornerRadius: 14 * viewport.scale, style: .continuous)
            let isSelected = members.allSatisfy { selection.contains($0.id) }
            ZStack(alignment: .topLeading) {
                shape.fill(color.opacity(style.fill))
                    .overlay(shape.strokeBorder(color.opacity(isSelected ? 0.9 : 0.5),
                                                style: StrokeStyle(lineWidth: isSelected ? 2 : 1.2, dash: [6, 4])))
                    .frame(width: box.width, height: box.height)
                    .allowsHitTesting(false)
                Group {
                    if editing == .group(style.id) {
                        FocusedField(prompt: "Group name", text: groupName(style), onFinish: {
                            if editing == .group(style.id) { finishEditing() }
                        }, singleLine: true)
                        .frame(width: 160)
                    } else {
                        Text(style.name).lineLimit(1)
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Capsule().fill(color.opacity(0.15)))
                .contentShape(Capsule())
                .gesture(moveGesture(first, onDoubleClick: { editing = .group(style.id) }))
                .contextMenu { groupMenu(style) }
                .help("Click for the group's settings. Drag to move it. Double-click to rename it.")
                .offset(x: 10, y: -24)
            }
            .offset(x: box.minX, y: box.minY)
        }
    }

    @ViewBuilder private func groupMenu(_ style: GroupStyle) -> some View {
        Button("Rename") { editing = .group(style.id) }
        Menu("Colour") {
            ForEach(Array(zip(Moodboard.branchColors, ["Red", "Blue", "Green", "Orange", "Purple", "Pink", "Teal", "Yellow"])), id: \.0) { hex, name in
                Button(name) { edit { $0.updateGroupStyle(style.id) { $0.color = hex } } }
            }
        }
        Divider()
        Button("Ungroup") {
            let members = Set(board.items.filter { $0.groupID == style.id }.map(\.id))
            edit { $0.ungroup(members) }
        }
    }

    /// The framed group when the selection is exactly its elements.
    private func selectedGroup(_ chosen: [CanvasItem]) -> GroupStyle? {
        guard let id = chosen.first?.groupID, chosen.allSatisfy({ $0.groupID == id }),
              let style = board.groupStyles?.first(where: { $0.id == id }) else { return nil }
        return shownItems.allSatisfy { $0.groupID != id || selection.contains($0.id) } ? style : nil
    }

    /// A group's settings, in the bar above it: colour, how strongly it is filled, name, ungroup.
    @ViewBuilder private func groupControls(_ style: GroupStyle) -> some View {
        Button { showsGroupColours.toggle() } label: {
            Circle().fill(Color.accent(from: style.color))
                .frame(width: 14, height: 14)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.3)))
                .frame(width: 20, height: 22)
                .contentShape(Rectangle())
        }
        .help("Group colour")
        .popover(isPresented: $showsGroupColours, arrowEdge: .top) {
            ColorRow(selected: style.color) { hex in
                edit(coalescing: "group-colour-\(style.id)") { $0.updateGroupStyle(style.id) { $0.color = hex } }
            }
            .padding(12)
        }
        Image(systemName: "circle.lefthalf.filled").foregroundStyle(.secondary)
            .help("Group fill")
        Slider(value: Binding(get: { style.fill }, set: { value in
            edit(coalescing: "group-fill-\(style.id)") { $0.updateGroupStyle(style.id) { $0.opacity = value } }
        }), in: 0...1)
        .controlSize(.small)
        .frame(width: 70)
        .help("Group fill")
        BarButton(symbol: "character.cursor.ibeam", help: "Rename") { editing = .group(style.id) }
        BarButton(symbol: "xmark.rectangle", help: "Ungroup") {
            let members = Set(board.items.filter { $0.groupID == style.id }.map(\.id))
            edit { $0.ungroup(members) }
        }
    }

    private func groupName(_ style: GroupStyle) -> Binding<String> {
        Binding(get: { board.groupStyles?.first { $0.id == style.id }?.name ?? "" }, set: { name in
            edit(coalescing: "group-\(style.id)") { $0.updateGroupStyle(style.id) { $0.name = name } }
        })
    }

    /// The curves joining each idea to the one it hangs from.
    private var branches: some View {
        let view = viewport
        let hidden = board.hiddenIDs
        let byID = Dictionary(board.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let lines = (board.links ?? []).filter { !hidden.contains($0.child) && byID[$0.parent] != nil && byID[$0.child] != nil }
        let width = min(max(view.scale, 0.4), 2)
        var pulled: (from: CGRect, to: CGRect)?
        if let linkDrag, linkDrag.moved, let source = byID[linkDrag.from] {
            let target = dropTarget.flatMap { byID[$0] }.map { view.toScreen($0.frame) } ?? CGRect(origin: linkDrag.to, size: .zero)
            pulled = (view.toScreen(source.frame), target)
        } else if let target = dropTarget.flatMap({ byID[$0] }),
                  let top = dragTops.first(where: { dragPreview[$0] != nil }), let landing = dragPreview[top] {
            // The branch the dragged idea will hang from.
            pulled = (view.toScreen(target.frame), view.toScreen(landing))
        }
        return ZStack(alignment: .topLeading) {
            ForEach(lines, id: \.child) { link in
                BranchShape(from: view.toScreen(displayedFrame(byID[link.parent]!)),
                            to: view.toScreen(displayedFrame(byID[link.child]!)), scale: view.scale)
                    .stroke((board.branchColor(of: link.child).map { Color.accent(from: $0) } ?? .secondary).opacity(0.85),
                            style: StrokeStyle(lineWidth: MindShape.branchWidth(depth: board.depth(of: link.child)) * width, lineCap: .round))
                    .transition(.opacity)
                if link.child == chosenLink {
                    BranchShape(from: view.toScreen(displayedFrame(byID[link.parent]!)),
                                to: view.toScreen(displayedFrame(byID[link.child]!)), scale: view.scale)
                        .stroke(accent.opacity(0.45),
                                style: StrokeStyle(lineWidth: MindShape.branchWidth(depth: board.depth(of: link.child)) * width + 7,
                                                   lineCap: .round))
                }
            }
            if let pulled {
                BranchShape(from: pulled.from, to: pulled.to, scale: view.scale)
                    .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 4]))
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
    }

    /// The branch whose line passes under `point` (on screen), named by the idea hanging from it.
    private func link(at point: CGPoint) -> UUID? {
        let view = viewport
        let hidden = board.hiddenIDs
        let byID = Dictionary(board.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for link in (board.links ?? []).reversed() where !hidden.contains(link.child) {
            guard let parent = byID[link.parent], let child = byID[link.child] else { continue }
            let path = Path(MindShape.branch(from: view.toScreen(displayedFrame(parent)),
                                             to: view.toScreen(displayedFrame(child)), scale: view.scale))
            if path.strokedPath(StrokeStyle(lineWidth: 12, lineCap: .round)).contains(point) { return link.child }
        }
        return nil
    }

    private func deleteLink(_ child: UUID) {
        chosenLink = nil
        withAnimation(Self.settleSpring) { edit { $0.unlink([child]) } }
    }

    /// Fold buttons on items with branches, and a handle to pull a new branch out of the selection.
    @ViewBuilder private var mindHandles: some View {
        let folded = Set(board.collapsed ?? [])
        ForEach(shownItems.filter { board.hasChildren($0.id) && board.parent(of: $0.id) != nil }) { item in
            let isFolded = folded.contains(item.id)
            if isFolded || selection == [item.id] {
                let rect = viewport.toScreen(displayedFrame(item))
                let side = board.side(of: item.id)
                let count = board.descendants(of: [item.id]).count
                Button {
                    withAnimation(Self.settleSpring) { edit { $0.toggleCollapsed(item.id) } }
                } label: {
                    Text(isFolded ? "\(count)" : "−")
                        .font(.system(size: 10, weight: .bold)).monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(minWidth: 16, minHeight: 16)
                        .padding(.horizontal, isFolded && count > 9 ? 3 : 0)
                        .background(Capsule().fill(board.branchColor(of: item.id).map { Color.accent(from: $0) } ?? .gray))
                }
                .buttonStyle(.plain)
                .help(isFolded ? "Show this branch" : "Fold this branch")
                .position(x: side > 0 ? rect.maxX + 6 * viewport.scale + 10 : rect.minX - 6 * viewport.scale - 10, y: rect.midY)
            }
        }
        if selection.count == 1, editing == nil, interaction == nil, let id = selection.first,
           let item = shownItems.first(where: { $0.id == id }) {
            let rect = viewport.toScreen(item.frame)
            let side: CGFloat = board.parent(of: id) == nil ? 1 : board.side(of: id)
            let offset: CGFloat = board.hasChildren(id) && board.parent(of: id) != nil ? 34 : 18
            Image(systemName: "plus")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(accent))
                .shadow(color: .black.opacity(0.3), radius: 1)
                .contentShape(Circle().inset(by: -4))
                .help("Click to add a branch, or drag onto an idea to hang it here")
                .gesture(branchGesture(from: id))
                .position(x: side > 0 ? rect.maxX + 6 * viewport.scale + offset : rect.minX - 6 * viewport.scale - offset, y: rect.midY)
        }
    }

    private func branchGesture(from id: UUID) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                let moved = abs(value.translation.width) > 3 || abs(value.translation.height) > 3
                pullString(from: id, to: value.location, moved: moved, ended: false)
            }
            .onEnded { value in pullString(from: id, to: value.location, moved: false, ended: true) }
    }

    /// A string pulled out of an idea, from the + handle or from its thick edge in mind map mode.
    /// Let go on another element, it hangs that element from this one; let go on an empty spot,
    /// it starts a new idea there. A click on the handle adds a branch.
    private func pullString(from id: UUID, to location: CGPoint, moved: Bool, ended: Bool) {
        if !ended {
            let moved = (linkDrag?.moved ?? false) || moved
            linkDrag = LinkDrag(from: id, to: location, moved: moved)
            guard moved else { return }
            let excluded = ancestors(of: id).union([id])
            let target = node(at: viewport.toCanvas(location), excluding: excluded)
            if target != dropTarget { withAnimation(Self.lift) { dropTarget = target } }
            return
        }
        let drag = linkDrag
        let target = dropTarget
        linkDrag = nil
        withAnimation(Self.lift) { dropTarget = nil }
        guard let drag, drag.moved else { return addMindChild(of: id) }
        Haptics.drop()
        if let target {
            withAnimation(Self.settleSpring) { edit { $0.link(target, to: id) } }
            selection = [target]
        } else if !board.isMindMap {
            // Let go on an empty spot of a moodboard: no string.
            return
        } else {
            // A new idea where the string was let go; spacing tidies it if it is on.
            finishEditing()
            var item = makeNode()
            let point = viewport.toCanvas(location)
            item.frame.origin = CGPoint(x: point.x - item.frame.width / 2, y: point.y - item.frame.height / 2)
            withAnimation(Self.settleSpring) {
                edit(coalescing: "text-\(item.id)") {
                    $0.items.append(item)
                    $0.link(item.id, to: id)
                }
            }
            selection = [item.id]
            editing = .text(item.id)
        }
    }

    private func ancestors(of id: UUID) -> Set<UUID> {
        var found: Set<UUID> = []
        var current = id
        while let up = board.parent(of: current), found.insert(up).inserted { current = up }
        return found
    }

    /// Mind map mode's own tools, in the bottom bar with the rest: add a branch or a sibling,
    /// automatic spacing, tidy every branch, fold everything.
    @ViewBuilder private var mindTools: some View {
        let spacing = board.autoLayout != false
        let folds = !(board.collapsed ?? []).isEmpty
        BarButton(symbol: "arrow.turn.down.right", help: "Add a branch (Tab)") { addFromBar(sibling: false) }
        BarButton(symbol: "plus.square.on.square", help: "Add a sibling (Return)") { addFromBar(sibling: true) }
        Button {
            withAnimation(Self.settleSpring) { edit { $0.autoLayout = spacing ? false : nil } }
        } label: {
            Image(systemName: "arrow.left.and.right.text.vertical")
                .frame(width: 26, height: 22)
                .accentSelection(spacing, radius: 6)
        }
        .help(spacing ? "Auto spacing on: new ideas find a free spot and ideas never sit on top of each other"
                      : "Auto spacing off")
        BarButton(symbol: "wand.and.stars", help: "Tidy every branch") {
            withAnimation(Self.settleSpring) { edit { $0.layoutMindMap(force: true) } }
        }
        BarButton(symbol: folds ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
                  help: folds ? "Unfold every branch" : "Fold every branch") {
            withAnimation(Self.settleSpring) { edit { $0.setAllCollapsed(!folds) } }
        }
        Divider().frame(height: 14)
    }

    /// Turns mind map mode on or off. Strings work either way; the mode shows ideas as
    /// bubbles and brings the branch tools to the bottom bar.
    private func toggleMindMapMode() {
        finishEditing()
        withAnimation(Self.settleSpring) {
            edit { b in
                if b.isMindMap {
                    b.purpose = nil
                } else {
                    b.purpose = .mindmap
                    // A moodboard laid out by hand keeps its layout until spacing is turned on.
                    if b.autoLayout == nil && b.links?.isEmpty != false && b.items.count > 1 { b.autoLayout = false }
                }
            }
        }
    }

    private var mindHint: some View {
        VStack(spacing: 6) {
            Text("Double-click to add an idea").font(.system(size: 14))
            Text("Tab adds a branch, Return a sibling. Pull a string from the edge of an idea to link it to another.")
                .font(.system(size: 12)).foregroundStyle(.tertiary)
        }
        .foregroundStyle(.secondary)
        .allowsHitTesting(false)
    }

    private func handle(_ key: WorkspaceKey) -> Bool {
        switch key {
        case .delete:
            if let chosenLink, board.parent(of: chosenLink) != nil {
                deleteLink(chosenLink)
                return true
            }
            guard !selection.isEmpty else { return false }
            // On a mind map, the idea it hung from is chosen next, so deleting runs on smoothly.
            let next = selection.count == 1 ? selection.first.flatMap { board.parent(of: $0) } : nil
            delete(selection)
            if board.isMindMap, let next { selection = [next] }
        case .escape:
            if sketching { stopSketching(); return true }
            if chosenLink != nil { chosenLink = nil; return true }
            guard !selection.isEmpty else { return false }
            selection = []
        case .copy, .cut:
            guard !selection.isEmpty, ElementClipboard.copy(selection, from: address, store: store) else { return false }
            if case .cut = key { delete(selection) }
        case .paste(let plain):
            if let copied = ElementClipboard.copied {
                // Pasted on the board it came from, it lands just beside the original; elsewhere, in the middle of the view.
                var point = viewport.toCanvas(center)
                if copied.section == sectionID, !copied.elements.items.isEmpty {
                    let own = CanvasGeometry.union(copied.elements.items.map(\.frame))
                    point = CGPoint(x: own.midX + 24, y: own.midY + 24)
                }
                var added: [UUID] = []
                withAnimation(.snappy) {
                    added = ElementClipboard.paste(copied, into: address, at: .point(point), store: store)
                }
                if !added.isEmpty { selection = Set(added) }
                return true
            }
            if pasteText(plain: plain) { return true }
            let sources = MediaImport.fromPasteboard()
            guard !sources.isEmpty else { return false }
            let point = viewport.toCanvas(center)
            MediaImport.add(sources, store: store) { place($0, around: point) }
        case .selectAll: selection = Set(shownItems.map(\.id))
        case .space:
            // Quick Look: the selected pictures and videos, in the order they sit on the board.
            if Peek.isOpen { Peek.shared.close(); return true }
            return Peek.shared.show(selectedAssets, store: store)
        case .group:
            // One kind of group: a named, coloured frame around its elements.
            guard !selection.isEmpty else { return false }
            frameGroup(selection)
        case .tab:
            guard board.isMindMap, selection.count == 1, let id = selection.first else { return false }
            addMindChild(of: id)
        case .enter:
            guard board.isMindMap, selection.count == 1, let id = selection.first else { return false }
            addMindSibling(of: id)
        case .ungroup:
            guard !selection.isEmpty else { return false }
            edit { $0.ungroup(selection) }
        case .duplicate:
            guard !selection.isEmpty else { return false }
            duplicate(selection)
        case .zoomIn: zoom(to: camera.scale * 1.25)
        case .zoomOut: zoom(to: camera.scale / 1.25)
        case .actualSize: zoom(to: 1)
        case .fit: fit()
        case .fitSelection:
            guard !selection.isEmpty else { return false }
            fitSelection()
        case .front, .back:
            guard !selection.isEmpty else { return false }
            edit { if case .front = key { $0.bringToFront(selection) } else { $0.sendToBack(selection) } }
        case .layerUp(let held), .layerDown(let held):
            guard !selection.isEmpty else { return false }
            var up = false
            if case .layerUp = key { up = true }
            moveLayer(up: up, held: held)
        case .arrow(let dx, let dy):
            guard !selection.isEmpty else { return false }
            if board.keepsLayout, selection.count == 1, let id = selection.first,
               board.parent(of: id) != nil || board.hasChildren(id) {
                if let next = neighbour(of: id, dx: dx, dy: dy) { selection = [next]; keepVisible(next) }
                return true
            }
            let ids = selection
            edit(coalescing: "nudge-\(ids.hashValue)") { b in
                for id in ids { b.update(id) { $0.frame = $0.frame.offsetBy(dx: dx, dy: dy) } }
            }
        }
        return true
    }
}

extension MoodboardView {
    /// + and -: one layer up or down per press; held down, the selection goes to the very top or bottom.
    fileprivate func moveLayer(up: Bool, held: Bool) {
        if held {
            guard !layerHeld else { return }
            layerHeld = true
        } else {
            layerHeld = false
            layerPress = "layer-\(UUID().uuidString)"
        }
        let ids = selection
        var moved = false
        edit(coalescing: layerPress) { b in
            let before = b.items.map(\.id)
            if held { if up { b.bringToFront(ids) } else { b.sendToBack(ids) } }
            else { _ = up ? b.bringForward(ids) : b.sendBackward(ids) }
            moved = b.items.map(\.id) != before
        }
        guard moved else { return }
        withAnimation(.spring(response: 0.16, dampingFraction: 0.6)) { layerNudge = (ids, up) }
        let nudge = layerNudge
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            guard layerNudge?.ids == nudge?.ids, layerNudge?.up == nudge?.up else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { layerNudge = nil }
        }
    }
}

/// The item's rectangle, extended to reach its handles while it is the selection.
private struct HandleArea: Shape {
    let active: Bool
    /// Room around the element for the band that pulls a string.
    var reach: CGFloat = 0
    /// What is being written and runs past the bottom: the text with its marks, or the note.
    var below: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let around = max(active ? 10 : 0, reach)
        var path = Path(rect.insetBy(dx: -around, dy: -around))
        if below > 0 { path.addRect(CGRect(x: rect.minX, y: rect.maxY, width: max(rect.width, 140), height: below + 4)) }
        if active { path.addRect(CGRect(x: rect.midX - 14, y: rect.minY - 40, width: 28, height: 30)) }
        return path
    }
}

/// A grid of faint dots that moves and scales with the canvas, like a workspace.
private struct DotGrid: View {
    let viewport: Viewport

    var body: some View {
        Canvas { context, size in
            // Keep the dots from crowding together when zoomed far out.
            var step = 28 * viewport.scale
            while step < 14 { step *= 2 }
            let radius = min(max(viewport.scale, 0.6), 1.6) * 1.1
            var x = viewport.offset.x.truncatingRemainder(dividingBy: step)
            if x < 0 { x += step }
            let top = viewport.offset.y.truncatingRemainder(dividingBy: step)
            let start = top < 0 ? top + step : top
            var path = Path()
            while x < size.width {
                var y = start
                while y < size.height {
                    path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                    y += step
                }
                x += step
            }
            context.fill(path, with: .color(.primary.opacity(0.16)))
        }
        .allowsHitTesting(false)
    }
}

/// A mind map branch that follows its two ideas smoothly while they animate.
private struct BranchShape: Shape {
    var from: CGRect
    var to: CGRect
    let scale: CGFloat

    var animatableData: AnimatablePair<CGRect.AnimatableData, CGRect.AnimatableData> {
        get { AnimatablePair(from.animatableData, to.animatableData) }
        set {
            from.animatableData = newValue.first
            to.animatableData = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path { Path(MindShape.branch(from: from, to: to, scale: scale)) }
}

// MARK: Links in board texts

/// Words chosen in a board text while it is being written, kept so the link button can use them.
struct PickedWords {
    var item: UUID
    var range: NSRange
    weak var view: NSTextView?
}

extension MoodboardView {
    /// Remembers the words chosen in the text being written.
    func noteSelection(_ notification: Notification) {
        guard case .text(let id) = editing, let view = notification.object as? NSTextView, view.isFieldEditor,
              view.window?.firstResponder === view else { return }
        picked = PickedWords(item: id, range: view.selectedRange(), view: view)
    }

    /// Keys pressed while writing a text: ⌘K links the chosen words; pasting a link over them links them.
    func textKey(_ event: NSEvent, _ view: NSTextView) -> Bool {
        guard case .text(let id) = editing, view.isFieldEditor else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased()
        let range = view.selectedRange()
        if flags == .command, key == "k" {
            showLinkMenu(for: id, range: range, view: view)
            return true
        }
        if flags == .command, key == "v", range.length > 0,
           let copied = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           copied.range(of: #"^(https?|frames)://\S+$"#, options: .regularExpression) != nil {
            link(id, range: range, to: copied)
            return true
        }
        return false
    }

    /// The link button above a text: links the words chosen in it, or starts writing so some can be chosen.
    func linkFromBar(_ item: CanvasItem) {
        if let picked, picked.item == item.id, picked.range.length > 0 {
            let live = picked.view.flatMap { $0.window?.firstResponder === $0 ? $0 : nil }
            showLinkMenu(for: item.id, range: picked.range, view: live)
        } else {
            selection = [item.id]
            editing = .text(item.id)
            store.announce(String(localized: "Select words, then press ⌘K to link them"))
        }
    }

    /// Follows the link under a click on a text that is not being written. Returns whether there was one.
    func followLink(at location: CGPoint, in item: CanvasItem) -> Bool {
        guard case .text(let text, let size) = item.content, BoardText.hasMarks(text) else { return false }
        let frame = displayedFrame(item)
        var point = viewport.toCanvas(location)
        let degrees = displayedRotation(item)
        if degrees != 0 {
            // Back into the text's own upright frame.
            let a = CGFloat(-degrees * .pi / 180)
            let dx = point.x - frame.midX, dy = point.y - frame.midY
            point = CGPoint(x: frame.midX + dx * cos(a) - dy * sin(a), y: frame.midY + dx * sin(a) + dy * cos(a))
        }
        let shown = ZoomedText.shown(text, item: item, points: item.textPoints ?? size.points, color: nil)
        guard let address = BoardText.link(at: CGPoint(x: point.x - frame.minX - 4, y: point.y - frame.minY - 4),
                                           in: shown, width: frame.width - 8),
              let url = URL(string: address) else { return false }
        if let link = NoteLink(url: url) {
            Haptics.align()
            NoteLinks.open(link, in: projectID, store: store)
        } else {
            NSWorkspace.shared.open(url)
        }
        return true
    }

    /// Turns the words into a link and shows the text with it.
    func link(_ id: UUID, range: NSRange, to url: String) {
        finishEditing()
        edit { b in
            b.update(id) { item in
                guard case .text(let text, let size) = item.content else { return }
                item.content = .text(BoardText.linking(text, range: range, to: url).text, size)
            }
        }
        picked = nil
    }

    private func currentText(_ id: UUID) -> String? {
        guard let section = store.section(sectionID, in: projectID), case .moodboard(let now) = section.content,
              let item = now.items.first(where: { $0.id == id }), case .text(let text, _) = item.content else { return nil }
        return text
    }

    /// What the chosen words can lead to: a new note, a new text beside them, anything on this
    /// board, another section or something in it, or a note.
    func showLinkMenu(for id: UUID, range: NSRange, view: NSTextView?) {
        guard range.length > 0, let text = currentText(id),
              let project = store.library.projects.first(where: { $0.id == projectID }) else {
            store.announce(String(localized: "Select words, then press ⌘K to link them"))
            return
        }
        let words = BoardText.plain((text as NSString).substring(with: NSIntersectionRange(range, NSRange(location: 0, length: (text as NSString).length))))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let menu = NSMenu()
        if BoardText.link(around: range, in: text) != nil {
            menu.addItem(ClosureItem(String(localized: "Remove Link"), symbol: "link.badge.plus") {
                finishEditing()
                edit { b in
                    b.update(id) { item in
                        guard case .text(let t, let size) = item.content else { return }
                        item.content = .text(BoardText.unlinking(t, around: range), size)
                    }
                }
            })
            menu.addItem(.separator())
        }
        menu.addItem(ClosureItem(String(localized: "New Note"), symbol: "note.text") { linkToNewNote(id, range: range, words: words) })
        menu.addItem(ClosureItem(String(localized: "New Text Next to It"), symbol: "text.badge.plus") { linkToNewText(id, range: range) })
        let pick: (NoteLink) -> Void = { link(id, range: range, to: $0.url.absoluteString) }
        let here = BoardLinkMenu.elements(of: board, in: sectionID, excluding: id, project: project, pick: pick)
        if !here.isEmpty {
            menu.addItem(BoardLinkMenu.header(String(localized: "On This Board")))
            here.forEach(menu.addItem)
        }
        let others = project.sections.filter { $0.id != sectionID }
        let notes = project.sortedNotes
        if !others.isEmpty || !notes.isEmpty { menu.addItem(.separator()) }
        for section in others {
            let item = NSMenuItem(title: section.name, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: section.kind.symbol, accessibilityDescription: nil)
            let sub = NSMenu()
            sub.addItem(ClosureItem(String(localized: "The Whole Section"), symbol: section.kind.symbol) { pick(.section(section.id)) })
            let inside: [NSMenuItem] = {
                if case .moodboard(let other) = section.content {
                    return BoardLinkMenu.elements(of: other, in: section.id, excluding: nil, project: project, pick: pick)
                }
                return BoardLinkMenu.others(in: section, project: project, pick: pick)
            }()
            if !inside.isEmpty { sub.addItem(.separator()); inside.forEach(sub.addItem) }
            item.submenu = sub
            menu.addItem(item)
        }
        if !notes.isEmpty {
            let item = NSMenuItem(title: String(localized: "Notes"), action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: nil)
            let sub = NSMenu()
            for note in notes.prefix(100) {
                sub.addItem(ClosureItem(note.title.isEmpty ? String(localized: "New Note") : note.title, symbol: "note.text") { pick(.note(note.id)) })
            }
            item.submenu = sub
            menu.addItem(item)
        }
        if let view {
            let r = view.firstRect(forCharacterRange: range, actualRange: nil)
            menu.popUp(positioning: nil, at: NSPoint(x: r.minX, y: r.minY - 4), in: nil)
        } else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }

    /// A note about the words, linking back to the text, and the words linked to it.
    private func linkToNewNote(_ id: UUID, range: NSRange, words: String) {
        let title = String((words.isEmpty ? String(localized: "link") : words).replacingOccurrences(of: "]", with: "")
            .replacingOccurrences(of: "\n", with: " ").prefix(60))
        let back = NoteLink.element(section: sectionID, element: id)
        var note: UUID?
        store.editNotes(in: projectID) { note = $0.addNote(text: "# \(title)\n\n[\(title)](\(back.url.absoluteString))\n\n") }
        guard let note else { return }
        link(id, range: range, to: NoteLink.note(note).url.absoluteString)
        AreaStore.shared.showNotes()
        store.openNote = note
    }

    /// A small text beside this one, the words linked to it, and writing starts in it.
    private func linkToNewText(_ id: UUID, range: NSRange) {
        guard let source = board.items.first(where: { $0.id == id }) else { return }
        let new: CanvasItem
        if board.isMindMap {
            new = makeNode()
        } else {
            let width: CGFloat = 220
            new = CanvasItem(content: .text("", .small),
                             frame: CGRect(x: source.frame.maxX + 32, y: source.frame.minY, width: width,
                                           height: TextMetrics.height("", points: TextSize.small.points, width: width)))
        }
        link(id, range: range, to: NoteLink.element(section: sectionID, element: new.id).url.absoluteString)
        withAnimation(Self.settleSpring) {
            edit(coalescing: "text-\(new.id)") { b in
                if b.isMindMap { b.addChild(new, to: id) } else { b.items.append(new) }
            }
        }
        selection = [new.id]
        editing = .text(new.id)
        keepVisible(new.id)
    }
}

/// Menu items for linking to things on a board.
@MainActor
enum BoardLinkMenu {
    static func header(_ title: String) -> NSMenuItem {
        if #available(macOS 14, *) { return NSMenuItem.sectionHeader(title: title) }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    /// Named groups first, then elements, top of the pile first.
    static func elements(of board: Moodboard, in section: UUID, excluding: UUID?, project: Project,
                         pick: @escaping (NoteLink) -> Void) -> [NSMenuItem] {
        var groups: [UUID] = []
        for item in board.items { if let g = item.groupID, !groups.contains(g) { groups.append(g) } }
        let links = groups.map { NoteLink.element(section: section, element: $0) }
            + board.items.reversed().filter { $0.id != excluding }.map { NoteLink.element(section: section, element: $0.id) }
        return items(for: Array(links.prefix(150)), project: project, pick: pick)
    }

    /// Frames of a storyboard, colours of a palette.
    static func others(in section: BoardSection, project: Project, pick: @escaping (NoteLink) -> Void) -> [NSMenuItem] {
        let ids: [UUID] = switch section.content {
        case .storyboard(let board): board.frames.map(\.id)
        case .palette(let palette): palette.categories.flatMap(\.colors).map(\.id)
        case .moodboard: []
        }
        return items(for: ids.prefix(150).map { .element(section: section.id, element: $0) }, project: project, pick: pick)
    }

    private static func items(for links: [NoteLink], project: Project, pick: @escaping (NoteLink) -> Void) -> [NSMenuItem] {
        links.compactMap { link in
            project.target(of: link).map { target in ClosureItem(target.displayTitle, symbol: target.symbol) { pick(link) } }
        }
    }
}
