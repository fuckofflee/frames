import Foundation
import Observation
import ImageIO

/// The single source of truth for the app: holds the library, records undo
/// history and saves changes.
@MainActor @Observable
public final class LibraryStore {
    public private(set) var library: Library
    public var warning: String?
    /// Interface requests that cross views; never saved.
    public var showsSearch = false
    public var reveal: UUID?
    public var showsRecovery = false
    public var showsDeckExport = false
    public var showsTemplates = false
    public var showsShortcuts = false
    /// A note to show in the notes view, asked for by a link or a board.
    public var openNote: UUID?
    /// What is selected on the board being looked at, so a note can link to it.
    public var boardSelection: BoardSelection?
    /// A passing message that needs no answer.
    public private(set) var notice: String?

    public func announce(_ text: String) {
        notice = text
        Task {
            try? await Task.sleep(for: .seconds(2.8))
            if notice == text { notice = nil }
        }
    }
    /// The project being saved as a template.
    public var templateSource: UUID?
    /// Describes a long task in progress.
    public var activity: String?

    @ObservationIgnored public let assets: AssetStore
    @ObservationIgnored public let thumbnails: ThumbnailCache
    @ObservationIgnored private let repository: LibraryRepository
    @ObservationIgnored private var undoStack: [Library] = []
    @ObservationIgnored private var redoStack: [Library] = []
    @ObservationIgnored private var coalescingKey: String?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var isDirty = false
    private let historyLimit = 100

    public init(root: URL = LibraryRepository.defaultRoot,
                compressesImages: @escaping @Sendable () -> Bool = { false },
                keepsPreviews: @escaping @Sendable () -> Bool = { false },
                originals: OriginalCache? = nil) {
        repository = LibraryRepository(root: root)
        assets = AssetStore(root: root, compressesImages: compressesImages, keepsPreviews: keepsPreviews)
        let originals = originals ?? OriginalCache(root: root)
        thumbnails = ThumbnailCache(store: assets, originals: originals)
        let result = repository.load()
        library = result.library
        warning = result.warning
        // Safe only at launch (no undo history yet) and only for a library we could read.
        if result.warning == nil, FileManager.default.fileExists(atPath: repository.fileURL.path) {
            repository.snapshot()
            assets.prune(keeping: library.referencedAssetNames.union(repository.snapshotAssetNames))
        }
        if library.projects.isEmpty && result.warning == nil {
            library.addProject(named: "Untitled Project")
            scheduleSave()
        }
        if library.selectedProject == nil { library.selectedProjectID = library.projects.first?.id }
        syncOriginals()
        Task.detached(priority: .background) { originals.trim() }
    }

    /// Tells the original cache where previews' full pictures live.
    private func syncOriginals() {
        thumbnails.originals?.update(library.originalAddresses)
    }

    // MARK: Changes

    /// An undoable change. Consecutive changes with the same `coalescing` key
    /// (typing into one field) become a single undo step.
    public func edit(coalescing key: String? = nil, _ change: (inout Library) -> Void) {
        var next = library
        change(&next)
        guard next != library else { return }
        if key == nil || key != coalescingKey {
            undoStack.append(library)
            if undoStack.count > historyLimit { undoStack.removeFirst() }
        }
        coalescingKey = key
        redoStack.removeAll()
        library = next
        scheduleSave()
    }

    /// A change to view state (selection, pan, zoom): saved but not undoable.
    public func navigate(_ change: (inout Library) -> Void) {
        var next = library
        change(&next)
        guard next != library else { return }
        coalescingKey = nil
        library = next
        scheduleSave()
    }

    /// Closes the current typing run, so the next keystroke starts a new undo step.
    public func endCoalescing() { coalescingKey = nil }

