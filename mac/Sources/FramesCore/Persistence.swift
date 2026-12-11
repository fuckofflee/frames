import Foundation
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

public struct LoadResult {
    public var library: Library
    /// Set when the stored library could not be read.
    public var warning: String?
}

/// Reads and writes `library.json`.
public struct LibraryRepository {
    public let root: URL
    public var fileURL: URL { root.appendingPathComponent("library.json") }

    public init(root: URL) { self.root = root }

    /// `FRAMES_DATA_DIR` overrides the location, for testing.
    public static var defaultRoot: URL {
        if let path = ProcessInfo.processInfo.environment["FRAMES_DATA_DIR"] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Frames", isDirectory: true)
    }

    public func load() -> LoadResult {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return LoadResult(library: Library())
        }
        do {
            let library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: fileURL))
            guard library.version <= Library.currentVersion else { throw CocoaError(.fileReadUnknown) }
            return LoadResult(library: library)
        } catch {
            // Keep the unreadable file so nothing is lost when we next save.
            let backup = root.appendingPathComponent("library-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: fileURL, to: backup)
            return LoadResult(
                library: Library(),
                warning: String(localized: "Your library could not be read. A copy was saved as \(backup.lastPathComponent) in \(root.path)."))
        }
    }

    public var snapshotFolder: URL { root.appendingPathComponent("Backups", isDirectory: true) }
    static let snapshotsKept = 14

    /// Dated copies of the library, newest first.
    public func snapshots() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: snapshotFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Once a day, keeps the library as it was before that day's first change.
    public func snapshot(on date: Date = Date()) {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        let target = snapshotFolder.appendingPathComponent("library-\(format.string(from: date)).json")
        let manager = FileManager.default
        guard manager.fileExists(atPath: fileURL.path), !manager.fileExists(atPath: target.path) else { return }
        try? manager.createDirectory(at: snapshotFolder, withIntermediateDirectories: true)
        try? manager.copyItem(at: fileURL, to: target)
        for old in snapshots().dropFirst(Self.snapshotsKept) { try? manager.removeItem(at: old) }
    }

    public func read(_ snapshot: URL) -> Library? {
        (try? Data(contentsOf: snapshot)).flatMap { try? JSONDecoder().decode(Library.self, from: $0) }
    }

    /// Files that a retained snapshot still needs.
    public var snapshotAssetNames: Set<String> {
        snapshots().reduce(into: []) { $0.formUnion(read($1)?.referencedAssetNames ?? []) }
    }

    /// Points the automatic backups at converted files.
    func renameAssetsInSnapshots(_ renamed: [String: String]) {
        for url in snapshots() {
            guard let old = read(url), let new = Library.renamingAssets(in: old, renamed), new != old,
                  let data = try? JSONEncoder().encode(new) else { continue }
            try? data.write(to: url, options: .atomic)
        }
    }

    public func save(_ library: Library) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        snapshot()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(library).write(to: fileURL, options: .atomic)
    }
}

public enum AssetError: Error { case notAnImage, unplayableVideo, unplayableAudio }

/// Owns the copies of imported images. Originals are stored untouched, unless
/// `compressesImages` says to convert them to JPEG XL.
public struct AssetStore: Sendable {
    public let directory: URL
    /// Asked at each import, so a change in Settings applies at once.
    public let compressesImages: @Sendable () -> Bool
    /// Whether a picture that can be downloaded again is kept as a preview only.
    public let keepsPreviews: @Sendable () -> Bool

    public init(root: URL, compressesImages: @escaping @Sendable () -> Bool = { false },
                keepsPreviews: @escaping @Sendable () -> Bool = { false }) {
        directory = root.appendingPathComponent("Assets", isDirectory: true)
        self.compressesImages = compressesImages
        self.keepsPreviews = keepsPreviews
    }

    public func url(for asset: AssetRef) -> URL { directory.appendingPathComponent(asset.fileName) }

    /// `previewOnly`: the picture can be downloaded again, so a smaller copy may be kept.
    /// Whether a picture moves (an animated GIF, PNG or WebP). Those are kept as they are:
    /// JPEG XL would keep only their first frame.
    public static func isAnimated(_ source: CGImageSource) -> Bool { CGImageSourceGetCount(source) > 1 }

    public func importImage(at source: URL, previewOnly: Bool = false) throws -> AssetRef {
        let animated = CGImageSourceCreateWithURL(source as CFURL, nil).map(Self.isAnimated) ?? false
        if compressesImages(), !animated {
            return try importImage(data: Data(contentsOf: source), previewOnly: previewOnly)
        }
        guard let image = CGImageSourceCreateWithURL(source as CFURL, nil) else { throw AssetError.notAnImage }
        let ref = try describe(image)
        try prepareDirectory()
        try FileManager.default.copyItem(at: source, to: url(for: ref))
        return ref
    }

