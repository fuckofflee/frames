import Foundation
import CoreGraphics

/// A reference to an image or video file held in the library's asset folder.
public struct AssetRef: Codable, Hashable, Sendable {
    public var fileName: String
    public var pixelWidth: Int
    public var pixelHeight: Int

    /// Length in seconds for videos; nil for still images.
    public var duration: Double?

    public var isVideo: Bool { duration != nil }

    public init(fileName: String, pixelWidth: Int, pixelHeight: Int, duration: Double? = nil) {
        self.duration = duration
        self.fileName = fileName
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    public var aspectRatio: CGFloat {
        pixelHeight > 0 ? CGFloat(pixelWidth) / CGFloat(pixelHeight) : 1
    }
}

/// Where a file came from and how it is filed. Keyed by asset file name, so
/// copies of an image share it.
public struct AssetInfo: Codable, Equatable, Sendable {
    public var source: URL?
    public var author: String?
    public var title: String?
    public var tags: [String]?
    /// An online video the file stands in for, such as a YouTube video whose
    /// thumbnail is stored. Boards play the video in its place.
    public var video: URL?
    /// The address the full picture was downloaded from. When it is set and the stored
    /// file is smaller than the picture, the stored file is a preview and the full
    /// picture is fetched from here when it is needed.
    public var original: URL?

    public init(source: URL? = nil, author: String? = nil, title: String? = nil, tags: [String]? = nil, video: URL? = nil,
                original: URL? = nil) {
        self.source = source
        self.author = author
        self.title = title
        self.tags = tags
        self.video = video
        self.original = original
    }

    public var isEmpty: Bool {
        source == nil && author == nil && title == nil && (tags ?? []).isEmpty && video == nil && original == nil
    }

    public static func tags(from text: String) -> [String] {
        var seen: Set<String> = []
        return text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}

public struct ShotDetails: Codable, Equatable, Sendable {
    public var size = ""
    public var lens = ""
    public var movement = ""
    /// Seconds on screen in the animatic.
    public var duration: Double?

    public init(size: String = "", lens: String = "", movement: String = "", duration: Double? = nil) {
        self.size = size
        self.lens = lens
        self.movement = movement
        self.duration = duration
    }

    public var isEmpty: Bool { size.isEmpty && lens.isEmpty && movement.isEmpty && duration == nil }

    public var summary: String {
        var parts = [size, lens, movement].filter { !$0.isEmpty }
        if let duration { parts.append(String(format: "%gs", duration)) }
        return parts.joined(separator: " · ")
    }
}

/// A typeface to look at: a font file on this Mac, or an installed family.
public struct FontSpecimen: Codable, Equatable, Sendable {
    public var postScript: String
    public var family: String
    public var style: String
    /// Where the file is, when it isn't installed.
    public var path: String?
    public var sample: String
    public var points: CGFloat

    public init(postScript: String, family: String, style: String, path: String? = nil,
                sample: String = "The quick brown fox jumps over the lazy dog", points: CGFloat = 40) {
        self.postScript = postScript
        self.family = family
        self.style = style
        self.path = path
        self.sample = sample
        self.points = points
    }

    public var title: String { style.isEmpty || style == "Regular" ? family : "\(family) \(style)" }
}

public struct Soundtrack: Codable, Equatable, Sendable {
    public var fileName: String
    public var title: String
}

// MARK: - Storyboard (structured)

public enum FrameAspect: String, Codable, CaseIterable, Sendable {
    case widescreen, scope, classic, square, vertical

    public var ratio: CGFloat {
        switch self {
        case .widescreen: 16.0 / 9.0
        case .scope: 2.39
        case .classic: 4.0 / 3.0
        case .square: 1
        case .vertical: 9.0 / 16.0
        }
    }

    public var label: String {
        switch self {
        case .widescreen: "16:9"
        case .scope: "2.39:1"
        case .classic: "4:3"
        case .square: "1:1"
        case .vertical: "9:16"
        }
    }
}

public enum FrameSize: String, Codable, CaseIterable, Sendable {
    case small, medium, large

