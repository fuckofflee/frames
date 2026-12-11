import SwiftUI
import FramesCore

/// The project's window content: the layout presets on top, then the preset's areas, which can be
/// split, resized and changed.
struct AreasView: View {
    let project: Project
    var sidebarHidden = false
    var showSidebar: () -> Void = {}
    private let areas = AreaStore.shared

    var body: some View {
        VStack(spacing: 0) {
            PresetBar(sidebarHidden: sidebarHidden, showSidebar: showSidebar)
            Group {
                if let id = areas.maximized, let area = areas.root.leaves.first(where: { $0.id == id }) {
                    AreaLeafView(area: area, project: project)
                } else {
                    AreaNodeView(node: areas.root, project: project)
                        .id(areas.currentID)
                }
            }
            .padding([.horizontal, .bottom], 6)
            .animation(.snappy(duration: 0.22), value: areas.root)
            .animation(.snappy(duration: 0.22), value: areas.maximized)
            .animation(.snappy(duration: 0.22), value: areas.currentID)
        }
        // Starts at the top of the window, level with the sidebar's logo.
        .ignoresSafeArea(.container, edges: .top)
        .toolbar(.hidden, for: .windowToolbar)
    }
}

/// The tabs above the areas: one per layout preset. Whatever is changed in the areas is kept in
/// the preset showing; the + adds a preset from the current layout.
private struct PresetBar: View {
    let sidebarHidden: Bool
    let showSidebar: () -> Void
    private let areas = AreaStore.shared
    @State private var renaming: UUID?
    @State private var hovered: UUID?

    var body: some View {
        HStack(spacing: 4) {
            if sidebarHidden {
                // The window buttons sit over the left edge when the sidebar is away.
                Button(action: showSidebar) { Image(systemName: "sidebar.left").frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 72)
                    .help("Show the sidebar (⌃⌘S)")
                WindowFloatControl().padding(.trailing, 8)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(areas.presets) { preset in tab(preset) }
                    Button {
                        withAnimation(.snappy) { renaming = areas.addPreset() }
                    } label: {
                        Image(systemName: "plus").font(.system(size: 11, weight: .medium))
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("New layout preset from the current one")
                }
                .padding(.horizontal, sidebarHidden ? 0 : 8)
                .tourTarget(.presets)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 38)
        .padding(.top, 6)
        .background(WindowDragHandle())
    }

    @ViewBuilder private func tab(_ preset: LayoutPreset) -> some View {
        let selected = preset.id == areas.currentID
        HStack(spacing: 5) {
            if renaming == preset.id {
                RenameField(initial: preset.name) { name in
                    renaming = nil
                    if let name { areas.renamePreset(preset.id, to: name) }
                }
                .frame(width: 120)
            } else {
                Text(preset.name).lineLimit(1)
            }
            if hovered == preset.id && areas.presets.count > 1 && renaming != preset.id {
                Button { withAnimation(.snappy) { areas.deletePreset(preset.id) } } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 14, height: 14).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Delete this preset")
            }
        }
        .font(.system(size: 12, weight: selected ? .semibold : .regular))
        .padding(.horizontal, 10)
        .frame(height: 24)
        .accentSelection(selected, hovered: hovered == preset.id)
        .contentShape(Capsule())
        .onHover { hovered = $0 ? preset.id : nil }
        .onTapGesture {
            endTextEditing()
            areas.select(preset.id)
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { renaming = preset.id })
        .draggable("preset:\(preset.id.uuidString)")
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap({ $0.hasPrefix("preset:") ? UUID(uuidString: String($0.dropFirst(7))) : nil }) else { return false }
            withAnimation(.snappy) { areas.movePreset(id, before: preset.id) }
            return true
        }
        .contextMenu {
            Button("Rename") { renaming = preset.id }
            Button("Duplicate") { areas.duplicatePreset(preset.id) }
            Divider()
            Button("Delete Preset", role: .destructive) { areas.deletePreset(preset.id) }.disabled(areas.presets.count < 2)
        }
        .help("Layout preset: double-click to rename, drag to reorder")
        // While renaming, its text field stays reachable on its own.
        .accessibilityElement(children: renaming == preset.id ? .contain : .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { areas.select(preset.id) }
    }
}

private struct AreaNodeView: View {
    let node: AreaNode
    let project: Project

