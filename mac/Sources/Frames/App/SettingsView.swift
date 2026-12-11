import SwiftUI
import UniformTypeIdentifiers
import FramesCore

struct SettingsView: View {
    @Environment(LibraryStore.self) private var store
    @AppStorage(Preference.theme) private var theme = AppTheme.system
    @AppStorage(Preference.accent) private var accent = ""
    @AppStorage(AppBackground.fileKey) private var background = ""
    @AppStorage(AppBackground.dimKey) private var dim = 0.35
    @AppStorage("language") private var language = "system"
    @AppStorage(Updater.automaticKey) private var checksForUpdates = true
    @State private var problem: String?

    private static let palette: [(name: String, hex: String)] = [
        ("Yellow", "#EDFF00"), ("Blue", "#0A84FF"), ("Purple", "#8E5CD9"), ("Pink", "#E8508B"),
        ("Red", "#D64541"), ("Orange", "#E8862E"), ("Green", "#3FA66A"), ("Graphite", "#8C8C8C"),
    ]

    var body: some View {
        Form {
            Picker("Theme", selection: $theme) {
                ForEach(AppTheme.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue.capitalized)).tag($0) }
            }
            .pickerStyle(.segmented)

            Picker("Language", selection: $language) {
                Text("System").tag("system")
                // Each language is named in itself, so it can be found from any other.
                Text(verbatim: "English").tag("en")
                Text(verbatim: "Français").tag("fr")
                Text(verbatim: "Español").tag("es")
                Text(verbatim: "Deutsch").tag("de")
                Text(verbatim: "Italiano").tag("it")
            }
            .onChange(of: language) { _, choice in
                // macOS reads this when an app starts.
                if choice == "system" { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
                else { UserDefaults.standard.set([choice], forKey: "AppleLanguages") }
            }
            Text("Quit and reopen Frames to change the language.")
                .font(.caption).foregroundStyle(.secondary)

            LabeledContent("Accent") {
                HStack(spacing: 6) {
                    swatch("Match macOS", hex: "")
                    ForEach(Self.palette, id: \.hex) { swatch($0.name, hex: $0.hex) }
                }
            }

            ColorPicker("Custom accent", selection: custom, supportsOpacity: false)

            Section("Tour") {
                LabeledContent("A walk through every part of the window") {
                    Button("Show Tour") { Tour.shared.start() }
                }
                LabeledContent("Keyboard Shortcuts") {
                    Button("Show") {
                        NSApp.keyWindow?.close()
                        store.showsShortcuts = true
                    }
                }
            }

            Section("Updates") {
                Toggle("Check for updates automatically", isOn: $checksForUpdates)
                LabeledContent(String(localized: "Version \(Updater.currentVersion.description)")) {
                    Button("Check for Updates…") { Task { await Updater.shared.check(manual: true) } }
                }
                Text("Updating replaces the app only. Your projects and files stay as they are.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Background picture") {
                HStack {
                    Button(background.isEmpty ? "Choose Picture…" : "Change Picture…", action: choosePicture)
                    if !background.isEmpty { Button("Remove") { AppBackground.clear() } }
                }
                if !background.isEmpty {
                    LabeledContent("Dimming") { Slider(value: $dim, in: 0...0.9).frame(width: 180) }
                }
                Text(LocalizedStringKey(problem ?? "Shown behind the sidebar and around the workspace, never inside it."))
                    .font(.caption).foregroundStyle(problem == nil ? Color.secondary : Color.red)
            }

            StorageSettings()

            ArenaSettings()
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try AppBackground.choose(url); problem = nil }
        catch { problem = "That file couldn't be used as a picture." }
    }

    private var custom: Binding<Color> {
        Binding(get: { .accent(from: accent) }, set: { if let hex = $0.hexString { accent = hex } })
    }

    private func swatch(_ name: String, hex: String) -> some View {
        let selected = accent.caseInsensitiveCompare(hex) == .orderedSame
        return Button { accent = hex } label: {
            Circle()
                .fill(hex.isEmpty
                      ? AnyShapeStyle(AngularGradient(colors: [.red, .yellow, .green, .blue, .purple, .red], center: .center))
                      : AnyShapeStyle(Color.accent(from: hex)))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.15)))
                .frame(width: 18, height: 18)
                .padding(3)
                .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0.7 : 0), lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .help(LocalizedStringKey(name))
        .accessibilityLabel(LocalizedStringKey(name))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Whether pictures are kept as JPEG XL, and converting those already stored.
private struct StorageSettings: View {
    @Environment(LibraryStore.self) private var store
    @AppStorage(ImageCompressor.preferenceKey) private var compresses = true
    @AppStorage(ImageCompressor.previewPreferenceKey) private var keepsPreviews = true
    @State private var confirming = false
    @State private var result: String?

    var body: some View {
        Section("Storage") {
            Toggle("Store new pictures as JPEG XL", isOn: $compresses)
            Text("JPEG files are recompressed without any loss. Other pictures are stored at a quality you can't tell apart from the original.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Keep only a preview of large web pictures", isOn: $keepsPreviews)
                .disabled(!compresses)
            Text("Pictures added from a web page or Are.na are kept at board size. The full picture is downloaded again when you zoom in or present. If the link stops working, the preview stays.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Convert Existing Pictures…") { confirming = true }
                    .disabled(store.activity != nil)
                if let result { Text(result).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .confirmationDialog("Convert every stored picture to JPEG XL?", isPresented: $confirming) {
            Button("Convert") { convert() }
        } message: {
            Text("The original files are replaced, and Undo forgets earlier changes. Large web pictures are checked online first. This can take a few minutes.")
        }
    }

    private func convert() {
        store.activity = String(localized: "Converting pictures…")
        result = nil
        let arena = ArenaSession.shared.client
        Task {
            var saved = await store.compressLibrary()
            if keepsPreviews {
                store.activity = String(localized: "Checking web pictures…")
                saved += await store.keepPreviewsOfWebPictures { try await arena.mediaFile(for: $0) }
            }
            store.activity = nil
            let size = ByteCountFormatter.string(fromByteCount: Int64(saved), countStyle: .file)
            result = String(localized: "\(size) saved")
        }
    }
}