    public var targetWidth: CGFloat {
        switch self {
        case .small: 170
        case .medium: 260
        case .large: 400
        }
    }
}

/// One shot in a storyboard. It has no position or size of its own: both come
/// from its index and the board's settings.
public struct StoryboardFrame: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var asset: AssetRef
    public var note: String
    /// false: the image fills the frame (cropped). true: the whole image is shown.
    public var showsWholeImage: Bool
    public var shot: ShotDetails?
    /// Sketches and annotations drawn over the image, in fractions of the frame.
    public var strokes: [Stroke]?
    /// When set, a new scene with this name begins at this frame.
    public var scene: String?

    public init(id: UUID = UUID(), asset: AssetRef, note: String = "", showsWholeImage: Bool = false,
                shot: ShotDetails? = nil) {
        self.shot = shot
        self.id = id
        self.asset = asset
        self.note = note
        self.showsWholeImage = showsWholeImage
    }
}

public struct Storyboard: Codable, Equatable, Sendable {
    public var frames: [StoryboardFrame] = []
    public var aspect: FrameAspect = .widescreen
    public var frameSize: FrameSize = .medium
    public var showsNotes: Bool = true
    public var soundtrack: Soundtrack?

    public init() {}

    public mutating func insert(_ assets: [AssetRef], at index: Int? = nil) {
        let i = min(max(index ?? frames.count, 0), frames.count)
        frames.insert(contentsOf: assets.map { StoryboardFrame(asset: $0) }, at: i)
    }

    /// Moves a frame so that it ends up at `index` in the resulting order.
    public mutating func move(_ id: UUID, to index: Int) {
        guard let from = frames.firstIndex(where: { $0.id == id }),
              from != min(max(index, 0), frames.count - 1) else { return }
        var frame = frames.remove(at: from)
        // A scene's heading stays where it is when its first frame leaves.
        if let title = frame.scene, from < frames.count, frames[from].scene == nil { frames[from].scene = title }
        frame.scene = nil
        frames.insert(frame, at: min(max(index, 0), frames.count))
    }

    public mutating func replaceImage(of id: UUID, with asset: AssetRef) {
        guard let i = frames.firstIndex(where: { $0.id == id }) else { return }
        frames[i].asset = asset
    }

    public mutating func remove(_ ids: Set<UUID>) {
        var heading: String?
        var kept: [StoryboardFrame] = []
        for var frame in frames {
            if ids.contains(frame.id) {
                if let title = frame.scene { heading = title }
                continue
            }
            if frame.scene == nil { frame.scene = heading }
            heading = nil
            kept.append(frame)
        }
        frames = kept
    }
}

// MARK: - Moodboard (freeform)

public enum TextSize: String, Codable, CaseIterable, Sendable {
    case small, medium, large

    public var points: CGFloat {
        switch self {
        case .small: 13
        case .medium: 20
        case .large: 36
        }
    }
}

public enum CanvasContent: Codable, Equatable, Sendable {
    case image(AssetRef)
    case text(String, TextSize)
    /// A colour chip, "#RRGGBB".
    case swatch(String)
    case drawing(Drawing)
    /// A typeface shown with sample text.
    case font(FontSpecimen)
}

/// A freely placed object. `frame` is in canvas coordinates.
public struct CanvasItem: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var content: CanvasContent
    public var frame: CGRect
    public var note: String
    /// Degrees clockwise about the centre of `frame`.
    public var rotation: Double?
    /// The visible part of an image, in fractions of its size. Nil shows it all.
    public var crop: CGRect?
    /// Pictures only: drawn to fill the frame whatever its proportions (Shift while resizing).
    public var stretch: Bool?
    /// Items sharing a group are selected and moved together.
    public var groupID: UUID?
    /// Text colour, "#RRGGBB". Nil follows the theme.
    public var color: String?
    /// Text only: multiplies the size chosen in `content`. Nil means 1.
    public var fontScale: Double?
    /// Text only: typeface family. Nil is the system font.
    public var font: String?
    public var bold: Bool?
    public var italic: Bool?
    public var align: TextAlign?
    /// Text only: the style it follows. Changing that style changes this text.
    public var textStyle: UUID?

