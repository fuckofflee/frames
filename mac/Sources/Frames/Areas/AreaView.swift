import SwiftUI
import FramesCore

/// The project's window content: the areas, which can be split, resized, swapped and changed,
/// under the title bar with the Research button, or under a row of their own in full screen.
struct AreasView: View {
    @Environment(LibraryStore.self) private var store
    let project: Project
    var sidebarHidden = false
    var fullScreen = false
    var showSidebar: () -> Void = {}
    private let areas = AreaStore.shared
    @State private var drag = AreaDrag()

    var body: some View {
        VStack(spacing: 0) {
            if fullScreen { fullScreenBar }
            Group {
                if let id = areas.maximized, let area = areas.root.leaves.first(where: { $0.id == id }) {
                    AreaLeafView(area: area, project: project).id(area.id)
                } else {
                    AreaNodeView(node: areas.root, project: project)
                }
            }
            .environment(drag)
            .overlay(alignment: .topLeading) { ghost }
            .coordinateSpace(.named(AreaDrag.space))
            .padding([.horizontal, .bottom], 6)
        }
        // With no toolbar in full screen, the row can go to the very top.
        .ignoresSafeArea(.container, edges: fullScreen ? .top : [])
        .animation(.snappy(duration: 0.22), value: areas.root)
        .animation(.snappy(duration: 0.22), value: areas.maximized)
        // In the title bar itself: anything drawn underneath it can't be clicked.
        .toolbar {
            if sidebarHidden && !fullScreen {
                ToolbarItem(placement: .navigation) { WindowFloatControl() }
            }
            // Pushes Research to the right-hand end. The spacer needs the macOS 26 SDK (Swift 6.2).
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) { ToolbarSpacer(.flexible) }
            #endif
            if !fullScreen { ToolbarItem(placement: .primaryAction) { ResearchButton() } }
        }
        .onChange(of: areas.lastBoard) {
            if let id = areas.lastBoard { areas.follow(id, in: project, store: store) }
        }
    }

    private var fullScreenBar: some View {
        HStack(spacing: 8) {
            if sidebarHidden {
                Button(action: showSidebar) { Image(systemName: "sidebar.left").frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Show the sidebar (⌃⌘S)")
                WindowFloatControl()
            }
            Spacer()
            ResearchButton()
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
    }

    /// The name of the area being dragged, beside the pointer.
    @ViewBuilder private var ghost: some View {
        if let id = drag.dragged, let area = areas.root.leaves.first(where: { $0.id == id }) {
            Group {
                if area.kind == .board { Text(AreaStore.section(of: area, in: project).name) } else { Text(area.kind.title) }
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10)
            .frame(height: 24)
            .accentSelection(true)
            .fixedSize()
            .offset(x: drag.location.x + 12, y: drag.location.y + 12)
            .allowsHitTesting(false)
        }
    }
}

/// An area being dragged by its bar onto another, to change places with it.
@MainActor @Observable
final class AreaDrag {
    nonisolated static let space = "areas"
    var dragged: UUID?
    var location = CGPoint.zero
    var target: UUID?
    @ObservationIgnored var frames: [UUID: CGRect] = [:]
}

/// Put on an area's bar: dragging it moves the area.
struct AreaDragHandle: ViewModifier {
    @Environment(AreaDrag.self) private var drag: AreaDrag?
    @Environment(LibraryStore.self) private var store
    let id: UUID?

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .background(WindowDragBlocker())
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named(AreaDrag.space))
                .onChanged { value in
                    let areas = AreaStore.shared
                    guard let drag, let id, !areas.isSingle, areas.maximized == nil,
                          areas.root.leaves.first(where: { $0.id == id })?.isLocked == false else { return }
                    if drag.dragged == nil { Haptics.grab() }
                    drag.dragged = id
                    drag.location = value.location
                    drag.target = areas.root.leaves.first { $0.id != id && drag.frames[$0.id]?.contains(value.location) == true }?.id
                }
                .onEnded { _ in
                    guard let drag else { return }
                    let areas = AreaStore.shared
                    // Say why nothing moved when the area dragged, or the one dropped on, is locked.
                    if !areas.isSingle, areas.root.leaves.contains(where: { ($0.id == id || $0.id == drag.target) && $0.isLocked }) {
                        store.announce(String(localized: "This area is locked. Unlock it to move it."))
                    } else if let from = drag.dragged, let to = drag.target {
                        Haptics.drop()
                        withAnimation(.snappy(duration: 0.22)) { areas.swapAreas(from, to) }
                    }
                    drag.dragged = nil
                    drag.target = nil
                })
    }
}

/// Opens and closes Research.
private struct ResearchButton: View {
    private let areas = AreaStore.shared

