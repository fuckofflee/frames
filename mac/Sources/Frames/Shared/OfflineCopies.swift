import Foundation
import FramesCore

/// Swaps an online video for a copy on this Mac, everywhere it is used, when it
/// can't be played online or when asked to.
@MainActor
enum OfflineCopies {
    private static var running: Set<String> = []

    static func canKeep(_ asset: AssetRef, store: LibraryStore) -> Bool {
        !asset.isVideo && store.library.info(for: asset).video != nil
    }

    static func keep(_ asset: AssetRef, store: LibraryStore, because unavailable: Bool = false) {
        guard canKeep(asset, store: store), let video = store.library.info(for: asset).video,
              !running.contains(asset.fileName) else { return }
        running.insert(asset.fileName)
        store.announce(unavailable ? String(localized: "This video can't be played online here, so a copy is being downloaded…")
                                   : String(localized: "Downloading a copy of the video…"))
        let assets = store.assets
        Task {
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("frames-download-\(UUID().uuidString)")
            defer {
                try? FileManager.default.removeItem(at: work)
                running.remove(asset.fileName)
            }
            do {
                let file = try await VideoDownload.download(video, into: work)
                let copy = try await assets.importVideo(at: file)
                store.edit { $0.replaceAsset(named: asset.fileName, with: copy) }
                store.announce(String(localized: "The video is now kept on this Mac"))
            } catch {
                store.warning = error.localizedDescription
            }
        }
    }
}
