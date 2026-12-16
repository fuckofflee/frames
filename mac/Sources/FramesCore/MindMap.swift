import CoreGraphics
import Foundation

/// A branch of a mind map: `child` hangs from `parent`.
public struct MindLink: Codable, Hashable, Sendable {
    public var parent: UUID
    public var child: UUID

    public init(parent: UUID, child: UUID) {
        self.parent = parent
        self.child = child
    }
}

/// How a group looks when it is drawn as a frame. `id` is the items' `groupID`.
public struct GroupStyle: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    /// "#RRGGBB"
    public var color: String
    /// How strongly the frame is filled with its colour, 0...1. Nil is the light default.
    public var opacity: Double?

    public static let defaultOpacity = 0.07

    /// The fill's alpha.
    public var fill: Double { opacity ?? Self.defaultOpacity }

    public init(id: UUID, name: String, color: String, opacity: Double? = nil) {
        self.id = id
        self.name = name
        self.color = color
        self.opacity = opacity
    }
}

extension Moodboard {
    /// Colours given in turn to the branches leaving the central idea.
    public static let branchColors = ["#E0402F", "#2F7DE0", "#2FA65A", "#F08C1E", "#9B51E0", "#E0458C", "#14A3A3", "#C9A20A"]

    /// Space between a node and its children, and between neighbouring branches.
    public static let mindGap = CGSize(width: 64, height: 18)

    /// An empty mind map with its central idea in the middle.
    public static func newMindMap() -> Moodboard {
        var board = Moodboard()
        board.purpose = .mindmap
        board.items = [CanvasItem(content: .text(String(localized: "Central idea"), .medium), frame: CGRect(x: -80, y: -20, width: 160, height: 40),
                                  fontScale: 1.3)]
        return board
    }

    public var isMindMap: Bool { purpose == .mindmap }
    public var keepsLayout: Bool { isMindMap && autoLayout != false }

    // MARK: Structure

    public func parent(of id: UUID) -> UUID? { links?.first { $0.child == id }?.parent }

    /// Children in the order they are shown, top to bottom.
    public func children(of id: UUID) -> [UUID] {
        guard let links else { return [] }
        let frames = Dictionary(items.map { ($0.id, $0.frame) }, uniquingKeysWith: { a, _ in a })
        let ordered = links.enumerated().filter { $0.element.parent == id && frames[$0.element.child] != nil }
        return ordered.sorted { a, b in
            let ya = frames[a.element.child]!.midY, yb = frames[b.element.child]!.midY
            return ya == yb ? a.offset < b.offset : ya < yb
        }.map(\.element.child)
    }

    /// Everything hanging below the given items, not counting them.
    public func descendants(of ids: Set<UUID>) -> Set<UUID> {
        guard let links, !links.isEmpty else { return [] }
        var found: Set<UUID> = []
        var queue = Array(ids)
        while let next = queue.popLast() {
            for link in links where link.parent == next && !found.contains(link.child) && !ids.contains(link.child) {
                found.insert(link.child)
                queue.append(link.child)
            }
        }
        return found
    }

    public func root(of id: UUID) -> UUID {
        var current = id
        var seen: Set<UUID> = [id]
        while let up = parent(of: current), seen.insert(up).inserted { current = up }
        return current
    }

    public func depth(of id: UUID) -> Int {
        var current = id, depth = 0
        while let up = parent(of: current), depth < 64 { current = up; depth += 1 }
        return depth
    }

    public func hasChildren(_ id: UUID) -> Bool { links?.contains { $0.parent == id } ?? false }

    /// Items inside folded branches.
    public var hiddenIDs: Set<UUID> {
        guard let collapsed, !collapsed.isEmpty else { return [] }
        return descendants(of: Set(collapsed))
    }

    /// +1 when the item grows to the right of its central idea, -1 to the left.
    public func side(of id: UUID) -> CGFloat {
        let top = root(of: id)
        guard top != id, let me = items.first(where: { $0.id == id }), let centre = items.first(where: { $0.id == top })
        else { return 1 }
        return me.frame.midX >= centre.frame.midX ? 1 : -1
    }

    /// The colour of the branch an item is on: its own, an ancestor's, or one given to its main branch.
    /// Nil for a central idea.
    public func branchColor(of id: UUID) -> String? {
        var current = id
        for _ in 0..<64 {
            if let item = items.first(where: { $0.id == current }), let color = item.color { return color }
            guard let up = parent(of: current) else { return nil }
            if parent(of: up) == nil {
                let main = (links ?? []).filter { $0.parent == up }.map(\.child)
                let index = main.firstIndex(of: current) ?? 0
                return Self.branchColors[index % Self.branchColors.count]
            }
            current = up
        }
        return nil
    }