    public init(id: UUID = UUID(), content: CanvasContent, frame: CGRect, note: String = "",
                rotation: Double? = nil, crop: CGRect? = nil, groupID: UUID? = nil, color: String? = nil,
                fontScale: Double? = nil) {
        self.color = color
        self.fontScale = fontScale
        self.rotation = rotation
        self.crop = crop
        self.groupID = groupID
        self.id = id
        self.content = content
        self.frame = frame
        self.note = note
    }

    /// The size text is drawn at: the chosen size times its own scale. Nil for anything but text.
    public var textPoints: CGFloat? {
        if case .text(_, let size) = content { return size.points * CGFloat(fontScale ?? 1) }
        return nil
    }

    public var asset: AssetRef? {
        if case .image(let a) = content { return a }
        return nil
    }
}

public struct Viewport: Codable, Equatable, Sendable {
    /// Screen position of the canvas origin.
    public var offset: CGPoint
    public var scale: CGFloat

    public init(offset: CGPoint = .zero, scale: CGFloat = 1) {
        self.offset = offset
        self.scale = scale
    }
}

public enum MoodboardPurpose: String, Codable, Sendable {
    case typography
    /// Ideas joined by branches, laid out around a central one.
    case mindmap
}

public struct Moodboard: Codable, Equatable, Sendable {
    /// Array order is stacking order: the last item is on top.
    public var items: [CanvasItem] = []
    public var viewport = Viewport()
    public var purpose: MoodboardPurpose?
    /// When on, typography specimens are kept in full-width lines.
    public var lineMode: Bool?
    /// Mind map branches between items.
    public var links: [MindLink]?
    /// Groups drawn as a named, coloured frame around their items.
    public var groupStyles: [GroupStyle]?
    /// Mind map items whose branches are folded away.
    public var collapsed: [UUID]?
    /// Mind map only: nil or true keeps branches spaced automatically.
    public var autoLayout: Bool?

    public init() {}

    public mutating func bringToFront(_ ids: Set<UUID>) {
        items = items.filter { !ids.contains($0.id) } + items.filter { ids.contains($0.id) }
    }

    public mutating func sendToBack(_ ids: Set<UUID>) {
        items = items.filter { ids.contains($0.id) } + items.filter { !ids.contains($0.id) }
    }

    /// Moves each of these up one layer: just above the next item over it that it
    /// overlaps, so every press shows. Returns false when nothing could move.
    @discardableResult
    public mutating func bringForward(_ ids: Set<UUID>) -> Bool {
        var moved = false
        for i in items.indices.reversed() where ids.contains(items[i].id) {
            let bounds = items[i].visibleBounds
            guard let j = items.indices.first(where: { $0 > i && !ids.contains(items[$0].id)
                && items[$0].visibleBounds.intersects(bounds) }) else { continue }
            let item = items.remove(at: i)
            items.insert(item, at: j)
            moved = true
        }
        return moved
    }

    /// Moves each of these down one layer: just under the next item below it that it overlaps.
    @discardableResult
    public mutating func sendBackward(_ ids: Set<UUID>) -> Bool {
        var moved = false
        for i in items.indices where ids.contains(items[i].id) {
            let bounds = items[i].visibleBounds
            guard let j = items.indices.last(where: { $0 < i && !ids.contains(items[$0].id)
                && items[$0].visibleBounds.intersects(bounds) }) else { continue }
            let item = items.remove(at: i)
            items.insert(item, at: j)
            moved = true
        }
        return moved
    }

    public mutating func remove(_ ids: Set<UUID>) {
        items.removeAll { ids.contains($0.id) }
        pruneMindMap()
    }

    public mutating func update(_ id: UUID, _ change: (inout CanvasItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
    }
}

// MARK: - Sections, projects, library

/// The kinds of workspace. A new kind is a new case here plus its view.
public enum SectionContent: Codable, Equatable, Sendable {
    case storyboard(Storyboard)
    case moodboard(Moodboard)
    case palette(ColourPalette)
}

public enum SectionKind: String, Codable, CaseIterable, Sendable {
    case moodboard, storyboard, palette, typography, mindmap

