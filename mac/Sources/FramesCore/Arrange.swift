import CoreGraphics
import Foundation

public enum Alignment2D: String, CaseIterable, Sendable {
    case left, centerX, right, top, centerY, bottom
}

public enum Axis2D: Sendable { case horizontal, vertical }

extension CanvasGeometry {
    /// Rotates a vector clockwise on a y-down canvas.
    public static func rotate(_ v: CGSize, degrees: Double) -> CGSize {
        let a = CGFloat(degrees * .pi / 180)
        return CGSize(width: v.width * cos(a) - v.height * sin(a), height: v.width * sin(a) + v.height * cos(a))
    }

    /// The upright box around a rectangle turned about its centre.
    public static func bounds(_ rect: CGRect, rotation: Double) -> CGRect {
        guard rotation != 0 else { return rect }
        let a = CGFloat(rotation * .pi / 180)
        let w = abs(rect.width * cos(a)) + abs(rect.height * sin(a))
        let h = abs(rect.width * sin(a)) + abs(rect.height * cos(a))
        return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }

    /// Corner resizing of a rotated item: the opposite corner stays where it appears.
    /// `free` lets width and height change apart (Shift), instead of keeping proportions.
    public static func resize(_ rect: CGRect, corner: Corner, by delta: CGSize, rotation: Double, free: Bool = false) -> CGRect {
        let local = rotate(delta, degrees: -rotation)
        let resized = free ? resizeFreely(rect, corner: corner, by: local) : resize(rect, corner: corner, by: local)
        return keepingCorner(of: rect, corner: corner, in: resized, rotation: rotation)
    }

    /// Moves the dragged corner wherever the pointer goes; the opposite corner stays.
    public static func resizeFreely(_ rect: CGRect, corner: Corner, by delta: CGSize) -> CGRect {
        let w = max(rect.width + (corner.isLeft ? -delta.width : delta.width), min(minimumSide, rect.width))
        let h = max(rect.height + (corner.isTop ? -delta.height : delta.height), min(minimumSide, rect.height))
        return CGRect(x: corner.isLeft ? rect.maxX - w : rect.minX, y: corner.isTop ? rect.maxY - h : rect.minY,
                      width: w, height: h)
    }

    /// Cropping by dragging a corner (Option): the picture stays where it is and the frame shows
    /// more or less of it, never past its edges. Gives the new frame and the part shown, nil for all of it.
    public static func cropResize(_ rect: CGRect, corner: Corner, by delta: CGSize, rotation: Double,
                                  crop: CGRect?) -> (frame: CGRect, crop: CGRect?) {
        let c = crop.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let full = CGRect(x: rect.minX - c.minX * rect.width / c.width, y: rect.minY - c.minY * rect.height / c.height,
                          width: rect.width / c.width, height: rect.height / c.height)
        let local = rotate(delta, degrees: -rotation)
        let minW = min(minimumSide, rect.width), minH = min(minimumSide, rect.height)
        var (x0, x1, y0, y1) = (rect.minX, rect.maxX, rect.minY, rect.maxY)
        if corner.isLeft { x0 = min(max(x0 + local.width, full.minX), x1 - minW) } else { x1 = max(min(x1 + local.width, full.maxX), x0 + minW) }
        if corner.isTop { y0 = min(max(y0 + local.height, full.minY), y1 - minH) } else { y1 = max(min(y1 + local.height, full.maxY), y0 + minH) }
        let frame = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        var shown: CGRect? = CGRect(x: (x0 - full.minX) / full.width, y: (y0 - full.minY) / full.height,
                                    width: frame.width / full.width, height: frame.height / full.height)
        if let s = shown, s.minX < 0.001, s.minY < 0.001, s.width > 0.999, s.height > 0.999 { shown = nil }
        return (keepingCorner(of: rect, corner: corner, in: frame, rotation: rotation), shown)
    }

    /// Moves a resized frame so the corner opposite the dragged one stays where it appears on a turned item.
    static func keepingCorner(of rect: CGRect, corner: Corner, in resized: CGRect, rotation: Double) -> CGRect {
        guard rotation != 0 else { return resized }
        let anchor = CGPoint(x: corner.isLeft ? rect.maxX : rect.minX, y: corner.isTop ? rect.maxY : rect.minY)
        let anchorAfter = CGPoint(x: corner.isLeft ? resized.maxX : resized.minX, y: corner.isTop ? resized.maxY : resized.minY)
        func shown(_ r: CGRect, _ p: CGPoint) -> CGPoint {
            let v = rotate(CGSize(width: p.x - r.midX, height: p.y - r.midY), degrees: rotation)
            return CGPoint(x: r.midX + v.width, y: r.midY + v.height)
        }
        let before = shown(rect, anchor), after = shown(resized, anchorAfter)
        return resized.offsetBy(dx: before.x - after.x, dy: before.y - after.y)
    }

    public struct Snap: Equatable {
        public var offset: CGSize = .zero
        /// Canvas x positions of vertical guide lines, and y of horizontal ones.
        public var vertical: CGFloat?
        public var horizontal: CGFloat?

        public init(offset: CGSize = .zero, vertical: CGFloat? = nil, horizontal: CGFloat? = nil) {
            self.offset = offset
            self.vertical = vertical
            self.horizontal = horizontal
        }
    }

