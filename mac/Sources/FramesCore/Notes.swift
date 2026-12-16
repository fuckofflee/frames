import Foundation

/// A page of writing kept with a project. The text is Markdown; its first line is its title,
/// as in Bear, so there is no separate title field to fill in.
public struct Note: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var text: String
    public var created: Date
    public var modified: Date
    /// Pinned notes stay at the top of the list.
    public var pinned: Bool?

    public init(id: UUID = UUID(), text: String = "", created: Date = Date()) {
        self.id = id
        self.text = text
        self.created = created
        self.modified = created
    }

    /// The first line with words in it, without its Markdown marks.
    public var title: String {
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let plain = NoteMarkup.plain(String(line))
            if !plain.isEmpty { return plain }
        }
        return ""
    }

    /// The words after the title, for the list.
    public var preview: String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true).map { NoteMarkup.plain(String($0)) }
            .filter { !$0.isEmpty }
        if !lines.isEmpty { lines.removeFirst() }
        return lines.prefix(3).joined(separator: " ")
    }

    public var tags: [String] { NoteMarkup.tags(in: text) }

    /// Elements, sections and notes this note points to.
    public var links: [NoteLink] { NoteMarkup.links(in: text).map(\.link) }

    /// Stored files of the pictures shown in the note.
    public var assetNames: [String] { NoteMarkup.images(in: text).map(\.fileName) }
}

/// Where a link in a note leads: a section, something in one (a picture, a text, a group,
/// a storyboard frame, a colour), or another note.
public enum NoteLink: Hashable, Sendable {
    case section(UUID)
    /// `element` is a canvas item, a group, a storyboard frame or a palette colour.
    case element(section: UUID, element: UUID)
    case note(UUID)

    public static let scheme = "frames"

    public var url: URL {
        switch self {
        case .section(let s): URL(string: "\(Self.scheme)://section/\(s.uuidString)")!
        case .element(let s, let e): URL(string: "\(Self.scheme)://element/\(s.uuidString)/\(e.uuidString)")!
        case .note(let n): URL(string: "\(Self.scheme)://note/\(n.uuidString)")!
        }
    }

    public init?(url: URL) {
        guard url.scheme == Self.scheme, let host = url.host else { return nil }
        let ids = url.pathComponents.filter { $0 != "/" }.compactMap(UUID.init(uuidString:))
        switch (host, ids.count) {
        case ("section", 1): self = .section(ids[0])
        case ("element", 2): self = .element(section: ids[0], element: ids[1])
        case ("note", 1): self = .note(ids[0])
        default: return nil
        }
    }

    public var sectionID: UUID? {
        switch self {
        case .section(let s), .element(let s, _): s
        case .note: nil
        }
    }
}

/// The small amount of Markdown reading notes need, kept apart from the editor so it can be tested.
public enum NoteMarkup {
    public struct FoundLink: Equatable, Sendable {
        /// The whole `[text](url)`.
        public var range: NSRange
        public var text: String
        public var link: NoteLink
    }

