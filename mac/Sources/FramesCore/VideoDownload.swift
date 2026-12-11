import Foundation
import AVFoundation

/// Keeps a copy of an online video on this Mac, for when it can't be played
/// online. yt-dlp fetches it, and the copy is re-encoded in HEVC: at most
/// 1080p, small, and with no loss you can see.
///
/// Nothing needs installing. On first use Frames downloads yt-dlp, and Deno
/// (which yt-dlp needs for YouTube) unless a JavaScript runtime is already
/// there, into its own folder, and keeps yt-dlp up to date. When ffmpeg with
/// x265 is installed it makes the smallest files; otherwise the Mac's own
/// encoder is used.
public enum VideoDownload {
    public enum Problem: LocalizedError {
        case toolsUnavailable(String)
        case failed(String)

        public var errorDescription: String? {
            switch self {
            case .toolsUnavailable(let detail):
                String(localized: "The tools for keeping videos couldn't be downloaded. Check your connection and try again.") + " " + detail
            case .failed(let detail):
                String(localized: "The video couldn't be downloaded. \(detail)")
            }
        }
    }

    // MARK: Tools

    /// Frames' own copies of yt-dlp and Deno.
    public static var toolsFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Frames Tools", isDirectory: true)
    }

    /// Where command-line tools are usually installed. Apps don't get the shell's PATH.
    static var searchPaths: [String] {
        let path = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        return [toolsFolder.path, "/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", NSHomeDirectory() + "/.local/bin"] + path
    }

    static func installed(_ name: String) -> URL? {
        searchPaths.lazy.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static let ytdlpRelease = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos")!
    private static var denoRelease: URL {
        #if arch(arm64)
        URL(string: "https://github.com/denoland/deno/releases/latest/download/deno-aarch64-apple-darwin.zip")!
        #else
        URL(string: "https://github.com/denoland/deno/releases/latest/download/deno-x86_64-apple-darwin.zip")!
        #endif
    }

    /// Frames' own yt-dlp, downloaded the first time and brought up to date
    /// when a week old: YouTube refuses old versions.
    static func ytdlp() async throws -> URL {
        let own = toolsFolder.appendingPathComponent("yt-dlp")
        if FileManager.default.isExecutableFile(atPath: own.path) {
            let modified = (try? own.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(modified) > 7 * 24 * 3600 {
                try? await run(own, ["-U"], in: toolsFolder)
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: own.path)
            }
            return own
        }
        do {
            try await fetch(ytdlpRelease, to: own)
            return own
        } catch {
            // A copy installed some other way, such as Homebrew, will do.
            if let other = installed("yt-dlp") { return other }
            throw Problem.toolsUnavailable(error.localizedDescription)
        }
    }

    /// A JavaScript runtime for yt-dlp: one already installed, or Frames' own Deno.
    static func javaScriptRuntime() async -> (name: String, url: URL)? {
        if let deno = installed("deno") { return ("deno", deno) }
        if let node = installed("node") { return ("node", node) }
        let own = toolsFolder.appendingPathComponent("deno")
        do {
            let zip = toolsFolder.appendingPathComponent("deno.zip")
            try await fetch(denoRelease, to: zip, executable: false)
            defer { try? FileManager.default.removeItem(at: zip) }
            try await run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", zip.path, toolsFolder.path], in: toolsFolder)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: own.path)
            return ("deno", own)
        } catch {
            return nil
        }
    }

    private static func fetch(_ remote: URL, to local: URL, executable: Bool = true) async throws {
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        let (file, response) = try await URLSession.shared.download(from: remote)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: file)
            throw Problem.toolsUnavailable("HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        try? FileManager.default.removeItem(at: local)
        try FileManager.default.moveItem(at: file, to: local)
        if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: local.path) }
    }

    // MARK: Downloading

    /// Downloads the video at a page address into `work` and returns the HEVC copy.
    public static func download(_ page: URL, into work: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let ytdlp = try await ytdlp()
        var common = ["--no-playlist", "--no-progress", "--quiet", "--no-warnings"]
        if let runtime = await javaScriptRuntime() { common += ["--js-runtimes", "\(runtime.name):\(runtime.url.path)"] }

        // H.264 picture and AAC sound, as separate files the Mac can read without ffmpeg.
        func fetch(_ format: String, as name: String) async throws {
            do {
                try await run(ytdlp, common + ["-f", format, "-o", work.appendingPathComponent(name + ".%(ext)s").path,
                                               page.absoluteString], in: work)
            } catch Problem.failed(let detail) {
                // A refusal usually means YouTube changed something: a newer yt-dlp often copes.
                try? await run(ytdlp, ["-U"], in: work)
                do {
                    try await run(ytdlp, common + ["-f", format, "-o", work.appendingPathComponent(name + ".%(ext)s").path,
                                                   page.absoluteString], in: work)
                } catch {
                    throw Problem.failed(detail)
                }
            }
        }
        // The real length, since the Mac misreads it in these files (often twice as long).
        common += ["--print-to-file", "%(duration)s", work.appendingPathComponent("duration.txt").path]
        try await fetch("bv*[vcodec^=avc1][height<=1080]/bv*[vcodec^=avc1]/b[ext=mp4]", as: "picture")
        // Pinterest streams its sound apart, as MP4 audio yt-dlp can't name: any sound will do there.
        let pinterest = page.host()?.lowercased().split(separator: ".").contains("pinterest") == true
        try? await fetch(pinterest ? "ba[ext=m4a]/ba[acodec^=mp4a]/ba[ext=mp4]/ba" : "ba[ext=m4a]/ba[acodec^=mp4a]", as: "sound")
        let files = (try? FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)) ?? []
        func file(_ name: String) -> URL? {
            files.first { $0.lastPathComponent.hasPrefix(name + ".") && !["part", "log", "ytdl"].contains($0.pathExtension) }
        }
        let seconds = (try? String(contentsOf: work.appendingPathComponent("duration.txt"), encoding: .utf8))?
            .split(separator: "\n").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }.first
        guard let picture = file("picture") else { throw Problem.failed("") }
        let sound = file("sound")
        let output = work.appendingPathComponent("video.mp4")
        if let ffmpeg = installed("ffmpeg") {
            do {
                try await encodeWithX265(ffmpeg, picture: picture, sound: sound, to: output, in: work)
                return output
            } catch {
                try? FileManager.default.removeItem(at: output)
            }
        }
        try await encodeWithMac(picture: picture, sound: sound, seconds: seconds, to: output)
        return output
    }

    /// The smallest files: x265 at quality 23 looks the same as the source.
    private static func encodeWithX265(_ ffmpeg: URL, picture: URL, sound: URL?, to output: URL, in work: URL) async throws {
        var arguments = ["-y", "-loglevel", "error", "-i", picture.path]
        if let sound { arguments += ["-i", sound.path] }
        arguments += ["-map", "0:v:0"] + (sound == nil ? ["-map", "0:a:0?"] : ["-map", "1:a:0"])
        arguments += ["-c:v", "libx265", "-preset", "slow", "-crf", "23", "-x265-params", "log-level=error",
                      "-pix_fmt", "yuv420p", "-tag:v", "hvc1", "-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart", output.path]
        try await run(ffmpeg, arguments, in: work)
    }

    /// The Mac's own HEVC encoder, putting picture and sound together, at 60%
    /// of the original's bit rate. If that isn't smaller, the original picture
    /// is kept as it is.
    private static func encodeWithMac(picture: URL, sound: URL?, seconds: Double?, to output: URL) async throws {
        let source = AVURLAsset(url: picture)
        guard let track = try await source.loadTracks(withMediaType: .video).first else { throw Problem.failed("") }
        let size = try await track.load(.naturalSize)
        var length = try await source.load(.duration).seconds
        // yt-dlp rounds to whole seconds: one more keeps the last frames without the misread tail.
        if let seconds, seconds > 0, !length.isFinite || seconds + 1 < length { length = seconds + 1 }
        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: length, preferredTimescale: 600))
        let bytes = Double((try? picture.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        let original = length > 0 ? bytes * 8 / length : 4_000_000
        let hevc: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(max(600_000, original * 0.6))],
        ]
        do {
            try await write(picture: picture, sound: sound, range: range, video: hevc, to: output)
            let made = Double((try? output.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? .max)
            let soundBytes = Double(sound.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0)
            if made < bytes + soundBytes { return }
        } catch {}
        try? FileManager.default.removeItem(at: output)
        try await write(picture: picture, sound: sound, range: range, video: nil, to: output)
    }

    /// Writes picture and sound into one MP4, the picture re-encoded with `video`
    /// settings or copied when they are nil. The sound is always copied.
    private static func write(picture: URL, sound: URL?, range: CMTimeRange, video settings: [String: Any]?,
                              to output: URL) async throws {
        let source = AVURLAsset(url: picture)
        guard let track = try await source.loadTracks(withMediaType: .video).first else { throw Problem.failed("") }
        let transform = try await track.load(.preferredTransform)
        let reader = try AVAssetReader(asset: source)
        reader.timeRange = range
        let pixels: [String: Any]? = settings == nil ? nil
            : [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        let pictureOut = AVAssetReaderTrackOutput(track: track, outputSettings: pixels)
        reader.add(pictureOut)

        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let format = try await track.load(.formatDescriptions).first
        let pictureIn = AVAssetWriterInput(mediaType: .video, outputSettings: settings,
                                           sourceFormatHint: settings == nil ? format : nil)
        pictureIn.transform = transform
        pictureIn.expectsMediaDataInRealTime = false
        writer.add(pictureIn)

        var soundReader: AVAssetReader?
        var soundOut: AVAssetReaderTrackOutput?
        var soundIn: AVAssetWriterInput?
        let soundAsset = sound.map { AVURLAsset(url: $0) } ?? source
        if let audio = try await soundAsset.loadTracks(withMediaType: .audio).first {
            let audioReader = try AVAssetReader(asset: soundAsset)
            audioReader.timeRange = range
            let out = AVAssetReaderTrackOutput(track: audio, outputSettings: nil)
            audioReader.add(out)
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil,
                                           sourceFormatHint: try await audio.load(.formatDescriptions).first)
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            (soundReader, soundOut, soundIn) = (audioReader, out, input)
        }

        guard reader.startReading(), soundReader?.startReading() ?? true, writer.startWriting() else {
            throw Problem.failed(writer.error?.localizedDescription ?? reader.error?.localizedDescription ?? "")
        }
        writer.startSession(atSourceTime: range.start)
        async let pictureDone: Void = pump(pictureOut, into: pictureIn, label: "picture")
        if let soundOut, let soundIn { await pump(soundOut, into: soundIn, label: "sound") }
        await pictureDone
        await writer.finishWriting()
        guard writer.status == .completed, reader.status != .failed else {
            throw Problem.failed(writer.error?.localizedDescription ?? reader.error?.localizedDescription ?? "")
        }
    }

    private static func pump(_ output: AVAssetReaderOutput, into input: AVAssetWriterInput, label: String) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            var finished = false
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "frames.download.\(label)")) {
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    guard let sample = output.copyNextSampleBuffer(), input.append(sample) else {
                        finished = true
                        input.markAsFinished()
                        done.resume()
                        return
                    }
                }
            }
        }
    }

    private static func run(_ tool: URL, _ arguments: [String], in work: URL) async throws {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let log = work.appendingPathComponent("\(tool.lastPathComponent)-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        defer {
            try? handle.close()
            try? FileManager.default.removeItem(at: log)
        }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = tool
            process.arguments = arguments
            process.currentDirectoryURL = work
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = searchPaths.joined(separator: ":")
            process.environment = environment
            process.standardOutput = FileHandle.nullDevice
            process.standardError = handle
            process.terminationHandler = { finished in
                if finished.terminationStatus == 0 { done.resume(); return }
                let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
                let last = text.split(separator: "\n").last.map(String.init) ?? ""
                done.resume(throwing: Problem.failed(String(last.prefix(300))))
            }
            do { try process.run() } catch { done.resume(throwing: error) }
        }
    }
}