    // MARK: Changes

    /// Hangs `child` from `parent`, leaving its previous parent. Refused when it would make a loop.
    @discardableResult
    public mutating func link(_ child: UUID, to parent: UUID) -> Bool {
        guard child != parent, !descendants(of: [child]).contains(parent),
              items.contains(where: { $0.id == child }), items.contains(where: { $0.id == parent }) else { return false }
        var all = (links ?? []).filter { $0.child != child }
        all.append(MindLink(parent: parent, child: child))
        links = all
        return true
    }

    public mutating func unlink(_ ids: Set<UUID>) {
        links = (links ?? []).filter { !ids.contains($0.child) }
        pruneMindMap()
    }

    public mutating func toggleCollapsed(_ id: UUID) {
        var all = collapsed ?? []
        if let i = all.firstIndex(of: id) { all.remove(at: i) } else if hasChildren(id) { all.append(id) }
        collapsed = all.isEmpty ? nil : all
    }

    public mutating func setAllCollapsed(_ folded: Bool) {
        guard folded else { collapsed = nil; return }
        let parents = Set((links ?? []).map(\.parent)).filter { parent(of: $0) != nil }
        collapsed = parents.isEmpty ? nil : Array(parents)
    }

    /// Adds an item below `parent`, after its last child, on the side the branch grows.
    public mutating func addChild(_ item: CanvasItem, to parentID: UUID) {
        guard let slot = childSlot(for: item.frame.size, under: parentID) else { return }
        var item = item
        item.frame.origin = slot
        items.append(item)
        links = (links ?? []) + [MindLink(parent: parentID, child: item.id)]
        if let i = collapsed?.firstIndex(of: parentID) { collapsed?.remove(at: i) }
        if keepsLayout { settle([item.id]) }
    }

    /// Where a new child of `parentID` goes: beside it, after its last child, on the side its branch grows.
    public func childSlot(for size: CGSize, under parentID: UUID, ignoring: Set<UUID> = []) -> CGPoint? {
        guard let parentItem = items.first(where: { $0.id == parentID }) else { return nil }
        let side: CGFloat
        if parent(of: parentID) == nil {
            // Keep the central idea balanced.
            let kids = children(of: parentID)
            let right = kids.filter { id in items.first { $0.id == id }!.frame.midX >= parentItem.frame.midX }.count
            side = right <= kids.count - right ? 1 : -1
        } else {
            side = self.side(of: parentID)
        }
        let siblings = children(of: parentID).filter { !ignoring.contains($0) }.compactMap { id in items.first { $0.id == id } }
            .filter { ($0.frame.midX >= parentItem.frame.midX ? 1 : -1) == side }
        let x = side > 0 ? parentItem.frame.maxX + Self.mindGap.width : parentItem.frame.minX - Self.mindGap.width - size.width
        let y = siblings.last.map { $0.frame.maxY + Self.mindGap.height } ?? parentItem.frame.midY - size.height / 2
        return CGPoint(x: x, y: y)
    }

    /// Moves a branch that was just hung from `parentID` next to it, after its other children.
    public mutating func place(_ branch: UUID, under parentID: UUID) {
        guard let top = items.first(where: { $0.id == branch }),
              let slot = childSlot(for: top.frame.size, under: parentID, ignoring: [branch]) else { return }
        let moving = descendants(of: [branch]).union([branch])
        let dx = slot.x - top.frame.minX, dy = slot.y - top.frame.minY
        for i in items.indices where moving.contains(items[i].id) { items[i].frame = items[i].frame.offsetBy(dx: dx, dy: dy) }
        if keepsLayout { settle(moving) }
    }