    /// The small correction that lines a moving box up with an edge or centre of another.
    public static func snap(_ moving: CGRect, to others: [CGRect], threshold: CGFloat) -> Snap {
        func best(_ mine: [CGFloat], _ theirs: [CGFloat]) -> (shift: CGFloat, line: CGFloat)? {
            var found: (shift: CGFloat, line: CGFloat)?
            for a in mine {
                for b in theirs where abs(b - a) <= threshold && abs(b - a) < abs(found?.shift ?? .infinity) {
                    found = (b - a, b)
                }
            }
            return found
        }
        let x = best([moving.minX, moving.midX, moving.maxX], others.flatMap { [$0.minX, $0.midX, $0.maxX] })
        let y = best([moving.minY, moving.midY, moving.maxY], others.flatMap { [$0.minY, $0.midY, $0.maxY] })
        return Snap(offset: CGSize(width: x?.shift ?? 0, height: y?.shift ?? 0), vertical: x?.line, horizontal: y?.line)
    }
}

extension CanvasItem {
    public var visibleBounds: CGRect { CanvasGeometry.bounds(frame, rotation: rotation ?? 0) }

    /// Width over height of what is shown, taking cropping into account.
    public var contentAspect: CGFloat? {
        guard let asset else { return nil }
        let crop = crop ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        return asset.aspectRatio * crop.width / crop.height
    }
}

extension Moodboard {
    /// The ids together with everything grouped with them.
    public func expandingGroups(_ ids: Set<UUID>) -> Set<UUID> {
        let groups = Set(items.filter { ids.contains($0.id) }.compactMap(\.groupID))
        return ids.union(items.filter { $0.groupID.map(groups.contains) == true }.map(\.id))
    }

    public mutating func group(_ ids: Set<UUID>) {
        guard ids.count > 1 else { return }
        let group = UUID()
        for id in ids { update(id) { $0.groupID = group } }
    }

    public mutating func ungroup(_ ids: Set<UUID>) {
        for id in expandingGroups(ids) { update(id) { $0.groupID = nil } }
        pruneMindMap()
    }

    public mutating func align(_ ids: Set<UUID>, _ edge: Alignment2D) {
        let chosen = items.filter { ids.contains($0.id) }
        guard chosen.count > 1 else { return }
        let all = CanvasGeometry.union(chosen.map(\.visibleBounds))
        for item in chosen {
            let box = item.visibleBounds
            var d = CGSize.zero
            switch edge {
            case .left: d.width = all.minX - box.minX
            case .centerX: d.width = all.midX - box.midX
            case .right: d.width = all.maxX - box.maxX
            case .top: d.height = all.minY - box.minY
            case .centerY: d.height = all.midY - box.midY
            case .bottom: d.height = all.maxY - box.maxY
            }
            update(item.id) { $0.frame = $0.frame.offsetBy(dx: d.width, dy: d.height) }
        }
    }

    /// Equal gaps between items, keeping the outermost two in place.
    public mutating func distribute(_ ids: Set<UUID>, _ axis: Axis2D) {
        let flat = axis == .horizontal
        let chosen = items.filter { ids.contains($0.id) }.sorted {
            flat ? $0.visibleBounds.midX < $1.visibleBounds.midX : $0.visibleBounds.midY < $1.visibleBounds.midY
        }
        guard chosen.count > 2 else { return }
        let boxes = chosen.map(\.visibleBounds)
        let span = flat ? boxes.last!.maxX - boxes[0].minX : boxes.last!.maxY - boxes[0].minY
        let used = boxes.reduce(0) { $0 + (flat ? $1.width : $1.height) }
        let gap = (span - used) / CGFloat(boxes.count - 1)
        var cursor = flat ? boxes[0].minX : boxes[0].minY
        for (item, box) in zip(chosen, boxes) {
            let shift = cursor - (flat ? box.minX : box.minY)
            update(item.id) { $0.frame = $0.frame.offsetBy(dx: flat ? shift : 0, dy: flat ? 0 : shift) }
            cursor += (flat ? box.width : box.height) + gap
        }
    }

    /// Lays items out in tidy rows of equal height, in reading order, without
    /// distorting images. Rotation is reset.
    public mutating func autoArrange(_ ids: Set<UUID>, rowHeight: CGFloat = 220, gap: CGFloat = 16) {
        let chosen = items.filter { ids.contains($0.id) }.sorted {
            abs($0.frame.minY - $1.frame.minY) > rowHeight / 2 ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX
        }
        guard chosen.count > 1 else { return }
        let before = CanvasGeometry.union(chosen.map(\.visibleBounds))
        let sizes = chosen.map { item -> CGSize in
            item.contentAspect.map { CGSize(width: rowHeight * $0, height: rowHeight) } ?? item.frame.size
        }
        let area = sizes.reduce(0) { $0 + ($1.width + gap) * (rowHeight + gap) }
        let limit = max(sizes.map(\.width).max()!, (area * 1.5).squareRoot())
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, tallest: CGFloat = 0
        for size in sizes {
            if x > 0 && x + size.width > limit {
                x = 0
                y += tallest + gap
                tallest = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + gap
            tallest = max(tallest, size.height)
        }
        let laid = CanvasGeometry.union(zip(origins, sizes).map { CGRect(origin: $0, size: $1) })
        for (i, item) in chosen.enumerated() {
            update(item.id) {
                $0.frame = CGRect(origin: origins[i], size: sizes[i])
                    .offsetBy(dx: before.midX - laid.midX, dy: before.midY - laid.midY)
                $0.rotation = nil
            }
        }
    }
}
