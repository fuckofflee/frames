import AppKit

/// A text element on a board can hold a little Markdown, so text pasted with its look keeps it:
/// headings, bold, italic, struck-through and code words, links, lists and quotes.
/// Away from editing the marks are not shown, only the look they give.
public enum BoardText {
    public struct Style: Equatable, Sendable {
        public var bold = false, italic = false, strike = false, code = false, link = false
        /// Where a link leads: a web address, or `frames://…` for something in the project.
        public var url: String?
        /// Size relative to the element's own: larger for headings.
        public var scale: CGFloat = 1
    }

    private static let marks = try! NSRegularExpression(
        pattern: #"\*\*\S|__\S|~~\S|`[^`\n]+`|\[[^\]\n]+\]\((?:https?|frames)://|^#{1,3} |^\s*[-*+] |^\s*\d+[.)] |^> |(^|[^\w*])\*[^\s*]"#,
        options: [.anchorsMatchLines])

    /// Whether the text uses any of the marks this understands.
    public static func hasMarks(_ text: String) -> Bool {
        marks.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    private static let inline = try! NSRegularExpression(pattern:
        #"\*\*(?=\S)(.+?)(?<=\S)\*\*|__(?=\S)(.+?)(?<=\S)__|~~(?=\S)(.+?)(?<=\S)~~|`([^`\n]+)`|\[([^\]\n]+)\]\(((?:https?|frames)://[^)\s]+)\)|(?<![*\w])\*(?=[^\s*])([^*\n]+?)(?<=\S)\*(?![*\w])|(?<![_\w])_(?=[^\s_])([^_\n]+?)(?<=\S)_(?![_\w])"#)

    /// The words as they are shown, each piece with its look. Lines are kept apart by "\n".
    public static func runs(_ text: String) -> [(String, Style)] {
        var out: [(String, Style)] = []
        let lines = text.components(separatedBy: "\n")
        for (index, raw) in lines.enumerated() {
            var line = raw
            var style = Style()
            var lead = ""
            if let heading = line.range(of: #"^#{1,3} "#, options: .regularExpression) {
                let level = line[heading].count - 1
                style.bold = true
                style.scale = [1.6, 1.3, 1.15][level - 1]
                line.removeSubrange(heading)
            } else if let quote = line.range(of: #"^> ?"#, options: .regularExpression) {
                style.italic = true
                line.removeSubrange(quote)
            } else if let item = line.range(of: #"^\s*[-*+] (\[[ xX]\] )?"#, options: .regularExpression) {
                let mark = String(line[item])
                let indent = String(mark.prefix { $0 == " " || $0 == "\t" })
                lead = indent + (mark.contains("[ ]") ? "☐ " : mark.lowercased().contains("[x]") ? "☑ " : "• ")
                line.removeSubrange(item)
            }
            if !lead.isEmpty { out.append((lead, Style())) }
            parse(line, style, into: &out)
            if index < lines.count - 1 { out.append(("\n", Style())) }
        }
        return out
    }

    private static func parse(_ text: String, _ outer: Style, into out: inout [(String, Style)]) {
        let ns = text as NSString
        var cursor = 0
        for match in inline.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if match.range.location > cursor {
                out.append((ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)), outer))
            }
            var style = outer
            func group(_ i: Int) -> String? {
                let r = match.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            if let inner = group(1) ?? group(2) { style.bold = true; parse(inner, style, into: &out) }
            else if let inner = group(3) { style.strike = true; parse(inner, style, into: &out) }
            else if let inner = group(4) { style.code = true; out.append((inner, style)) }
            else if let inner = group(5) { style.link = true; style.url = group(6); parse(inner, style, into: &out) }
            else if let inner = group(7) ?? group(8) { style.italic = true; parse(inner, style, into: &out) }
            cursor = NSMaxRange(match.range)
        }
        if cursor < ns.length { out.append((ns.substring(from: cursor), outer)) }
    }

    /// The font a piece is drawn in, from the element's typeface, weight, slant and size.
    public static func font(_ style: Style, family: String?, bold: Bool, italic: Bool, size: CGFloat) -> NSFont {
        let points = size * style.scale
        if style.code { return NSFont.monospacedSystemFont(ofSize: points * 0.92, weight: bold || style.bold ? .bold : .regular) }
        return CanvasItem.font(family: family, bold: bold || style.bold, italic: italic || style.italic, size: points)
    }