    private static let linkPattern = try! NSRegularExpression(
        pattern: #"\[([^\]\n]+)\]\((frames://[^)\s]+)\)"#)
    /// A picture from the library shown in a note: `![caption](frames-asset:<file> "<width>x<height>")`.
    private static let imagePattern = try! NSRegularExpression(
        pattern: #"!\[([^\]\n]*)\]\(frames-asset:([A-Za-z0-9][A-Za-z0-9._-]*)(?: "(\d+)x(\d+)")?\)"#)
    public static let imageScheme = "frames-asset"

    public struct FoundImage: Equatable, Sendable {
        /// The whole `![caption](frames-asset:…)`.
        public var range: NSRange
        public var caption: String
        public var fileName: String
        public var pixelWidth: Int?
        public var pixelHeight: Int?
    }

    /// Pictures from the library written as `![caption](frames-asset:<file>)`.
    public static func images(in text: String) -> [FoundImage] {
        guard text.contains(imageScheme) else { return [] }
        let ns = text as NSString
        return imagePattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            func group(_ i: Int) -> String? { match.range(at: i).location == NSNotFound ? nil : ns.substring(with: match.range(at: i)) }
            return FoundImage(range: match.range, caption: group(1) ?? "", fileName: group(2) ?? "",
                              pixelWidth: group(3).flatMap(Int.init), pixelHeight: group(4).flatMap(Int.init))
        }
    }

    /// How a picture is written in a note.
    public static func image(_ asset: AssetRef, caption: String) -> String {
        let words = caption.replacingOccurrences(of: "]", with: "").replacingOccurrences(of: "\n", with: " ")
        return "![\(words)](\(imageScheme):\(asset.fileName) \"\(asset.pixelWidth)x\(asset.pixelHeight)\")"
    }

    private static let tagPattern = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_#/&])#([\p{L}_][\p{L}\p{N}_/-]*)"#)

    /// Links to Frames itself written as `[words](frames://…)`.
    public static func links(in text: String) -> [FoundLink] {
        let ns = text as NSString
        return linkPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard let url = URL(string: ns.substring(with: match.range(at: 2))), let link = NoteLink(url: url) else { return nil }
            return FoundLink(range: match.range, text: ns.substring(with: match.range(at: 1)), link: link)
        }
    }

    /// `#tags`, as in Bear: a hash followed by a word, not a heading's "# ".
    public static func tags(in text: String) -> [String] {
        let ns = text as NSString
        var seen: Set<String> = []
        var result: [String] = []
        for match in tagPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: CharacterSet(charactersIn: "/-"))
            guard !tag.isEmpty, !isColour(tag), seen.insert(tag.lowercased()).inserted else { continue }
            result.append(tag)
        }
        return result
    }

    public static func tagRanges(in text: String) -> [NSRange] {
        let ns = text as NSString
        return tagPattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .filter { !isColour(ns.substring(with: $0.range(at: 1))) }.map(\.range)
    }

    /// "#FFAA00" is a colour, not a tag.
    static func isColour(_ word: String) -> Bool {
        (word.count == 3 || word.count == 6) && word.allSatisfy(\.isHexDigit)
    }

    /// A line without its block marks (heading, list, quote, checkbox) and inline marks.
    public static func plain(_ line: String) -> String {
        var s = line.trimmingCharacters(in: .whitespaces)
        for prefix in ["- [ ] ", "- [x] ", "- [X] ", "###### ", "##### ", "#### ", "### ", "## ", "# ", "> ", "- ", "* ", "+ "]
        where s.hasPrefix(prefix) {
            s.removeFirst(prefix.count)
            break
        }
        if s == "---" || s == "```" { return "" }
        var out = imagePattern.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "$1")
        out = linkPattern.stringByReplacingMatches(in: out, range: NSRange(location: 0, length: (out as NSString).length), withTemplate: "$1")
        for mark in ["**", "__", "~~", "==", "`"] { out = out.replacingOccurrences(of: mark, with: "") }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Writes ids in links again after they changed, as when a project is copied.
    public static func renaming(_ text: String, _ ids: [UUID: UUID]) -> String {
        guard !ids.isEmpty, text.contains("\(NoteLink.scheme)://") else { return text }
        var out = text
        for (old, new) in ids { out = out.replacingOccurrences(of: old.uuidString, with: new.uuidString) }
        return out
    }
}

/// What a link points at, described for the reader.
public struct NoteLinkTarget: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case section, image, video, text, swatch, drawing, font, group, frame, colour, note }
    public var kind: Kind
    public var title: String
    /// The section it is in, for anything but a note.
    public var sectionName: String?
    public var asset: AssetRef?
}

extension Project {
    /// Notes newest first, pinned ones on top.
    public var sortedNotes: [Note] {
        (notes ?? []).sorted { a, b in
            if (a.pinned ?? false) != (b.pinned ?? false) { return a.pinned ?? false }
            return a.modified > b.modified
        }
    }