    var body: some View {
        Button { withAnimation(.snappy) { areas.toggleBrowse() } } label: {
            Label("Research", systemImage: "globe")
                .labelStyle(.titleAndIcon)
                .font(.system(size: 12, weight: areas.hasBrowse ? .semibold : .regular))
                .padding(.horizontal, 10)
                .frame(height: 24)
                .accentSelection(areas.hasBrowse)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Show or Hide Research")
    }
}

private struct AreaNodeView: View {
    let node: AreaNode
    let project: Project

    var body: some View {
        switch node {
        case .leaf(let area):
            AreaLeafView(area: area, project: project).id(area.id)
        case .split(let id, let axis, let fraction, let first, let second):
            AreaSplitView(id: id, axis: axis, fraction: fraction, first: first, second: second, project: project)
        }
    }
}

/// Two layouts with a draggable seam between them.
private struct AreaSplitView: View {
    let id: UUID
    let axis: AreaAxis
    let fraction: Double
    let first: AreaNode
    let second: AreaNode
    let project: Project
    @State private var dragStart: Double?

    private static let seam: CGFloat = 6
    /// The smallest an area gets, so its controls stay usable.
    private var minimum: Double { axis == .horizontal ? 240 : 160 }

    var body: some View {
        GeometryReader { geo in
            let total = Double(axis == .horizontal ? geo.size.width : geo.size.height) - Self.seam
            let low = min(minimum, total / 2), high = max(total - minimum, total / 2)
            let size = min(max(fraction * total, low), high)
            let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                AreaNodeView(node: first, project: project)
                    .frame(width: axis == .horizontal ? size : nil, height: axis == .vertical ? size : nil)
                seamHandle(size: size, total: total, low: low, high: high)
                AreaNodeView(node: second, project: project)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func seamHandle(size: Double, total: Double, low: Double, high: Double) -> some View {
        let horizontal = axis == .horizontal
        return Color.clear
            .frame(width: horizontal ? Self.seam : nil, height: horizontal ? nil : Self.seam)
            .overlay {
                Capsule().fill(Color.primary.opacity(dragStart == nil ? 0 : 0.35))
                    .frame(width: horizontal ? 3 : 40, height: horizontal ? 40 : 3)
            }
            .contentShape(Rectangle())
            .background(WindowDragBlocker())
            .onHover { inside in
                if inside { (horizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = dragStart ?? size
                    dragStart = start
                    let moved = start + Double(horizontal ? value.translation.width : value.translation.height)
                    AreaStore.shared.setFraction(id, min(max(moved, low), high) / max(total, 1))
                }
                .onEnded { _ in dragStart = nil })
            .help("Drag to resize")
    }
}

/// One area: a rounded frame with a bar on top, drawn as its kind.
private struct AreaLeafView: View {
    let area: Area
    let project: Project
    private let areas = AreaStore.shared
    @Environment(AreaDrag.self) private var drag
    @State private var hovering = false

    private var section: BoardSection { AreaStore.section(of: area, in: project) }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous).strokeBorder(Theme.hairline))
            .overlay {
                if drag.target == area.id {
                    RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                        .strokeBorder(area.isLocked ? Color.red : Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: area.isLocked ? [6, 4] : []))
                }
            }
            .opacity(drag.dragged == area.id ? 0.45 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(AreaDrag.space)) } action: { drag.frames[area.id] = $0 }
            .tourTarget(.area, when: areas.root.leaves.first?.id == area.id || areas.maximized == area.id)
            .onHover { inside in
                hovering = inside
                areas.pointer(over: area.id, inside && area.kind == .board)
            }
            .transition(.opacity)
    }

    @ViewBuilder private var content: some View {
        switch area.kind {
        case .board:
            VStack(spacing: 0) {
                header { Text(section.name).font(.system(size: 12, weight: .semibold)).lineLimit(1) }
                SectionBoardView(project: project, section: section)
            }
        case .browse:
            BrowsePanel(project: project,
                        expanded: Binding(get: { areas.maximized == area.id }, set: { _ in areas.toggleMaximized(area.id) }),
                        close: { if areas.isSingle { areas.setKind(area.id, .board) } else { areas.close(area.id) } },
                        areaMenu: AnyView(AreaMenu(area: area, project: project)),
                        areaButtons: AnyView(HStack(spacing: 2) { lockButton; AreaButtons(area: area).opacity(hovering ? 1 : 0) }),
                        areaID: area.id)
                .tourTarget(.research)
        case .notes:
            VStack(spacing: 0) {
                header { Text("Notes").font(.system(size: 12, weight: .semibold)) }
                NotesArea(project: project)
            }
            .background(Theme.canvas)
        }
    }

    /// Keeps Research where it is.
    private var lockButton: some View {
        Button { areas.toggleLock(area.id) } label: {
            Image(systemName: area.isLocked ? "lock.fill" : "lock.open").font(.system(size: 10, weight: .medium))
                .frame(width: 22, height: 22)
                .accentSelection(area.isLocked, radius: 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(area.isLocked ? "Unlock Position" : "Lock Position")
    }

    /// The bar of an area: what it shows on the left, then its title; split, enlarge and close on the right.
    private func header<Title: View>(@ViewBuilder title: () -> Title) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                AreaMenu(area: area, project: project)
                title()
                Spacer(minLength: 0)
                AreaButtons(area: area).opacity(hovering ? 1 : 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 34)
            .modifier(AreaDragHandle(id: area.id))
            Divider().opacity(0.6)
        }
        .background(Theme.panel)
        .tourTarget(.areaBar, when: areas.root.leaves.first?.id == area.id || areas.maximized == area.id)
    }
}

