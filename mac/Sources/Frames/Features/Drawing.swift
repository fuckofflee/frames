import SwiftUI
import FramesCore

enum DrawMode: Equatable {
    case tool(PenTool)
    case eraser
}

/// The current pen, shared by every drawing surface.
@MainActor @Observable
final class DrawTools {
    static let shared = DrawTools()

    var mode = DrawMode.tool(.pen) {
        didSet { if case .tool(let t) = mode { width = widths[t] ?? t.defaultWidth } }
    }
    var color = "#E0402F"
    var width: CGFloat = PenTool.pen.defaultWidth {
        didSet { if case .tool(let t) = mode { widths[t] = width } }
    }
    @ObservationIgnored private var widths: [PenTool: CGFloat] = [:]

    static let eraserRadius: CGFloat = 10
}

/// Renders strokes with the same code the exports use.
struct StrokeLayer: View {
    let strokes: [Stroke]
    /// Multiplies stroke coordinates and widths into points of this view.
    let scale: CGSize

    var body: some View {
        Canvas { context, _ in
            context.withCGContext { StrokePainter.draw(strokes, in: $0, scale: scale) }
        }
        .allowsHitTesting(false)
    }
}

struct ColorRow: View {
    static let swatches = ["#111111", "#FFFFFF", "#8C8C8C", "#E0402F", "#F08C1E", "#F5D90A",
                           "#2FA25A", "#2B6BE4", "#8E5CD9", "#E8508B"]
    let selected: String?
    let choose: (String) -> Void

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Self.swatches, id: \.self) { hex in
                Button { choose(hex) } label: {
                    Circle().fill(Color.accent(from: hex))
                        .frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.25)))
                        .padding(2)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(selected == hex ? 0.8 : 0), lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hex)
            }
            ColorPicker("Custom colour", selection: Binding(
                get: { Color.accent(from: selected ?? "#111111") },
                set: { if let hex = $0.hexString { choose(hex) } }), supportsOpacity: false)
                .labelsHidden()
                .scaleEffect(0.8)
                .frame(width: 34)
        }
    }
}

struct DrawBar: View {
    @Environment(\.accent) private var accent
    let done: () -> Void
    private let tools = DrawTools.shared

    private static let choices: [(mode: DrawMode, symbol: String, name: String)] = [
        (.tool(.pen), "pencil.tip", "Pen"), (.tool(.pencil), "pencil", "Pencil"),
        (.tool(.marker), "highlighter", "Marker"), (.tool(.crayon), "paintbrush.pointed", "Crayon"),
        (.tool(.line), "line.diagonal", "Line"), (.tool(.arrow), "arrow.up.right", "Arrow"),
        (.eraser, "eraser", "Eraser (removes whole strokes)"),
    ]

    var body: some View {
        @Bindable var tools = DrawTools.shared
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(Self.choices, id: \.name) { choice in
                    Button { tools.mode = choice.mode } label: {
                        Image(systemName: choice.symbol)
                            .frame(width: 28, height: 24)
                            .accentSelection(tools.mode == choice.mode, radius: 6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(GlassButtonStyle())
                    .help(LocalizedStringKey(choice.name))
                    .accessibilityLabel(LocalizedStringKey(choice.name))
                }
                Divider().frame(height: 16).padding(.horizontal, 4)
                Slider(value: $tools.width, in: 1...48).frame(width: 90).help("Thickness")
                Button("Done", action: done).padding(.leading, 6)
            }
            ColorRow(selected: tools.color) { tools.color = $0 }
        }
        .font(.system(size: 13))
        .padding(10)
        .glassSurface(in: Theme.rounded(Theme.Radius.medium))
        .fixedSize()
        .padding(12)
    }
}

/// Sketching and annotating over one storyboard frame.
struct SketchSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let projectID: UUID
    let sectionID: UUID
    let frameID: UUID

    @State private var points: [CGPoint] = []
    private let tools = DrawTools.shared

    private var board: Storyboard {
        if case .storyboard(let b) = store.section(sectionID, in: projectID)?.content { return b }
        return Storyboard()
    }

    var body: some View {
        if let frame = board.frames.first(where: { $0.id == frameID }) {
            let ratio = board.aspect.ratio
            let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
            let width = min(860, screen.width - 200, (screen.height - 320) * ratio)
            let size = CGSize(width: width, height: width / ratio)
            VStack(spacing: 4) {
                ZStack {
                    AssetImage(asset: frame.asset, size: size, fill: !frame.showsWholeImage)
                    StrokeLayer(strokes: (frame.strokes ?? []) + preview(size), scale: size)
                }
                .frame(width: size.width, height: size.height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(drawing(size))
                HStack {
                    Button("Clear") { change { $0 = [] } }.disabled(frame.strokes == nil)
                    Button("Undo") { store.undo() }
                    DrawBar { dismiss() }
                }
            }
            .padding(14)
        }
    }

    /// Strokes are stored as fractions of the frame, widths as fractions of its width.
    private func stroke(_ path: [CGPoint], _ size: CGSize) -> Stroke? {
        guard case .tool(let tool) = tools.mode, !path.isEmpty else { return nil }
        return Stroke(tool: tool, color: tools.color, width: tools.width / size.width,
                      points: path.map { CGPoint(x: $0.x / size.width, y: $0.y / size.height) })
    }

    private func preview(_ size: CGSize) -> [Stroke] { stroke(points, size).map { [$0] } ?? [] }

    private func drawing(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if tools.mode == .eraser {
                    let p = value.location
                    change { strokes in
                        // Compare in view points, where the eraser is round.
                        strokes.removeAll { $0.touches(p, radius: DrawTools.eraserRadius, scale: size) }
                    }
                } else {
                    points.append(value.location)
                }
            }
            .onEnded { _ in
                if let new = stroke(points, size) { change { $0.append(new) } }
                points = []
                store.endCoalescing()
            }
    }

    private func change(_ edit: (inout [Stroke]) -> Void) {
        store.editStoryboard(sectionID, in: projectID, coalescing: tools.mode == .eraser ? "erase-\(frameID)" : nil) { b in
            guard let i = b.frames.firstIndex(where: { $0.id == frameID }) else { return }
            var strokes = b.frames[i].strokes ?? []
            edit(&strokes)
            b.frames[i].strokes = strokes.isEmpty ? nil : strokes
        }
    }
}
