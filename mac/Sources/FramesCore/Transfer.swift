import Foundation
import CoreGraphics

public struct SectionAddress: Hashable, Sendable {
    public var project: UUID
    public var section: UUID

    public init(project: UUID, section: UUID) {
        self.project = project
        self.section = section
    }
}

/// Where elements dropped on another section land.
public enum TransferSpot: Equatable, Sendable {
    /// Before this frame of a storyboard.
    case index(Int)
    /// Centred on this canvas point; on a mind map, hung from `parent` when given.
    case point(CGPoint, parent: UUID? = nil)
}

extension Library {
    public func section(at address: SectionAddress) -> BoardSection? {
        projects.first { $0.id == address.project }?.sections.first { $0.id == address.section }
    }

    private mutating func updateSection(at address: SectionAddress, _ change: (inout BoardSection) -> Void) {
        updateProject(address.project) { $0.updateSection(address.section, change) }
    }

    /// Copies or moves frames or canvas items to another section, converting
    /// between the two kinds. Storyboards accept only images and videos, so
    /// anything else stays where it was. Returns how many arrived.
    @discardableResult
    public mutating func transfer(_ ids: Set<UUID>, from: SectionAddress, to: SectionAddress, move: Bool,
                                  at spot: TransferSpot? = nil) -> Int {
        guard from != to, let source = section(at: from), section(at: to) != nil else { return 0 }
        let arrived = place(source.elements(ids), in: to, at: spot).arrived
        if move {
            updateSection(at: from) {
                switch $0.content {
                case .storyboard(var board):
                    board.remove(arrived)
                    $0.content = .storyboard(board)
                case .moodboard(var board):
                    board.remove(arrived)
                    $0.content = .moodboard(board)
                case .palette:
                    break
                }
            }
        }
        return arrived.count
    }

    /// Adds copies of elements to a section, converting between frames and canvas items.
    /// `arrived`: the ids, among the elements, of those that went in; `added`: the ids of the copies.
    @discardableResult
    public mutating func place(_ elements: BoardElements, in to: SectionAddress,
                               at spot: TransferSpot? = nil) -> (arrived: Set<UUID>, added: [UUID]) {
        guard let target = section(at: to) else { return ([], []) }
        var arrived: Set<UUID> = []
        var added: [UUID] = []
        switch target.content {
        case .storyboard(var board):
            var frames: [StoryboardFrame] = []
            for frame in elements.frames {
                var copy = frame
                copy.id = UUID()
                copy.scene = nil
                frames.append(copy)
                arrived.insert(frame.id)
            }
            for item in elements.items {
                guard let asset = item.asset else { continue }
                frames.append(StoryboardFrame(asset: asset, note: item.note))
                arrived.insert(item.id)
            }
            if case .index(let i)? = spot {
                board.frames.insert(contentsOf: frames, at: min(max(i, 0), board.frames.count))
            } else {
                board.frames.append(contentsOf: frames)
            }
            added = frames.map(\.id)
            updateSection(at: to) { $0.content = .storyboard(board) }
        case .moodboard(var board):
            var groups: [UUID: UUID] = [:]
            let before = Set(board.items.map(\.id))
            let incoming = elements.frames
            var center = board.openSpot
            if case .point(let p, _)? = spot { center = p }
            let spots = CanvasGeometry.placement(for: incoming.map(\.asset), around: center)
            for (frame, rect) in zip(incoming, spots) {
                board.items.append(CanvasItem(content: .image(frame.asset), frame: rect, note: frame.note))
                // Annotations come along as a sketch grouped with the picture.
                if let strokes = frame.strokes, !strokes.isEmpty {
                    let group = UUID()
                    board.items[board.items.count - 1].groupID = group
                    let local = strokes.map { $0.mapped({ CGPoint(x: $0.x * rect.width, y: $0.y * rect.height) }, widthScale: rect.width) }
                    board.items.append(CanvasItem(content: .drawing(Drawing(size: rect.size, strokes: local)),
                                                  frame: rect, groupID: group))
                }
                arrived.insert(frame.id)
            }
            let canvasItems = elements.items
            // Items keep their arrangement, centred where they are dropped.
            let box = canvasItems.dropFirst().reduce(canvasItems.first?.frame ?? .zero) { $0.union($1.frame) }
            let shift = spot == nil ? CGSize.zero : CGSize(width: center.x - box.midX, height: center.y - box.midY)
            var renamed: [UUID: UUID] = [:]
            for item in canvasItems {
                var copy = item
                copy.id = UUID()
                renamed[item.id] = copy.id
                copy.frame = copy.frame.offsetBy(dx: shift.width, dy: shift.height)
                copy.groupID = item.groupID.map { old in
                    if let new = groups[old] { return new }
                    let new = UUID()
                    groups[old] = new
                    return new
                }
                board.items.append(copy)
                arrived.insert(item.id)
            }
            // Branches between items that came together stay, on a mind map.
            if board.isMindMap {
                let kept = elements.links.compactMap { link -> MindLink? in
                    guard let p = renamed[link.parent], let c = renamed[link.child] else { return nil }
                    return MindLink(parent: p, child: c)
                }
                if !kept.isEmpty { board.links = (board.links ?? []) + kept }
            }
            added = board.items.map(\.id).filter { !before.contains($0) }
            if board.isMindMap, case .point(_, let parent?)? = spot {
                let tops = added.filter { board.parent(of: $0) == nil }
                for id in tops where board.link(id, to: parent) { board.place(id, under: parent) }
                board.layoutMindMap()
            }
            updateSection(at: to) { $0.content = .moodboard(board) }
        case .palette:
            break
        }
        return (arrived, added)
    }
}

/// Frames or canvas items taken from a section, with the branches between them: what Copy To and ⌘C carry.
public struct BoardElements: Codable, Sendable {
    public var frames: [StoryboardFrame] = []
    public var items: [CanvasItem] = []
    public var links: [MindLink] = []
    public var isEmpty: Bool { frames.isEmpty && items.isEmpty }
}

extension BoardSection {
    public func elements(_ ids: Set<UUID>) -> BoardElements {
        switch content {
        case .storyboard(let board):
            return BoardElements(frames: board.frames.filter { ids.contains($0.id) })
        case .moodboard(let board):
            return BoardElements(items: board.items.filter { ids.contains($0.id) },
                                 links: (board.links ?? []).filter { ids.contains($0.parent) && ids.contains($0.child) })
        case .palette:
            return BoardElements()
        }
    }
}

extension Moodboard {
    /// A row of colour chips centred on a point, grouped so they move together.
    @discardableResult
    public mutating func addSwatches(_ colors: [String], at center: CGPoint, side: CGFloat = 96) -> Set<UUID> {
        let group = colors.count > 1 ? UUID() : nil
        let left = center.x - side * CGFloat(colors.count) / 2
        let chips = colors.enumerated().map { i, hex in
            CanvasItem(content: .swatch(hex), frame: CGRect(x: left + side * CGFloat(i), y: center.y - side / 2,
                                                            width: side, height: side), groupID: group)
        }
        items += chips
        return Set(chips.map(\.id))
    }

    /// The canvas point in the middle of the window, nudged so repeated additions don't hide each other.
    public var openSpot: CGPoint {
        let step = CGFloat(items.count % 8) * 32
        return CGPoint(x: -viewport.offset.x / viewport.scale + step, y: -viewport.offset.y / viewport.scale + step)
    }
}
