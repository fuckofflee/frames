import AppKit
import FramesCore

/// Turns a note's Markdown into styled text and back.
@MainActor
enum NoteStyler {
    static let baseSize: CGFloat = 15

    static var baseParagraph: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.22
        style.paragraphSpacing = 5
        return style
    }

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: baseSize), .foregroundColor: NSColor.labelColor, .paragraphStyle: baseParagraph]
    }

    // MARK: Markdown in and out

    /// Marks a picture shown in a note; its value is the Markdown it is written as.
    static let imageKey = NSAttributedString.Key("FramesNoteImage")
    /// Width pictures are shown at, at most.
    static let imageWidth: CGFloat = 420

    /// A picture from the library as one character of the note.
    static func imageText(_ found: NoteMarkup.FoundImage, markdown: String,
                          thumbnail: (AssetRef) -> NSImage?) -> NSAttributedString {
        let w = found.pixelWidth ?? 4, h = found.pixelHeight ?? 3
        let asset = AssetRef(fileName: found.fileName, pixelWidth: w, pixelHeight: h)
        let attachment = NSTextAttachment()
        let width = min(imageWidth, CGFloat(max(w, 1)))
        let size = NSSize(width: width, height: width * CGFloat(h) / CGFloat(max(w, 1)))
        if let image = thumbnail(asset) {
            image.size = size
            attachment.image = image
        } else {
            let blank = NSImage(size: size)
            blank.lockFocus()
            NSColor.quaternaryLabelColor.setFill()
            NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: 6, yRadius: 6).fill()
            blank.unlockFocus()
            attachment.image = blank
        }
        attachment.bounds = NSRect(origin: .zero, size: size)
        var attributes = baseAttributes
        attributes[.attachment] = attachment
        attributes[imageKey] = markdown
        if !found.caption.isEmpty { attributes[.toolTip] = found.caption }
        return NSAttributedString(string: "\u{FFFC}", attributes: attributes)
    }

    /// The note as text to edit: Frames links become their words, carrying the link, and
    /// pictures are shown.
    static func attributed(_ markdown: String, thumbnail: (AssetRef) -> NSImage? = { _ in nil }) -> NSAttributedString {
        let ns = markdown as NSString
        let result = NSMutableAttributedString()
        var cursor = 0
        for found in NoteMarkup.images(in: markdown) {
            result.append(linked(ns.substring(with: NSRange(location: cursor, length: found.range.location - cursor))))
            result.append(imageText(found, markdown: ns.substring(with: found.range), thumbnail: thumbnail))
            cursor = NSMaxRange(found.range)
        }
        result.append(linked(ns.substring(from: cursor)))
        return result
    }

    private static func linked(_ markdown: String) -> NSAttributedString {
        let ns = markdown as NSString
        let result = NSMutableAttributedString()
        var cursor = 0
        for found in NoteMarkup.links(in: markdown) {
            result.append(NSAttributedString(string: ns.substring(with: NSRange(location: cursor, length: found.range.location - cursor)),
                                             attributes: baseAttributes))
            var attributes = baseAttributes
            attributes[.link] = found.link.url
            result.append(NSAttributedString(string: found.text, attributes: attributes))
            cursor = NSMaxRange(found.range)
        }
        result.append(NSAttributedString(string: ns.substring(from: cursor), attributes: baseAttributes))
        return result
    }

    /// The edited text written back as Markdown.
    static func markdown(from text: NSAttributedString) -> String {
        var out = ""
        text.enumerateAttribute(imageKey, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let image = value as? String {
                out += String(repeating: image, count: range.length)
            } else {
                out += linkMarkdown(from: text.attributedSubstring(from: range))
            }
        }
        return out
    }

    private static func linkMarkdown(from text: NSAttributedString) -> String {
        let ns = text.string as NSString
        var out = ""
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: ns.length)) { value, range, _ in
            let piece = ns.substring(with: range)
            guard let url = value as? URL, NoteLink(url: url) != nil else { out += piece; return }
            // A link can't hold a line break: each line keeps its own.
            let lines = piece.components(separatedBy: "\n")
            out += lines.map { line in
                let words = line.replacingOccurrences(of: "]", with: "")
                return words.trimmingCharacters(in: .whitespaces).isEmpty ? line : "[\(words)](\(url.absoluteString))"
            }.joined(separator: "\n")
        }
        return out
    }

    // MARK: Lists

    private static let prefixPattern = try! NSRegularExpression(pattern: #"^(\s*)(- \[[ xX]\] |[-*+] |\d+[.)] |> |#{1,6} )"#)

    /// The block mark a line starts with, such as "- ", "1. ", "- [ ] " or "## ".
    static func blockPrefix(_ line: String) -> String? {
        let ns = line as NSString
        guard let match = prefixPattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: match.range)
    }

    /// The mark the next line of a list starts with: numbers count up, ticked boxes start empty.
    static func nextPrefix(after prefix: String) -> String {
        let indent = String(prefix.prefix { $0 == " " })
        let mark = String(prefix.dropFirst(indent.count))
        if mark.hasPrefix("- [") { return indent + "- [ ] " }
        if let number = Int(mark.prefix { $0.isNumber }) {
            let separator = mark.dropFirst(String(number).count).prefix(1)
            return indent + "\(number + 1)\(separator) "
        }
        return prefix
    }

    // MARK: Styling

    private static let bold = try! NSRegularExpression(pattern: #"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    private static let italic = try! NSRegularExpression(
        pattern: #"(?<![*\w])\*(?=[^\s*])([^*\n]+?)(?<=\S)\*(?![*\w])|(?<![_\w])_(?=[^\s_])([^_\n]+?)(?<=\S)_(?![_\w])"#)
    private static let strike = try! NSRegularExpression(pattern: #"~~(?=\S)(.+?)(?<=\S)~~"#)
    private static let highlight = try! NSRegularExpression(pattern: #"==(?=\S)(.+?)(?<=\S)=="#)
    private static let code = try! NSRegularExpression(pattern: #"`([^`\n]+)`"#)
    private static let wiki = try! NSRegularExpression(pattern: #"\[\[([^\]\n]+)\]\]"#)
    private static let webLink = try! NSRegularExpression(pattern: #"\[([^\]\n]+)\]\((https?://[^)\s]+)\)"#)
    private static let bareURL = try! NSRegularExpression(pattern: #"(?<![(\[])\bhttps?://[^\s)\]]+"#)

    /// Restyles the whole note. Notes are short, so this is quick enough to run on every change.
    /// Marks such as "**", "*", "##" and a link's "(https://…)" are hidden, except on the lines
    /// in `reveal` (where the caret is), so they can still be seen and changed there.
    static func style(_ storage: NSTextStorage, accent: NSColor, describe: (NoteLink) -> NoteLinkTarget?, reveal: [NSRange] = []) {
        let text = storage.string
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        func shown(_ range: NSRange) -> Bool {
            reveal.contains { NSIntersectionRange($0, range).length > 0 || NSLocationInRange(range.location, $0) }
        }
        let hidden: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 0.01), .foregroundColor: NSColor.clear]
        let faded = NSColor.tertiaryLabelColor
        let secondary = NSColor.secondaryLabelColor

        // Board links are the only attribute that is content; keep them.
        var boardLinks: [(NSRange, URL)] = []
        storage.enumerateAttribute(.link, in: full) { value, range, _ in
            if let url = value as? URL, NoteLink(url: url) != nil { boardLinks.append((range, url)) }
        }
        // Pictures too.
        var pictures: [(NSRange, NSTextAttachment, String)] = []
        storage.enumerateAttribute(imageKey, in: full) { value, range, _ in
            if let markdown = value as? String, let attachment = storage.attribute(.attachment, at: range.location, effectiveRange: nil) as? NSTextAttachment {
                pictures.append((range, attachment, markdown))
            }
        }

        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: full)
        var codeRanges: [NSRange] = []

        // Blocks, line by line.
        var inFence = false
        ns.enumerateSubstrings(in: full, options: [.byLines, .substringNotRequired]) { _, line, _, _ in
            let content = ns.substring(with: line)
            let trimmed = content.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                storage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: baseSize - 2, weight: .regular),
                                       .foregroundColor: faded], range: line)
                codeRanges.append(line)
                return
            }
            if inFence {
                storage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: baseSize - 2, weight: .regular),
                                       .backgroundColor: NSColor.quaternaryLabelColor.withAlphaComponent(0.08)], range: line)
                codeRanges.append(line)
                return
            }
            if trimmed == "---" || trimmed == "***" {
                storage.addAttributes([.foregroundColor: faded, .kern: 4], range: line)
                return
            }
            guard let prefix = blockPrefix(content) else { return }
            let markLength = (prefix as NSString).length
            let mark = NSRange(location: line.location, length: markLength)
            let body = prefix.trimmingCharacters(in: .whitespaces)
            if body.hasPrefix("#") {
                let level = body.count
                let size: CGFloat = [28, 22, 18, 16, 15, 15][min(level, 6) - 1]
                let paragraph = baseParagraph.mutableCopy() as! NSMutableParagraphStyle
                paragraph.paragraphSpacingBefore = level == 1 ? 10 : 6
                storage.addAttributes([.font: NSFont.systemFont(ofSize: size, weight: level <= 2 ? .bold : .semibold),
                                       .paragraphStyle: paragraph], range: line)
                storage.addAttributes(shown(line) ? [.foregroundColor: faded, .font: NSFont.systemFont(ofSize: size * 0.7, weight: .regular)]
                                      : hidden, range: mark)
                return
            }
            // Wrapped lines of lists and quotes start under the text, not under the mark.
            let paragraph = baseParagraph.mutableCopy() as! NSMutableParagraphStyle
            let markWidth = (prefix as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: baseSize)]).width
            paragraph.headIndent = markWidth
            paragraph.paragraphSpacing = 2
            storage.addAttribute(.paragraphStyle, value: paragraph, range: line)
            if body == ">" {
                storage.addAttributes([.foregroundColor: secondary,
                                       .font: NSFontManager.shared.convert(NSFont.systemFont(ofSize: baseSize), toHaveTrait: .italicFontMask)],
                                      range: line)
                storage.addAttributes([.foregroundColor: accent], range: mark)
            } else if body.hasPrefix("- [") {
                let ticked = body != "- [ ]"
                let box = NSRange(location: NSMaxRange(mark) - 4, length: 3)
                storage.addAttributes([.foregroundColor: faded], range: mark)
                storage.addAttributes([.foregroundColor: accent,
                                       .font: NSFont.monospacedSystemFont(ofSize: baseSize - 1, weight: .bold)], range: box)
                if ticked {
                    let rest = NSRange(location: NSMaxRange(mark), length: NSMaxRange(line) - NSMaxRange(mark))
                    storage.addAttributes([.foregroundColor: secondary,
                                           .strikethroughStyle: NSUnderlineStyle.single.rawValue], range: rest)
                }
            } else {
                storage.addAttributes([.foregroundColor: accent, .font: NSFont.systemFont(ofSize: baseSize, weight: .bold)], range: mark)
            }
        }

        func outsideCode(_ range: NSRange) -> Bool { !codeRanges.contains { NSIntersectionRange($0, range).length > 0 } }
        func each(_ pattern: NSRegularExpression, _ body: (NSTextCheckingResult) -> Void) {
            for match in pattern.matches(in: text, range: full) where outsideCode(match.range) { body(match) }
        }
        func addTrait(_ trait: NSFontTraitMask, _ range: NSRange) {
            storage.enumerateAttribute(.font, in: range) { value, sub, _ in
                guard let font = value as? NSFont else { return }
                storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: trait), range: sub)
            }
        }
        /// Fades the marks at both ends of a match.
        /// Fades the marks at both ends of a match, or hides them away from the caret.
        func fadeEnds(_ match: NSTextCheckingResult, _ length: Int) {
            let ends = [NSRange(location: match.range.location, length: length), NSRange(location: NSMaxRange(match.range) - length, length: length)]
            for end in ends {
                if shown(match.range) { storage.addAttribute(.foregroundColor, value: faded, range: end) } else { storage.addAttributes(hidden, range: end) }
            }
        }

        each(code) { match in
            storage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: baseSize - 1.5, weight: .regular),
                                   .backgroundColor: NSColor.quaternaryLabelColor.withAlphaComponent(0.12)], range: match.range)
            fadeEnds(match, 1)
            codeRanges.append(match.range)
        }
        each(bold) { addTrait(.boldFontMask, $0.range); fadeEnds($0, 2) }
        each(italic) { addTrait(.italicFontMask, $0.range); fadeEnds($0, 1) }
        each(strike) { match in
            storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: secondary], range: match.range)
            fadeEnds(match, 2)
        }
        each(highlight) { match in
            storage.addAttribute(.backgroundColor, value: accent.withAlphaComponent(0.28), range: match.range)
            fadeEnds(match, 2)
        }
        each(webLink) { match in
            guard let url = URL(string: ns.substring(with: match.range(at: 2))) else { return }
            if shown(match.range) { storage.addAttribute(.foregroundColor, value: faded, range: match.range) } else {
                // Away from the caret only the words show.
                storage.addAttributes(hidden, range: match.range)
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: baseSize), range: match.range(at: 1))
            }
            storage.addAttributes([.link: url, .foregroundColor: accent, .underlineStyle: NSUnderlineStyle.single.rawValue,
                                   .toolTip: url.absoluteString], range: match.range(at: 1))
        }
        each(bareURL) { match in
            guard let url = URL(string: ns.substring(with: match.range)) else { return }
            storage.addAttributes([.link: url, .foregroundColor: accent, .underlineStyle: NSUnderlineStyle.single.rawValue],
                                  range: match.range)
        }
        each(wiki) { match in
            let title = ns.substring(with: match.range(at: 1))
            guard let encoded = title.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let url = URL(string: "frameswiki:\(encoded)") else { return }
            storage.addAttributes([.link: url, .foregroundColor: accent, .toolTip: String(localized: "Open the note “\(title)”")],
                                  range: match.range)
            fadeEnds(match, 2)
        }
        for range in NoteMarkup.tagRanges(in: text) where outsideCode(range) {
            let tag = ns.substring(with: NSRange(location: range.location + 1, length: range.length - 1))
            guard let encoded = tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let url = URL(string: "framestag:\(encoded)") else { continue }
            storage.addAttributes([.link: url, .foregroundColor: accent,
                                   .backgroundColor: accent.withAlphaComponent(0.14),
                                   .toolTip: String(localized: "Show notes tagged #\(tag)")], range: range)
        }

        // Links to the board: accent and underlined, or struck through when what they lead to is gone.
        for (range, url) in boardLinks {
            guard NSMaxRange(range) <= ns.length, let link = NoteLink(url: url) else { continue }
            storage.addAttribute(.link, value: url, range: range)
            if let target = describe(link) {
                storage.addAttributes([.foregroundColor: accent, .underlineStyle: NSUnderlineStyle.single.rawValue,
                                       .underlineColor: accent.withAlphaComponent(0.5), .toolTip: target.summary], range: range)
            } else {
                storage.addAttributes([.foregroundColor: NSColor.systemRed.withAlphaComponent(0.8),
                                       .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                       .toolTip: String(localized: "What this linked to is gone")], range: range)
            }
        }
        for (range, attachment, markdown) in pictures where NSMaxRange(range) <= ns.length {
            storage.addAttributes([.attachment: attachment, imageKey: markdown], range: range)
        }
        storage.endEditing()
    }
}

