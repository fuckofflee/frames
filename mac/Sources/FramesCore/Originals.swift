import Foundation
import ImageIO

/// Full pictures fetched again from where they came from, for pictures whose
/// library copy is only a preview. A cache: anything here can be downloaded again,
/// so the least recently used files are deleted past a size limit.
public final class OriginalCache: @unchecked Sendable {
    /// Posted on the main thread with the asset file name as `object` once a full picture is ready.
    public static let didArrive = Notification.Name("FramesOriginalDidArrive")

    public let directory: URL
    private let lock = NSLock()
    private var addresses: [String: URL] = [:]
    private var fetching: Set<String> = []
    /// Addresses that failed this session, so a dead link isn't retried on every redraw.
    private var failed: Set<String> = []
    let download: @Sendable (URL) async throws -> URL

    public init(root: URL, download: @escaping @Sendable (URL) async throws -> URL = { try await ArenaClient.fetchMedia($0) }) {
        directory = root.appendingPathComponent("Originals", isDirectory: true)
        self.download = download
    }

    /// Where each asset's full picture can be downloaded from, keyed by file name.
    public func update(_ addresses: [String: URL]) {
        lock.withLock { self.addresses = addresses }
    }

    public func address(of name: String) -> URL? {
        lock.withLock { addresses[name] }
    }

    func file(for name: String) -> URL { directory.appendingPathComponent(name + ".original") }

    /// The downloaded full picture, if it is here.
    public func cachedFile(for name: String) -> URL? {
        let url = file(for: name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        // Marks it as recently used.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return url
    }

    /// Starts downloading a full picture unless it is here, under way, or known to fail.
    public func fetch(_ name: String) {
        let address: URL? = lock.withLock {
            guard let address = addresses[name], !fetching.contains(name), !failed.contains(name) else { return nil }
            fetching.insert(name)
            return address
        }
        guard let address else { return }
        Task.detached(priority: .utility) { [self] in
            var ok = false
            do { try store(try await download(address), as: name); ok = true } catch {}
            lock.withLock {
                fetching.remove(name)
                if !ok { failed.insert(name) }
            }
            if ok {
                await MainActor.run { NotificationCenter.default.post(name: Self.didArrive, object: name) }
            }
        }
    }

    /// Keeps a downloaded file once ImageIO can read it.
    @discardableResult
    func store(_ downloaded: URL, as name: String) throws -> URL {
        defer { try? FileManager.default.removeItem(at: downloaded) }
        guard let source = CGImageSourceCreateWithURL(downloaded as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else { throw AssetError.notAnImage }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = file(for: name)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: downloaded, to: target)
        return target
    }

    /// Deletes the least recently used files until the folder fits in `limit` bytes.
    public func trim(to limit: Int = 1_000_000_000) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? [])
            .compactMap { url -> (url: URL, date: Date, size: Int)? in
                guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
                return (url, values.contentModificationDate ?? .distantPast, values.fileSize ?? 0)
            }
            .sorted { $0.date > $1.date }
        var total = 0
        for file in files {
            total += file.size
            if total > limit { try? FileManager.default.removeItem(at: file.url) }
        }
    }
}
