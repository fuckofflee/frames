import AppKit
import FramesCore

/// Board elements copied with ⌘C travel on the pasteboard as JSON under their own type,
/// so copying anything else, in Frames or another app, replaces them.
@MainActor
enum ElementClipboard {
    static let type = NSPasteboard.PasteboardType("local.frames.elements")

    struct Copied: Codable {
        /// The section they came from, so pasting there puts them beside the originals.
        var section: UUID
        var elements: BoardElements
    }

    /// Puts the chosen elements of a section on the pasteboard. Text on them goes along as plain text.
    static func copy(_ ids: Set<UUID>, from address: SectionAddress, store: LibraryStore) -> Bool {
        guard !ids.isEmpty, let section = store.library.section(at: address) else { return false }
        let elements = section.elements(ids)
        guard !elements.isEmpty,
              let data = try? JSONEncoder().encode(Copied(section: address.section, elements: elements)) else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(data, forType: type)
        var words: [String] = []
        for item in elements.items {
            if case .text(let text, _) = item.content { words.append(text) }
            if !item.note.isEmpty { words.append(item.note) }
        }
        words += elements.frames.map(\.note).filter { !$0.isEmpty }
        if !words.isEmpty { pasteboard.setString(words.joined(separator: "\n\n"), forType: .string) }
        return true
    }

    /// The elements on the pasteboard, if the last thing copied was board elements.
    static var copied: Copied? {
        NSPasteboard.general.data(forType: type).flatMap { try? JSONDecoder().decode(Copied.self, from: $0) }
    }

    /// Adds copies of the pasteboard's elements to a section. Returns the ids of what was added.
    static func paste(_ copied: Copied, into address: SectionAddress, at spot: TransferSpot?, store: LibraryStore) -> [UUID] {
        var added: [UUID] = []
        store.edit { added = $0.place(copied.elements, in: address, at: spot).added }
        return added
    }
}