extension NoteLinkTarget {
    var kindName: String {
        switch kind {
        case .section: String(localized: "Section")
        case .image: String(localized: "Image")
        case .video: String(localized: "Video")
        case .text: String(localized: "Text")
        case .swatch, .colour: String(localized: "Colour")
        case .drawing: String(localized: "Sketch")
        case .font: String(localized: "Font")
        case .group: String(localized: "Group")
        case .frame: String(localized: "Frame")
        case .note: String(localized: "Note")
        }
    }

    var symbol: String {
        switch kind {
        case .section: "square.grid.2x2"
        case .image: "photo"
        case .video: "play.rectangle"
        case .text: "textformat"
        case .swatch, .colour: "paintpalette"
        case .drawing: "scribble"
        case .font: "textformat.alt"
        case .group: "rectangle.3.group"
        case .frame: "film"
        case .note: "note.text"
        }
    }

    /// A name to show for it: its own words when it has some, else what it is.
    var displayTitle: String {
        let words = title.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").first.map(String.init) ?? ""
        if kind == .frame, Int(words) != nil { return String(localized: "Frame \(words)") }
        return words.isEmpty ? kindName : String(words.prefix(60))
    }

    /// "Image · Moodboard", shown when the pointer rests on a link.
    var summary: String {
        var parts = [kind == .section ? kindName : displayTitle == kindName ? kindName : "\(kindName) “\(displayTitle)”"]
        if kind != .section, kind != .note, let sectionName { parts.append(sectionName) }
        if kind == .section { parts.append(title) }
        return parts.joined(separator: " · ")
    }
}
