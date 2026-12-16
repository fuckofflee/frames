import SwiftUI
import FramesCore

struct SidebarView: View {
    let toggleSidebar: () -> Void
    @Environment(LibraryStore.self) private var store
    @State private var renaming: UUID?
    @State private var renamingSection: UUID?
    @State private var pendingDelete: Project?
    @State private var colouring: UUID?
    @State private var hovered: UUID?
    @State private var hoveredNotes = false
    private let updater = Updater.shared

    var body: some View {
        VStack(spacing: 0) {
            // Level with the window buttons and the browse panel's header: a strip that moves the
            // window, with the sidebar button at its far end.
            HStack(spacing: 0) {
                Spacer()
                Button(action: toggleSidebar) { Image(systemName: "sidebar.left").frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Hide the sidebar (⌃⌘S)")
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
            .background(WindowDragHandle())
            // Under the window buttons: the logo, the keep-above pin and the opacity slider.
            HStack(spacing: 0) {
                LogoMark().frame(width: 26, height: 26)
                Spacer(minLength: 10)
                WindowFloatControl(sliderWidth: 90).tourTarget(.float)
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .frame(height: 32)
            .padding(.bottom, 6)
            searchRow.tourTarget(.search)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Projects")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                    ForEach(store.library.projects) { project in
                        projectRow(project)
                        if project.id == store.library.selectedProjectID { sectionRows(project) }
                    }
                    newProjectRow
                }
                .padding(.horizontal, 8)
                .tourTarget(.projects)
            }
            .background(OverlayScrollers())
            HStack {
                SettingsLink {
                    Image(systemName: "gearshape").frame(width: 28, height: 28).contentShape(Rectangle())
                        .overlay(alignment: .topTrailing) {
                            // A newer Frames is waiting to be installed.
                            if updater.available != nil {
                                Circle().fill(Color.orange).frame(width: 7, height: 7).offset(x: -4, y: 4)
                            }
                        }
                }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(updater.available.map { String(localized: "Frames \($0.description) is available") } ?? String(localized: "Settings"))
                    .tourTarget(.settings)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
        .ignoresSafeArea(.container, edges: .top)
        .background { ZStack { Theme.canvas; WindowAlignedBackground() }.ignoresSafeArea() }
        .confirmationDialog("Delete “\(pendingDelete?.name ?? "")”?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { project in
            Button("Delete Project", role: .destructive) { store.edit { $0.deleteProject(project.id) } }
        } message: { _ in
            Text("Its sections, images and notes are removed. You can undo this until you quit.")
        }
    }

    // MARK: Search

    private var searchRow: some View {
        Button { store.showsSearch = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                Text("Search")
                Spacer()
                Text("⌘F").font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Color.primary.opacity(0.06), in: Theme.rounded(Theme.Radius.small))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 6)
        .help("Find in all projects")
    }

    // MARK: Projects

    private func projectRow(_ project: Project) -> some View {
        let selected = project.id == store.library.selectedProjectID
        let own = project.color.flatMap(HexColor.init)
        return HStack(spacing: 8) {
            Circle().fill(own.map { Color($0) } ?? Color.secondary.opacity(0.35)).frame(width: 10, height: 10)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.5))
            if renaming == project.id {
                RenameField(initial: project.name) { name in
                    renaming = nil
                    guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return }
                    store.edit { $0.updateProject(project.id) { $0.name = name } }
                }
            } else {
                Text(project.name).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 13, weight: selected ? .semibold : .regular))
        .padding(.horizontal, 10)
        .frame(height: 30)
        .accentSelection(selected, hovered: hovered == project.id, radius: 10)
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? project.id : nil }
        .onTapGesture { select(project) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { renaming = project.id })
        .draggable("project:\(project.id.uuidString)")
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap({ Self.id($0, "project:") }),
                  let at = store.library.projects.firstIndex(where: { $0.id == project.id }) else { return false }
            withAnimation(.snappy) {
                store.edit { library in
                    guard let from = library.projects.firstIndex(where: { $0.id == id }) else { return }
                    let moved = library.projects.remove(at: from)
                    library.projects.insert(moved, at: min(at, library.projects.count))
                }
            }
            return true
        }
        .popover(isPresented: Binding(get: { colouring == project.id }, set: { if !$0 { colouring = nil } })) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Project colour").font(.system(size: 12, weight: .medium))
                ColorRow(selected: project.color) { hex in store.edit { $0.updateProject(project.id) { $0.color = hex } } }
                Button("No colour") { store.edit { $0.updateProject(project.id) { $0.color = nil } }; colouring = nil }
            }
            .padding(14)
        }
        .contextMenu {
            Button("Rename") { renaming = project.id }
            Button("Colour…") { colouring = project.id }
            Divider()
            Button("Save as Template…") { store.templateSource = project.id }
            Button("Send with AirDrop…") { FileActions.airDrop(project.id, store: store) }
            Button("Back Up…") { FileActions.backUp(project.id, store: store) }
            Divider()
            Button("Delete…", role: .destructive) { pendingDelete = project }
        }
    }

    private func select(_ project: Project) {
        endTextEditing()
        store.navigate { $0.selectedProjectID = project.id }
    }

    private var newProjectRow: some View {
        Menu {
            Button("Blank Project") { createProject(nil) }
            Divider()
            ForEach(ProjectTemplate.allCases, id: \.self) { template in
                Button(template.rawValue) { createProject(template) }
            }
            if let own = store.library.templates, !own.isEmpty {
                Divider()
                ForEach(own) { template in
                    Button(template.name) {
                        store.createProject(from: template)
                        renaming = store.library.selectedProjectID
                    }
                }
            }
            Divider()
            Button("Manage Templates…") { store.showsTemplates = true }
        } label: {
            Label("New Project", systemImage: "plus")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .contentShape(Rectangle())
        } primaryAction: {
            createProject(nil)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .padding(.top, 4)
    }

    private func createProject(_ template: ProjectTemplate?) {
        store.createProject(template: template)
        renaming = store.library.selectedProjectID
    }

    // MARK: Sections of the open project

    @ViewBuilder private func sectionRows(_ project: Project) -> some View {
        ForEach(project.sections) { section in sectionRow(section, in: project) }
        notesRow(project)
        Menu {
            ForEach(SectionKind.addable, id: \.self) { kind in
                Button { add(kind, to: project) } label: { Label(LocalizedStringKey(kind.title), systemImage: kind.symbol) }
            }
            Divider()
            Button { newNote(in: project) } label: { Label("Note", systemImage: "note.text") }
        } label: {
            // Small and quiet: it adds a section to this project, not a project.
            Label("Section", systemImage: "plus")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .padding(.leading, 44)
                .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .tourTarget(.sections)
        .padding(.bottom, 6)
    }

    private func sectionRow(_ section: BoardSection, in project: Project) -> some View {
        let selected = section.id == project.selectedSectionID
        return HStack(spacing: 7) {
            Image(systemName: section.kind.symbol).font(.system(size: 10)).frame(width: 14)
            if renamingSection == section.id {
                RenameField(initial: section.name) { name in
                    renamingSection = nil
                    if let name { store.edit { $0.updateProject(project.id) { $0.renameSection(section.id, to: name) } } }
                }
            } else {
                Text(section.name).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12, weight: selected ? .medium : .regular))
        .padding(.leading, 28)
        .padding(.trailing, 8)
        .frame(height: 26)
        .accentSelection(selected, hovered: hovered == section.id, radius: 8, soft: true)
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? section.id : nil }
        .onTapGesture {
            endTextEditing()
            store.navigate { $0.updateProject(project.id) { $0.selectSection(section.id) } }
            AreaStore.shared.reveal(section.id)
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { renamingSection = section.id })
        .draggable("section:\(section.id.uuidString)")
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap({ Self.id($0, "section:") }),
                  let at = project.sections.firstIndex(where: { $0.id == section.id }),
                  project.sections.contains(where: { $0.id == id }) else { return false }
            withAnimation(.snappy) { store.edit { $0.updateProject(project.id) { $0.moveSection(id, to: at) } } }
            return true
        }
        .contextMenu {
            Button("Rename") { renamingSection = section.id }
            Button("Open in a New Area") { openInNewArea(section.id) }
            NoteLinkMenu(projectID: project.id, link: .section(section.id))
            Divider()
            Button("Delete Section", role: .destructive) { store.edit { $0.updateProject(project.id) { $0.deleteSection(section.id) } } }
                .disabled(project.sections.count < 2)
        }
    }

    /// The project's notes, listed with its sections: opens them in an area.
    private func notesRow(_ project: Project) -> some View {
        let count = project.notes?.count ?? 0
        let shown = AreaStore.shared.root.leaves.contains { $0.kind == .notes }
        return HStack(spacing: 7) {
            Image(systemName: "note.text").font(.system(size: 10)).frame(width: 14)
            Text("Notes").lineLimit(1)
            Spacer(minLength: 0)
            if count > 0 { Text("\(count)").font(.system(size: 10)).foregroundStyle(.tertiary) }
        }
        .font(.system(size: 12, weight: shown ? .medium : .regular))
        .padding(.leading, 28)
        .padding(.trailing, 10)
        .frame(height: 26)
        .accentSelection(false, hovered: hoveredNotes, radius: 8)
        .contentShape(Rectangle())
        .onHover { hoveredNotes = $0 }
        .onTapGesture {
            endTextEditing()
            withAnimation(.snappy(duration: 0.22)) { AreaStore.shared.showNotes() }
        }
        .contextMenu {
            Button("New Note") { newNote(in: project) }
            Button("Show or Hide Notes") { withAnimation(.snappy) { AreaStore.shared.toggleNotes() } }
        }
        .help("Open the project's notes (⇧⌘N)")
        .tourTarget(.notes)
    }

    private func newNote(in project: Project) {
        var id: UUID?
        store.editNotes(in: project.id) { id = $0.addNote() }
        withAnimation(.snappy(duration: 0.22)) { AreaStore.shared.showNotes() }
        store.openNote = id
    }

    /// Shows a section in a new area on the right, keeping what is on screen.
    private func openInNewArea(_ sectionID: UUID) {
        let areas = AreaStore.shared
        areas.maximized = nil
        withAnimation(.snappy(duration: 0.22)) {
            areas.root = .split(id: UUID(), axis: .horizontal, fraction: 0.5, first: areas.root,
                                second: .leaf(Area(kind: .board, sectionID: sectionID)))
        }
    }

    private func add(_ kind: SectionKind, to project: Project) {
        var created: UUID?
        store.edit { $0.updateProject(project.id) { created = $0.addSection(kind) } }
        renamingSection = created
    }

    private static func id(_ text: String, _ prefix: String) -> UUID? {
        text.hasPrefix(prefix) ? UUID(uuidString: String(text.dropFirst(prefix.count))) : nil
    }
}
