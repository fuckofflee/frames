import SwiftUI
import FramesCore

@main
struct FramesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = LibraryStore(compressesImages: { ImageCompressor.isEnabled },
                                                keepsPreviews: { ImageCompressor.keepsPreviews })

    var body: some Scene {
        Window("Frames", id: "main") {
            RootView()
                .environment(store)
                .modifier(Themed())
                .frame(minWidth: 760, minHeight: 480)
                .onAppear { delegate.attach(store) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Task { await Updater.shared.check(manual: true) } }
            }
            CommandGroup(replacing: .newItem) {
                Button("New Project") { store.createProject() }
                    .keyboardShortcut("n")
                Button("New Section") { if let id = store.createSection() { AreaStore.shared.reveal(id) } }
                    .keyboardShortcut("t")
                    .disabled(store.library.selectedProject == nil)
                Button("New Note") {
                    guard let projectID = store.library.selectedProjectID else { return }
                    var id: UUID?
                    store.editNotes(in: projectID) { id = $0.addNote() }
                    withAnimation(.snappy(duration: 0.22)) { AreaStore.shared.showNotes() }
                    store.openNote = id
                }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(store.library.selectedProject == nil)
            }
            CommandGroup(after: .newItem) {
                Divider()
                Button("Export Section…") { FileActions.exportSection(store: store) }
                    .keyboardShortcut("e")
                    .disabled(store.library.selectedProject == nil)
                Button("Present Storyboard") { present() }
                    .keyboardShortcut(.return)
                    .disabled(store.library.selectedProject == nil)
                Divider()
                Button("Save Project as Template…") { store.templateSource = store.library.selectedProjectID }
                    .disabled(store.library.selectedProject == nil)
                Button("Manage Templates…") { store.showsTemplates = true }
                Button("Export Pitch Deck…") { store.showsDeckExport = true }
                    .disabled(store.library.selectedProject == nil)
                Divider()
                Button("Send Project with AirDrop…") { FileActions.airDrop(store: store) }
                    .disabled(store.library.selectedProject == nil)
                Button("Back Up Project…") { FileActions.backUp(store: store) }
                    .disabled(store.library.selectedProject == nil)
                Button("Open Project File…") { FileActions.restore(store: store) }
                Button("Recover from Automatic Backups…") { store.showsRecovery = true }
            }
            CommandGroup(after: .textEditing) {
                Button("Find in All Projects…") { store.showsSearch = true }
                    .keyboardShortcut("f")
            }
            CommandGroup(replacing: .undoRedo) {
                // While typing, undo belongs to the text field.
                Button("Undo") {
                    if isEditingText { NSApp.sendAction(Selector(("undo:")), to: nil, from: nil) } else { store.undo() }
                }
                .keyboardShortcut("z")
                Button("Redo") {
                    if isEditingText { NSApp.sendAction(Selector(("redo:")), to: nil, from: nil) } else { store.redo() }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            SidebarCommands()
            CommandGroup(after: .help) {
                Button("Show Tour") { Tour.shared.start() }
                Button("Keyboard Shortcuts") { store.showsShortcuts = true }
                    .keyboardShortcut("/")
            }
            CommandGroup(after: .sidebar) {
                Button("Show or Hide Research") { withAnimation(.snappy) { AreaStore.shared.toggleBrowse() } }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                Button("Show or Hide Notes") { withAnimation(.snappy) { AreaStore.shared.toggleNotes() } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                Divider()
                LayoutCommands()
                Divider()
                Button("Keep Above Other Apps") {
                    let defaults = UserDefaults.standard
                    defaults.set(!defaults.bool(forKey: WindowFloat.floatsKey), forKey: WindowFloat.floatsKey)
                }
                .keyboardShortcut("p", modifiers: [.command, .option])
            }
        }

        Settings {
            SettingsView().environment(store).modifier(Themed())
        }
    }

    private func present() {
        if case .storyboard(let board) = store.library.selectedProject?.sections.first(where: \.isStoryboard)?.content {
            Presenter.show(board, store: store)
        }
    }

    private var isEditingText: Bool {
        let responder = NSApp.keyWindow?.firstResponder
        return responder is NSText || SiteBrowser.hasFocus(responder)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var store: LibraryStore?
    /// Files opened before the window was ready.
    private var waiting: [URL] = []

    @MainActor func attach(_ store: LibraryStore) {
        self.store = store
        let urls = waiting
        waiting = []
        for url in urls { FileActions.open(url, store: store) }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for url in urls where url.pathExtension.lowercased() == ProjectBackup.fileExtension {
                if let store { FileActions.open(url, store: store) } else { waiting.append(url) }
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when the binary is run outside an app bundle.
        NSApp.setActivationPolicy(.regular)
        let theme = UserDefaults.standard.string(forKey: Preference.theme).flatMap(AppTheme.init)
        NSApp.appearance = theme?.nsAppearance
        Updater.shared.checkAtLaunch()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            // Ends any active text editing so its last characters are committed.
            NSApp.keyWindow?.makeFirstResponder(nil)
            store?.flush()
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        MainActor.assumeIsolated { store?.flush() }
    }
}

/// The layout presets in the View menu: ⌘1 to ⌘9 switch between them.
private struct LayoutCommands: View {
    private let areas = AreaStore.shared

    var body: some View {
        ForEach(Array(areas.presets.prefix(9).enumerated()), id: \.element.id) { index, preset in
            Toggle(preset.name, isOn: Binding(get: { areas.currentID == preset.id }, set: { _ in areas.select(preset.id) }))
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
        }
        Button("New Layout Preset") { withAnimation(.snappy) { _ = areas.addPreset() } }
    }
}
