import SwiftUI
import FramesCore

/// How far, on screen, what is being written reaches below the bottom of its element.
struct EditingOverflowKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

enum TextMetrics {
    static func height(_ string: String, points: CGFloat, width: CGFloat) -> CGFloat {
        var measured = string.isEmpty ? " " : string
        if measured.hasSuffix("\n") { measured += " " }
        let bounds = (measured as NSString).boundingRect(
            with: CGSize(width: width - 8, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: points)])
        return ceil(bounds.height) + 8
    }

    /// The height a text element needs at its own width, in its own typeface.
    static func height(_ item: CanvasItem) -> CGFloat {
        guard case .text(let string, let size) = item.content else { return item.frame.height }
        var measured = string.isEmpty ? " " : string
        if measured.hasSuffix("\n") { measured += " " }
        let points = item.textPoints ?? size.points
        if BoardText.hasMarks(measured) {
            let shown = BoardText.attributed(measured, family: item.font, bold: item.bold == true, italic: item.italic == true, size: points)
            let bounds = shown.boundingRect(with: CGSize(width: item.frame.width - 8, height: .greatestFiniteMagnitude),
                                            options: [.usesLineFragmentOrigin, .usesFontLeading])
            return ceil(bounds.height) + 8
        }
        let bounds = (measured as NSString).boundingRect(
            with: CGSize(width: item.frame.width - 8, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: item.textFont(size: points)])
        return ceil(bounds.height) + 8
    }

    /// A mind map node is as wide as its text on one line, within limits.
    static func nodeWidth(_ string: String, points: CGFloat) -> CGFloat {
        let longest = string.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            (String(line) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: points)]).width
        }.max() ?? 0
        return min(max(ceil(longest) + 14, points * 4), 280)
    }
}

/// How an item is drawn as a node of a mind map.
struct NodeLook: Equatable {
    /// The branch colour; nil for a central idea.
    var color: Color?
    var isCentral: Bool
    var isDropTarget: Bool
}

struct CanvasItemView: View {
    let item: CanvasItem
    let screenSize: CGSize
    let scale: CGFloat
    let isSelected: Bool
    let showsHandles: Bool
    let editing: MoodboardView.Editing?
    @Binding var text: String
    @Binding var note: String
    let onResize: (Corner, CGSize, Bool) -> Void
    /// Pointer location on the canvas while the rotate handle is dragged.
    let onRotate: (CGPoint, Bool) -> Void
    let onFinishEditing: () -> Void
    let space: String
    var node: NodeLook? = nil
    /// Mind map: Tab while writing adds a branch below.
    var onTab: (() -> Void)? = nil
    /// Mind map mode: dragging from the thick edge of a hovered element pulls a string out of it.
    var onLink: ((CGPoint, Bool) -> Void)? = nil

    @Environment(\.accent) private var accent
    @State private var hovering = false
    /// The pointer is on the edge band, just outside or inside the element.
    @State private var onEdge = false

    /// Pictures have softly rounded corners, like windows; in a mind map the picture fills its node with them.
    private var cornerRadius: CGFloat {
        guard isPicture else { return 0 }
        return min(10 * scale, min(screenSize.width, screenSize.height) / 4)
    }

    private var isPicture: Bool {
        if case .image = item.content { return true }
        return false
    }