    public func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(library)
        restore(previous)
    }

    public func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(library)
        restore(next)
    }

    private func restore(_ snapshot: Library) {
        var result = snapshot
        // Stay where the user is looking, when that place still exists.
        for current in library.projects {
            result.updateProject(current.id) { project in
                if project.sections.contains(where: { $0.id == current.selectedSectionID }) {
                    project.selectedSectionID = current.selectedSectionID
                }
                // Which tabs are open is not an edit, so undo leaves it as it is.
                let closed = (current.closedSectionIDs ?? []).filter { id in project.sections.contains { $0.id == id } }
                project.closedSectionIDs = closed.isEmpty ? nil : closed
                for section in current.sections {
                    guard case .moodboard(let now) = section.content else { continue }
                    project.updateSection(section.id) {
                        if case .moodboard(var board) = $0.content {
                            board.viewport = now.viewport
                            $0.content = .moodboard(board)
                        }
                    }
                }
            }
        }
        if result.projects.contains(where: { $0.id == library.selectedProjectID }) {
            result.selectedProjectID = library.selectedProjectID
        }
        coalescingKey = nil
        library = result
        scheduleSave()
    }

    // MARK: Convenience

    public func section(_ sectionID: UUID, in projectID: UUID) -> BoardSection? {
        library.projects.first { $0.id == projectID }?.sections.first { $0.id == sectionID }
    }

    public func editStoryboard(_ sectionID: UUID, in projectID: UUID, coalescing key: String? = nil,
                               _ change: (inout Storyboard) -> Void) {
        edit(coalescing: key) { library in
            library.updateProject(projectID) { project in
                project.updateSection(sectionID) {
                    guard case .storyboard(var board) = $0.content else { return }
                    change(&board)
                    $0.content = .storyboard(board)
                }
            }
        }
    }

    public func editMoodboard(_ sectionID: UUID, in projectID: UUID, coalescing key: String? = nil,
                              _ change: (inout Moodboard) -> Void) {
        edit(coalescing: key) { Self.apply(&$0, sectionID, projectID, change) }
    }

    public func setViewport(_ viewport: Viewport, section sectionID: UUID, in projectID: UUID) {
        navigate { Self.apply(&$0, sectionID, projectID) { $0.viewport = viewport } }
    }

    private static func apply(_ library: inout Library, _ sectionID: UUID, _ projectID: UUID,
                              _ change: (inout Moodboard) -> Void) {
        library.updateProject(projectID) { project in
            project.updateSection(sectionID) {
                guard case .moodboard(var board) = $0.content else { return }
                change(&board)
                $0.content = .moodboard(board)
            }
        }
    }

    // MARK: Automatic backups

    public var snapshots: [(url: URL, library: Library)] {
        repository.snapshots().compactMap { url in repository.read(url).map { (url, $0) } }
    }

    /// Brings a project back from a snapshot as a separate copy.
    public func recover(_ project: Project, from old: Library, label: String) {
        var copy = project
        copy.renewIdentifiers()
        copy.name += " (\(label))"
        edit { library in
            library.projects.append(copy)
            library.selectedProjectID = copy.id
            let names = Set(copy.fileNames)
            for (name, info) in old.info ?? [:] where names.contains(name) && library.info?[name] == nil {
                library.setInfo(info, for: name)
            }
        }
    }

    // MARK: Compression

    /// Converts every stored picture to JPEG XL, including those that only the
    /// automatic backups still use, then deletes the originals. Clears undo
    /// history, which refers to the old files. Returns the bytes saved.
    public func compressLibrary() async -> Int {
        flush()
        let names = library.referencedAssetNames.union(repository.snapshotAssetNames)
        let assets = self.assets
        let results = await Task.detached(priority: .utility) {
            names.sorted().compactMap { name in assets.compressStoredImage(named: name).map { (name, $0) } }
        }.value
        guard !results.isEmpty else { return 0 }
        let renamed = Dictionary(uniqueKeysWithValues: results.map { ($0.0, $0.1.name) })
        guard let next = Library.renamingAssets(in: library, renamed) else { return 0 }
        library = next
        undoStack.removeAll()
        redoStack.removeAll()
        coalescingKey = nil
        isDirty = true
        flush()
        // Keep the originals unless the library now points at the new files on disk.
        guard !isDirty else { return 0 }
        repository.renameAssetsInSnapshots(renamed)
        assets.prune(keeping: library.referencedAssetNames.union(repository.snapshotAssetNames))
        syncOriginals()
        return results.reduce(0) { $0 + $1.1.saved }
    }

    /// Replaces large pictures that came from the web with previews, once their full
    /// picture is confirmed to download again at the same size. `resolve` turns a
    /// source page into a downloaded file and its credit, for pictures saved before
    /// their download address was kept. Returns the bytes saved.
    public func keepPreviewsOfWebPictures(
        resolve: @escaping @Sendable (URL) async throws -> (file: URL, info: AssetInfo)
    ) async -> Int {
        flush()
        let candidates = Dictionary(library.allAssets.filter {
            !$0.isVideo && max($0.pixelWidth, $0.pixelHeight) > ImageCompressor.previewSide
        }.map { ($0.fileName, $0) }, uniquingKeysWith: { a, _ in a })
        let infos = library.info ?? [:]
        let (assets, originals) = (self.assets, thumbnails.originals ?? OriginalCache(root: repository.root))
        let found: [(name: String, address: URL, saved: Int)] = await Task.detached(priority: .utility) {
            var found: [(name: String, address: URL, saved: Int)] = []
            for (name, asset) in candidates.sorted(by: { $0.key < $1.key }) {
                guard let side = assets.storedLongSide(of: asset), side >= max(asset.pixelWidth, asset.pixelHeight)
                else { continue } // Already a preview.
                let info = infos[name] ?? AssetInfo()
                var file: URL?, address = info.original
                if let known = address {
                    file = try? await originals.download(known)
                } else if let page = info.source, ["https", "http"].contains(page.scheme),
                          let resolved = try? await resolve(page) {
                    file = resolved.file
                    address = resolved.info.original
                }
                guard let file, let address else { continue }
                // Only a download that is the same picture may stand in for the stored one.
                guard let downloaded = CGImageSourceCreateWithURL(file as CFURL, nil),
                      let props = CGImageSourceCopyPropertiesAtIndex(downloaded, 0, nil) as? [CFString: Any],
                      Set([props[kCGImagePropertyPixelWidth] as? Int, props[kCGImagePropertyPixelHeight] as? Int])
                        == Set([asset.pixelWidth, asset.pixelHeight]),
                      (try? originals.store(file, as: name)) != nil
                else { try? FileManager.default.removeItem(at: file); continue }
                if let saved = assets.replaceWithPreview(asset) { found.append((name, address, saved)) }
            }
            return found
        }.value
        guard !found.isEmpty else { return 0 }
        for entry in found { thumbnails.forget(entry.name) }
        // Not undoable: the full files are gone, and undoing would only drop the addresses.
        var next = library
        for entry in found {
            var info = next.info?[entry.name] ?? AssetInfo()
            info.original = entry.address
            next.setInfo(info, for: entry.name)
        }
        library = next
        isDirty = true
        syncOriginals()
        flush()
        return found.reduce(0) { $0 + $1.saved }
    }

    // MARK: Saving

    private func scheduleSave() {
        syncOriginals()
        isDirty = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    public func flush() {
        guard isDirty else { return }
        do {
            try repository.save(library)
            isDirty = false
        } catch {
            warning = String(localized: "Changes could not be saved: \(error.localizedDescription)")
        }
    }
}

/// The selection on a board, as notes see it.
public struct BoardSelection: Equatable, Sendable {
    public var project: UUID
    public var section: UUID
    /// Canvas items or storyboard frames.
    public var ids: [UUID]

    public init(project: UUID, section: UUID, ids: [UUID]) {
        self.project = project
        self.section = section
        self.ids = ids
    }
}

extension LibraryStore {
    /// Changes a project's notes. Typing into one note is one undo step at a time.
    public func editNotes(in projectID: UUID, coalescing key: String? = nil, _ change: (inout Project) -> Void) {
        edit(coalescing: key) { $0.updateProject(projectID, change) }
    }

    public func editPalette(_ sectionID: UUID, in projectID: UUID, coalescing key: String? = nil,
                            _ change: (inout ColourPalette) -> Void) {
        edit(coalescing: key) { library in
            library.updateProject(projectID) { project in
                project.updateSection(sectionID) {
                    guard case .palette(var palette) = $0.content else { return }
                    change(&palette)
                    $0.content = .palette(palette)
                }
            }
        }
    }
}
