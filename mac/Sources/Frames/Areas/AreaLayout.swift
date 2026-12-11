import AppKit
import FramesCore
import SwiftUI

/// What an area of the window shows. Like Blender's editors: any area can become any kind.
enum AreaKind: String, Codable, CaseIterable {
    /// A section of the project: the one picked in the tab bar, or one chosen for this area.
    case board
    /// Websites and Are.na, to collect references.
    case browse
    /// The project's notes.
    case notes

    var title: LocalizedStringKey {
        switch self {
        case .board: "Board"
        case .browse: "Research"
        case .notes: "Notes"
        }
    }

    var symbol: String {
        switch self {
        case .board: "square.grid.2x2"
        case .browse: "globe"
        case .notes: "note.text"
        }
    }
}

struct Area: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: AreaKind
    /// For a board: the section it keeps showing, or nil to follow the tab bar.
    var sectionID: UUID?
}

enum AreaAxis: String, Codable {
    /// Side by side.
    case horizontal
    /// One above the other.
    case vertical
}

/// The window's areas: one area, or a split into two smaller layouts.
indirect enum AreaNode: Codable, Equatable {
    case leaf(Area)
    /// `fraction` is the share of the first part, left or top.
    case split(id: UUID, axis: AreaAxis, fraction: Double, first: AreaNode, second: AreaNode)

    var leaves: [Area] {
        switch self {
        case .leaf(let area): [area]
        case .split(_, _, _, let first, let second): first.leaves + second.leaves
        }
    }

    /// Replaces the area `id` with `node`.
    func replacing(_ id: UUID, with node: AreaNode) -> AreaNode {
        switch self {
        case .leaf(let area): area.id == id ? node : self
        case .split(let sid, let axis, let fraction, let first, let second):
            .split(id: sid, axis: axis, fraction: fraction,
                   first: first.replacing(id, with: node), second: second.replacing(id, with: node))
        }
    }

    /// Without the area `id`: its neighbour takes its room. Nil when this is that area.
    func removing(_ id: UUID) -> AreaNode? {
        switch self {
        case .leaf(let area): return area.id == id ? nil : self
        case .split(let sid, let axis, let fraction, let first, let second):
            guard let a = first.removing(id) else { return second }
            guard let b = second.removing(id) else { return first }
            return .split(id: sid, axis: axis, fraction: fraction, first: a, second: b)
        }
    }

    func settingFraction(_ id: UUID, to value: Double) -> AreaNode {
        switch self {
        case .leaf: self
        case .split(let sid, let axis, let fraction, let first, let second):
            .split(id: sid, axis: axis, fraction: sid == id ? value : fraction,
                   first: first.settingFraction(id, to: value), second: second.settingFraction(id, to: value))
        }
    }

    func updating(_ id: UUID, _ change: (inout Area) -> Void) -> AreaNode {
        switch self {
        case .leaf(var area):
            if area.id == id { change(&area) }
            return .leaf(area)
        case .split(let sid, let axis, let fraction, let first, let second):
            return .split(id: sid, axis: axis, fraction: fraction,
                          first: first.updating(id, change), second: second.updating(id, change))
        }
    }
}

/// A named arrangement of areas. The tabs above the areas switch between them, and any change
/// to the areas is kept in the preset showing.
struct LayoutPreset: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var root: AreaNode
}

/// The window's layout presets, kept between launches.
@MainActor @Observable
final class AreaStore {
    static let shared = AreaStore()
    private static let key = "layoutPresets"
    private static let currentKey = "layoutPreset"
    private static let oldKey = "areaLayout"

    var presets: [LayoutPreset] { didSet { save() } }
    var currentID: UUID { didSet { UserDefaults.standard.set(currentID.uuidString, forKey: Self.currentKey) } }
    /// The area filling the whole window for now, if any.
    var maximized: UUID?
    /// The board area clicked last, which the browser adds to.
    var lastBoard: UUID?
    /// The board area under the pointer.
    @ObservationIgnored var hoveredBoard: UUID?
    @ObservationIgnored var clicks: Any?

    var current: LayoutPreset { presets.first { $0.id == currentID } ?? presets[0] }