    var body: some View {
        content
            .frame(width: screenSize.width, height: screenSize.height, alignment: .topLeading)
            .background { nodeBackground }
            .overlay { pictureNodeBorder }
            .overlay {
                if isSelected || hovering {
                    RoundedRectangle(cornerRadius: cornerRadius == 0 ? 0 : cornerRadius + 1, style: .continuous)
                        .strokeBorder(isSelected ? accent : Color.primary.opacity(0.22), lineWidth: 1)
                        .padding(-1)
                        .shadow(color: .black.opacity(isSelected ? 0.4 : 0), radius: 1)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                // Mind map mode: the edge of what is under the pointer thickens a lot; pull from it to link.
                if onLink != nil && (hovering || onEdge) {
                    RoundedRectangle(cornerRadius: cornerRadius == 0 ? 2 : cornerRadius, style: .continuous)
                        // Drawn inside the frame, exactly where a drag pulls a string.
                        .strokeBorder(accent.opacity(0.75), lineWidth: EdgeBand.inside)
                        .allowsHitTesting(false)
                }
            }
            .onHover { hovering = $0 }
            .overlay { if let onLink { linkEdge(onLink) } }
            .overlay { if showsHandles { handles } }
            .overlay(alignment: .top) { if showsHandles { rotateHandle } }
            .overlay(alignment: .bottomLeading) {
                noteView.alignmentGuide(.bottom) { $0[.top] - 6 }
            }
    }

    @ViewBuilder private var content: some View {
        switch item.content {
        case .image(let asset):
            MediaView(asset: asset, size: screenSize, fill: true, crop: item.crop, stretch: item.stretch == true)
                .contentShape(Rectangle())
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                // Mind map pictures sit in a rounded frame that draws its own edge.
                .windowShadow(scale: scale, isShown: node == nil)
        case .drawing(let sketch):
            Canvas { context, size in
                context.withCGContext { cg in
                    cg.scaleBy(x: size.width / max(sketch.size.width, 1), y: size.height / max(sketch.size.height, 1))
                    StrokePainter.draw(sketch.strokes, in: cg, scale: CGSize(width: 1, height: 1))
                }
            }
            .allowsHitTesting(false)
        case .font(let specimen):
            FontSpecimenView(specimen: specimen, scale: scale)
                .frame(width: screenSize.width, height: screenSize.height, alignment: .topLeading)
                .clipped()
        case .swatch(let hex):
            let color = HexColor(hex)
            let light = color.map { 0.299 * $0.red + 0.587 * $0.green + 0.114 * $0.blue > 0.6 } ?? true
            Rectangle().fill(color.map { Color($0) } ?? .gray)
                .overlay(alignment: .bottomLeading) {
                    // The label grows and shrinks with the zoom, and drops out when it would be unreadable.
                    if 11 * scale >= 5 {
                        Text(hex).font(.system(size: 11 * scale, design: .monospaced))
                            .lineLimit(1)
                            .minimumScaleFactor(0.4)
                            .foregroundStyle(light ? .black : .white)
                            .padding(6 * scale)
                    }
                }
        case .text(_, let textSize):
            let points = item.textPoints ?? textSize.points
            if editing == .text(item.id) {
                // Written into at the size it is shown, so the caret and selection stay sharp.
                textBody(points: points, scale: scale, width: screenSize.width)
            } else {
                // Laid out once at its own size and drawn as outlines at the zoom on screen: zooming
                // changes neither where the lines break nor the size in steps, and stays sharp.
                ZoomedText(text: text, item: item, points: points, scale: scale,
                           width: screenSize.width / max(scale, 0.001),
                           color: item.color.map { NSColor(Color.accent(from: $0)) })
                    .frame(width: screenSize.width, height: screenSize.height, alignment: .topLeading)
            }
        }
    }

    /// Text laid out at `scale` in a box `width` wide, the width it is drawn at.
    private func textBody(points: CGFloat, scale: CGFloat, width: CGFloat) -> some View {
        let size = max(points * scale, 1)
        let align = item.align ?? .left
        return Group {
            if editing == .text(item.id) {
                FocusedField(prompt: node == nil ? "Write something" : "Idea", text: $text, onFinish: onFinishEditing,
                             onTab: onTab)
            } else if BoardText.hasMarks(text) {
                Text(styledText(size: size))
            } else {
                Text(text)
            }
        }
        .font(Font(item.textFont(size: size)))
        .multilineTextAlignment(align == .center ? .center : align == .right ? .trailing : .leading)
        .foregroundStyle(item.color.map { Color.accent(from: $0) } ?? .primary)
        .frame(width: max(width - 8 * scale, 1),
               alignment: align == .center ? .top : align == .right ? .topTrailing : .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(4 * scale)
        .background {
            // While writing, the marks show and the text can run past the bottom of the element:
            // the board is told how far, so the bar above the selection keeps clear of it.
            if editing == .text(item.id) {
                GeometryReader { g in
                    Color.clear.preference(key: EditingOverflowKey.self, value: max(g.size.height - screenSize.height, 0))
                }
            }
        }
        .frame(width: width, alignment: .topLeading)
    }

    /// Text written with marks, drawn with the look they give and the marks left out.
    private func styledText(size: CGFloat) -> AttributedString {
        var result = AttributedString()
        for (piece, style) in BoardText.runs(text) {
            var part = AttributedString(piece)
            part.font = Font(BoardText.font(style, family: item.font, bold: item.bold == true, italic: item.italic == true, size: size))
            if style.strike { part.strikethroughStyle = .single }
            if style.link { part.underlineStyle = .single }
            result += part
        }
        return result
    }

    @ViewBuilder private var nodeBackground: some View {
        if let node {
            let look = MindShape.node(CGRect(origin: .zero, size: screenSize), scale: scale)
            let tint = node.color ?? .primary
            let shape = RoundedRectangle(cornerRadius: look.radius, style: .continuous)
            Group {
                if case .text = item.content {
                    shape.fill(node.isCentral ? tint.opacity(0.16) : tint.opacity(0.09))
                        .overlay(shape.strokeBorder(tint.opacity(node.isCentral ? 0.9 : 0.55), lineWidth: node.isCentral ? 2 : 1.2))
                        .overlay { if node.isDropTarget { shape.strokeBorder(accent, lineWidth: 3) } }
                }
            }
            .frame(width: look.rect.width, height: look.rect.height)
            .allowsHitTesting(false)
        }
    }

    /// A picture in a mind map: its own rounded edge, in the branch colour, hugging the picture.
    @ViewBuilder private var pictureNodeBorder: some View {
        if let node, !isTextNode {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            shape.strokeBorder(node.isDropTarget ? accent : (node.color ?? .primary).opacity(0.75), lineWidth: node.isDropTarget ? 3 : 2)
                .allowsHitTesting(false)
        }
    }

    private var isTextNode: Bool {
        if case .text = item.content { return true }
        return false
    }

    @ViewBuilder private var noteView: some View {
        let isEditing = editing == .note(item.id)
        if isEditing || (!item.note.isEmpty && scale >= 0.35) {
            Group {
                if isEditing {
                    FocusedField(prompt: "Note", text: $note, onFinish: onFinishEditing)
                } else {
                    Text(item.note).lineLimit(4)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(width: max(screenSize.width, 140), alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background {
                // The note being written hangs below the element: the bar above the selection keeps clear of it.
                if isEditing {
                    GeometryReader { g in Color.clear.preference(key: EditingOverflowKey.self, value: g.size.height + 6) }
                }
            }
        }
    }

    /// A band along the edge that thickens the outline and shows a crosshair under the pointer.
    private func linkEdge(_ onLink: @escaping (CGPoint, Bool) -> Void) -> some View {
        Color.clear
            .padding(-EdgeBand.outside)
            .contentShape(EdgeBand())
            .onHover { inside in
                onEdge = inside
                if inside { NSCursor.crosshair.push() } else { NSCursor.pop() }
            }
            // The drag itself is the board's: it starts a string when it begins on this band.
            .help("Drag from the edge to link to another element")
    }

    private var rotateHandle: some View {
        Circle()
            .fill(.white)
            .overlay(Circle().strokeBorder(accent, lineWidth: 1.5))
            .shadow(color: .black.opacity(0.4), radius: 1)
            .frame(width: 10, height: 10)
            .padding(7)
            .contentShape(Circle())
            .help("Drag to rotate")
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(space))
                .onChanged { onRotate($0.location, false) }
                .onEnded { onRotate($0.location, true) })
            .offset(y: -30)
    }

    private var resizeHelp: String {
        if isPicture { return "Drag to resize. Hold Shift to stretch, Option to crop." }
        if isTextNode { return "Drag to resize. Hold Shift to change only the width." }
        return "Drag to resize."
    }

    private var handles: some View {
        GeometryReader { geo in
            ForEach(Corner.allCases, id: \.self) { corner in
                Rectangle()
                    .fill(Color.white)
                    .overlay(Rectangle().strokeBorder(accent, lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.4), radius: 1)
                    .frame(width: 8, height: 8)
                    .padding(6)
                    .contentShape(Rectangle())
                    .help(LocalizedStringKey(resizeHelp))
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named(space))
                            .onChanged { onResize(corner, $0.translation, false) }
                            .onEnded { onResize(corner, $0.translation, true) })
                    .position(x: corner.isLeft ? 0 : geo.size.width, y: corner.isTop ? 0 : geo.size.height)
            }
        }
    }
}

/// A plain text field that takes focus when it appears. Return starts a new line, as in any
/// text; Escape, ⌘Return or clicking away ends editing. A single-line field (a name) ends on Return.
struct FocusedField: View {
    let prompt: String
    @Binding var text: String
    let onFinish: () -> Void
    var singleLine = false
    var onTab: (() -> Void)? = nil
    @FocusState private var focused: Bool