    var body: some View {
        switch node {
        case .leaf(let area):
            AreaLeafView(area: area, project: project)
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
    @State private var hovering = false

    /// The section a board area shows: its own, or the one picked in the sidebar.
    private var section: BoardSection {
        area.sectionID.flatMap { id in project.sections.first { $0.id == id } } ?? project.selectedSection
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous).strokeBorder(Theme.hairline))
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
                header { SectionTitleMenu(area: area, project: project, section: section) }
                SectionBoardView(project: project, section: section)
            }
        case .browse:
            BrowsePanel(project: project,
                        expanded: Binding(get: { areas.maximized == area.id }, set: { _ in areas.toggleMaximized(area.id) }),
                        close: { if areas.isSingle { areas.setKind(area.id, .board) } else { areas.close(area.id) } },
                        areaMenu: AnyView(AreaMenu(area: area, project: project)),
                        areaButtons: AnyView(AreaButtons(area: area).opacity(hovering ? 1 : 0)))
                .tourTarget(.research)
        case .notes:
            VStack(spacing: 0) {
                header { Text("Notes").font(.system(size: 12, weight: .semibold)) }
                NotesArea(project: project)
            }
            .background(Theme.canvas)
        }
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

/// A board area's title: the section it shows, and a menu to show another of the same kind.
private struct SectionTitleMenu: View {
    @Environment(LibraryStore.self) private var store
    let area: Area
    let project: Project
    let section: BoardSection
    private let areas = AreaStore.shared

    var body: some View {
        let kind = section.kind
        Menu {
            ForEach(project.sections.filter { $0.kind == kind }) { other in
                Button { areas.setSection(area.id, other.id) } label: {
                    if other.id == section.id { Label(other.name, systemImage: "checkmark") } else { Text(other.name) }
                }
            }
            Button { areas.setSection(area.id, AreaMenu.newSection(kind, in: project, store: store)) } label: {
                Label("New Section", systemImage: "plus")
            }
            Divider()
            Toggle("Follow the Sidebar", isOn: Binding(
                get: { area.sectionID == nil },
                set: { areas.setSection(area.id, $0 ? nil : section.id) }))
        } label: {
            // One Text: a borderless menu keeps only the first image and text of a richer label.
            (Text(section.name).font(.system(size: 12, weight: .semibold))
                + Text("  ") + Text(Image(systemName: "chevron.down")).font(.system(size: 8, weight: .semibold)).foregroundColor(.secondary))
                .lineLimit(1)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose the section this area shows")
    }
}

/// An area's type menu: every kind of board, the notes and Research, then splitting, enlarging or closing it.
struct AreaMenu: View {
    @Environment(LibraryStore.self) private var store
    let area: Area
    let project: Project
    private let areas = AreaStore.shared

    /// The board kind the area shows, if it shows a board.
    private var boardKind: SectionKind? {
        guard area.kind == .board else { return nil }
        let section = area.sectionID.flatMap { id in project.sections.first { $0.id == id } } ?? project.selectedSection
        return section.kind
    }

    var body: some View {
        let current = boardKind
        Menu {
            Section("Area Type") {
                ForEach(SectionKind.allCases, id: \.self) { kind in
                    item(LocalizedStringKey(kind.title), kind.symbol, selected: current == kind) { show(kind) }
                }
                item(AreaKind.notes.title, AreaKind.notes.symbol, selected: area.kind == .notes) { areas.setKind(area.id, .notes) }
                item(AreaKind.browse.title, AreaKind.browse.symbol, selected: area.kind == .browse) { areas.setKind(area.id, .browse) }
            }
            Divider()
            Button { areas.split(area.id, axis: .horizontal) } label: { Label("Split Right", systemImage: "rectangle.split.2x1") }
            Button { areas.split(area.id, axis: .vertical) } label: { Label("Split Down", systemImage: "rectangle.split.1x2") }
            if !areas.isSingle {
                Button { areas.toggleMaximized(area.id) } label: {
                    areas.maximized == area.id
                        ? Label("Restore Area", systemImage: "arrow.down.right.and.arrow.up.left")
                        : Label("Maximize Area", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                Divider()
                Button(role: .destructive) { areas.close(area.id) } label: { Label("Close Area", systemImage: "xmark") }
            }
        } label: {
            (Text(Image(systemName: current?.symbol ?? area.kind.symbol)).font(.system(size: 11, weight: .medium))
                + Text(" ") + Text(Image(systemName: "chevron.down")).font(.system(size: 7, weight: .bold)))
            .frame(width: 34, height: 24)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .help("Area type: what this area shows")
    }

    private func item(_ title: LocalizedStringKey, _ symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy(duration: 0.22)) { action() } } label: {
            Label(title, systemImage: selected ? "checkmark" : symbol)
        }
    }

    /// Shows a board of this kind: the one showing if it is one, else the sidebar's, else the
    /// project's first, else a new one.
    private func show(_ kind: SectionKind) {
        if boardKind == kind { return }
        let selected = project.selectedSection
        let id = selected.kind == kind ? selected.id
            : project.sections.first { $0.kind == kind }?.id ?? Self.newSection(kind, in: project, store: store)
        areas.setSection(area.id, id)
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