    /// What can be added as a new section. A mind map is a moodboard with its mind map mode on,
    /// so it isn't offered on its own; older mind maps still open as before.
    public static var addable: [SectionKind] { allCases.filter { $0 != .mindmap } }

    public var title: String {
        switch self {
        case .moodboard: "Moodboard"
        case .storyboard: "Storyboard"
        case .palette: "Colour Palette"
        case .typography: "Typography"
        case .mindmap: "Mind Map"
        }
    }

    public var symbol: String {
        switch self {
        case .moodboard: "square.grid.2x2"
        case .storyboard: "film"
        case .palette: "swatchpalette"
        case .typography: "textformat"
        case .mindmap: "point.3.connected.trianglepath.dotted"
        }
    }

    public func content() -> SectionContent {
        switch self {
        case .moodboard: .moodboard(Moodboard())
        case .storyboard: .storyboard(Storyboard())
        case .palette: .palette(ColourPalette.starter)
        case .typography:
            { var board = Moodboard(); board.purpose = .typography; return .moodboard(board) }()
        case .mindmap: .moodboard(Moodboard.newMindMap())
        }
    }
}

public struct BoardSection: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var content: SectionContent

    public init(id: UUID = UUID(), name: String, content: SectionContent) {
        self.id = id
        self.name = name
        self.content = content
    }

    public var isStoryboard: Bool {
        if case .storyboard = content { return true }
        return false
    }

    public var kind: SectionKind {
        switch content {
        case .storyboard: .storyboard
        case .palette: .palette
        case .moodboard(let board):
            switch board.purpose {
            case .typography: .typography
            case .mindmap: .mindmap
            case nil: .moodboard
            }
        }
    }

    /// Every stored file this section depends on.
    public var fileNames: [String] {
        var names = assets.map(\.fileName)
        if case .storyboard(let board) = content, let track = board.soundtrack { names.append(track.fileName) }
        return names
    }

    public var assets: [AssetRef] {
        switch content {
        case .storyboard(let b): b.frames.map(\.asset)
        case .moodboard(let b): b.items.compactMap(\.asset)
        case .palette: []
        }
    }
}

