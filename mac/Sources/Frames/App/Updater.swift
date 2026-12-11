import AppKit
import Observation
import FramesCore

/// Looks for a newer Frames on GitHub and, if you agree, replaces this app with it and opens it again.
/// Only the program is replaced. Projects and pictures live in their own folder and are not touched.
@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    /// Whether to look for a newer version when Frames starts. On unless switched off in Settings.
    static let automaticKey = "checksForUpdates"
    private static let lastCheckKey = "lastUpdateCheck"
    private static let availableKey = "availableUpdate"
    @ObservationIgnored private var working = false

    /// The newer version the last check found, so the Settings button can show a dot until it is installed.
    /// Kept between launches: choosing “Later” leaves the dot on.
    private(set) var available: AppVersion? {
        didSet { UserDefaults.standard.set(available?.description, forKey: Self.availableKey) }
    }

    private init() {
        let remembered = UserDefaults.standard.string(forKey: Self.availableKey).flatMap(AppVersion.init)
        // Once that version is installed it is no longer new.
        available = remembered.flatMap { $0 > Self.currentVersion ? $0 : nil }
    }

    static var currentVersion: AppVersion {
        AppVersion(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") ?? AppVersion("0")!
    }

    /// A quiet look a little after start, at most once a day.
    func checkAtLaunch() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: Self.automaticKey) as? Bool ?? true,
              Date().timeIntervalSince1970 - defaults.double(forKey: Self.lastCheckKey) > 24 * 3600 else { return }
        Task {
            try? await Task.sleep(for: .seconds(6))
            await check(manual: false)
        }
    }

    /// `manual` is a check you asked for: it also answers when there is nothing new or it didn't work.
    func check(manual: Bool) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            var request = URLRequest(url: UpdateFeed.latest, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateProblem.unreadable }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)
            let found = try UpdateFeed.newerRelease(in: data, than: Self.currentVersion)
            available = found?.version
            guard let update = found else {
                if manual { inform(String(localized: "Frames is up to date."), String(localized: "You have version \(Self.currentVersion.description).")) }
                return
            }
            guard offer(update) else { return }
            try await install(update)
        } catch {
            if manual { inform(String(localized: "The update could not be installed."), error.localizedDescription) }
        }
    }

    // MARK: Asking

    private func inform(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }

    private func offer(_ update: AvailableUpdate) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Frames \(update.version.description) is available")
        let kept = String(localized: "Your projects and files are kept.")
        alert.informativeText = update.notes.isEmpty ? kept : String(localized: "What’s new:") + "\n" + update.notes + "\n\n" + kept
        alert.addButton(withTitle: String(localized: "Install and Restart"))
        alert.addButton(withTitle: String(localized: "Later"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: Installing

    private enum UpdateProblem: LocalizedError {
        case unreadable, notWritable, wrongApp, notSigned, couldNotUnpack
        var errorDescription: String? {
            switch self {
            case .unreadable: String(localized: "GitHub did not answer as expected.")
            case .notWritable: String(localized: "Frames can’t replace itself where it is. Move it to the Applications folder, then try again.")
            case .wrongApp: String(localized: "The download is not the Frames app.")
            case .notSigned: String(localized: "The download did not pass the check on its contents.")
            case .couldNotUnpack: String(localized: "The download could not be opened.")
            }
        }
    }

    private func install(_ update: AvailableUpdate) async throws {
        let target = Bundle.main.bundleURL
        guard target.pathExtension == "app", FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            throw UpdateProblem.notWritable
        }
        let progress = ProgressWindow(String(localized: "Downloading Frames \(update.version.description)…"))
        progress.show()
        defer { progress.close() }

        let (zip, response) = try await URLSession.shared.download(from: update.downloadURL)
        defer { try? FileManager.default.removeItem(at: zip) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateProblem.unreadable }

        let staging = UpdateInstaller.stagingFolder(besides: target)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        var finished = false
        defer { if !finished { try? FileManager.default.removeItem(at: staging) } }
        guard try await Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, staging.path]) == 0 else { throw UpdateProblem.couldNotUnpack }

        let fresh = staging.appendingPathComponent("Frames.app")
        let info = NSDictionary(contentsOf: fresh.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              let number = (info?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init),
              number == update.version, number > Self.currentVersion else { throw UpdateProblem.wrongApp }
        guard try await Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", fresh.path]) == 0 else { throw UpdateProblem.notSigned }

        // A small script waits for this app to quit, swaps the two and opens the new one.
        let script = staging.appendingPathComponent("swap.sh")
        try UpdateInstaller.swapScript.write(to: script, atomically: true, encoding: .utf8)
        let swap = Process()
        swap.executableURL = URL(fileURLWithPath: "/bin/bash")
        swap.arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier), fresh.path, target.path,
                          staging.appendingPathComponent("Frames-old.app").path, "open"]
        swap.standardOutput = FileHandle.nullDevice
        swap.standardError = FileHandle.nullDevice
        try swap.run()
        finished = true
        progress.close()
        NSApp.terminate(nil)
    }

    private static func run(_ tool: String, _ arguments: [String]) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }
}

/// A small window that says something is downloading.
@MainActor
private final class ProgressWindow {
    private let panel: NSPanel

    init(_ message: String) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 90), styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "Frames"
        let label = NSTextField(labelWithString: message)
        let bar = NSProgressIndicator()
        bar.style = .bar
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        let stack = NSStackView(views: [label, bar])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        bar.widthAnchor.constraint(equalToConstant: 280).isActive = true
        panel.contentView = stack
    }

    func show() {
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() { panel.orderOut(nil) }
}