    /// The areas of the preset showing.
    var root: AreaNode {
        get { current.root }
        set {
            guard let index = presets.firstIndex(where: { $0.id == currentID }) ?? presets.indices.first else { return }
            presets[index].root = newValue
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        var presets = (defaults.data(forKey: Self.key)).flatMap { try? JSONDecoder().decode([LayoutPreset].self, from: $0) } ?? []
        if presets.isEmpty {
            presets = Self.starters
            // The single layout from before presets becomes the first one.
            if let data = defaults.data(forKey: Self.oldKey), let saved = try? JSONDecoder().decode(AreaNode.self, from: data) {
                presets[0].root = saved
            }
        }
        self.presets = presets
        let saved = defaults.string(forKey: Self.currentKey).flatMap(UUID.init(uuidString:))
        currentID = presets.first { $0.id == saved }?.id ?? presets[0].id
        save()
        watchClicks()
    }

    /// The three presets a new window starts with.
    static var starters: [LayoutPreset] {
        let board = { AreaNode.leaf(Area(kind: .board)) }
        return [
            LayoutPreset(name: String(localized: "Board"), root: board()),
            LayoutPreset(name: String(localized: "Research"),
                         root: .split(id: UUID(), axis: .horizontal, fraction: 0.62, first: board(), second: .leaf(Area(kind: .browse)))),
            LayoutPreset(name: String(localized: "Writing"),
                         root: .split(id: UUID(), axis: .horizontal, fraction: 0.4, first: .leaf(Area(kind: .notes)), second: board())),
        ]
    }

    private func save() {
        if let data = try? JSONEncoder().encode(presets) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    // MARK: Presets

    func select(_ id: UUID) {
        guard id != currentID, presets.contains(where: { $0.id == id }) else { return }
        maximized = nil
        currentID = id
    }

    /// A new preset, starting as a copy of the one showing. Returns its id.
    @discardableResult func addPreset() -> UUID {
        let names = Set(presets.map(\.name))
        var number = presets.count + 1
        var name = String(localized: "Layout \(String(number))")
        while names.contains(name) { number += 1; name = String(localized: "Layout \(String(number))") }
        let preset = LayoutPreset(name: name, root: root.renewed())
        presets.append(preset)
        select(preset.id)
        return preset.id
    }

    func duplicatePreset(_ id: UUID) {
        guard let index = presets.firstIndex(where: { $0.id == id }) else { return }
        let copy = LayoutPreset(name: String(localized: "\(presets[index].name) Copy"), root: presets[index].root.renewed())
        presets.insert(copy, at: index + 1)
        select(copy.id)
    }

    func renamePreset(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[index].name = trimmed
    }

    /// Removes a preset; the last one stays.
    func deletePreset(_ id: UUID) {
        guard presets.count > 1, let index = presets.firstIndex(where: { $0.id == id }) else { return }
        let wasCurrent = id == currentID
        presets.remove(at: index)
        if wasCurrent { maximized = nil; currentID = presets[min(index, presets.count - 1)].id }
    }

    func movePreset(_ id: UUID, before target: UUID) {
        guard id != target, let from = presets.firstIndex(where: { $0.id == id }) else { return }
        let preset = presets.remove(at: from)
        let to = presets.firstIndex { $0.id == target } ?? presets.count
        presets.insert(preset, at: to)
    }

    // MARK: Areas

    var isSingle: Bool { root.leaves.count == 1 }
    var hasBrowse: Bool { root.leaves.contains { $0.kind == .browse } }

    /// Halves the area: the new half, right or below, shows the same thing.
    func split(_ id: UUID, axis: AreaAxis) {
        guard let area = root.leaves.first(where: { $0.id == id }) else { return }
        var copy = area
        copy.id = UUID()
        maximized = nil
        root = root.replacing(id, with: .split(id: UUID(), axis: axis, fraction: 0.5, first: .leaf(area), second: .leaf(copy)))
    }

    /// Joins the area into its neighbour. The last area stays.
    func close(_ id: UUID) {
        guard let rest = root.removing(id) else { return }
        if maximized == id { maximized = nil }
        root = rest
    }

    func setKind(_ id: UUID, _ kind: AreaKind) {
        root = root.updating(id) { $0.kind = kind; if kind != .board { $0.sectionID = nil } }
    }

    func setSection(_ id: UUID, _ sectionID: UUID?) {
        root = root.updating(id) { $0.kind = .board; $0.sectionID = sectionID }
    }

    func setFraction(_ splitID: UUID, _ fraction: Double) {
        root = root.settingFraction(splitID, to: fraction)
    }

    func toggleMaximized(_ id: UUID) { maximized = maximized == id ? nil : id }

    /// ⇧⌘A: closes every Browse area, or opens one on the right.
    func toggleBrowse() {
        maximized = nil
        if hasBrowse {
            for area in root.leaves where area.kind == .browse {
                if let rest = root.removing(area.id) { root = rest } else { setKind(area.id, .board) }
            }
        } else {
            root = .split(id: UUID(), axis: .horizontal, fraction: 0.62, first: root, second: .leaf(Area(kind: .browse)))
        }
    }

    /// Makes sure a section picked in the sidebar is on screen: the areas following the sidebar
    /// show it already; with none, the first board area switches to it.
    func reveal(_ sectionID: UUID) {
        // Picked in the sidebar: what the browser adds goes there now.
        if lastBoard != nil { lastBoard = nil }
        let leaves = root.leaves
        if leaves.contains(where: { $0.kind == .board && ($0.sectionID == nil || $0.sectionID == sectionID) }) {
            if let maximized, let area = leaves.first(where: { $0.id == maximized }),
               !(area.kind == .board && (area.sectionID == nil || area.sectionID == sectionID)) { self.maximized = nil }
            return
        }
        let target = leaves.first { $0.kind == .board } ?? leaves.first { $0.kind != .browse } ?? leaves[0]
        root = root.updating(target.id) { $0.kind = .board; $0.sectionID = nil }
        maximized = nil
    }
}

// MARK: Where the browser adds

extension AreaStore {
    /// Called as the pointer enters or leaves a board area.
    func pointer(over id: UUID, _ inside: Bool) {
        if inside { hoveredBoard = id } else if hoveredBoard == id { hoveredBoard = nil }
    }

    /// A click in a board area makes it where the browser adds.
    fileprivate func watchClicks() {
        clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                if let self, let id = self.hoveredBoard, self.lastBoard != id { self.lastBoard = id }
            }
            return event
        }
    }

    /// Where the browser adds a pin, block or video: the board area clicked last, else the
    /// section open in the sidebar.
    func addTarget(in project: Project) -> BoardSection {
        let area = root.leaves.first { $0.id == lastBoard && $0.kind == .board }
        return area?.sectionID.flatMap { id in project.sections.first { $0.id == id } } ?? project.selectedSection
    }
}

extension AreaNode {
    /// The same layout with new ids, for a copy that changes on its own.
    func renewed() -> AreaNode {
        switch self {
        case .leaf(var area): area.id = UUID(); return .leaf(area)
        case .split(_, let axis, let fraction, let first, let second):
            return .split(id: UUID(), axis: axis, fraction: fraction, first: first.renewed(), second: second.renewed())
        }
    }
}