public struct Project: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public private(set) var sections: [BoardSection]
    public var selectedSectionID: UUID
    /// The project's colour in the sidebar, "#RRGGBB".
    public var color: String?
    /// Sections whose tab is closed. They stay in the project and in the sidebar.
    public var closedSectionIDs: [UUID]?
    /// Writing kept with the project, which can link to anything in its sections.
    public var notes: [Note]?

    /// A new project starts with one moodboard. Everything else is added as needed.
    public init(id: UUID = UUID(), name: String) {
        let first = BoardSection(name: "Moodboard", content: SectionKind.moodboard.content())
        self.id = id
        self.name = name
        self.sections = [first]
        self.selectedSectionID = first.id
    }

    /// Gives the project and its sections new identities, for importing a copy.
    public mutating func renewIdentifiers() {
        id = UUID()
        let selected = sections.firstIndex { $0.id == selectedSectionID } ?? 0
        // Old id to new, so links in notes follow.
        var map: [UUID: UUID] = [:]
        for i in sections.indices {
            let newID = UUID()
            map[sections[i].id] = newID
            sections[i].id = newID
            switch sections[i].content {
            case .storyboard(var board):
                for j in board.frames.indices {
                    let new = UUID()
                    map[board.frames[j].id] = new
                    board.frames[j].id = new
                }
                sections[i].content = .storyboard(board)
            case .moodboard(var board):
                map.merge(board.renewItemIdentifiers()) { a, _ in a }
                sections[i].content = .moodboard(board)
            case .palette(var palette):
                map.merge(palette.renewIdentifiers()) { a, _ in a }
                sections[i].content = .palette(palette)
            }
        }
        selectedSectionID = sections[selected].id
        closedSectionIDs = nil
        let all = renewNotes(map)
        // Links written in board texts follow too.
        for i in sections.indices {
            guard case .moodboard(var board) = sections[i].content,
                  board.items.contains(where: { if case .text(let t, _) = $0.content { t.contains("\(NoteLink.scheme)://") } else { false } })
            else { continue }
            for j in board.items.indices {
                if case .text(let t, let size) = board.items[j].content {
                    board.items[j].content = .text(NoteMarkup.renaming(t, all), size)
                }
            }
            sections[i].content = .moodboard(board)
        }
    }

    /// Every stored file the project depends on: its sections' and the pictures in its notes.
    public var fileNames: [String] {
        sections.flatMap(\.fileNames) + (notes ?? []).flatMap(\.assetNames)
    }

    /// A project read from outside must have something to show.
    public var isValid: Bool { !sections.isEmpty }

    public var selectedSection: BoardSection {
        sections.first { $0.id == selectedSectionID } ?? sections[0]
    }

    @discardableResult
    public mutating func addMoodboard(named name: String) -> UUID {
        let section = BoardSection(name: name, content: .moodboard(Moodboard()))
        sections.append(section)
        selectedSectionID = section.id
        return section.id
    }

    public mutating func renameSection(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = sections.firstIndex(where: { $0.id == id }) else { return }
        sections[i].name = trimmed
    }

    @discardableResult
    public mutating func addSection(_ kind: SectionKind, named name: String? = nil) -> UUID {
        let section = BoardSection(name: name ?? kind.title, content: kind.content())
        sections.append(section)
        selectedSectionID = section.id
        return section.id
    }

    /// Any section can go, but a project always keeps at least one.
    public mutating func deleteSection(_ id: UUID) {
        guard sections.count > 1, let i = sections.firstIndex(where: { $0.id == id }) else { return }
        sections.remove(at: i)
        setClosed((closedSectionIDs ?? []).filter { $0 != id })
        if selectedSectionID == id {
            let open = openSections
            let before = open.last { section in sections.firstIndex { $0.id == section.id }! < i }
            selectSection((before ?? open.first ?? sections[0]).id)
        }
    }

    private mutating func setClosed(_ ids: [UUID]) { closedSectionIDs = ids.isEmpty ? nil : ids }

    /// The sections that have a tab: all but the closed ones, and always the one being shown.
    public var openSections: [BoardSection] {
        let closed = Set(closedSectionIDs ?? [])
        return sections.filter { $0.id == selectedSectionID || !closed.contains($0.id) }
    }

    /// Shows a section, opening its tab again if it was closed.
    public mutating func selectSection(_ id: UUID) {
        guard sections.contains(where: { $0.id == id }) else { return }
        selectedSectionID = id
        setClosed((closedSectionIDs ?? []).filter { $0 != id })
    }

    /// Closes a section's tab. The section stays in the project; only deleting it removes it.
    /// At least one tab stays open.
    public mutating func closeSection(_ id: UUID) {
        let open = openSections
        guard open.count > 1, let i = open.firstIndex(where: { $0.id == id }) else { return }
        setClosed((closedSectionIDs ?? []).filter { $0 != id } + [id])
        if selectedSectionID == id { selectedSectionID = (i + 1 < open.count ? open[i + 1] : open[i - 1]).id }
    }

    public mutating func moveSection(_ id: UUID, to index: Int) {
        guard let from = sections.firstIndex(where: { $0.id == id }) else { return }
        let section = sections.remove(at: from)
        sections.insert(section, at: min(max(index, 0), sections.count))
    }

    public mutating func updateSection(_ id: UUID, _ change: (inout BoardSection) -> Void) {
        guard let i = sections.firstIndex(where: { $0.id == id }) else { return }
        change(&sections[i])
    }
}

public enum ProjectTemplate: String, CaseIterable, Sendable {
    case musicVideo = "Music Video", shortFilm = "Short Film", brandShoot = "Brand Shoot", editorial = "Photo Editorial"

