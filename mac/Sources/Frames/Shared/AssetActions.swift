import AppKit
import SwiftUI
import UniformTypeIdentifiers
import FramesCore

/// Copy Image, Save a Copy… and Open Source Page, for a picture or video on a board.
struct AssetActionsMenu: View {
    let asset: AssetRef
    let store: LibraryStore

    var body: some View {
        if !asset.isVideo {
            Button("Copy Image") { AssetActions.copyImage(asset, store: store) }
        }
        Button("Save a Copy…") { AssetActions.saveCopy(asset, store: store) }
        if let source = store.library.info(for: asset).source, source.scheme == "http" || source.scheme == "https" {
            Button("Open Source Page") { _ = NSWorkspace.shared.open(source) }
        }
    }
}

@MainActor
enum AssetActions {
    /// Puts the picture on the clipboard, at full size, for other apps to paste.
    static func copyImage(_ asset: AssetRef, store: LibraryStore) {
        guard let image = store.thumbnails.image(asset, bucket: 4096) else {
            store.warning = String(localized: "A picture could not be read.")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))])
        store.announce(String(localized: "Picture copied"))
    }

    /// Saves the stored file itself wherever the user chooses, named after the picture's title.
    static func saveCopy(_ asset: AssetRef, store: LibraryStore) {
        let file = store.assets.url(for: asset)
        let title = (store.library.info(for: asset).title ?? "")
            .components(separatedBy: CharacterSet(charactersIn: "/:\\\n\r\t")).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        let fallback = asset.isVideo ? String(localized: "Video") : String(localized: "Picture")
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(title.isEmpty ? fallback : String(title.prefix(80))).\(file.pathExtension)"
        if let type = UTType(filenameExtension: file.pathExtension) { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            try FileManager.default.copyItem(at: file, to: target)
        } catch { store.warning = error.localizedDescription }
    }
}