    /// Moves the given items together, as little as possible, so that none of them sits on
    /// another shown item. Up or down is preferred to sideways.
    public mutating func settle(_ ids: Set<UUID>) {
        let hidden = hiddenIDs
        let moving = items.filter { ids.contains($0.id) && !hidden.contains($0.id) }.map(\.frame)
        let pad = CGSize(width: 12, height: Self.mindGap.height / 2)
        let others = items.filter { !ids.contains($0.id) && !hidden.contains($0.id) }
            .map { $0.frame.insetBy(dx: -pad.width, dy: -pad.height) }
        guard !moving.isEmpty, !others.isEmpty else { return }
        func clear(_ dx: CGFloat, _ dy: CGFloat) -> Bool {
            moving.allSatisfy { m in let f = m.offsetBy(dx: dx, dy: dy); return !others.contains { $0.intersects(f) } }
        }
        if clear(0, 0) { return }
        var vertical: [CGFloat] = [], sideways: [CGFloat] = []
        for m in moving {
            for o in others {
                vertical += [o.minY - m.maxY - 0.5, o.maxY - m.minY + 0.5]
                sideways += [o.minX - m.maxX - 0.5, o.maxX - m.minX + 0.5]
            }
        }
        let up = vertical.sorted { abs($0) < abs($1) }.first { clear(0, $0) }
        let across = sideways.sorted { abs($0) < abs($1) }.first { clear($0, 0) }
        var shift = CGSize.zero
        switch (up, across) {
        case let (dy?, dx?): shift = abs(dy) <= abs(dx) * 1.5 ? CGSize(width: 0, height: dy) : CGSize(width: dx, height: 0)
        case let (dy?, nil): shift.height = dy
        case let (nil, dx?): shift.width = dx
        case (nil, nil): return
        }
        for i in items.indices where ids.contains(items[i].id) {
            items[i].frame = items[i].frame.offsetBy(dx: shift.width, dy: shift.height)
        }
    }

    /// Adds an item right after `sibling`, under the same parent. Below a central idea, it becomes its child.
    public mutating func addSibling(_ item: CanvasItem, after siblingID: UUID) {
        guard let parentID = parent(of: siblingID), let sibling = items.first(where: { $0.id == siblingID }) else {
            return addChild(item, to: siblingID)
        }
        var item = item
        let side = self.side(of: siblingID)
        // Siblings further down make room, with what hangs from them.
        let below = children(of: parentID).filter { id in
            id != siblingID && self.side(of: id) == side && (items.first { $0.id == id }?.frame.midY ?? 0) > sibling.frame.midY
        }
        let room = item.frame.height + Self.mindGap.height
        let pushed = descendants(of: Set(below)).union(below)
        for i in items.indices where pushed.contains(items[i].id) { items[i].frame.origin.y += room }
        item.frame.origin = CGPoint(x: side > 0 ? sibling.frame.minX : sibling.frame.maxX - item.frame.width,
                                    y: sibling.frame.maxY + Self.mindGap.height)
        items.append(item)
        links = (links ?? []) + [MindLink(parent: parentID, child: item.id)]
        if keepsLayout { settle([item.id]) }
    }