    public var sections: [TemplateSection] {
        func moods(_ names: [String]) -> [TemplateSection] { names.map { TemplateSection(name: $0) } }
        switch self {
        case .musicVideo:
            return [TemplateSection(name: "Storyboard", kind: .storyboard)]
                + moods(["Visual References", "Colour Grading", "Lighting References", "Styling", "Locations"])
        case .shortFilm:
            return [TemplateSection(name: "Storyboard", kind: .storyboard)]
                + moods(["Characters", "Locations", "Lighting References"])
                + [TemplateSection(name: "Colour Palette", kind: .palette)] + moods(["Visual References"])
        case .brandShoot:
            return moods(["General Moodboard"]) + [TemplateSection(name: "Colour Palette", kind: .palette),
                                                   TemplateSection(name: "Typography", kind: .typography)]
                + moods(["Graphic Inspiration", "Products"])
        case .editorial:
            return moods(["General Moodboard", "Styling", "Hair and Make-up", "Lighting References", "Locations"])
        }
    }
}

/// A starting point the user saved: a project's sections, with or without content.
public struct UserTemplate: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var project: Project
}

/// One line of the template editor. `id` is nil for a section being added.
public struct TemplateSection: Equatable, Sendable {
    public var id: UUID?
    public var name: String
    public var kind: SectionKind

    public init(id: UUID? = nil, name: String, kind: SectionKind = .moodboard) {
        self.id = id
        self.name = name
        self.kind = kind
    }
}

extension Project {
    /// Keeps sections and board settings, drops everything placed on them.
    public mutating func removeContent() {
        notes = nil
        for i in sections.indices {
            switch sections[i].content {
            case .storyboard(var board):
                board.frames = []
                board.soundtrack = nil
                sections[i].content = .storyboard(board)
            case .moodboard(let board):
                var empty = Moodboard()
                empty.purpose = board.purpose
                sections[i].content = .moodboard(empty)
            case .palette(var palette):
                for c in palette.categories.indices { palette.categories[c].colors = [] }
                sections[i].content = .palette(palette)
            }
        }
    }

    /// Rebuilds the sections from an edited list. Listed sections keep their content.
    public mutating func setSections(_ list: [TemplateSection]) {
        let existing = Dictionary(uniqueKeysWithValues: sections.map { ($0.id, $0) })
        var result: [BoardSection] = []
        for entry in list {
            let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            if let id = entry.id, var section = existing[id] {
                section.name = name
                result.append(section)
            } else {
                result.append(BoardSection(name: name, content: entry.kind.content()))
            }
        }
        if result.isEmpty { result = [BoardSection(name: "Moodboard", content: SectionKind.moodboard.content())] }
        sections = result
        setClosed((closedSectionIDs ?? []).filter { id in result.contains { $0.id == id } })
        selectSection(result[0].id)
    }
}

