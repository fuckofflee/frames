import AppKit
import Quartz
import FramesCore

/// Quick Look for the pictures and videos on a board: Space shows the selected ones in the
/// system's preview window, the way Finder does, and Space again closes it.
///
/// The preview window asks the responder chain who supplies its items, so `Peek` puts itself
/// in the chain of the window that opened it, just after the window.
@MainActor
final class Peek: NSResponder {
    static let shared = Peek()

    private var items: [Item] = []
    private weak var host: NSWindow?

    final class Item: NSObject, QLPreviewItem {
        let previewItemURL: URL?
        let previewItemTitle: String?
        let fileName: String

        init(url: URL, title: String?, fileName: String) {
            previewItemURL = url
            previewItemTitle = title
            self.fileName = fileName
        }
    }

    static var isOpen: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
    }

    private func items(for assets: [AssetRef], store: LibraryStore) -> [Item] {
        assets.compactMap { asset in
            let url = store.assets.url(for: asset)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let title = store.library.info(for: asset).title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallback = asset.isVideo ? String(localized: "Video") : String(localized: "Picture")
            return Item(url: url, title: title?.isEmpty == false ? title : fallback, fileName: asset.fileName)
        }
    }

    /// Opens the preview on these pictures, or closes it if it is already open. False when there is nothing to show.
    @discardableResult
    func toggle(_ assets: [AssetRef], store: LibraryStore, in window: NSWindow? = NSApp.keyWindow) -> Bool {
        if Self.isOpen {
            close()
            return true
        }
        return show(assets, store: store, in: window)
    }

    @discardableResult
    func show(_ assets: [AssetRef], store: LibraryStore, at index: Int = 0, in window: NSWindow? = NSApp.keyWindow) -> Bool {
        let list = items(for: assets, store: store)
        guard !list.isEmpty else { return false }
        items = list
        attach(to: window)
        let panel = QLPreviewPanel.shared()!
        if panel.dataSource === self {
            panel.reloadData()
        } else {
            panel.updateController()
        }
        panel.currentPreviewItemIndex = min(max(index, 0), list.count - 1)
        panel.makeKeyAndOrderFront(nil)
        return true
    }

    /// While the preview is open, it follows the selection on the board. A selection with no pictures leaves it as it is.
    func follow(_ assets: [AssetRef], store: LibraryStore) {
        guard Self.isOpen, QLPreviewPanel.shared().dataSource === self else { return }
        let list = items(for: assets, store: store)
        guard !list.isEmpty, list.map(\.fileName) != items.map(\.fileName) else { return }
        items = list
        let panel = QLPreviewPanel.shared()!
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
    }

    func close() {
        guard QLPreviewPanel.sharedPreviewPanelExists() else { return }
        QLPreviewPanel.shared().orderOut(nil)
    }

    private func attach(to window: NSWindow?) {
        guard let window, host !== window else { return }
        detach()
        nextResponder = window.nextResponder
        window.nextResponder = self
        host = window
    }

    private func detach() {
        guard let host else { return }
        if host.nextResponder === self { host.nextResponder = nextResponder }
        nextResponder = nil
        self.host = nil
    }

    // MARK: Responder chain

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { !items.isEmpty }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
}

extension Peek: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { items.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        items.indices.contains(index) ? items[index] : nil
    }
}
