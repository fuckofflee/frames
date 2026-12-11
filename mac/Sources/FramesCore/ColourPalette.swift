import Foundation

public struct PaletteColor: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var hex: String
    public var name: String?

    public init(hex: String, name: String? = nil) {
        self.hex = hex
        self.name = name
    }
}

public struct PaletteCategory: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var colors: [PaletteColor] = []

    public init(name: String) { self.name = name }

    /// Squares shown: every colour plus empty boxes to fill, in rows of `row`.
    public func slots(row: Int) -> Int {
        let row = max(row, 1)
        return max(row, (colors.count / row + 1) * row)
    }
}

/// Colours kept in boxes, grouped under names the user chooses.
public struct ColourPalette: Codable, Equatable, Sendable {
    public var categories: [PaletteCategory]

    public init(categories: [PaletteCategory]) { self.categories = categories }

    public static var starter: ColourPalette {
        ColourPalette(categories: [PaletteCategory(name: "Main colours"), PaletteCategory(name: "Accents")])
    }

    /// Returns each old id with its new one.
    @discardableResult
    public mutating func renewIdentifiers() -> [UUID: UUID] {
        var map: [UUID: UUID] = [:]
        for c in categories.indices {
            categories[c].id = UUID()
            for k in categories[c].colors.indices {
                let new = UUID()
                map[categories[c].colors[k].id] = new
                categories[c].colors[k].id = new
            }
        }
        return map
    }

    /// Puts colours in the first category, or the one given.
    @discardableResult
    public mutating func add(_ hexes: [String], to category: UUID? = nil) -> UUID? {
        if categories.isEmpty { categories = [PaletteCategory(name: "Colours")] }
        let target = categories.firstIndex { $0.id == category } ?? 0
        for hex in hexes {
            guard let valid = HexColor(hex)?.string else { continue }
            if !categories[target].colors.contains(where: { $0.hex == valid }) {
                categories[target].colors.append(PaletteColor(hex: valid))
            }
        }
        return categories[target].id
    }

    public mutating func move(_ colour: UUID, to category: UUID, at index: Int? = nil) {
        guard let from = categories.firstIndex(where: { $0.colors.contains { $0.id == colour } }),
              let to = categories.firstIndex(where: { $0.id == category }),
              let k = categories[from].colors.firstIndex(where: { $0.id == colour }) else { return }
        let moved = categories[from].colors.remove(at: k)
        let at = min(max(index ?? categories[to].colors.count, 0), categories[to].colors.count)
        categories[to].colors.insert(moved, at: at)
    }

    public mutating func remove(_ colour: UUID) {
        for c in categories.indices { categories[c].colors.removeAll { $0.id == colour } }
    }

    public mutating func update(_ colour: UUID, _ change: (inout PaletteColor) -> Void) {
        for c in categories.indices {
            if let k = categories[c].colors.firstIndex(where: { $0.id == colour }) { change(&categories[c].colors[k]) }
        }
    }

    @discardableResult
    public mutating func addCategory(named name: String) -> UUID {
        let category = PaletteCategory(name: name)
        categories.append(category)
        return category.id
    }

    public mutating func moveCategory(_ id: UUID, to index: Int) {
        guard let from = categories.firstIndex(where: { $0.id == id }) else { return }
        let moved = categories.remove(at: from)
        categories.insert(moved, at: min(max(index, 0), categories.count))
    }
}

extension Project {
    /// The palette that colours should go to: the open one, else the first, else a new one.
    @discardableResult
    public mutating func addToPalette(_ hexes: [String], category: UUID? = nil) -> (section: UUID, category: UUID?) {
        let target = sections.first { $0.id == selectedSectionID && $0.kind == .palette }
            ?? sections.first { $0.kind == .palette }
        let id = target?.id ?? addSection(.palette, named: "Colour Palette")
        var used: UUID?
        updateSection(id) { section in
            guard case .palette(var palette) = section.content else { return }
            used = palette.add(hexes, to: category)
            section.content = .palette(palette)
        }
        return (id, used)
    }
}
