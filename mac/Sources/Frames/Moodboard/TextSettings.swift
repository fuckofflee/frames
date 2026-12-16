import SwiftUI
import FramesCore

/// The second floating panel for text, opened from the gear of the bar above the selection:
/// typeface, size, weight, alignment, colour, and the saved text styles. Every change applies to
/// every chosen text element at once.
struct TextSettingsPanel: View {
    let items: [CanvasItem]
    let styles: [TextStyle]
    /// A direct change of look. It unhooks the text from its style.
    let change: (@escaping (inout CanvasItem) -> Void) -> Void
    let setPoints: (Double) -> Void
    let applyStyle: (TextStyle) -> Void
    /// Adds a style, or changes one (and every text that uses it).
    let saveStyle: (TextStyle) -> Void
    let deleteStyle: (UUID) -> Void

    @Environment(\.accent) private var accent
    @State private var renaming: UUID?
    @State private var name = ""

    private static let families = NSFontManager.shared.availableFontFamilies

    private var first: CanvasItem? { items.first }
    private var points: Double { Double(first?.textPoints ?? 20) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Text").font(.headline)
            Picker("Font", selection: Binding(get: { first?.font ?? "" }, set: { family in
                change { $0.font = family.isEmpty ? nil : family }
            })) {
                Text("System").tag("")
                Divider()
                ForEach(Self.families, id: \.self) { Text($0).tag($0) }
            }
            HStack {
                Text("Size")
                Stepper(value: Binding(get: { points.rounded() }, set: { setPoints($0) }), in: 6...400, step: 1) {
                    TextField("", value: Binding(get: { points.rounded() }, set: { setPoints($0) }), format: .number)
                        .frame(width: 48)
                        .multilineTextAlignment(.trailing)
                }
                Text("pt").foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                toggle("bold", help: "Bold", on: first?.bold == true) { on in change { $0.bold = on ? true : nil } }
                toggle("italic", help: "Italic", on: first?.italic == true) { on in change { $0.italic = on ? true : nil } }
                Divider().frame(height: 16)
                ForEach(TextAlign.allCases, id: \.self) { align in
                    toggle(Self.symbol(align), help: Self.name(align), on: (first?.align ?? .left) == align) { _ in
                        change { $0.align = align == .left ? nil : align }
                    }
                }
            }
            ColorRow(selected: first?.color) { hex in change { $0.color = hex } }
            if first?.color != nil {
                Button("Theme colour") { change { $0.color = nil } }.buttonStyle(.link)
            }
            Divider()
            stylesList
        }
        .padding(16)
        .frame(width: 300)
    }

    private func toggle(_ symbol: String, help: String, on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Button { set(!on) } label: {
            Image(systemName: symbol).frame(width: 26, height: 22).accentSelection(on, radius: 6)
        }
        .buttonStyle(.plain)
        .help(LocalizedStringKey(help))
    }

    static func symbol(_ align: TextAlign) -> String {
        switch align {
        case .left: "text.alignleft"
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        }
    }

    static func name(_ align: TextAlign) -> String {
        switch align {
        case .left: "Align Left"
        case .center: "Align Centres"
        case .right: "Align Right"
        }
    }

    // MARK: Styles

    @ViewBuilder private var stylesList: some View {
        let current = first?.textStyle
        HStack {
            Text("Styles").font(.subheadline.weight(.semibold))
            Spacer()
            Button {
                guard let style = first?.styleFromText(named: String(localized: "Style \(String(styles.count + 1))")) else { return }
                saveStyle(style)
                applyStyle(style)
                name = style.name
                renaming = style.id
            } label: { Label("New from Selection", systemImage: "plus") }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Save the look of the selected text as a new style")
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(styles) { style in row(style, isCurrent: current == style.id) }
            }
        }
        .frame(maxHeight: 220)
    }

    private func row(_ style: TextStyle, isCurrent: Bool) -> some View {
        HStack(spacing: 6) {
            if renaming == style.id {
                TextField("Style name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { finishRenaming(style) }
                    .onExitCommand { renaming = nil }
            } else {
                Button { applyStyle(style) } label: {
                    HStack {
                        Text(LocalizedStringKey(style.name))
                            .font(Font(CanvasItem.font(family: style.font, bold: style.bold == true, italic: style.italic == true,
                                                       size: min(CGFloat(style.points), 20))))
                            .foregroundStyle(isCurrent ? accent.ink : (style.color.map { Color.accent(from: $0) } ?? .primary))
                            .lineLimit(1)
                        Spacer()
                        Text("\(Int(style.points.rounded())) pt").font(.caption).foregroundStyle(isCurrent ? accent.ink : .secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .accentSelection(isCurrent, radius: 6)
                }
                .buttonStyle(.plain)
                .help("Apply this style")
                Menu {
                    Button("Update to Match Selection") {
                        guard var updated = first?.styleFromText(named: style.name) else { return }
                        updated.id = style.id
                        saveStyle(updated)
                        applyStyle(updated)
                    }
                    Button("Rename…") { name = style.name; renaming = style.id }
                    Divider()
                    Button("Delete", role: .destructive) { deleteStyle(style.id) }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Change or delete this style")
            }
        }
    }

    private func finishRenaming(_ style: TextStyle) {
        var renamed = style
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { renamed.name = trimmed }
        saveStyle(renamed)
        renaming = nil
    }
}
