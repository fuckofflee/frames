import SwiftUI
import FramesCore

enum FrameMetrics {
    /// Taller once any frame has shot details, so the grid stays uniform.
    static func noteHeight(_ board: Storyboard) -> CGFloat {
        board.frames.contains { $0.shot?.isEmpty == false } ? 72 : 56
    }
}

struct FrameCell<Reorder: Gesture>: View {
    let frame: StoryboardFrame
    let number: Int
    let grid: GridMetrics
    let showsNote: Bool
    let isSelected: Bool
    let isReplaceTarget: Bool
    @Binding var note: String
    let onSelect: () -> Void
    let onReplace: () -> Void
    let onToggleFit: () -> Void
    let onRemove: () -> Void
    let reorderGesture: Reorder
    let extraMenu: () -> AnyView
    let onShot: () -> Void
    let onSketch: () -> Void

    @Environment(\.accent) private var accent
    @State private var hovering = false
    @FocusState private var writing: Bool

    var body: some View {
        VStack(spacing: 0) {
            image
            if showsNote { description }
        }
        .onHover { hovering = $0 }
    }

    private var image: some View {
        MediaView(asset: frame.asset, size: CGSize(width: grid.cellWidth, height: grid.imageHeight),
                   fill: !frame.showsWholeImage)
            .background(Theme.placeholder)
            .overlay { StrokeLayer(strokes: frame.strokes ?? [], scale: CGSize(width: grid.cellWidth, height: grid.imageHeight)).clipped() }
            .overlay(Rectangle().strokeBorder(Theme.hairline, lineWidth: 0.5))
            .windowShadow()
            .overlay {
                if isSelected || isReplaceTarget {
                    Rectangle().strokeBorder(accent, lineWidth: isReplaceTarget ? 3 : 2).padding(-3)
                        .shadow(color: .black.opacity(0.4), radius: 1)
                }
            }
            .overlay(alignment: .topLeading) {
                if hovering {
                    Button(action: onShot) {
                        Image(systemName: "camera")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                    .help("Shot details")
                    .overlay(alignment: .leading) {
                        Button(action: onSketch) {
                            Image(systemName: "pencil.tip")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Sketch and annotate")
                        .offset(x: 30)
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if hovering {
                    Button(action: onRemove) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                    .help("Remove frame")
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: hovering)
            .onTapGesture(perform: onSelect)
            .gesture(reorderGesture)
            .contextMenu {
                Button("Replace…", action: onReplace)
                Button(frame.showsWholeImage ? "Fill Frame" : "Show Whole Image", action: onToggleFit)
                extraMenu()
                Divider()
                Button("Remove Frame", role: .destructive, action: onRemove)
            }
            .accessibilityLabel("Frame \(String(number))")
    }

    private var description: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(String(format: "%02d", number))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 3) {
                if let shot = frame.shot, !shot.isEmpty {
                    Button(action: onShot) {
                        Text(shot.summary).font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary).lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
            TextField("Description", text: $note,
                      prompt: Text(hovering || writing ? "Add description" : " "), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1...3)
                .focused($writing)
            }
        }
        .padding(.top, 8)
        .frame(width: grid.cellWidth, height: grid.cellHeight - grid.imageHeight, alignment: .topLeading)
        .clipped()
    }
}

struct AddTile: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Rectangle()
                .fill(Color.primary.opacity(hovering ? 0.035 : 0.001))
                .overlay(Rectangle().strokeBorder(Color.primary.opacity(hovering ? 0.28 : 0.14),
                                                  style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                .overlay(Image(systemName: "plus").font(.system(size: 16, weight: .light)).foregroundStyle(.secondary))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Add images or videos")
    }
}