    var body: some View {
        TextField(LocalizedStringKey(prompt), text: $text, axis: .vertical)
        .textFieldStyle(.plain)
        .focused($focused)
        .onKeyPress(.return, phases: .down) { press in
            if singleLine || press.modifiers.contains(.command) { onFinish(); return .handled }
            // A text field on the Mac ends editing on Return; the field editor writes a line break instead.
            NSApp.sendAction(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
            return .handled
        }
        .onKeyPress(.tab) {
            guard let onTab else { return .ignored }
            onTab()
            return .handled
        }
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onExitCommand(perform: onFinish)
        .onChange(of: focused) { was, now in if was && !now { onFinish() } }
    }
}

/// The band along an element's edge that pulls a string: mostly outside it, so grabbing
/// the element itself still moves it. Four strips, so the middle is left out of hit testing.
struct EdgeBand: Shape {
    static let outside: CGFloat = 2
    static let inside: CGFloat = 6

    func path(in rect: CGRect) -> Path {
        let w = Self.outside + Self.inside
        var path = Path()
        path.addRect(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: w))
        path.addRect(CGRect(x: rect.minX, y: rect.maxY - w, width: rect.width, height: w))
        path.addRect(CGRect(x: rect.minX, y: rect.minY + w, width: w, height: max(rect.height - 2 * w, 0)))
        path.addRect(CGRect(x: rect.maxX - w, y: rect.minY + w, width: w, height: max(rect.height - 2 * w, 0)))
        return path
    }
}

/// Board text drawn by hand: laid out at its own size, the way `TextMetrics` measures it, then
/// drawn with the zoom applied to the drawing. Glyphs stay outlines at every zoom, so the text is
/// sharp and grows and shrinks smoothly, while its line breaks never move.
struct ZoomedText: View {
    let text: String
    let item: CanvasItem
    let points: CGFloat
    let scale: CGFloat
    /// The box's width on the board, unzoomed.
    let width: CGFloat
    /// Nil follows the theme.
    let color: NSColor?

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shown = attributed
        let dark = scheme == .dark
        Canvas { context, size in
            context.withCGContext { cg in
                cg.scaleBy(x: scale, y: scale)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
                NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                    shown.draw(with: CGRect(x: 4, y: 4, width: max(width - 8, 1), height: size.height / max(scale, 0.001) + 1000),
                               options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                }
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        .allowsHitTesting(false)
    }

    private var attributed: NSAttributedString { Self.shown(text, item: item, points: points, color: color) }

    /// The text as it is drawn, at its own size. Links are in the accent colour.
    static func shown(_ text: String, item: CanvasItem, points: CGFloat, color: NSColor?) -> NSAttributedString {
        let result: NSMutableAttributedString = BoardText.hasMarks(text)
            ? NSMutableAttributedString(attributedString: BoardText.attributed(text, family: item.font, bold: item.bold == true,
                                                                               italic: item.italic == true, size: points))
            : NSMutableAttributedString(string: text, attributes: [.font: item.textFont(size: points)])
        let paragraph = NSMutableParagraphStyle()
        switch item.align ?? .left {
        case .center: paragraph.alignment = .center
        case .right: paragraph.alignment = .right
        case .left: paragraph.alignment = .left
        }
        let all = NSRange(location: 0, length: result.length)
        result.addAttribute(.paragraphStyle, value: paragraph, range: all)
        result.addAttribute(.foregroundColor, value: color ?? NSColor.labelColor, range: all)
        result.enumerateAttribute(BoardText.linkKey, in: all) { value, range, _ in
            if value != nil { result.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: range) }
        }
        return result
    }
}