    @discardableResult
    public mutating func addNote(text: String = "") -> UUID {
        let note = Note(text: text)
        notes = (notes ?? []) + [note]
        return note.id
    }

    public mutating func updateNote(_ id: UUID, _ change: (inout Note) -> Void) {
        guard var all = notes, let i = all.firstIndex(where: { $0.id == id }) else { return }
        let before = all[i]
        change(&all[i])
        if all[i].text != before.text { all[i].modified = Date() }
        notes = all
    }

    public mutating func deleteNote(_ id: UUID) {
        notes?.removeAll { $0.id == id }
        if notes?.isEmpty == true { notes = nil }
    }

    /// The note whose title is `title`, ignoring case, for `[[wiki links]]`.
    public func note(titled title: String) -> Note? {
        let wanted = title.trimmingCharacters(in: .whitespaces).lowercased()
        return (notes ?? []).first { $0.title.lowercased() == wanted }
    }

    /// Notes with a link to this element, group or section.
    public func notes(linkingTo id: UUID) -> [Note] {
        sortedNotes.filter { note in
            note.links.contains { link in
                switch link {
                case .section(let s): s == id
                case .element(let s, let e): e == id || s == id
                case .note(let n): n == id
                }
            }
        }
    }

    /// Describes where a link leads, or nil when that is gone.
    public func target(of link: NoteLink) -> NoteLinkTarget? {
        switch link {
        case .note(let id):
            guard let note = notes?.first(where: { $0.id == id }) else { return nil }
            return NoteLinkTarget(kind: .note, title: note.title)
        case .section(let id):
            guard let section = sections.first(where: { $0.id == id }) else { return nil }
            return NoteLinkTarget(kind: .section, title: section.name, sectionName: section.name)
        case .element(let sid, let eid):
            guard let section = sections.first(where: { $0.id == sid }) else { return nil }
            switch section.content {
            case .moodboard(let board):
                if let item = board.items.first(where: { $0.id == eid }) {
                    let (kind, title): (NoteLinkTarget.Kind, String) = switch item.content {
                    case .image(let a): (a.isVideo ? .video : .image, item.note)
                    case .text(let s, _): (.text, BoardText.plain(s))
                    case .swatch(let hex): (.swatch, hex)
                    case .drawing: (.drawing, item.note)
                    case .font(let f): (.font, f.title)
                    }
                    return NoteLinkTarget(kind: kind, title: title, sectionName: section.name, asset: item.asset)
                }
                if board.items.contains(where: { $0.groupID == eid }) {
                    let name = board.groupStyles?.first { $0.id == eid }?.name ?? ""
                    let first = board.items.first { $0.groupID == eid && $0.asset != nil }?.asset
                    return NoteLinkTarget(kind: .group, title: name, sectionName: section.name, asset: first)
                }
            case .storyboard(let board):
                if let i = board.frames.firstIndex(where: { $0.id == eid }) {
                    let frame = board.frames[i]
                    return NoteLinkTarget(kind: .frame, title: frame.note.isEmpty ? "\(i + 1)" : frame.note,
                                          sectionName: section.name, asset: frame.asset)
                }
            case .palette(let palette):
                for category in palette.categories {
                    if let colour = category.colors.first(where: { $0.id == eid }) {
                        return NoteLinkTarget(kind: .colour, title: colour.name ?? colour.hex, sectionName: section.name)
                    }
                }
            }
            return nil
        }
    }

    /// Gives notes new identities and points their links at the renewed ids.
    /// Returns every old id with its new one, notes included.
    @discardableResult
    mutating func renewNotes(_ ids: [UUID: UUID]) -> [UUID: UUID] {
        guard var all = notes else { return ids }
        var map = ids
        for i in all.indices {
            let new = UUID()
            map[all[i].id] = new
            all[i].id = new
        }
        for i in all.indices { all[i].text = NoteMarkup.renaming(all[i].text, map) }
        notes = all
        return map
    }
}
