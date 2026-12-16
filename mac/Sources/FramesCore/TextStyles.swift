import AppKit

/// How the lines of a text element sit in its box.
public enum TextAlign: String, Codable, CaseIterable, Sendable {
    case left, center, right
}

/// A saved look for text: typeface, size, colour, weight and alignment. Applying one
/// to text copies its look and remembers it, so changing the style later changes
/// every text element that uses it, on every board.
public struct TextStyle: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    /// Typeface family. Nil is the system font.
    public var font: String?
    public var points: Double
    /// "#RRGGBB". Nil follows the theme.
    public var color: String?
    public var bold: Bool?
    public var italic: Bool?
    public var align: TextAlign?

    public init(id: UUID = UUID(), name: String, font: String? = nil, points: Double, color: String? = nil,
                bold: Bool? = nil, italic: Bool? = nil, align: TextAlign? = nil) {
        self.id = id
        self.name = name
        self.font = font
        self.points = points
        self.color = color
        self.bold = bold
        self.italic = italic
        self.align = align
    }

    /// The five styles every library starts with, like a word processor's.
    public static let defaults: [TextStyle] = [
        TextStyle(id: UUID(uuidString: "5F1E0000-0000-4000-8000-000000000001")!, name: "Title", points: 56, bold: true),
        TextStyle(id: UUID(uuidString: "5F1E0000-0000-4000-8000-000000000002")!, name: "Heading", points: 36, bold: true),
        TextStyle(id: UUID(uuidString: "5F1E0000-0000-4000-8000-000000000003")!, name: "Subheading", points: 24, bold: true),
        TextStyle(id: UUID(uuidString: "5F1E0000-0000-4000-8000-000000000004")!, name: "Body", points: 18),
        TextStyle(id: UUID(uuidString: "5F1E0000-0000-4000-8000-000000000005")!, name: "Caption", points: 13, color: "#8C8C8C", italic: true),
    ]
}

extension CanvasItem {
    /// The typeface text is drawn with, at a given size: its family, bold and italic.
    public func textFont(size: CGFloat) -> NSFont {
        Self.font(family: font, bold: bold == true, italic: italic == true, size: size)
    }

    public static func font(family: String?, bold: Bool, italic: Bool, size: CGFloat) -> NSFont {
        var base = family.flatMap { NSFontManager.shared.font(withFamily: $0, traits: [], weight: 5, size: size) }
            ?? NSFont.systemFont(ofSize: size)
        if bold { base = NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask) }
        if italic { base = NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask) }
        return base
    }

    /// Text only: the look of a style, and a reminder of which style it is.
    public mutating func take(_ style: TextStyle) {
        guard case .text(_, let size) = content else { return }
        let scale = style.points / Double(size.points)
        fontScale = abs(scale - 1) < 0.005 ? nil : (scale * 1000).rounded() / 1000
        color = style.color
        font = style.font
        bold = style.bold
        italic = style.italic
        align = style.align
        textStyle = style.id
    }

    /// The look of this text as a style, to save under a name.
    public func styleFromText(named name: String) -> TextStyle? {
        guard let points = textPoints else { return nil }
        return TextStyle(name: name, font: font, points: Double(points), color: color, bold: bold, italic: italic, align: align)
    }
}

extension Moodboard {
    /// Text only: changes the look of the given text elements and measures them again.
    /// A direct change unhooks them from their style.
    public mutating func restyleText(_ ids: Set<UUID>, keepsStyle: Bool = false, measure: (CanvasItem) -> CGFloat,
                                     _ change: (inout CanvasItem) -> Void) {
        for i in items.indices where ids.contains(items[i].id) {
            guard case .text = items[i].content else { continue }
            change(&items[i])
            if !keepsStyle { items[i].textStyle = nil }
            items[i].frame.size.height = measure(items[i])
        }
    }

    /// Sets text to an exact size in points.
    public mutating func setTextPoints(_ ids: Set<UUID>, _ points: Double, measure: (CanvasItem) -> CGFloat) {
        restyleText(ids, measure: measure) { item in
            guard case .text(_, let size) = item.content, let before = item.textPoints else { return }
            let scale = min(max(points / Double(size.points), Self.fontScaleRange.lowerBound), Self.fontScaleRange.upperBound)
            let width = item.frame.width * CGFloat(scale * Double(size.points)) / max(before, 1)
            item.frame.size.width = max(width, 40)
            item.fontScale = abs(scale - 1) < 0.005 ? nil : (scale * 1000).rounded() / 1000
        }
    }
}

extension Library {
    /// The library's text styles: the five defaults until any is changed.
    public var styles: [TextStyle] { textStyles ?? TextStyle.defaults }

    /// Adds a style, or changes one and every text element that uses it, everywhere.
    public mutating func saveStyle(_ style: TextStyle, measure: (CanvasItem) -> CGFloat) {
        var all = styles
        if let i = all.firstIndex(where: { $0.id == style.id }) { all[i] = style } else { all.append(style) }
        textStyles = all
        forEachMoodboard { board in
            for i in board.items.indices where board.items[i].textStyle == style.id {
                let width = board.items[i].frame.width, before = board.items[i].textPoints ?? 1
                board.items[i].take(style)
                let after = board.items[i].textPoints ?? before
                // The box grows and shrinks with the writing, like resizing it from a corner.
                board.items[i].frame.size.width = max(width * after / max(before, 1), 40)
                board.items[i].frame.size.height = measure(board.items[i])
            }
        }
    }

    /// Removes a style. Text that used it keeps its look.
    public mutating func deleteStyle(_ id: UUID) {
        textStyles = styles.filter { $0.id != id }
        forEachMoodboard { board in
            for i in board.items.indices where board.items[i].textStyle == id { board.items[i].textStyle = nil }
        }
    }

    public mutating func forEachMoodboard(_ change: (inout Moodboard) -> Void) {
        for project in projects {
            updateProject(project.id) { p in
                for section in p.sections {
                    guard case .moodboard = section.content else { continue }
                    p.updateSection(section.id) {
                        guard case .moodboard(var board) = $0.content else { return }
                        change(&board)
                        $0.content = .moodboard(board)
                    }
                }
            }
        }
    }
}