/// The quick buttons of an area's bar, shown when the pointer is over the area.
struct AreaButtons: View {
    let area: Area
    private let areas = AreaStore.shared

    var body: some View {
        HStack(spacing: 2) {
            button("rectangle.split.2x1", "Split Right") { areas.split(area.id, axis: .horizontal) }
            button("rectangle.split.1x2", "Split Down") { areas.split(area.id, axis: .vertical) }
            if !areas.isSingle {
                if areas.maximized == area.id {
                    button("arrow.down.right.and.arrow.up.left", "Restore Area") { areas.toggleMaximized(area.id) }
                } else {
                    button("arrow.up.left.and.arrow.down.right", "Maximize Area") { areas.toggleMaximized(area.id) }
                }
                button("xmark", "Close Area") { areas.close(area.id) }
            }
        }
    }

    private func button(_ symbol: String, _ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy(duration: 0.22)) { action() } } label: {
            Image(systemName: symbol).font(.system(size: 10, weight: .medium))
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(title)
    }
}

/// An area's menu: what it shows, out of the project's sections, the notes and Research, or a new section.
struct AreaMenu: View {
    @Environment(LibraryStore.self) private var store
    let area: Area
    let project: Project
    private let areas = AreaStore.shared

    private var shown: BoardSection? { area.kind == .board ? AreaStore.section(of: area, in: project) : nil }

    var body: some View {
        let current = shown
        Menu {
            ForEach(project.sections) { section in
                item(Text(section.name), section.kind.symbol, selected: current?.id == section.id) { show(section.id) }
            }
            item(Text(AreaKind.notes.title), AreaKind.notes.symbol, selected: area.kind == .notes) { areas.setKind(area.id, .notes) }
            item(Text(AreaKind.browse.title), AreaKind.browse.symbol, selected: area.kind == .browse) { areas.setKind(area.id, .browse) }
            Divider()
            Menu {
                ForEach(SectionKind.addable, id: \.self) { kind in
                    Button { show(Self.newSection(kind, in: project, store: store)) } label: {
                        Label(LocalizedStringKey(kind.title), systemImage: kind.symbol)
                    }
                }
            } label: { Label("Add Section", systemImage: "plus") }
        } label: {
            (Text(Image(systemName: current?.kind.symbol ?? area.kind.symbol)).font(.system(size: 11, weight: .medium))
                + Text(" ") + Text(Image(systemName: "chevron.down")).font(.system(size: 7, weight: .bold)))
            .frame(width: 34, height: 24)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .help("Choose what this area shows")
    }

    private func item(_ title: Text, _ symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy(duration: 0.22)) { action() } } label: {
            Label { title } icon: { Image(systemName: selected ? "checkmark" : symbol) }
        }
    }

    private func show(_ sectionID: UUID) {
        areas.setSection(area.id, sectionID)
        areas.lastBoard = area.id
        // The library may just have gained the section: read the project as it is now.
        if let fresh = store.library.projects.first(where: { $0.id == project.id }) { areas.follow(area.id, in: fresh, store: store) }
    }

    /// Adds a section of this kind to the project, keeping the sidebar's selection where it was.
    static func newSection(_ kind: SectionKind, in project: Project, store: LibraryStore) -> UUID {
        var id = UUID()
        store.edit { library in
            library.updateProject(project.id) { p in
                let selected = p.selectedSectionID
                id = p.addSection(kind)
                p.selectedSectionID = selected
            }
        }
        return id
    }
}

/// A section's board. The only place that maps a section type to its view.
struct SectionBoardView: View {
    let project: Project
    let section: BoardSection

    var body: some View {
        Group {
            switch section.content {
            case .storyboard(let board):
                StoryboardView(projectID: project.id, sectionID: section.id, board: board)
            case .moodboard(let board):
                MoodboardView(projectID: project.id, sectionID: section.id, board: board)
            case .palette(let palette):
                PaletteView(projectID: project.id, sectionID: section.id, palette: palette)
            }
        }
        .id(section.id)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
    }
}
