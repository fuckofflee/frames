import AppKit
import UniformTypeIdentifiers
import FramesCore

/// An image or video on its way into the library, from a drop, the pasteboard or a panel.
indirect enum MediaSource: Sendable {
    case file(URL)
    case data(Data)
    /// A copy made for this import, deleted afterwards.
    case temporary(URL)
    /// An image, video or Are.na block address, dragged from a web page.
    case web(URL)
    /// Several routes to one item, tried in order until one works.
    case anyOf([MediaSource])
    /// A page with a video that only streams, such as a Pinterest pin: yt-dlp fetches it.
    case onlineVideo(URL)
    /// A source whose origin is already known.
    case credited(MediaSource, AssetInfo)
}

@MainActor
enum MediaImport {
    static let dropTypes: [UTType] = [.fileURL, .movie, .image, .url]

    /// Reads dropped items, preserving their order.
    static func receive(_ providers: [NSItemProvider], store: LibraryStore,
                        then completion: @escaping @MainActor ([AssetRef]) -> Void) {
        let group = DispatchGroup()
        let results = Results(count: providers.count)
        for (index, provider) in providers.enumerated() {
            let types = provider.registeredTypeIdentifiers
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    if let data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                        results.add(.file(url), rank: 0, at: index)
                    }
                    group.leave()
                }
            }
            if let movie = types.first(where: { UTType($0)?.conforms(to: .movie) == true }) {
                // Videos can be huge: take a file rather than loading them into memory.
                group.enter()
                _ = provider.loadFileRepresentation(forTypeIdentifier: movie) { url, _ in
                    if let url {
                        let copy = FileManager.default.temporaryDirectory
                            .appendingPathComponent("\(UUID().uuidString).\(url.pathExtension)")
                        if (try? FileManager.default.copyItem(at: url, to: copy)) != nil {
                            results.add(.temporary(copy), rank: 1, at: index)
                        }
                    }
                    group.leave()
                }
            }
            if let image = types.first(where: { UTType($0)?.conforms(to: .image) == true }) {
                group.enter()
                _ = provider.loadDataRepresentation(forTypeIdentifier: image) { data, _ in
                    if let data { results.add(.data(data), rank: 3, at: index) }
                    group.leave()
                }
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                group.enter()
                _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.url.identifier) { data, _ in
                    if let url = data.flatMap({ URL(dataRepresentation: $0, relativeTo: nil) }), !url.isFileURL {
                        // A block, or a Pinterest picture address, leads to the original copy, so it beats the picture that came with the drag.
                        let original = ArenaClient.blockID(from: url) != nil || url.host()?.lowercased() == "i.pinimg.com"
                        results.add(.web(url), rank: original ? 2 : 4, at: index)
                    }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            MainActor.assumeIsolated {
                var items = results.candidates
                var expected = providers.count
                let isLocalFile = items.joined().contains {
                    if case .file(let url) = $0.source { FileManager.default.fileExists(atPath: url.path) } else { false }
                }
                // A drag out of the are.na page is one item, however many forms it
                // arrives in. What the page reported about it is the last resort.
                if !isLocalFile, let page = SiteBrowser.takeDraggedItem() {
                    // For some sites the page knows a larger copy than the drag carries.
                    let first = page.preferred ? -100 : 5
                    items = [Array(items.joined()) + page.forms.enumerated().map { (first + $0.offset, $0.element) }]
                    expected = 1
                }
                let sources = items.compactMap { forms -> MediaSource? in
                    forms.isEmpty ? nil : .anyOf(forms.sorted { $0.rank < $1.rank }.map(\.source))
                }
                add(sources, expected: expected, store: store,
                    dragTypes: providers.map(\.registeredTypeIdentifiers), then: completion)
            }
        }
    }

    /// Copies images into the library off the main thread.
    /// `pending` is a frame already on a board (ImportProgress) that shows how the import goes.
    static func add(_ sources: [MediaSource], expected: Int? = nil, store: LibraryStore,
                    dragTypes: [[String]] = [], pending: UUID? = nil,
                    then completion: @escaping @MainActor ([AssetRef]) -> Void) {
        let assets = store.assets
        let expected = expected ?? sources.count
        let arena = ArenaSession.shared.client
        let report: ImportReport? = pending.map { id in { stage in Task { @MainActor in ImportProgress.shared.update(id, stage) } } }
        Task {
            defer { if let pending { ImportProgress.shared.finish(pending) } }
            let (imported, problems) = await Task.detached(priority: .userInitiated) {
                var refs: [(asset: AssetRef, info: AssetInfo?)] = []
                var problems: [String] = []
                for source in sources {
                    do { refs.append(try await resolve(source, assets: assets, arena: arena, report: report)) }
                    catch { problems.append("\(describe(source)): \(error.localizedDescription)") }
                }
                return (refs, problems)
            }.value
            // Long enough to read the size it was stored at.
            if pending != nil, !imported.isEmpty { try? await Task.sleep(for: .milliseconds(700)) }
            // Credits go in first, so the step that places the files includes them.
            store.navigate { library in
                for entry in imported { if let info = entry.info { library.setInfo(info, for: entry.asset.fileName) } }
            }
            let refs = imported.map(\.asset)
            let failed = expected - refs.count
            if failed > 0 {
                let what = failed == 1 ? String(localized: "One item") : String(localized: "\(String(failed)) items")
                store.warning = String(localized: "\(what) couldn't be imported. Use an image, or a MOV, MP4 or M4V video.")
                    + " " + String(localized: "Details are in import-log.txt in the Frames library folder.")
                record(problems, dragTypes: dragTypes, in: assets.directory.deletingLastPathComponent())
            }
            if !refs.isEmpty { completion(refs) }
        }
    }

    private nonisolated static func resolve(_ source: MediaSource, assets: AssetStore, arena: ArenaClient,
                                            report: ImportReport? = nil) async throws -> (asset: AssetRef, info: AssetInfo?) {
        switch source {
        case .file(let url):
            return (try await store(url, in: assets, report: report), nil)
        case .temporary(let url):
            defer { try? FileManager.default.removeItem(at: url) }
            return (try await store(url, in: assets, report: report), nil)
        case .web(let url) where Pinterest.isPin(url):
            // A pin's own page, such as a video pin dragged with no picture: its video, through yt-dlp.
            return try await resolve(.onlineVideo(url), assets: assets, arena: arena, report: report)
        case .web(let url):
            let found = try await arena.mediaFile(for: url, progress: report.map { report in { report(.downloading($0, $1)) } })
            defer { try? FileManager.default.removeItem(at: found.file) }
            // It can be downloaded again, so a preview is enough to keep.
            return (try await store(found.file, in: assets, previewOnly: found.info.original != nil, report: report), found.info)
        case .data(let data):
            report?(.storing(Int64(data.count), video: false, compressing: assets.compressesImages()))
            let ref = try assets.importImage(data: data)
            report?(.stored(storedSize(ref, in: assets)))
            return (ref, nil)
        case .onlineVideo(let page):
            report?(.fetchingVideo)
            let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: work) }
            let file = try await VideoDownload.download(page, into: work)
            return (try await store(file, in: assets, report: report), AssetInfo(source: page))
        case .credited(let inner, var info):
            let result = try await resolve(inner, assets: assets, arena: arena, report: report)
            info.original = info.original ?? result.info?.original
            return (result.asset, info)
        case .anyOf(let forms):
            var last: Error = AssetError.notAnImage
            for form in forms {
                do {
                    let result = try await resolve(form, assets: assets, arena: arena, report: report)
                    // A picture that arrived beside a web address still came from there.
                    let page = forms.lazy.compactMap { if case .web(let url) = $0 { url } else { nil } }.first
                    return (result.asset, result.info ?? page.map { AssetInfo(source: $0) })
                } catch {
                    NSLog("[Frames import] %@ failed: %@", describe(form), "\(error)")
                    last = error
                }
            }
            throw last
        }
    }

    /// Copies a file into the library, telling `report` how it goes.
    private nonisolated static func store(_ file: URL, in assets: AssetStore, previewOnly: Bool = false,
                                          report: ImportReport?) async throws -> AssetRef {
        let video = UTType(filenameExtension: file.pathExtension)?.conforms(to: .movie) == true
        let size = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        report?(.storing(size, video: video, compressing: !video && assets.compressesImages()))
        let ref = try await assets.importMedia(at: file, previewOnly: previewOnly)
        report?(.stored(storedSize(ref, in: assets)))
        return ref
    }

    private nonisolated static func storedSize(_ ref: AssetRef, in assets: AssetStore) -> Int64 {
        Int64((try? assets.url(for: ref).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    private nonisolated static func describe(_ source: MediaSource) -> String {
        switch source {
        case .file(let url): "file \(url.lastPathComponent)"
        case .temporary: "temporary file"
        case .web(let url): "address \(url.absoluteString)"
        case .onlineVideo(let url): "online video \(url.absoluteString)"
        case .data(let data): "image data (\(data.count) bytes)"
        case .anyOf(let forms): forms.map(describe).joined(separator: " | ")
        case .credited(let inner, _): describe(inner)
        }
    }

    /// Notes what a failed import contained, to make problems diagnosable. Stays on this Mac.
    private static func record(_ problems: [String], dragTypes: [[String]], in folder: URL) {
        let entry = "\(Date())\n  drag types: \(dragTypes)\n  tried: \(problems)\n"
        let file = folder.appendingPathComponent("import-log.txt")
        let previous = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try? String((previous + entry).suffix(20_000)).write(to: file, atomically: true, encoding: .utf8)
    }

    static func fromPasteboard() -> [MediaSource] {
        let pasteboard = NSPasteboard.general
        let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                          options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty { return urls.map { .file($0) } }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pasteboard.data(forType: type) { return [.data(data)] }
        }
        return []
    }

    static func chooseFiles(multiple: Bool = true) -> [MediaSource] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie]
        panel.allowsMultipleSelection = multiple
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.urls.map { .file($0) } : []
    }

    private final class Results: @unchecked Sendable {
        typealias Form = (rank: Int, source: MediaSource)
        private let lock = NSLock()
        private var slots: [[Form]]
        init(count: Int) { slots = Array(repeating: [], count: count) }
        func add(_ source: MediaSource, rank: Int, at index: Int) { lock.withLock { slots[index].append((rank, source)) } }
        var candidates: [[Form]] { lock.withLock { slots } }
    }
}
