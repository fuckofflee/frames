import CoreGraphics
import Foundation

public enum PenTool: String, Codable, CaseIterable, Sendable {
    case pen, pencil, marker, crayon, line, arrow

    public var defaultWidth: CGFloat {
        switch self {
        case .pen: 3
        case .pencil: 3
        case .marker: 18
        case .crayon: 12
        case .line, .arrow: 5
        }
    }
}

/// One drawn mark. The units of `points` and `width` depend on what holds it.
public struct Stroke: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var tool: PenTool
    public var color: String
    public var width: CGFloat
    public var points: [CGPoint]

    public init(id: UUID = UUID(), tool: PenTool, color: String, width: CGFloat, points: [CGPoint]) {
        self.id = id
        self.tool = tool
        self.color = color
        self.width = width
        self.points = points
    }

    func mapped(_ point: (CGPoint) -> CGPoint, widthScale: CGFloat) -> Stroke {
        Stroke(id: id, tool: tool, color: color, width: width * widthScale, points: points.map(point))
    }

    /// Whether the mark passes within `radius` of a point, after scaling by `scale`.
    public func touches(_ p: CGPoint, radius: CGFloat, scale: CGSize = CGSize(width: 1, height: 1)) -> Bool {
        let path = points.map { CGPoint(x: $0.x * scale.width, y: $0.y * scale.height) }
        let reach = radius + width * scale.width / 2
        let segments: [(CGPoint, CGPoint)] = path.count < 2 ? path.map { ($0, $0) }
            : (tool == .line || tool == .arrow ? [(path[0], path[path.count - 1])] : Array(zip(path, path.dropFirst())))
        return segments.contains { a, b in
            let d = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let length = d.x * d.x + d.y * d.y
            let t = length > 0 ? min(max(((p.x - a.x) * d.x + (p.y - a.y) * d.y) / length, 0), 1) : 0
            return hypot(p.x - a.x - t * d.x, p.y - a.y - t * d.y) <= reach
        }
    }
}

/// A sketch placed on a moodboard. Strokes are in the units of `size`, and
/// stretch with the item's frame.
public struct Drawing: Codable, Equatable, Sendable {
    public var size: CGSize
    public var strokes: [Stroke]
}

extension Moodboard {
    private static func wrap(_ strokes: [Stroke]) -> (CGRect, Drawing) {
        let boxes = strokes.map { s in
            let xs = s.points.map(\.x), ys = s.points.map(\.y)
            // Room around a thin line, so it can be picked up and has handles to resize it.
            let pad = max(s.width * (s.tool == .arrow ? 3 : 1), 8)
            return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
                .insetBy(dx: -pad, dy: -pad)
        }
        let box = CanvasGeometry.union(boxes)
        let local = strokes.map { $0.mapped({ CGPoint(x: $0.x - box.minX, y: $0.y - box.minY) }, widthScale: 1) }
        return (box, Drawing(size: box.size, strokes: local))
    }

    /// Adds a stroke given in canvas coordinates as an item of its own, so every line
    /// can be selected, moved and resized by itself. Returns the new item.
    @discardableResult
    public mutating func draw(_ stroke: Stroke) -> UUID? {
        guard !stroke.points.isEmpty else { return nil }
        let (box, drawing) = Self.wrap([stroke])
        let item = CanvasItem(content: .drawing(drawing), frame: box)
        items.append(item)
        return item.id
    }

    /// Removes whole strokes passing near a canvas point.
    public mutating func erase(at point: CGPoint, radius: CGFloat) {
        for item in items {
            guard case .drawing(var d) = item.content, d.size.width > 0, d.size.height > 0 else { continue }
            let from = CanvasGeometry.rotate(CGSize(width: point.x - item.frame.midX, height: point.y - item.frame.midY),
                                             degrees: -(item.rotation ?? 0))
            let local = CGPoint(x: from.width + item.frame.width / 2, y: from.height + item.frame.height / 2)
            let scale = CGSize(width: item.frame.width / d.size.width, height: item.frame.height / d.size.height)
            let kept = d.strokes.filter { !$0.touches(local, radius: radius, scale: scale) }
            guard kept.count != d.strokes.count else { continue }
            if kept.isEmpty {
                remove([item.id])
            } else {
                d.strokes = kept
                update(item.id) { $0.content = .drawing(d) }
            }
        }
    }

    public static let fontScaleRange: ClosedRange<Double> = 0.25...12

