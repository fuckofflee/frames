import SwiftUI
import FramesCore

/// A small dialog belonging to a board.
enum BoardSheet: Identifiable {
    case info(AssetRef)
    case palette(AssetRef, item: UUID?)
    case shot(frame: UUID)
    case sketch(frame: UUID)

    var id: String {
        switch self {
        case .info(let a): "info-\(a.fileName)"
        case .palette(let a, _): "palette-\(a.fileName)"
        case .shot(let id): "shot-\(id)"
        case .sketch(let id): "sketch-\(id)"
        }
    }
}

struct SheetFrame<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(LocalizedStringKey(title)).font(.headline)
            content
            HStack {
                Spacer()
                Button("Done") { endTextEditing(); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

/// Source, author and tags of a stored file.
struct InfoSheet: View {
    @Environment(LibraryStore.self) private var store
    let asset: AssetRef
    @State private var tags = ""

    var body: some View {
        let info = store.library.info(for: asset)
        SheetFrame(title: "Details & Tags") {
            Form {
                TextField("Title", text: binding(\.title))
                TextField("Author", text: binding(\.author))
                TextField("Source", text: source)
                TextField("Tags, separated by commas", text: $tags)
                    .onChange(of: tags) { _, new in
                        change(key: "tags") { $0.tags = AssetInfo.tags(from: new) }
                    }
            }
            if let url = info.source, ["https", "http"].contains(url.scheme) {
                Link("Open source page", destination: url).font(.system(size: 12))
            }
            Text("\(asset.pixelWidth) × \(asset.pixelHeight)").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { tags = (info.tags ?? []).joined(separator: ", ") }
    }

    private func change(key: String, _ edit: (inout AssetInfo) -> Void) {
        var info = store.library.info(for: asset)
        edit(&info)
        store.edit(coalescing: "info-\(key)-\(asset.fileName)") { $0.setInfo(info, for: asset.fileName) }
    }

    private func binding(_ path: WritableKeyPath<AssetInfo, String?>) -> Binding<String> {
        Binding(get: { store.library.info(for: asset)[keyPath: path] ?? "" },
                set: { v in change(key: "\(path.hashValue)") { $0[keyPath: path] = v.isEmpty ? nil : v } })
    }

    private var source: Binding<String> {
        Binding(get: { store.library.info(for: asset).source?.absoluteString ?? "" },
                set: { v in change(key: "source") { $0.source = v.isEmpty ? nil : URL(string: v) } })
    }
}

struct ShotSheet: View {
    @Binding var shot: ShotDetails

    var body: some View {
        SheetFrame(title: "Shot Details") {
            Form {
                row("Shot size", $shot.size, ["Extreme wide", "Wide", "Full", "Medium wide", "Medium",
                                              "Medium close-up", "Close-up", "Extreme close-up", "Insert"])
                row("Lens", $shot.lens, ["18mm", "24mm", "35mm", "50mm", "85mm", "135mm"])
                row("Movement", $shot.movement, ["Static", "Pan", "Tilt", "Dolly in", "Dolly out", "Tracking",
                                                 "Handheld", "Crane", "Zoom"])
                TextField("Seconds on screen", value: $shot.duration, format: .number,
                          prompt: Text("\(Int(Timeline.defaultDuration))"))
            }
        }
    }

    private func row(_ title: String, _ text: Binding<String>, _ presets: [String]) -> some View {
        HStack {
            TextField(LocalizedStringKey(title), text: text)
            Menu("") { ForEach(presets, id: \.self) { p in Button(p) { endTextEditing(); text.wrappedValue = p } } }
                .frame(width: 24)
                .menuStyle(.borderlessButton)
        }
    }
}

/// Main colours of an image, or of the frame a playing video shows, within its crop.
struct PaletteSheet: View {
    @Environment(LibraryStore.self) private var store
    let asset: AssetRef
    var crop: CGRect?
    let add: ([String]) -> Void
    @State private var colors: [HexColor] = []
    @State private var copied: String?

    var body: some View {
        SheetFrame(title: "Colour Palette") {
            HStack(spacing: 8) {
                ForEach(colors, id: \.string) { color in
                    Button { copyText(color.string); copied = color.string } label: {
                        VStack(spacing: 4) {
                            Rectangle().fill(Color(color)).frame(height: 56)
                                .overlay(Rectangle().strokeBorder(Theme.hairline))
                            Text(color.string).font(.system(size: 9, design: .monospaced))
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Copy \(color.string)")
                }
            }
            .frame(minHeight: 76)
            HStack {
                Button("Add to Palette") { add(colors.map(\.string)) }.disabled(colors.isEmpty)
                Spacer()
                Text(copied.map { String(localized: "Copied \($0)") } ?? String(localized: "Click a colour to copy it")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .task {
            let (cache, asset, crop) = (store.thumbnails, asset, crop)
            let shown = await NowShowing.frame(of: asset.fileName)
            colors = await Task.detached {
                let image = shown ?? cache.image(asset, bucket: 640)
                return image.map { PaletteExtractor.colors(in: $0, crop: crop) } ?? []
            }.value
        }
    }
}

@MainActor func copyText(_ string: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(string, forType: .string)
}

/// "Copy To" and "Move To" menus listing every other section.
struct SendMenu: View {
    let store: LibraryStore
    let from: SectionAddress
    let ids: Set<UUID>

    var body: some View {
        menu("Copy To", move: false)
        menu("Move To", move: true)
    }

    private func menu(_ title: String, move: Bool) -> some View {
        Menu(LocalizedStringKey(title)) {
            ForEach(store.library.projects) { project in
                Menu(project.name) {
                    ForEach(project.sections.filter { $0.id != from.section && $0.kind != .palette }) { section in
                        Button(section.name) {
                            var arrived = 0
                            store.edit {
                                arrived = $0.transfer(ids, from: from,
                                                      to: SectionAddress(project: project.id, section: section.id), move: move)
                            }
                            if arrived < ids.count {
                                store.warning = String(localized: "Text and colour chips can only go on moodboards, so they stayed here.")
                            }
                        }
                    }
                }
            }
        }
    }
}
