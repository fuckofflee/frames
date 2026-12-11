import Foundation
import UniformTypeIdentifiers

// A read-only client for the Are.na v3 API.

public struct ArenaUser: Decodable, Equatable, Sendable {
    public let id: Int
    public let name: String
}

public struct ArenaChannel: Decodable, Identifiable, Equatable, Sendable {
    public struct Counts: Decodable, Equatable, Sendable { public let contents: Int? }
    public let id: Int
    public let slug: String
    public let title: String
    public let counts: Counts?

    public init(id: Int, slug: String, title: String, counts: Counts? = nil) {
        self.id = id
        self.slug = slug
        self.title = title
        self.counts = counts
    }
}

public struct ArenaBlock: Decodable, Identifiable, Equatable, Sendable {
    public struct Version: Decodable, Equatable, Sendable { public let src: URL }
    public struct Image: Decodable, Equatable, Sendable {
        public let src: URL
        public let content_type: String?
        public let small: Version?
    }
    public struct Attachment: Decodable, Equatable, Sendable {
        public let url: URL
        public let content_type: String?
    }
    public struct Content: Decodable, Equatable, Sendable { public let plain: String }
    public struct User: Decodable, Equatable, Sendable { public let name: String }
    /// Where the block was originally found, when Are.na knows.
    public struct Origin: Decodable, Equatable, Sendable { public let url: String? }

    public let id: Int
    public let type: String
    public let title: String?
    public let image: Image?
    public let attachment: Attachment?
    public let content: Content?
    public let user: User?
    public let source: Origin?

    public var page: URL { URL(string: "https://www.are.na/block/\(id)")! }

    /// Credit to keep with an imported copy: the original page if known, else the block.
    public var credit: AssetInfo {
        AssetInfo(source: source?.url.flatMap(URL.init(string:)) ?? page,
                  author: user.map { "\($0.name) on Are.na" }, title: title)
    }

    /// What can be brought into a board.
    public enum Media: Equatable, Sendable {
        case image(URL, mimeType: String)
        case video(URL, mimeType: String)
        case text(String)
    }

    public var media: Media? {
        if type == "Text" { return content.map { .text($0.plain) } }
        if let file = attachment, let mime = file.content_type,
           ["video/mp4", "video/quicktime", "video/x-m4v"].contains(mime) {
            return secure(file.url).map { .video($0, mimeType: mime) }
        }
        // Image blocks, and the preview picture of links, embeds and documents.
        guard let image, let url = secure(image.src) else { return nil }
        return .image(url, mimeType: image.content_type ?? "image/jpeg")
    }

    public var thumbnail: URL? { (image?.small?.src ?? image?.src).flatMap(secure) }

    private func secure(_ url: URL) -> URL? { url.scheme == "https" ? url : nil }
}

/// One entry of a channel: a block, or another channel nested inside it.
public enum ArenaEntry: Decodable, Identifiable, Equatable, Sendable {
    case block(ArenaBlock)
    case channel(ArenaChannel)

    private enum Keys: String, CodingKey { case type }

    public init(from decoder: Decoder) throws {
        let type = try decoder.container(keyedBy: Keys.self).decode(String.self, forKey: .type)
        self = type == "Channel" ? .channel(try ArenaChannel(from: decoder)) : .block(try ArenaBlock(from: decoder))
    }

    public var id: String {
        switch self {
        case .block(let b): "block-\(b.id)"
        case .channel(let c): "channel-\(c.id)"
        }
    }
}

public struct ArenaPage<Item: Decodable & Sendable>: Decodable, Sendable {
    private struct Meta: Decodable { let current_page: Int; let has_more_pages: Bool }
    /// Skips any entry this version doesn't understand instead of failing the page.
    private struct Lossy: Decodable {
        let item: Item?
        init(from decoder: Decoder) { item = try? Item(from: decoder) }
    }
    private enum Keys: String, CodingKey { case data, meta }

    public let items: [Item]
    public let nextPage: Int?

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        items = try values.decode([Lossy].self, forKey: .data).compactMap(\.item)
        let meta = try values.decode(Meta.self, forKey: .meta)
        nextPage = meta.has_more_pages ? meta.current_page + 1 : nil
    }
}

public enum ArenaError: LocalizedError, Equatable {
    case unauthorized, notFound, rateLimited, notMedia, failed(Int)

    public var errorDescription: String? {
        switch self {
        case .unauthorized: String(localized: "Are.na refused access. Check your token in Settings.")
        case .notFound: String(localized: "That channel wasn't found, or it's private.")
        case .rateLimited: String(localized: "Are.na's request limit was reached. Wait a minute and try again.")
        case .notMedia: String(localized: "That link isn't an image or video.")
        case .failed(let code): String(localized: "Are.na returned an error (\(String(code))).")
        }
    }
}

public struct ArenaClient: Sendable {
    /// Without a token only public channels can be read.
    public var token: String?

    public init(token: String? = nil) { self.token = token }

    public func me() async throws -> ArenaUser { try await get("me") }