    /// Makes text and sketches bigger (factor above 1) or smaller, each about its own centre.
    /// Other items are left alone. `measure` gives the height of some text at a size and width.
    public mutating func scale(_ ids: Set<UUID>, by factor: Double, measure: (String, CGFloat, CGFloat) -> CGFloat) {
        for id in ids {
            update(id) { item in
                let centre = CGPoint(x: item.frame.midX, y: item.frame.midY)
                switch item.content {
                case .text(let string, let size):
                    let before = item.fontScale ?? 1
                    let next = min(max(before * factor, Self.fontScaleRange.lowerBound), Self.fontScaleRange.upperBound)
                    let width = item.frame.width * CGFloat(next / before)
                    let height = measure(string, size.points * CGFloat(next), width)
                    item.frame = CGRect(x: centre.x - width / 2, y: centre.y - height / 2, width: width, height: height)
                    item.fontScale = abs(next - 1) < 0.005 ? nil : (next * 1000).rounded() / 1000
                    item.textStyle = nil
                case .drawing:
                    let width = max(item.frame.width * CGFloat(factor), 4), height = max(item.frame.height * CGFloat(factor), 4)
                    item.frame = CGRect(x: centre.x - width / 2, y: centre.y - height / 2, width: width, height: height)
                case .image, .swatch, .font: break
                }
            }
        }
    }

    /// Colours text and sketches; other items are left alone.
    public mutating func recolor(_ ids: Set<UUID>, _ hex: String) {
        for id in ids {
            update(id) { item in
                switch item.content {
                case .text:
                    item.color = hex
                    item.textStyle = nil
                case .drawing(var d):
                    for i in d.strokes.indices { d.strokes[i].color = hex }
                    item.content = .drawing(d)
                case .image, .swatch, .font: break
                }
            }
        }
    }
}

/// Draws strokes into a context whose y axis points down. The screen and every
/// export use this, so they match.
public enum StrokePainter {
    public static func draw(_ strokes: [Stroke], in context: CGContext, scale: CGSize) {
        for stroke in strokes {
            draw(stroke.mapped({ CGPoint(x: $0.x * scale.width, y: $0.y * scale.height) }, widthScale: scale.width),
                 in: context)
        }
    }

    private static func draw(_ s: Stroke, in c: CGContext) {
        guard let first = s.points.first, let hex = HexColor(s.color) else { return }
        func color(_ alpha: CGFloat) -> CGColor { CGColor(srgbRed: hex.red, green: hex.green, blue: hex.blue, alpha: alpha) }
        c.saveGState()
        defer { c.restoreGState() }
        c.setLineCap(.round)
        c.setLineJoin(.round)
        var random = Noise(s.id)
        switch s.tool {
        case .pen:
            stroke(smooth(s.points), width: s.width, color: color(1), in: c)
        case .marker:
            c.setLineCap(.square)
            stroke(smooth(s.points), width: s.width, color: color(0.45), in: c)
        case .pencil:
            for _ in 0..<3 {
                let shaky = s.points.map { CGPoint(x: $0.x + random.next() * s.width * 0.45, y: $0.y + random.next() * s.width * 0.45) }
                stroke(smooth(shaky), width: s.width * 0.45, color: color(0.5), in: c)
            }
        case .crayon:
            // Waxy grain: many small dabs scattered across the width.
            c.setFillColor(color(0.6))
            let spacing = max(s.width * 0.22, 0.5)
            var previous = first
            for point in s.points {
                let distance = hypot(point.x - previous.x, point.y - previous.y)
                let steps = max(Int(distance / spacing), 1)
                for step in 1...steps {
                    let t = CGFloat(step) / CGFloat(steps)
                    for _ in 0..<7 {
                        let x = previous.x + (point.x - previous.x) * t + random.next() * s.width
                        let y = previous.y + (point.y - previous.y) * t + random.next() * s.width
                        let side = s.width * (0.12 + abs(random.next()) * 0.22)
                        c.fillEllipse(in: CGRect(x: x, y: y, width: side, height: side))
                    }
                }
                previous = point
            }
        case .line, .arrow:
            let last = s.points[s.points.count - 1]
            let path = CGMutablePath()
            path.move(to: first)
            path.addLine(to: last)
            if s.tool == .arrow {
                let angle = atan2(last.y - first.y, last.x - first.x), head = s.width * 3.5
                for turn in [CGFloat.pi * 0.82, -CGFloat.pi * 0.82] {
                    path.move(to: last)
                    path.addLine(to: CGPoint(x: last.x + cos(angle + turn) * head, y: last.y + sin(angle + turn) * head))
                }
            }
            stroke(path, width: s.width, color: color(1), in: c)
        }
    }

    private static func stroke(_ path: CGPath, width: CGFloat, color: CGColor, in c: CGContext) {
        c.addPath(path)
        c.setLineWidth(width)
        c.setStrokeColor(color)
        c.strokePath()
    }

    private static func smooth(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        path.move(to: points[0])
        if points.count < 3 {
            path.addLine(to: points[points.count - 1])
            return path
        }
        for i in 1..<(points.count - 1) {
            path.addQuadCurve(to: CGPoint(x: (points[i].x + points[i + 1].x) / 2, y: (points[i].y + points[i + 1].y) / 2),
                              control: points[i])
        }
        path.addLine(to: points[points.count - 1])
        return path
    }

    /// Repeatable randomness, so a textured stroke looks the same every time.
    private struct Noise {
        var state: UInt64
        init(_ id: UUID) { state = withUnsafeBytes(of: id.uuid) { $0.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 } } }
        /// Between -0.5 and 0.5.
        mutating func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat(state >> 40) / CGFloat(1 << 24) - 0.5
        }
    }
}
