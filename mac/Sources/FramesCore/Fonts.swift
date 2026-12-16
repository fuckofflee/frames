import CoreText
import Foundation

public struct FontFile: Equatable, Sendable {
    public var url: URL
    public var postScript: String
    public var family: String
    public var style: String
}

public enum FontCatalog {
    static let extensions: Set<String> = ["ttf", "otf", "ttc", "otc"]

    /// Font files in a folder and the folders inside it, to a sensible limit.
    public static func scan(_ folder: URL, limit: Int = 600) -> [FontFile] {
        guard let walker = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var found: [FontFile] = []
        for case let url as URL in walker where extensions.contains(url.pathExtension.lowercased()) {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            found += faces(in: url)
            if found.count >= limit { break }
        }
        // Names starting with a dot are system-internal fonts.
        var seen: Set<String> = []
        return found.filter { !$0.family.hasPrefix(".") && seen.insert($0.postScript).inserted }
            .sorted { ($0.family, $0.style) < ($1.family, $1.style) }
    }

    /// Every face in one file (a collection holds several).
    public static func faces(in url: URL) -> [FontFile] {
        let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] ?? []
        return descriptors.compactMap { descriptor in
            guard let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String,
                  let family = CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute) as? String else { return nil }
            let style = CTFontDescriptorCopyAttribute(descriptor, kCTFontStyleNameAttribute) as? String ?? ""
            return FontFile(url: url, postScript: name, family: family, style: style)
        }
    }

    /// Makes a font usable in this app only, without installing it.
    @discardableResult
    public static func register(_ url: URL) -> Bool {
        var error: Unmanaged<CFError>?
        if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) { return true }
        // Already registered counts as success.
        let code = error.map { CFErrorGetCode($0.takeRetainedValue()) }
        return code == CFIndex(CTFontManagerError.alreadyRegistered.rawValue)
    }

    public static func specimens(_ files: [FontFile], sample: String? = nil) -> [FontSpecimen] {
        files.map {
            FontSpecimen(postScript: $0.postScript, family: $0.family, style: $0.style, path: $0.url.path,
                         sample: sample ?? "The quick brown fox jumps over the lazy dog")
        }
    }
}

extension CanvasItem {
    /// The height a specimen needs for its sample, at the width of its frame.
    public static func specimenHeight(_ specimen: FontSpecimen, width: CGFloat) -> CGFloat {
        // The sample is shown twice side by side, black on white and white on black,
        // because type looks heavier light on dark: each half is a little under half the width.
        let half = max((width - 6) / 2 - 16, 1)
        let lines = max(1, ceil(CGFloat(specimen.sample.count) * specimen.points * 0.52 / half))
        return 22 + 16 + lines * specimen.points * 1.3
    }
}

extension Moodboard {
    /// Adds font specimens in a tidy grid below what's there, or in lines when line mode is on.
    @discardableResult
    public mutating func addSpecimens(_ specimens: [FontSpecimen], at origin: CGPoint) -> Set<UUID> {
        var added: [CanvasItem] = []
        let width: CGFloat = 520
        var y = origin.y
        for specimen in specimens {
            let height = CanvasItem.specimenHeight(specimen, width: width)
            added.append(CanvasItem(content: .font(specimen), frame: CGRect(x: origin.x, y: y, width: width, height: height)))
            y += height + 24
        }
        items += added
        if lineMode == true { arrangeLines() }
        return Set(added.map(\.id))
    }

    /// Stacks every specimen in a full-width line, in the order of its name.
    public mutating func arrangeLines(gap: CGFloat = 24) {
        let specimens = items.filter { if case .font = $0.content { true } else { false } }
        guard let first = specimens.first else { return }
        let left = specimens.map(\.frame.minX).min() ?? first.frame.minX
        let top = specimens.map(\.frame.minY).min() ?? first.frame.minY
        let width = max(specimens.map(\.frame.width).max() ?? 520, 520)
        var y = top
        for item in specimens.sorted(by: { sortKey($0) < sortKey($1) }) {
            guard case .font(let specimen) = item.content else { continue }
            let height = CanvasItem.specimenHeight(specimen, width: width)
            update(item.id) {
                $0.frame = CGRect(x: left, y: y, width: width, height: height)
                $0.rotation = nil
            }
            y += height + gap
        }
    }

    private func sortKey(_ item: CanvasItem) -> String {
        if case .font(let f) = item.content { return f.title.lowercased() }
        return ""
    }
}
