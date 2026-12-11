import CoreGraphics

/// Layout of the storyboard: equal cells in reading order.
public struct GridMetrics: Equatable {
    public let columns: Int
    public let cellWidth: CGFloat
    public let imageHeight: CGFloat
    public let cellHeight: CGFloat
    public let spacing: CGFloat
    public let rowSpacing: CGFloat

    public init(width: CGFloat, targetWidth: CGFloat, aspect: CGFloat, noteHeight: CGFloat,
                spacing: CGFloat = 20, rowSpacing: CGFloat = 24) {
        let width = max(width, 1)
        // Tall formats get narrower columns so a frame stays a sensible height.
        let target = targetWidth * min(1, max(aspect, 0.65))
        let columns = max(1, Int(((width + spacing) / (target + spacing)).rounded()))
        let fitted = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        self.columns = columns
        self.cellWidth = max(1, fitted.rounded(.down))
        self.imageHeight = (self.cellWidth / aspect).rounded()
        self.cellHeight = self.imageHeight + noteHeight
        self.spacing = spacing
        self.rowSpacing = rowSpacing
    }

    public func origin(of index: Int) -> CGPoint {
        CGPoint(x: CGFloat(index % columns) * (cellWidth + spacing),
                y: CGFloat(index / columns) * (cellHeight + rowSpacing))
    }

    public func contentHeight(count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        let rows = (count + columns - 1) / columns
        return CGFloat(rows) * cellHeight + CGFloat(rows - 1) * rowSpacing
    }

    private func column(at x: CGFloat) -> Int {
        min(max(Int(x / (cellWidth + spacing)), 0), columns - 1)
    }

    private func row(at y: CGFloat) -> Int { max(Int(y / (cellHeight + rowSpacing)), 0) }

    /// The slot under a point, clamped to existing slots. Used when reordering.
    public func slot(at point: CGPoint, count: Int) -> Int {
        min(row(at: point.y) * columns + column(at: point.x), max(count - 1, 0))
    }

    /// Where dropped images would be inserted: before or after the cell under the point.
    public func insertionIndex(at point: CGPoint, count: Int) -> Int {
        let column = column(at: point.x)
        let isRightHalf = point.x > origin(of: column).x + cellWidth / 2
        return min(row(at: point.y) * columns + column + (isRightHalf ? 1 : 0), count)
    }

    /// The existing frame directly under a point, if any.
    public func frameIndex(at point: CGPoint, count: Int) -> Int? {
        let index = row(at: point.y) * columns + column(at: point.x)
        guard index < count else { return nil }
        let rect = CGRect(origin: origin(of: index), size: CGSize(width: cellWidth, height: cellHeight))
        return rect.contains(point) ? index : nil
    }
}

public enum Corner: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    public var isLeft: Bool { self == .topLeft || self == .bottomLeft }
    public var isTop: Bool { self == .topLeft || self == .topRight }
}

public enum CanvasGeometry {
    public static let minimumSide: CGFloat = 40
    public static let scaleRange: ClosedRange<CGFloat> = 0.1...4

    /// Resizes from a corner, keeping proportions and anchoring the opposite corner.
    public static func resize(_ rect: CGRect, corner: Corner, by delta: CGSize) -> CGRect {
        guard rect.width > 0, rect.height > 0 else { return rect }
        let dx = corner.isLeft ? -delta.width : delta.width
        let dy = corner.isTop ? -delta.height : delta.height
        // Project the pointer movement onto the diagonal.
        let change = (dx * rect.width + dy * rect.height) / (rect.width * rect.width + rect.height * rect.height)
        let minimum = minimumSide / min(rect.width, rect.height)
        let factor = max(1 + change, minimum)
        let size = CGSize(width: rect.width * factor, height: rect.height * factor)
        return CGRect(x: corner.isLeft ? rect.maxX - size.width : rect.minX,
                      y: corner.isTop ? rect.maxY - size.height : rect.minY,
                      width: size.width, height: size.height)
    }

    /// Initial frames for newly added images: original proportions, laid out in a
    /// short row-wrapped cluster centred on the drop point.
    public static func placement(for assets: [AssetRef], around center: CGPoint,
                                 longSide: CGFloat = 300, gap: CGFloat = 16) -> [CGRect] {
        let sizes = assets.map { asset -> CGSize in
            let r = asset.aspectRatio
            return r >= 1 ? CGSize(width: longSide, height: longSide / r)
                          : CGSize(width: longSide * r, height: longSide)
        }
        let perRow = max(1, Int(Double(sizes.count).squareRoot().rounded(.up)))
        var rects: [CGRect] = []
        var y: CGFloat = 0
        for start in stride(from: 0, to: sizes.count, by: perRow) {
            let row = sizes[start..<min(start + perRow, sizes.count)]
            var x: CGFloat = 0
            for size in row {
                rects.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
                x += size.width + gap
            }
            y += (row.map(\.height).max() ?? 0) + gap
        }
        let bounds = union(rects)
        return rects.map { $0.offsetBy(dx: center.x - bounds.midX, dy: center.y - bounds.midY) }
    }

    public static func union(_ rects: [CGRect]) -> CGRect {
        rects.dropFirst().reduce(rects.first ?? .zero) { $0.union($1) }
    }
}

extension Viewport {
    public func toCanvas(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - offset.x) / scale, y: (p.y - offset.y) / scale)
    }

    public func toScreen(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * scale + offset.x, y: r.minY * scale + offset.y,
               width: r.width * scale, height: r.height * scale)
    }

    /// Zooms while keeping the canvas point under `anchor` still.
    public func zoomed(to newScale: CGFloat, anchor: CGPoint) -> Viewport {
        let s = min(max(newScale, CanvasGeometry.scaleRange.lowerBound), CanvasGeometry.scaleRange.upperBound)
        let p = toCanvas(anchor)
        return Viewport(offset: CGPoint(x: anchor.x - p.x * s, y: anchor.y - p.y * s), scale: s)
    }

    public static func fitting(_ content: CGRect, in size: CGSize, padding: CGFloat = 60, maxScale: CGFloat = 1) -> Viewport {
        guard content.width > 0, content.height > 0 else { return Viewport() }
        let s = min((size.width - padding * 2) / content.width, (size.height - padding * 2) / content.height, maxScale)
        let scale = max(s, CanvasGeometry.scaleRange.lowerBound)
        return Viewport(offset: CGPoint(x: size.width / 2 - content.midX * scale,
                                        y: size.height / 2 - content.midY * scale), scale: scale)
    }
}