    public func channels(of userID: Int, page: Int) async throws -> ArenaPage<ArenaChannel> {
        try await get("users/\(userID)/contents", ["type": "Channel", "sort": "updated_at_desc",
                                                   "page": "\(page)", "per": "50"])
    }

    public func contents(of slug: String, page: Int) async throws -> ArenaPage<ArenaEntry> {
        try await get("channels/\(slug)/contents", ["page": "\(page)", "per": "40"])
    }

    /// Accepts a channel link such as https://www.are.na/someone/my-channel, or a bare slug.
    public static func slug(from input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("/") {
            if !text.contains("://") { text = "https://" + text }
            guard let url = URL(string: text), let host = url.host()?.lowercased(),
                  host == "are.na" || host == "www.are.na" else { return nil }
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count >= 2 else { return nil }
            text = parts[parts.count - 1]
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_")
        guard !text.isEmpty, text.lowercased().unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return text.lowercased()
    }

    public func block(_ id: Int) async throws -> ArenaBlock { try await get("blocks/\(id)") }

    /// The block number in an address such as https://www.are.na/block/123.
    public static func blockID(from url: URL) -> Int? {
        guard let host = url.host()?.lowercased(), host == "are.na" || host == "www.are.na" else { return nil }
        let parts = url.pathComponents
        guard let i = parts.lastIndex(of: "block"), parts.indices.contains(i + 1) else { return nil }
        return Int(parts[i + 1])
    }

    /// Downloads an image or video from the web into a temporary file whose
    /// extension matches what the server says it is.
    /// `progress` hears the bytes received so far and the total, -1 when the server doesn't say.
    public static func fetchMedia(_ url: URL, progress: DownloadProgress? = nil) async throws -> URL {
        guard url.scheme == "https" else { throw ArenaError.notMedia }
        let (file, response) = try await URLSession.shared.download(from: url, delegate: progress.map(DownloadWatcher.init))
        defer { try? FileManager.default.removeItem(at: file) }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw ArenaError.failed(code) }
        guard let mime = response.mimeType, let type = UTType(mimeType: mime),
              type.conforms(to: .image) || type.conforms(to: .movie),
              let ext = type.preferredFilenameExtension else { throw ArenaError.notMedia }
        let named = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
        try FileManager.default.moveItem(at: file, to: named)
        return named
    }

    /// Turns a web address into a local media file and its credit. Block pages
    /// are looked up so that the original file is fetched.
    public func mediaFile(for url: URL, progress: DownloadProgress? = nil) async throws -> (file: URL, info: AssetInfo) {
        // A pin's page doesn't carry its picture without running the page, so there is nothing to fetch.
        if Pinterest.isPin(url) { throw ArenaError.notMedia }
        guard let id = Self.blockID(from: url) else {
            var last: Error = ArenaError.notMedia
            for candidate in Pinterest.imageCandidates(for: url) {
                do { return (try await Self.fetchMedia(candidate, progress: progress), AssetInfo(source: url, original: candidate)) } catch { last = error }
            }
            throw last
        }
        let found = try await block(id)
        switch found.media {
        case .image(let file, _), .video(let file, _):
            var credit = found.credit
            credit.original = file
            return (try await Self.fetchMedia(file, progress: progress), credit)
        default: throw ArenaError.notMedia
        }
    }

    public func request(_ path: String, _ query: [String: String] = [:]) -> URLRequest {
        var parts = URLComponents(string: "https://api.are.na/v3/\(path)")!
        if !query.isEmpty { parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: parts.url!)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        let (data, response) = try await URLSession.shared.data(for: request(path, query))
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return try JSONDecoder().decode(T.self, from: data)
        case 401, 403: throw ArenaError.unauthorized
        case 404: throw ArenaError.notFound
        case 429: throw ArenaError.rateLimited
        case let code: throw ArenaError.failed(code)
        }
    }

    /// Fetches a media file. The token is never sent to file hosts.
    public static func download(_ url: URL) async throws -> URL {
        let (file, response) = try await URLSession.shared.download(from: url)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw ArenaError.failed(code) }
        return file
    }
}

/// Hears a download's bytes received and its total (-1 when unknown).
public typealias DownloadProgress = @Sendable (Int64, Int64) -> Void

/// Reports a download's progress, a few times a second at most.
final class DownloadWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: DownloadProgress
    private var observation: NSKeyValueObservation?
    private var last = Date.distantPast
    private let lock = NSLock()

    init(_ report: @escaping DownloadProgress) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let observation = task.observe(\.countOfBytesReceived) { [weak self] task, _ in
            // Only a real file: an error page or a page that isn't media says nothing.
            guard let self, let response = task.response as? HTTPURLResponse, response.statusCode == 200,
                  let mime = response.mimeType, mime.hasPrefix("image/") || mime.hasPrefix("video/") else { return }
            let now = Date()
            let due = self.lock.withLock {
                guard now.timeIntervalSince(self.last) > 0.08 else { return false }
                self.last = now
                return true
            }
            if due { self.report(task.countOfBytesReceived, task.countOfBytesExpectedToReceive) }
        }
        lock.withLock { self.observation = observation }
    }
}
