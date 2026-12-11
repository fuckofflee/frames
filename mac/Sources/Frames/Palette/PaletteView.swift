import SwiftUI
import UniformTypeIdentifiers
import FramesCore

/// Colours kept in square boxes, under category names the user chooses.
struct PaletteView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.accent) private var accent
    let projectID: UUID
    let sectionID: UUID
    let palette: ColourPalette

    @State private var active: UUID?
    @State private var editing: UUID?
    @State private var newColour = Color.accentColor
    @State private var showsNewColour = false
    @State private var hovered: UUID?

    private static let boxesPerRow = 6

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                ForEach(palette.categories) { category in categoryView(category) }
                Button { addCategory() } label: { Label("Add category", systemImage: "plus") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            .padding(32)
            .padding(.bottom, 60)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity)
            .background(OverlayScrollers())
        }
        .overlay(alignment: .bottomTrailing) { controls }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            // Pictures dropped on empty space give their colours to the active category.
            receive(providers, into: currentCategory.id)
        }
    }

    private var currentCategory: PaletteCategory {
        palette.categories.first { $0.id == active } ?? palette.categories.first ?? PaletteCategory(name: "Colours")
    }

    // MARK: Categories

    private func categoryView(_ category: PaletteCategory) -> some View {
        let isActive = category.id == currentCategory.id
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal").font(.system(size: 10)).foregroundStyle(.tertiary)
                    .draggable("category:\(category.id.uuidString)")
                    .help("Drag to reorder")
                TextField("Category name", text: Binding(
                    get: { category.name },
                    set: { name in editPalette("name-\(category.id)") { p in
                        if let i = p.categories.firstIndex(where: { $0.id == category.id }) { p.categories[i].name = name }
                    } }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .semibold))
                    .fixedSize()
                Text("\(category.colors.count)").font(.system(size: 11)).foregroundStyle(.tertiary)
                Circle().fill(accent).frame(width: 7, height: 7).opacity(isActive ? 1 : 0)
                    .help("New colours go here")
                Spacer()
                if palette.categories.count > 1 {
                    Button { editPalette { p in p.categories.removeAll { $0.id == category.id } } } label: {
                        Image(systemName: "xmark").font(.system(size: 10))
                    }
                    .buttonStyle(.plain).foregroundStyle(.tertiary).help("Remove category")
                }
            }
            .contextMenu {
                Button("Copy All Colours") {
                    copyText(category.colors.map(\.hex).joined(separator: "\n"))
                    store.announce(String(localized: "\(category.name.isEmpty ? String(localized: "Colours") : category.name) copied"))
                }
                .disabled(category.colors.isEmpty)
                Button("Copy as CSS") {
                    copyText(Self.css(category.name, category.colors.map(\.hex)))
                    store.announce(String(localized: "\("CSS") copied"))
                }
                .disabled(category.colors.isEmpty)
            }
            .dropDestination(for: String.self) { items, _ in
                guard let id = items.first.flatMap({ Self.id(of: $0, prefix: "category:") }),
                      let at = palette.categories.firstIndex(where: { $0.id == category.id }) else { return false }
                withAnimation(.snappy) { editPalette { $0.moveCategory(id, to: at) } }
                return true
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 130), spacing: 14)], alignment: .leading, spacing: 14) {
                ForEach(category.colors) { colour in box(colour, in: category) }
                ForEach(0..<(category.slots(row: Self.boxesPerRow) - category.colors.count), id: \.self) { n in
                    emptyBox(in: category, index: category.colors.count + n)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { active = category.id }
        .dropDestination(for: URL.self) { urls, _ in
            addColours(from: urls, to: category.id)
            return !urls.isEmpty
        }
    }

    /// A category as CSS custom properties, such as --dusk-1: #2B2D42.
    static func css(_ name: String, _ hexes: [String]) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        var slug = ""
        for ch in folded { if ch.isASCII && (ch.isLetter || ch.isNumber) { slug.append(ch) } else if !slug.hasSuffix("-") { slug.append("-") } }
        slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if slug.isEmpty { slug = "colour" }
        let lines = hexes.enumerated().map { "  --\(slug)-\($0.offset + 1): \($0.element);" }
        return ":root {\n" + lines.joined(separator: "\n") + "\n}"
    }

    private func box(_ colour: PaletteColor, in category: PaletteCategory) -> some View {
        let value = HexColor(colour.hex)
        let light = value.map { 0.299 * $0.red + 0.587 * $0.green + 0.114 * $0.blue > 0.6 } ?? true
        let index = category.colors.firstIndex { $0.id == colour.id } ?? 0
        return RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(value.map { Color($0) } ?? .gray)
            .aspectRatio(1, contentMode: .fit)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline))
            .overlay(alignment: .bottomLeading) {
                Text(colour.name ?? colour.hex)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(light ? .black : .white)
                    .lineLimit(1)
                    .padding(6)
            }
            .overlay(alignment: .topTrailing) {
                if hovered == colour.id {
                    Image(systemName: "ellipsis").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(light ? .black : .white).padding(6)
                }
            }
            .scaleEffect(hovered == colour.id ? 1.03 : 1)
            .animation(.easeOut(duration: 0.12), value: hovered)
            .onHover { hovered = $0 ? colour.id : nil }
            .onTapGesture { active = category.id; editing = colour.id }
            .popover(isPresented: Binding(get: { editing == colour.id }, set: { if !$0 { editing = nil } })) {
                editor(colour)
            }
            .contextMenu {
                Button("Copy \(colour.hex)") { copyText(colour.hex) }
                Button("Edit…") { editing = colour.id }
                moveMenu(colour, from: category)
                Divider()
                Button("Delete", role: .destructive) { editPalette { $0.remove(colour.id) } }
            }
            .draggable("swatch:\(colour.id.uuidString)")
            .dropDestination(for: String.self) { items, _ in
                guard let id = items.first.flatMap({ Self.id(of: $0, prefix: "swatch:") }) else { return false }
                withAnimation(.snappy) { editPalette { $0.move(id, to: category.id, at: index) } }
                return true
            }
            .accessibilityLabel("Colour \(colour.hex)")
    }

    private func emptyBox(in category: PaletteCategory, index: Int) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            .aspectRatio(1, contentMode: .fit)
            .contentShape(Rectangle())
            .onTapGesture { active = category.id }
            .dropDestination(for: String.self) { items, _ in
                guard let id = items.first.flatMap({ Self.id(of: $0, prefix: "swatch:") }) else { return false }
                withAnimation(.snappy) { editPalette { $0.move(id, to: category.id) } }
                return true
            }
    }

    private func moveMenu(_ colour: PaletteColor, from category: PaletteCategory) -> some View {
        Menu("Move to") {
            ForEach(palette.categories.filter { $0.id != category.id }) { other in
                Button(other.name) { editPalette { $0.move(colour.id, to: other.id) } }
            }
        }
    }

    private func editor(_ colour: PaletteColor) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(colour.hex).font(.system(size: 14, design: .monospaced))
            TextField("Name (optional)", text: Binding(
                get: { colour.name ?? "" },
                set: { name in editPalette("colour-name-\(colour.id)") { $0.update(colour.id) { $0.name = name.isEmpty ? nil : name } } }))
            ColorPicker("Colour", selection: Binding(
                get: { Color(HexColor(colour.hex) ?? HexColor(red: 0, green: 0, blue: 0)) },
                set: { if let hex = $0.hexString { editPalette("colour-\(colour.id)") { $0.update(colour.id) { $0.hex = hex } } } }),
                supportsOpacity: false)
            HStack {
                Button("Copy hex") { copyText(colour.hex) }
                Spacer()
                Button("Delete", role: .destructive) { editing = nil; editPalette { $0.remove(colour.id) } }
            }
        }
        .padding(14)
        .frame(width: 240)
    }

    // MARK: Bar

    private var controls: some View {
        FloatingBar {
            BarButton(symbol: "eyedropper", help: "Pick a colour from anywhere on screen") { pickFromScreen() }
            BarButton(symbol: "plus.square", help: "Add a colour") { showsNewColour = true }
                .popover(isPresented: $showsNewColour) {
                    VStack(spacing: 12) {
                        ColorPicker("Colour", selection: $newColour, supportsOpacity: false)
                        Button("Add to “\(currentCategory.name)”") {
                            if let hex = newColour.hexString { editPalette { $0.add([hex], to: currentCategory.id) } }
                            showsNewColour = false
                        }
                        .buttonStyle(AccentButtonStyle())
                    }
                    .padding(16).frame(width: 240)
                }
            BarButton(symbol: "photo", help: "Take the colours of a picture") {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.image]
                panel.allowsMultipleSelection = true
                if panel.runModal() == .OK { addColours(from: panel.urls, to: currentCategory.id) }
            }
            Divider().frame(height: 14)
            BarButton(symbol: "rectangle.stack.badge.plus", help: "Add a category", action: addCategory)
            BarButton(symbol: "square.and.arrow.up", help: "Export as image (⌘E)") { FileActions.exportSection(store: store) }
            Text("→ \(currentCategory.name)").lineLimit(1).frame(maxWidth: 140)
        }
    }

    // MARK: Actions

    private func editPalette(_ key: String? = nil, _ change: (inout ColourPalette) -> Void) {
        store.editPalette(sectionID, in: projectID, coalescing: key, change)
    }

    private func addCategory() {
        var created: UUID?
        editPalette { created = $0.addCategory(named: "New category") }
        active = created
    }

    private func pickFromScreen() {
        let target = currentCategory.id
        NSColorSampler().show { picked in
            guard let picked, let hex = Color(nsColor: picked).hexString else { return }
            Task { @MainActor in
                copyText(hex)
                editPalette { $0.add([hex], to: target) }
            }
        }
    }

    private func receive(_ providers: [NSItemProvider], into category: UUID) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in addColours(from: [url], to: category) }
            }
        }
        return accepted
    }

    /// Takes the dominant colours of each picture into a category.
    private func addColours(from urls: [URL], to category: UUID) {
        Task {
            let hexes = await Task.detached {
                urls.flatMap { url -> [String] in
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: 320] as CFDictionary) else { return [] }
                    return PaletteExtractor.colors(in: image).map(\.string)
                }
            }.value
            if hexes.isEmpty { store.warning = String(localized: "No picture was found to take colours from.") }
            else { editPalette { $0.add(hexes, to: category) } }
        }
    }

    private static func id(of text: String, prefix: String) -> UUID? {
        text.hasPrefix(prefix) ? UUID(uuidString: String(text.dropFirst(prefix.count))) : nil
    }
}