public struct Library: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version = Library.currentVersion
    public var projects: [Project] = []
    public var selectedProjectID: UUID?
    public var info: [String: AssetInfo]?
    public var templates: [UserTemplate]?
    /// Saved looks for text. Nil means the five defaults.
    public var textStyles: [TextStyle]?

    public init() {}

    @discardableResult
    public mutating func saveTemplate(from projectID: UUID, name: String, includingContent: Bool) -> UUID? {
        guard var project = projects.first(where: { $0.id == projectID }) else { return nil }
        if !includingContent { project.removeContent() }
        project.renewIdentifiers()
        project.selectedSectionID = project.sections[0].id
        let template = UserTemplate(id: UUID(), name: name, project: project)
        templates = (templates ?? []) + [template]
        return template.id
    }

    /// Creates a template from nothing, or changes an existing one.
    public mutating func setTemplate(_ id: UUID?, name: String, sections: [TemplateSection]) {
        var all = templates ?? []
        if let i = all.firstIndex(where: { $0.id == id }) {
            all[i].name = name
            all[i].project.setSections(sections)
        } else {
            var project = Project(name: name)
            project.setSections(sections)
            all.append(UserTemplate(id: UUID(), name: name, project: project))
        }
        templates = all
    }

    public mutating func deleteTemplate(_ id: UUID) {
        templates?.removeAll { $0.id == id }
    }

    @discardableResult
    public mutating func addProject(named name: String, from template: UserTemplate) -> UUID {
        var project = template.project
        project.renewIdentifiers()
        project.name = name
        project.selectedSectionID = project.sections[0].id
        projects.append(project)
        selectedProjectID = project.id
        return project.id
    }

    public func info(for asset: AssetRef) -> AssetInfo { info?[asset.fileName] ?? AssetInfo() }

    public mutating func setInfo(_ value: AssetInfo, for fileName: String) {
        var all = info ?? [:]
        all[fileName] = value.isEmpty ? nil : value
        info = all.isEmpty ? nil : all
    }

    public var selectedProject: Project? {
        projects.first { $0.id == selectedProjectID }
    }

    @discardableResult
    public mutating func addProject(named name: String, template: ProjectTemplate? = nil) -> UUID {
        var project = Project(name: name)
        if let template { project.setSections(template.sections) }
        projects.append(project)
        selectedProjectID = project.id
        return project.id
    }

    public mutating func deleteProject(_ id: UUID) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        projects.remove(at: i)
        if selectedProjectID == id {
            selectedProjectID = projects.isEmpty ? nil : projects[min(i, projects.count - 1)].id
        }
    }

    public mutating func updateProject(_ id: UUID, _ change: (inout Project) -> Void) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        change(&projects[i])
    }

    /// Puts another file in place of one everywhere it is used, keeping its
    /// credit. Used when an online video gets a copy on this Mac.
    public mutating func replaceAsset(named old: String, with new: AssetRef) {
        for project in projects {
            updateProject(project.id) { project in
                for section in project.sections {
                    project.updateSection(section.id) { section in
                        switch section.content {
                        case .storyboard(var board):
                            for i in board.frames.indices where board.frames[i].asset.fileName == old { board.frames[i].asset = new }
                            section.content = .storyboard(board)
                        case .moodboard(var board):
                            for i in board.items.indices {
                                guard case .image(let asset) = board.items[i].content, asset.fileName == old else { continue }
                                board.items[i].content = .image(new)
                                // A different shape: same width, and the old crop no longer fits.
                                if abs(asset.aspectRatio - new.aspectRatio) > 0.01 {
                                    board.items[i].crop = nil
                                    board.items[i].frame.size.height = board.items[i].frame.width / new.aspectRatio
                                }
                            }
                            section.content = .moodboard(board)
                        case .palette:
                            break
                        }
                    }
                }
            }
        }
        if let credit = info?[old] { setInfo(credit, for: new.fileName) }
    }

    public var referencedAssetNames: Set<String> {
        Set((projects + (templates ?? []).map(\.project)).flatMap(\.fileNames))
    }

    /// Every asset used by a project or template.
    public var allAssets: [AssetRef] {
        (projects + (templates ?? []).map(\.project)).flatMap { $0.sections.flatMap(\.assets) }
    }

    /// Download addresses of pictures stored as previews, by file name.
    public var originalAddresses: [String: URL] {
        (info ?? [:]).compactMapValues(\.original)
    }

    /// A copy whose references to the files in `renamed` point at their new names,
    /// wherever they appear (frames, canvas items, templates, file info).
    /// File names are unique UUIDs, so replacing the quoted name is exact.
    static func renamingAssets(in library: Library, _ renamed: [String: String]) -> Library? {
        guard let data = try? JSONEncoder().encode(library),
              var text = String(data: data, encoding: .utf8) else { return nil }
        for (old, new) in renamed {
            text = text.replacingOccurrences(of: "\"\(old)\"", with: "\"\(new)\"")
            // Pictures in notes name their file inside the text.
            text = text.replacingOccurrences(of: "\(NoteMarkup.imageScheme):\(old) ", with: "\(NoteMarkup.imageScheme):\(new) ")
            text = text.replacingOccurrences(of: "\(NoteMarkup.imageScheme):\(old))", with: "\(NoteMarkup.imageScheme):\(new))")
        }
        return try? JSONDecoder().decode(Library.self, from: Data(text.utf8))
    }
}
