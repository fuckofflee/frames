import SwiftUI
import FramesCore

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

    @Environment(\.accent) private var accent
    @State private var hovering = false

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
            .onHover { hovering = $0 }
            .overlay { if showsHandles { handles } }
            .overlay(alignment: .top) { if showsHandles { rotateHandle } }
            .overlay(alignment: .bottomLeading) {
                noteView.alignmentGuide(.bottom) { $0[.top] - 6 }
            }
    }

    @ViewBuilder private var content: some View {
        switch item.content {
        case .image(let asset):
            MediaView(asset: asset, size: screenSize, fill: true, crop: item.crop)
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
            let font = Font.system(size: (item.textPoints ?? textSize.points) * scale)
            Group {
                if editing == .text(item.id) {
                    FocusedField(prompt: node == nil ? "Write something" : "Idea", text: $text, onFinish: onFinishEditing,
                                 singleLine: node != nil, onTab: onTab)
                } else {
                    Text(text)
                }
            }
            .font(font)
            .foregroundStyle(item.color.map { Color.accent(from: $0) } ?? .primary)
            .frame(width: max(screenSize.width - 8 * scale, 1), alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(4 * scale)
        }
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
        }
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
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named(space))
                            .onChanged { onResize(corner, $0.translation, false) }
                            .onEnded { onResize(corner, $0.translation, true) })
                    .position(x: corner.isLeft ? 0 : geo.size.width, y: corner.isTop ? 0 : geo.size.height)
            }
        }
    }
}

/// A plain text field that takes focus when it appears. Escape or clicking away ends editing.
/// A single-line field also ends on Return.
struct FocusedField: View {
    let prompt: String
    @Binding var text: String
    let onFinish: () -> Void
    var singleLine = false
    var onTab: (() -> Void)? = nil
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if singleLine {
                TextField(LocalizedStringKey(prompt), text: $text).onSubmit(onFinish)
            } else {
                TextField(LocalizedStringKey(prompt), text: $text, axis: .vertical)
            }
        }
        .textFieldStyle(.plain)
        .focused($focused)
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