    public func importImage(data original: Data, previewOnly: Bool = false) throws -> AssetRef {
        guard let image = CGImageSourceCreateWithData(original as CFData, nil) else { throw AssetError.notAnImage }
        // The size recorded is always the full picture's, even when a preview is stored.
        var ref = try describe(image)
        var data = original
        if compressesImages(), !Self.isAnimated(image),
           let small = ImageCompressor.compress(original, maxSide: previewOnly && keepsPreviews() ? ImageCompressor.previewSide : nil) {
            data = small
            ref.fileName = (ref.fileName as NSString).deletingPathExtension + "." + ImageCompressor.fileExtension
        }
        try prepareDirectory()
        try data.write(to: url(for: ref), options: .atomic)
        return ref
    }

    /// The long side of the stored file, which is smaller than the picture's for a preview.
    public func storedLongSide(of asset: AssetRef) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url(for: asset) as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return max(width, height)
    }

    /// Replaces a stored full picture with a preview, once its original is known to be
    /// downloadable. Returns the bytes saved.
    public func replaceWithPreview(_ asset: AssetRef) -> Int? {
        let file = url(for: asset)
        guard max(asset.pixelWidth, asset.pixelHeight) > ImageCompressor.previewSide,
              let data = try? Data(contentsOf: file),
              let source = CGImageSourceCreateWithData(data as CFData, nil), !Self.isAnimated(source),
              let small = ImageCompressor.compress(data, maxSide: ImageCompressor.previewSide),
              (try? small.write(to: file, options: .atomic)) != nil else { return nil }
        return data.count - small.count
    }

    /// Imports a still image or a video, judged by the file's type.
    public func importMedia(at source: URL, previewOnly: Bool = false) async throws -> AssetRef {
        if UTType(filenameExtension: source.pathExtension)?.conforms(to: .movie) == true {
            return try await importVideo(at: source)
        }
        return try importImage(at: source, previewOnly: previewOnly)
    }

    public func importVideo(at source: URL) async throws -> AssetRef {
        let video = AVURLAsset(url: source)
        guard try await video.load(.isPlayable),
              let track = try await video.loadTracks(withMediaType: .video).first
        else { throw AssetError.unplayableVideo }
        let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
        // Phone footage is often stored sideways with a rotation to apply.
        let shown = CGRect(origin: .zero, size: natural).applying(transform)
        let seconds = try await video.load(.duration).seconds
        guard shown.width >= 1, shown.height >= 1 else { throw AssetError.unplayableVideo }
        let ref = AssetRef(fileName: "\(UUID().uuidString).\(source.pathExtension.lowercased())",
                           pixelWidth: Int(shown.width.rounded()), pixelHeight: Int(shown.height.rounded()),
                           duration: seconds.isFinite ? seconds : 0)
        try prepareDirectory()
        try FileManager.default.copyItem(at: source, to: url(for: ref))
        return ref
    }

    public func importSoundtrack(at source: URL) async throws -> Soundtrack {
        guard UTType(filenameExtension: source.pathExtension)?.conforms(to: .audio) == true,
              try await AVURLAsset(url: source).load(.isPlayable) else { throw AssetError.unplayableAudio }
        let name = "\(UUID().uuidString).\(source.pathExtension.lowercased())"
        try prepareDirectory()
        try FileManager.default.copyItem(at: source, to: directory.appendingPathComponent(name))
        return Soundtrack(fileName: name, title: source.deletingPathExtension().lastPathComponent)
    }

    /// A plain white picture for a frame that is going to be sketched.
    public func blankFrame(aspect: FrameAspect) throws -> AssetRef {
        let size = VideoExporter.size(for: aspect, longSide: 1600)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw AssetError.notAnImage }
        context.setFillColor(CGColor(gray: 0.97, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw AssetError.notAnImage }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw AssetError.notAnImage }
        return try importImage(data: data as Data)
    }

    /// Converts a stored picture to JPEG XL beside the original, which is kept.
    /// Returns the new file name and the bytes saved, or nil when it is left as is.
    public func compressStoredImage(named name: String) -> (name: String, saved: Int)? {
        let file = directory.appendingPathComponent(name)
        guard UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true,
              let data = try? Data(contentsOf: file),
              let small = ImageCompressor.compress(data) else { return nil }
        let newName = file.deletingPathExtension().lastPathComponent + "." + ImageCompressor.fileExtension
        guard newName != name,
              (try? small.write(to: directory.appendingPathComponent(newName), options: .atomic)) != nil
        else { return nil }
        return (newName, data.count - small.count)
    }

    /// Deletes files that no project refers to.
    public func prune(keeping names: Set<String>) {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for file in files where !names.contains(file) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(file))
        }
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func describe(_ source: CGImageSource) throws -> AssetRef {
        guard let type = CGImageSourceGetType(source) as String?,
              let utType = UTType(type), utType.conforms(to: .image),
              CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = props[kCGImagePropertyPixelWidth] as? Int,
              var height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { throw AssetError.notAnImage }
        // EXIF orientations 5...8 are rotated a quarter turn.
        if let orientation = props[kCGImagePropertyOrientation] as? Int, orientation >= 5 {
            swap(&width, &height)
        }
        let ext = type == ImageCompressor.jxlIdentifier ? ImageCompressor.fileExtension : utType.preferredFilenameExtension ?? "img"
        return AssetRef(fileName: "\(UUID().uuidString).\(ext)", pixelWidth: width, pixelHeight: height)
    }
}