    /// The text drawn, for measuring.
    public static func attributed(_ text: String, family: String?, bold: Bool, italic: Bool, size: CGFloat) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (piece, style) in runs(text) {
            var attributes: [NSAttributedString.Key: Any] = [.font: font(style, family: family, bold: bold, italic: italic, size: size)]
            if style.strike { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if style.link { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if let url = style.url { attributes[linkKey] = url }
            result.append(NSAttributedString(string: piece, attributes: attributes))
        }
        return result
    }

    // MARK: Links

    /// Marks the words of a link with where it leads, so a click can follow it.
    public static let linkKey = NSAttributedString.Key("FramesBoardLink")

    private static let linkPattern = try! NSRegularExpression(pattern: #"\[([^\]\n]+)\]\(((?:https?|frames)://[^)\s]+)\)"#)

    /// The words as they are read, without any marks.
    public static func plain(_ text: String) -> String {
        hasMarks(text) ? runs(text).map(\.0).joined() : text
    }

    /// The link written around a place in the text, `[words](address)`, with the range of the whole of it.
    public static func link(around range: NSRange, in text: String) -> (whole: NSRange, words: String, url: String)? {
        let ns = text as NSString
        for match in linkPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let whole = match.range
            let touches = range.length == 0
                ? NSLocationInRange(range.location, whole) && range.location > whole.location
                : NSIntersectionRange(whole, range).length > 0
            if touches { return (whole, ns.substring(with: match.range(at: 1)), ns.substring(with: match.range(at: 2))) }
        }
        return nil
    }

    /// Turns the chosen words into a link to `url`. Links they touch are replaced by the new one.
    public static func linking(_ text: String, range: NSRange, to url: String) -> (text: String, range: NSRange) {
        let ns = text as NSString
        var range = NSIntersectionRange(range, NSRange(location: 0, length: ns.length))
        var words = ns.substring(with: range)
        // Words already linked are linked again, without their old marks.
        if let old = link(around: range, in: text) {
            let start = min(range.location, old.whole.location), end = max(NSMaxRange(range), NSMaxRange(old.whole))
            let before = ns.substring(with: NSRange(location: start, length: old.whole.location - start))
            let after = ns.substring(with: NSRange(location: NSMaxRange(old.whole), length: end - NSMaxRange(old.whole)))
            words = before + old.words + after
            range = NSRange(location: start, length: end - start)
        }
        // Spaces at either end stay outside the link.
        let lead = words.prefix { $0 == " " }.count, trail = words.reversed().prefix { $0 == " " }.count
        guard words.count > lead + trail else { return (text, range) }
        let core = String(words.dropFirst(lead).dropLast(trail))
            .replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
            .replacingOccurrences(of: "\n", with: " ")
        let written = String(repeating: " ", count: lead) + "[\(core)](\(url))" + String(repeating: " ", count: trail)
        return (ns.replacingCharacters(in: range, with: written), NSRange(location: range.location, length: (written as NSString).length))
    }

    /// Takes away the link around a place in the text, keeping its words.
    public static func unlinking(_ text: String, around range: NSRange) -> String {
        guard let found = link(around: range, in: text) else { return text }
        return (text as NSString).replacingCharacters(in: found.whole, with: found.words)
    }

    /// Takes away every link whose address mentions `id`, keeping the words: for something deleted.
    public static func unlinking(_ text: String, to id: UUID) -> String {
        guard text.contains(id.uuidString) else { return text }
        var out = text
        while let match = linkPattern.matches(in: out, range: NSRange(location: 0, length: (out as NSString).length))
            .first(where: { (out as NSString).substring(with: $0.range(at: 2)).contains(id.uuidString) }) {
            out = (out as NSString).replacingCharacters(in: match.range, with: (out as NSString).substring(with: match.range(at: 1)))
        }
        return out
    }

    /// The address of the link under a point of text laid out `width` wide from its top left corner.
    public static func link(at point: CGPoint, in shown: NSAttributedString, width: CGFloat) -> String? {
        guard shown.length > 0 else { return nil }
        let storage = NSTextStorage(attributedString: shown)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: max(width, 1), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let glyph = layout.glyphIndex(for: point, in: container)
        let box = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).insetBy(dx: -2, dy: -2)
        guard box.contains(point) else { return nil }
        let index = layout.characterIndexForGlyph(at: glyph)
        guard index < storage.length else { return nil }
        return storage.attribute(linkKey, at: index, effectiveRange: nil) as? String
    }
}

extension Moodboard {
    /// Leaves the words of links to `id` in every text, without the link: for something taken away.
    public mutating func removeTextLinks(to id: UUID) {
        for i in items.indices {
            if case .text(let t, let size) = items[i].content, t.contains(id.uuidString) {
                items[i].content = .text(BoardText.unlinking(t, to: id), size)
            }
        }
    }
}
