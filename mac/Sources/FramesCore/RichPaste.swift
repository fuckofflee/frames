import AppKit

/// Text copied with its look, from a web page, Pages, Word, Notes or a mail, turned into what
/// Frames writes: Markdown for a note, or the look of a text element on a board.
public enum RichPaste {
    /// The styled text on a pasteboard, read from RTF or HTML. Nil when it holds plain text only.
    @MainActor
    public static func styledText(on pasteboard: NSPasteboard = .general) -> NSAttributedString? {
        if let data = pasteboard.data(forType: .rtfd), let text = NSAttributedString(rtfd: data, documentAttributes: nil) { return text }
        if let data = pasteboard.data(forType: .rtf), let text = NSAttributedString(rtf: data, documentAttributes: nil) { return text }
        if let data = pasteboard.data(forType: .html),
           let text = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html,
                                                                    .characterEncoding: String.Encoding.utf8.rawValue],
                                              documentAttributes: nil) { return text }
        return nil
    }

    // MARK: Markdown

    /// The text as a note's Markdown: headings, bold, italic, struck-through and code words,
    /// web links and lists. Pictures and colours are left out.
    public static func markdown(from text: NSAttributedString) -> String {
        let ns = text.string as NSString
        let body = bodySize(of: text)
        var lines: [String] = []
        var counters: [Int: Int] = [:]
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byParagraphs, .substringNotRequired]) { _, range, _, _ in
            var content = range
            let paragraph = range.length > 0 ? text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle : nil
            let lists = paragraph?.textLists ?? []
            var prefix = ""
            if let list = lists.last {
                // The list's own marker ("\t•\t", "\t1.\t") is part of the text: drop it and write ours.
                let raw = ns.substring(with: range)
                if let marker = raw.range(of: #"^\t?[^\t\n]{0,8}\t"#, options: .regularExpression) {
                    let length = (String(raw[marker]) as NSString).length
                    content = NSRange(location: range.location + length, length: range.length - length)
                }
                let depth = lists.count - 1
                counters = counters.filter { $0.key <= depth }
                let ordered = list.markerFormat.rawValue.contains("decimal")
                let number = (counters[depth] ?? 0) + 1
                counters[depth] = number
                prefix = String(repeating: "    ", count: depth) + (ordered ? "\(number). " : "- ")
            } else {
                counters = [:]
            }
            let words = ns.substring(with: content).trimmingCharacters(in: .whitespaces)
            if words.isEmpty || words == "\u{FFFC}" { lines.append(""); return }
            if prefix.isEmpty, let level = headingLevel(text, content, body: body) {
                lines.append(String(repeating: "#", count: level) + " " + inline(text, content, bold: false))
            } else {
                lines.append(prefix + inline(text, content, bold: true))
            }
        }
        var out = lines.joined(separator: "\n")
        while out.contains("\n\n\n") { out = out.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The size most of the text is written at.
    public static func bodySize(of text: NSAttributedString) -> CGFloat {
        var counts: [CGFloat: Int] = [:]
        let ns = text.string as NSString
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let font = value as? NSFont else { return }
            let letters = ns.substring(with: range).filter { !$0.isWhitespace }.count
            counts[font.pointSize.rounded(), default: 0] += letters
        }
        return counts.max { $0.value < $1.value }?.key ?? 12
    }

    /// A paragraph written clearly larger than the body is a heading: 1, 2 or 3 by how much larger.
    private static func headingLevel(_ text: NSAttributedString, _ range: NSRange, body: CGFloat) -> Int? {
        guard range.length > 0, range.length < 200 else { return nil }
        var smallest = CGFloat.greatestFiniteMagnitude
        let ns = text.string as NSString
        text.enumerateAttribute(.font, in: range) { value, sub, _ in
            guard let font = value as? NSFont, !ns.substring(with: sub).trimmingCharacters(in: .whitespaces).isEmpty else { return }
            smallest = min(smallest, font.pointSize)
        }
        guard smallest < .greatestFiniteMagnitude else { return nil }
        let ratio = smallest / max(body, 1)
        if ratio >= 1.7 { return 1 }
        if ratio >= 1.35 { return 2 }
        if ratio >= 1.15 { return 3 }
        return nil
    }

    private struct Marks: Equatable {
        var bold = false, italic = false, strike = false, code = false
        var link: String?
    }

    /// One line's words with their marks. Spaces stay outside the marks, so "**word** next" never
    /// becomes "**word **next".
    private static func inline(_ text: NSAttributedString, _ range: NSRange, bold allowBold: Bool) -> String {
        let ns = text.string as NSString
        var runs: [(String, Marks)] = []
        text.enumerateAttributes(in: range) { attributes, sub, _ in
            let piece = ns.substring(with: sub)
                .replacingOccurrences(of: "\u{FFFC}", with: "")
                .replacingOccurrences(of: "\u{00A0}", with: " ")
                .replacingOccurrences(of: "\u{2028}", with: " ")
                .replacingOccurrences(of: "\t", with: " ")
            guard !piece.isEmpty else { return }
            var marks = Marks()
            if let font = attributes[.font] as? NSFont {
                let traits = font.fontDescriptor.symbolicTraits
                marks.code = traits.contains(.monoSpace)
                marks.bold = allowBold && !marks.code && traits.contains(.bold)
                marks.italic = !marks.code && traits.contains(.italic)
            }
            if let style = attributes[.strikethroughStyle] as? Int, style != 0 { marks.strike = true }
            let url = (attributes[.link] as? URL) ?? (attributes[.link] as? String).flatMap(URL.init(string:))
            if let url, ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { marks.link = url.absoluteString }
            if let last = runs.last, last.1 == marks { runs[runs.count - 1].0 += piece } else { runs.append((piece, marks)) }
        }
        var out = ""
        for (piece, marks) in runs {
            let lead = String(piece.prefix { $0 == " " })
            let rest = piece.dropFirst(lead.count)
            let trail = String(rest.reversed().prefix { $0 == " " })
            var core = String(rest.dropLast(trail.count))
            guard !core.isEmpty else { out += piece; continue }
            if marks.code { core = "`\(core.replacingOccurrences(of: "`", with: "'"))`" } else {
                if marks.strike { core = "~~\(core)~~" }
                if marks.italic { core = "*\(core)*" }
                if marks.bold { core = "**\(core)**" }
            }
            if let link = marks.link { core = "[\(core.replacingOccurrences(of: "]", with: ""))](\(link))" }
            out += lead + core + trail
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    // MARK: A board's text

    /// How the first words of styled text look, for a text element on a board.
    public struct Look: Equatable, Sendable {
        public var font: String?
        public var points: Double?
        public var bold = false
        public var italic = false
        /// "#RRGGBB"; nil for black, white and greys, which follow the theme.
        public var color: String?
    }

    public static func look(of text: NSAttributedString) -> Look {
        var look = Look()
        let ns = text.string as NSString
        var found = false
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, stop in
            guard !ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            if let font = attributes[.font] as? NSFont {
                let family = font.familyName ?? ""
                look.font = family.isEmpty || family.hasPrefix(".") ? nil : family
                look.points = Double(font.pointSize)
                let traits = font.fontDescriptor.symbolicTraits
                look.bold = traits.contains(.bold)
                look.italic = traits.contains(.italic)
            }
            if let colour = (attributes[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB),
               colour.saturationComponent > 0.12, colour.alphaComponent > 0.5 {
                look.color = String(format: "#%02X%02X%02X", Int((colour.redComponent * 255).rounded()),
                                    Int((colour.greenComponent * 255).rounded()), Int((colour.blueComponent * 255).rounded()))
            }
            found = true
            stop.pointee = true
        }
        return found ? look : Look()
    }
}
