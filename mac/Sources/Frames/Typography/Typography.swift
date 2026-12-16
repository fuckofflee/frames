import SwiftUI
import UniformTypeIdentifiers
import FramesCore

/// Finds the font a specimen refers to, loading it from its file when it isn't installed.
@MainActor
enum FontLoader {
    private static var loaded: Set<String> = []

    static func font(_ specimen: FontSpecimen, size: CGFloat) -> NSFont {
        if let path = specimen.path, loaded.insert(path).inserted { FontCatalog.register(URL(fileURLWithPath: path)) }
        return NSFont(name: specimen.postScript, size: size) ?? NSFont.systemFont(ofSize: size)
    }
}

/// A typeface's name above a line of sample text set in it.
struct FontSpecimenView: View {
    let specimen: FontSpecimen
    let scale: CGFloat

    var body: some View {
        let available = specimen.path.map { FileManager.default.fileExists(atPath: $0) } ?? true
        VStack(alignment: .leading, spacing: 4 * scale) {
            Text(specimen.title + (available ? "" : String(localized: " (file not found)")))
                .font(.system(size: 11 * min(scale, 1.6)))
                .foregroundStyle(.secondary)
            // Black on white and white on black side by side: type looks heavier light on dark.
            HStack(alignment: .top, spacing: 6 * scale) {
                sample(ink: .black, paper: .white)
                sample(ink: .white, paper: .black)
            }
        }
        .padding(.top, 2)
    }

    private func sample(ink: Color, paper: Color) -> some View {
        Text(specimen.sample)
            .font(Font(FontLoader.font(specimen, size: max(specimen.points * scale, 1))))
            .foregroundStyle(ink)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .padding(8 * scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 6 * scale, style: .continuous).fill(paper))
            .overlay(RoundedRectangle(cornerRadius: 6 * scale, style: .continuous).strokeBorder(.gray.opacity(0.3), lineWidth: 0.5))
    }
}

/// Picks typefaces that are already installed on this Mac.
struct InstalledFontsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let add: ([FontSpecimen]) -> Void
    @State private var query = ""
    @State private var chosen: Set<String> = []

    private static let families = NSFontManager.shared.availableFontFamilies

    var body: some View {
        let shown = Self.families.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        VStack(alignment: .leading, spacing: 12) {
            Text("Installed Fonts").font(.headline)
            TextField("Search", text: $query)
            List(shown, id: \.self) { family in
                Button {
                    if !chosen.insert(family).inserted { chosen.remove(family) }
                } label: {
                    HStack {
                        Text(family).font(Font(NSFont(name: family, size: 14) ?? .systemFont(ofSize: 14)))
                        Spacer()
                        if chosen.contains(family) { Image(systemName: "checkmark") }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(height: 300)
            HStack {
                Text("\(String(chosen.count)) chosen").foregroundStyle(.secondary).font(.caption)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    add(chosen.sorted().flatMap(Self.specimens(of:)))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    /// Every style of a family, to a sensible number.
    static func specimens(of family: String) -> [FontSpecimen] {
        let members = NSFontManager.shared.availableMembers(ofFontFamily: family) ?? []
        return members.prefix(12).compactMap { member in
            guard let name = member.first as? String else { return nil }
            return FontSpecimen(postScript: name, family: family, style: member.count > 1 ? (member[1] as? String ?? "") : "")
        }
    }
}