/// Decodes downsampled copies so large originals never sit fully in memory.
public final class ThumbnailCache: @unchecked Sendable {
    private let cache = NSCache<NSString, CGImage>()
    private let store: AssetStore
    /// Full pictures for assets stored as previews.
    public let originals: OriginalCache?

    public init(store: AssetStore, originals: OriginalCache? = nil, byteLimit: Int = 400_000_000) {
        self.store = store
        self.originals = originals
        cache.totalCostLimit = byteLimit
    }

    /// Forgets decoded copies of one file, once a better source for it has arrived.
    public func forget(_ name: String) {
        for bucket in [320, 640, 1280, 2560, 4096] { cache.removeObject(forKey: "\(name)@\(bucket)" as NSString) }
    }

    /// Rounds up to a few fixed sizes so window resizing doesn't re-decode constantly.
    public static func bucket(for pixels: CGFloat) -> Int {
        [320, 640, 1280, 2560].first { CGFloat($0) >= pixels } ?? 4096
    }

    public func cached(_ asset: AssetRef, bucket: Int) -> CGImage? {
        cache.object(forKey: "\(asset.fileName)@\(bucket)" as NSString)
    }

    public func image(_ asset: AssetRef, bucket: Int) -> CGImage? {
        if let hit = cached(asset, bucket: bucket) { return hit }
        if asset.isVideo {
            guard let image = poster(asset, bucket: bucket) else { return nil }
            remember(image, asset, bucket)
            return image
        }
        let (file, final) = stillSource(asset, bucket: bucket)
        guard let image = still(file, bucket: bucket) else { return nil }
        // A preview standing in while the full picture downloads isn't kept for this size.
        if final { remember(image, asset, bucket) }
        return image
    }

    private func remember(_ image: CGImage, _ asset: AssetRef, _ bucket: Int) {
        cache.setObject(image, forKey: "\(asset.fileName)@\(bucket)" as NSString,
                        cost: image.bytesPerRow * image.height)
    }

    /// The stored file, or the full picture when the stored file is a preview too small
    /// for `bucket`. `final` is false while the full picture is being fetched.
    private func stillSource(_ asset: AssetRef, bucket: Int) -> (URL, final: Bool) {
        let stored = store.url(for: asset)
        let full = max(asset.pixelWidth, asset.pixelHeight)
        guard let originals, originals.address(of: asset.fileName) != nil,
              let side = store.storedLongSide(of: asset), side < full, bucket > side
        else { return (stored, true) }
        if let original = originals.cachedFile(for: asset.fileName) { return (original, true) }
        originals.fetch(asset.fileName)
        return (stored, false)
    }

    /// A representative frame of a video. Blocks, so call off the main thread.
    private func poster(_ asset: AssetRef, bucket: Int) -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: store.url(for: asset)))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: bucket, height: bucket)
        // Slightly in, as many clips open on black.
        let time = CMTime(seconds: min((asset.duration ?? 0) / 10, 1), preferredTimescale: 600)
        let done = DispatchSemaphore(value: 0)
        let result = Box()
        generator.generateCGImageAsynchronously(for: time) { image, _, _ in
            result.image = image
            done.signal()
        }
        done.wait()
        return result.image
    }

    private final class Box: @unchecked Sendable { var image: CGImage? }

    private func still(_ file: URL, bucket: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(
            file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: bucket,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