    /// A text node changed width: keeps the edge facing its parent where it is and moves
    /// what hangs from it by the same amount, so nothing ends up underneath.
    public mutating func resizeNode(_ id: UUID, toWidth width: CGFloat) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let delta = width - items[i].frame.width
        guard delta != 0 else { return }
        let isCentral = parent(of: id) == nil
        let side = self.side(of: id)
        let centre = items[i].frame.midX
        items[i].frame.size.width = width
        if isCentral { items[i].frame.origin.x -= delta / 2 } else if side < 0 { items[i].frame.origin.x -= delta }
        let below = descendants(of: [id])
        for j in items.indices where below.contains(items[j].id) {
            let right = items[j].frame.midX >= centre
            let shift = isCentral ? (right ? delta / 2 : -delta / 2) : (side > 0 ? delta : -delta)
            items[j].frame.origin.x += shift
        }
    }

    /// Names a group and gives it a frame. Items not yet grouped are grouped first.
    @discardableResult
    public mutating func frameGroup(_ ids: Set<UUID>, name: String, color: String) -> UUID? {
        let chosen = items.filter { ids.contains($0.id) }
        guard !chosen.isEmpty else { return nil }
        let shared = Set(chosen.map(\.groupID))
        let group: UUID
        if shared.count == 1, let existing = shared.first ?? nil {
            group = existing
        } else {
            group = UUID()
            for id in ids { update(id) { $0.groupID = group } }
        }
        // A group already framed keeps its name and look.
        if groupStyles?.contains(where: { $0.id == group }) == true { return group }
        var styles = groupStyles ?? []
        styles.append(GroupStyle(id: group, name: name, color: color))
        groupStyles = styles
        return group
    }

    public mutating func updateGroupStyle(_ id: UUID, _ change: (inout GroupStyle) -> Void) {
        guard let i = groupStyles?.firstIndex(where: { $0.id == id }) else { return }
        change(&groupStyles![i])
    }

    public mutating func removeGroupFrame(_ id: UUID) {
        groupStyles?.removeAll { $0.id == id }
        if groupStyles?.isEmpty == true { groupStyles = nil }
    }

    /// Drops branches, folds and frames that point at items no longer here. Children of a
    /// removed item move up to the nearest ancestor still here.
    public mutating func pruneMindMap() {
        let present = Set(items.map(\.id))
        if let old = links {
            var parentOf: [UUID: UUID] = [:]
            for link in old { parentOf[link.child] = link.parent }
            var kept: [MindLink] = []
            for link in old where present.contains(link.child) {
                var up: UUID? = link.parent
                var steps = 0
                while let p = up, !present.contains(p), steps < 64 { up = parentOf[p]; steps += 1 }
                if let p = up, present.contains(p), p != link.child { kept.append(MindLink(parent: p, child: link.child)) }
            }
            links = kept.isEmpty ? nil : kept
        }
        let parents = Set((links ?? []).map(\.parent))
        if let folded = collapsed {
            let left = folded.filter { present.contains($0) && parents.contains($0) }
            collapsed = left.isEmpty ? nil : left
        }
        if let styles = groupStyles {
            let groups = Set(items.compactMap(\.groupID))
            let left = styles.filter { groups.contains($0.id) }
            groupStyles = left.isEmpty ? nil : left
        }
    }

    /// New identities for every item, keeping branches and folds. Returns each old id with its new one.
    @discardableResult
    public mutating func renewItemIdentifiers() -> [UUID: UUID] {
        var map: [UUID: UUID] = [:]
        for i in items.indices {
            let new = UUID()
            map[items[i].id] = new
            items[i].id = new
        }
        links = links?.compactMap { link in
            guard let p = map[link.parent], let c = map[link.child] else { return nil }
            return MindLink(parent: p, child: c)
        }
        collapsed = collapsed?.compactMap { map[$0] }
        return map
    }

    /// Copies branches between items for their copies.
    public mutating func copyLinks(_ map: [UUID: UUID]) {
        let copied = (links ?? []).compactMap { link -> MindLink? in
            guard let p = map[link.parent], let c = map[link.child] else { return nil }
            return MindLink(parent: p, child: c)
        }
        if !copied.isEmpty { links = (links ?? []) + copied }
    }

    // MARK: Layout

    /// The height an item takes in a branch, with its note.
    private static func layoutHeight(_ item: CanvasItem) -> CGFloat {
        item.frame.height + (item.note.isEmpty ? 0 : 44)
    }

    /// Spaces every branch out from its central idea, which stays where it is. Children keep
    /// their side and their order, so dragging one up, down or across rearranges the map.
    public mutating func layoutMindMap(force: Bool = false) {
        guard isMindMap, force || autoLayout != false, let links, !links.isEmpty else { return }
        var frames = Dictionary(items.map { ($0.id, $0.frame) }, uniquingKeysWith: { a, _ in a })
        let heights = Dictionary(items.map { ($0.id, Self.layoutHeight($0)) }, uniquingKeysWith: { a, _ in a })
        let folded = Set(collapsed ?? [])
        // Neighbours in different framed groups get room for the frame and its name.
        let styled = Set((groupStyles ?? []).map(\.id))
        let frameOf = Dictionary(items.compactMap { item in item.groupID.flatMap { styled.contains($0) ? (item.id, $0) : nil } },
                                 uniquingKeysWith: { a, _ in a })
        func gap(_ a: UUID, _ b: UUID) -> CGFloat {
            frameOf[a] != frameOf[b] ? Self.mindGap.height + 44 : Self.mindGap.height
        }
        func stacked(_ list: [UUID]) -> CGFloat {
            list.map(extent).reduce(0, +) + zip(list, list.dropFirst()).map { gap($0, $1) }.reduce(0, +)
        }
        var kidsCache: [UUID: [UUID]] = [:]
        func kids(_ id: UUID) -> [UUID] {
            if folded.contains(id) { return [] }
            if let cached = kidsCache[id] { return cached }
            let found = children(of: id)
            kidsCache[id] = found
            return found
        }
        var extentCache: [UUID: CGFloat] = [:]
        var visiting: Set<UUID> = []
        func extent(_ id: UUID) -> CGFloat {
            if let e = extentCache[id] { return e }
            guard visiting.insert(id).inserted else { return 0 }
            let e = max(heights[id] ?? 0, stacked(kids(id)))
            extentCache[id] = e
            return e
        }
        func place(_ list: [UUID], from parent: UUID, side: CGFloat, centerY: CGFloat, depth: Int) {
            guard depth < 64, let p = frames[parent] else { return }
            var y = centerY - stacked(list) / 2
            for (index, child) in list.enumerated() {
                guard var f = frames[child] else { continue }
                let e = extent(child)
                f.origin.x = side > 0 ? p.maxX + Self.mindGap.width : p.minX - Self.mindGap.width - f.width
                f.origin.y = y + e / 2 - (heights[child] ?? f.height) / 2
                frames[child] = f
                place(kids(child), from: child, side: side, centerY: y + e / 2, depth: depth + 1)
                y += e + (index + 1 < list.count ? gap(child, list[index + 1]) : 0)
            }
        }
        let linked = Set(links.map(\.child))
        let parents = Set(links.map(\.parent))
        let roots = items.map(\.id).filter { !linked.contains($0) && parents.contains($0) }
        for root in roots {
            guard let r = frames[root] else { continue }
            let all = kids(root)
            let right = all.filter { (frames[$0]?.midX ?? 0) >= r.midX }
            let left = all.filter { (frames[$0]?.midX ?? 0) < r.midX }
            place(right, from: root, side: 1, centerY: r.midY, depth: 0)
            place(left, from: root, side: -1, centerY: r.midY, depth: 0)
        }
        // Folded items stay where they were, so they come back in the same order.
        let placed = linked.subtracting(hiddenIDs)
        for i in items.indices where placed.contains(items[i].id) {
            if let f = frames[items[i].id] {
                items[i].frame = f
                items[i].rotation = nil
            }
        }
    }
}

