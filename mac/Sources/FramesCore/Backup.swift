import Foundation

public enum BackupError: LocalizedError {
    case unreadable, tool

    public var errorDescription: String? {
        switch self {
        case .unreadable: String(localized: "That file isn't a readable Frames project backup.")
        case .tool: String(localized: "The backup file couldn't be written or opened.")
        }
    }
}

/// A whole project with its media in one zip file.
public enum ProjectBackup {
    public static let fileExtension = "framesproject"

    private struct Manifest: Codable {
        var version = 1
        var project: Project
        var info: [String: AssetInfo]
    }

    public static func write(_ project: Project, from library: Library, assets: AssetStore, to destination: URL) throws {
        let work = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: work) }
        let media = work.appendingPathComponent("Assets", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let names = Set(project.fileNames)
        for name in names {
            try FileManager.default.copyItem(at: assets.directory.appendingPathComponent(name),
                                             to: media.appendingPathComponent(name))
        }
        let manifest = Manifest(project: project, info: (library.info ?? [:]).filter { names.contains($0.key) })
        try JSONEncoder().encode(manifest).write(to: work.appendingPathComponent("project.json"))
        let packed = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).partial")
        defer { try? FileManager.default.removeItem(at: packed) }
        try ditto(["-c", "-k", work.path, packed.path])
        // Replace an existing backup only once the new one is complete.
        _ = try FileManager.default.replaceItemAt(destination, withItemAt: packed)
    }

    /// Adds a backed-up project to the library as a new copy. Returns the library change to apply.
    public static func read(_ source: URL, assets: AssetStore) throws -> (project: Project, info: [String: AssetInfo]) {
        let work = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: work) }
        try ditto(["-x", "-k", source.path, work.path])
        guard let data = try? Data(contentsOf: work.appendingPathComponent("project.json")),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              manifest.version == 1, manifest.project.isValid else { throw BackupError.unreadable }
        let names = Set(manifest.project.fileNames)
        // The file may come from anywhere: accept only plain files with plain names.
        let media = work.appendingPathComponent("Assets", isDirectory: true)
        let folder = try? FileManager.default.attributesOfItem(atPath: media.path)
        guard names.isEmpty || folder?[.type] as? FileAttributeType == .typeDirectory else { throw BackupError.unreadable }
        for name in names {
            let file = media.appendingPathComponent(name)
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
            guard !name.contains("/"), !name.hasPrefix("."), attributes?[.type] as? FileAttributeType == .typeRegular
            else { throw BackupError.unreadable }
        }
        try FileManager.default.createDirectory(at: assets.directory, withIntermediateDirectories: true)
        for name in names {
            let target = assets.directory.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.copyItem(at: media.appendingPathComponent(name), to: target)
            }
        }
        var project = manifest.project
        project.renewIdentifiers()
        return (project, manifest.info.filter { names.contains($0.key) })
    }

    private static func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("frames-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func ditto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw BackupError.tool }
    }
}