/// How mind map nodes and branches are drawn, shared by the board and its export.
public enum MindShape {
    /// The rounded box behind a text node, around its frame.
    public static func node(_ frame: CGRect, scale: CGFloat = 1) -> (rect: CGRect, radius: CGFloat) {
        let rect = frame.insetBy(dx: -6 * scale, dy: -3 * scale)
        return (rect, min(rect.height / 2, 12 * scale))
    }

    /// A curve from the side of `parent` facing `child` to the near side of `child`: left or right,
    /// or top or bottom when `child` is above or below.
    public static func branch(from parent: CGRect, to child: CGRect, scale: CGFloat = 1) -> CGPath {
        let pad = 6 * scale
        let start: CGPoint, end: CGPoint, control1: CGPoint, control2: CGPoint
        if branchIsVertical(from: parent, to: child) {
            let down = child.midY >= parent.midY
            start = CGPoint(x: parent.midX, y: down ? parent.maxY + pad : parent.minY - pad)
            end = CGPoint(x: child.midX, y: down ? child.minY - pad : child.maxY + pad)
            let bend = (end.y - start.y) * 0.55
            control1 = CGPoint(x: start.x, y: start.y + bend)
            control2 = CGPoint(x: end.x, y: end.y - bend)
        } else {
            let right = child.midX >= parent.midX
            start = CGPoint(x: right ? parent.maxX + pad : parent.minX - pad, y: parent.midY)
            end = CGPoint(x: right ? child.minX - pad : child.maxX + pad, y: child.midY)
            let bend = (end.x - start.x) * 0.55
            control1 = CGPoint(x: start.x + bend, y: start.y)
            control2 = CGPoint(x: end.x - bend, y: end.y)
        }
        let path = CGMutablePath()
        path.move(to: start)
        path.addCurve(to: end, control1: control1, control2: control2)
        return path
    }

    /// Whether a branch leaves from the top or bottom of `parent` rather than a side: when `child`
    /// sits above or below it, overlapping it sideways. Ideas laid out in columns keep side branches.
    public static func branchIsVertical(from parent: CGRect, to child: CGRect) -> Bool {
        let horizontalGap = max(child.minX - parent.maxX, parent.minX - child.maxX)
        let verticalGap = max(child.minY - parent.maxY, parent.minY - child.maxY)
        return horizontalGap < 0 && verticalGap > 0
    }

    /// Branches get thinner further from the centre.
    public static func branchWidth(depth: Int) -> CGFloat { max(1.5, 4.5 - CGFloat(depth - 1) * 1.1) }

    /// The frame drawn around a group's items, and where its name sits.
    public static func groupFrame(_ members: [CGRect], scale: CGFloat = 1) -> CGRect {
        CanvasGeometry.union(members).insetBy(dx: -16 * scale, dy: -16 * scale)
    }
}
