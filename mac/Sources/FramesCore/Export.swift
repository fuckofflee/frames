import AppKit
import ImageIO
import UniformTypeIdentifiers

public enum ExportError: LocalizedError {
    case nothingToExport, failed

    public var errorDescription: String? {
        switch self {
        case .nothingToExport: String(localized: "There's nothing in this section to export yet.")
        case .failed: String(localized: "The export couldn't be created.")
        }
    }
}

/// Renders boards to files. Safe to call off the main thread.
public enum BoardExporter {
    private static let page = CGSize(width: 842, height: 595) // A4 landscape

    public static func storyboardPDF(_ board: Storyboard, title: String, library: Library,
                                     thumbnails: ThumbnailCache) throws -> Data {
        guard !board.frames.isEmpty else { throw ExportError.nothingToExport }
        return try document { context in
            storyboardPages(board, title: title, library: library, thumbnails: thumbnails, in: context)
        }
    }

    /// A presentation document: a cover, then each chosen section behind its own title page.
    public static func pitchDeck(_ project: Project, sections: Set<UUID>, subtitle: String, dark: Bool,
                                 library: Library, thumbnails: ThumbnailCache) throws -> Data {
        let chosen = project.sections.filter { sections.contains($0.id) && !$0.assets.isEmpty || sections.contains($0.id) && hasItems($0) }
        guard !chosen.isEmpty else { throw ExportError.nothingToExport }
        return try document { context in
            titlePage(project.name, subtitle, in: context)
            for section in chosen {
                titlePage(section.name, project.name, in: context)
                switch section.content {
                case .storyboard(let board):
                    storyboardPages(board, title: section.name, library: library, thumbnails: thumbnails, in: context)
                case .moodboard(let board):
                    if let png = try? moodboardPNG(board, dark: dark, thumbnails: thumbnails) { imagePage(png, dark: dark, in: context) }
                case .palette(let palette):
                    if let png = try? palettePNG(palette, dark: dark) { imagePage(png, dark: dark, in: context) }
                }
            }
        }
    }

    private static func imagePage(_ png: Data, dark: Bool, in context: CGContext) {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil).flatMap(compressed) else { return }
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(gray: dark ? 0.105 : 0.985, alpha: 1))
        context.fill(CGRect(origin: .zero, size: page))
        let k = min((page.width - 48) / CGFloat(image.width), (page.height - 48) / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * k, height: CGFloat(image.height) * k)
        context.draw(image, in: CGRect(x: (page.width - size.width) / 2, y: (page.height - size.height) / 2,
                                       width: size.width, height: size.height))
        context.endPDFPage()
    }

    /// The palette's categories as rows of squares, each labelled with its hex code.
    public static func palettePNG(_ palette: ColourPalette, dark: Bool) throws -> Data {
        let rows = palette.categories.filter { !$0.colors.isEmpty }
        guard !rows.isEmpty else { throw ExportError.nothingToExport }
        let square: CGFloat = 120, gap: CGFloat = 14, margin: CGFloat = 48, title: CGFloat = 34, row = 6
        let perRow = rows.map { max(1, ($0.colors.count + row - 1) / row) }
        let width = margin * 2 + CGFloat(row) * square + CGFloat(row - 1) * gap
        let height = margin * 2 + zip(rows, perRow).reduce(CGFloat(0)) { $0 + title + CGFloat($1.1) * (square + 26 + gap) + 16 }
        let scale: CGFloat = 2
        guard let context = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw ExportError.failed }
        context.setFillColor(CGColor(gray: dark ? 0.105 : 0.985, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        let ink: NSColor = dark ? .white : .black
        var y = margin
        for category in rows {
            draw(category.name, in: CGRect(x: margin, y: y, width: width - margin * 2, height: title), size: 18, weight: .semibold, color: ink)
            y += title
            for (i, colour) in category.colors.enumerated() {
                let x = margin + CGFloat(i % row) * (square + gap)
                let top = y + CGFloat(i / row) * (square + 26 + gap)
                if let c = HexColor(colour.hex) {
                    context.setFillColor(CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1))
                    context.fill(CGRect(x: x, y: top, width: square, height: square))
                }
                draw(colour.name ?? colour.hex, in: CGRect(x: x, y: top + square + 5, width: square, height: 16), size: 11,
                     color: ink.withAlphaComponent(0.7))
            }
            y += CGFloat((category.colors.count + row - 1) / row) * (square + 26 + gap) + 16
        }
        guard let image = context.makeImage() else { throw ExportError.failed }
        return try encode(image, as: .png)
    }

    private static func hasItems(_ section: BoardSection) -> Bool {
        switch section.content {
        case .moodboard(let board): return !board.items.isEmpty
        case .palette(let palette): return palette.categories.contains { !$0.colors.isEmpty }
        case .storyboard: return false
        }
    }

    private static func document(_ pages: (CGContext) -> Void) throws -> Data {
        let output = NSMutableData()
        var box = CGRect(origin: .zero, size: page)
        guard let consumer = CGDataConsumer(data: output),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw ExportError.failed }
        pages(context)
        context.closePDF()
        return output as Data
    }

    private static func titlePage(_ title: String, _ subtitle: String, in context: CGContext) {
        context.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        draw(title, in: CGRect(x: 72, y: page.height / 2 - 10, width: page.width - 144, height: 100), size: 36, weight: .semibold)
        draw(subtitle, in: CGRect(x: 72, y: page.height / 2 - 60, width: page.width - 144, height: 40), size: 14, color: .gray)
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
    }

    private static func storyboardPages(_ board: Storyboard, title: String, library: Library,
                                        thumbnails: ThumbnailCache, in context: CGContext) {
        guard !board.frames.isEmpty else { return }
        let margin: CGFloat = 36, gap: CGFloat = 18, textHeight: CGFloat = 58, header: CGFloat = 30
        let ratio = board.aspect.ratio
        let columns = ratio < 0.8 ? 5 : (ratio < 1.2 ? 4 : 3)
        let cellWidth = (page.width - margin * 2 - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let available = page.height - margin * 2 - header
        let imageHeight = min(cellWidth / ratio, available - textHeight)
        let imageWidth = imageHeight * ratio
        let rows = max(1, Int((available + gap) / (imageHeight + textHeight + gap)))
        let perPage = rows * columns
        let sheets = board.scenes.flatMap { scene in
            stride(from: scene.frames.lowerBound, to: scene.frames.upperBound, by: perPage).map {
                (scene: scene, indices: $0..<min($0 + perPage, scene.frames.upperBound))
            }
        }
        for (number, sheet) in sheets.enumerated() {
            context.beginPDFPage(nil)
            let graphics = NSGraphicsContext(cgContext: context, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            let heading = sheet.scene.title.map { "\(title)  ›  \($0)  (\(String(format: "%g", sheet.scene.duration))s)" } ?? title
            draw(heading, in: CGRect(x: margin, y: page.height - margin - 14, width: 600, height: 18), size: 13, weight: .semibold)
            draw("\(number + 1) / \(sheets.count)", in: CGRect(x: page.width - margin - 80, y: page.height - margin - 14, width: 80, height: 18),
                 size: 9, color: .gray, alignment: .right)
            for slot in 0..<perPage {
                let index = sheet.indices.lowerBound + slot
                guard index < sheet.indices.upperBound else { break }
                let frame = board.frames[index]
                let x = margin + CGFloat(slot % columns) * (cellWidth + gap)
                let top = page.height - margin - header - CGFloat(slot / columns) * (imageHeight + textHeight + gap)
                let area = CGRect(x: x, y: top - imageHeight, width: imageWidth, height: imageHeight)
                context.setFillColor(CGColor(gray: 0.95, alpha: 1))
                context.fill(area)
                if let image = thumbnails.image(frame.asset, bucket: 1280).flatMap(compressed) {
                    let a = CGFloat(image.width) / CGFloat(image.height)
                    // Fill crops to the frame; "show whole image" fits inside it.
                    let wide = frame.showsWholeImage ? a > ratio : a < ratio
                    let size = wide ? CGSize(width: area.width, height: area.width / a)
                                    : CGSize(width: area.height * a, height: area.height)
                    context.saveGState()
                    context.clip(to: area)
                    context.draw(image, in: CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                                                   width: size.width, height: size.height))
                    context.restoreGState()
                }
                if let strokes = frame.strokes { annotate(strokes, over: area, in: context) }
                var heading = String(format: "%02d", index + 1)
                if let shot = frame.shot, !shot.isEmpty { heading += "   " + shot.summary }
                draw(heading, in: CGRect(x: x, y: area.minY - 15, width: imageWidth, height: 11), size: 8, weight: .semibold)
                let credit = library.info(for: frame.asset).author.map { "Source: \($0)" }
                let text = [frame.note, credit].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
                draw(text, in: CGRect(x: x, y: area.minY - textHeight, width: imageWidth, height: textHeight - 18),
                     size: 8, color: .darkGray)
            }
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
    }

    /// Draws a frame's sketches into an area of a context whose y axis points up.
    static func annotate(_ strokes: [Stroke], over area: CGRect, in context: CGContext) {
        context.saveGState()
        context.clip(to: area)
        context.translateBy(x: area.minX, y: area.maxY)
        context.scaleBy(x: 1, y: -1)
        StrokePainter.draw(strokes, in: context, scale: area.size)
        context.restoreGState()
    }

    public static func moodboardPNG(_ board: Moodboard, dark: Bool, thumbnails: ThumbnailCache) throws -> Data {
        guard !board.items.isEmpty else { throw ExportError.nothingToExport }
        let hidden = board.hiddenIDs
        let shown = board.items.filter { !hidden.contains($0.id) }
        let frames = (board.groupStyles ?? []).compactMap { style -> (GroupStyle, CGRect)? in
            let members = shown.filter { $0.groupID == style.id }.map(\.frame)
            return members.isEmpty ? nil : (style, MindShape.groupFrame(members))
        }
        let content = CanvasGeometry.union(frames.map { $0.1.insetBy(dx: 0, dy: -26) } + shown.map { item in
            // Notes hang below their item.
            item.note.isEmpty ? item.visibleBounds
                : item.visibleBounds.union(CGRect(x: item.frame.minX, y: item.frame.maxY, width: max(item.frame.width, 140), height: 40))
        }).insetBy(dx: -48, dy: -48)
        let scale = min(2, 8000 / max(content.width, content.height))
        guard let context = CGContext(data: nil, width: Int(content.width * scale), height: Int(content.height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw ExportError.failed }
        context.setFillColor(CGColor(gray: dark ? 0.105 : 0.985, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        // Work in canvas coordinates, y downwards.
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -content.minX, y: -content.minY)
        context.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        let ink: NSColor = dark ? .white : .black
        func colour(_ hex: String?, alpha: CGFloat = 1) -> CGColor {
            guard let c = hex.flatMap(HexColor.init) else { return ink.withAlphaComponent(alpha * 0.5).cgColor }
            return CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: alpha)
        }
        for (style, box) in frames {
            let path = CGPath(roundedRect: box, cornerWidth: 14, cornerHeight: 14, transform: nil)
            context.addPath(path)
            context.setFillColor(colour(style.color, alpha: style.fill))
            context.fillPath()
            context.addPath(path)
            context.setStrokeColor(colour(style.color, alpha: 0.5))
            context.setLineWidth(1.2)
            context.setLineDash(phase: 0, lengths: [6, 4])
            context.strokePath()
            context.setLineDash(phase: 0, lengths: [])
            let c = HexColor(style.color)
            draw(style.name, in: CGRect(x: box.minX + 18, y: box.minY - 22, width: max(box.width - 18, 60), height: 18), size: 12,
                 weight: .semibold, color: c.map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1) } ?? ink)
        }
        let byID = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for link in board.links ?? [] {
            guard let parent = byID[link.parent], let child = byID[link.child] else { continue }
            context.addPath(MindShape.branch(from: parent.frame, to: child.frame))
            context.setStrokeColor(colour(board.branchColor(of: child.id), alpha: 0.85))
            context.setLineWidth(MindShape.branchWidth(depth: board.depth(of: child.id)))
            context.setLineCap(.round)
            context.strokePath()
        }
        for item in shown {
            context.saveGState()
            context.translateBy(x: item.frame.midX, y: item.frame.midY)
            context.rotate(by: CGFloat((item.rotation ?? 0) * .pi / 180))
            context.translateBy(x: -item.frame.midX, y: -item.frame.midY)
            switch item.content {
            case .image(let asset):
                if var image = thumbnails.image(asset, bucket: ThumbnailCache.bucket(for: max(item.frame.width, item.frame.height) * scale)) {
                    if let crop = item.crop {
                        let pixels = CGRect(x: crop.minX * CGFloat(image.width), y: crop.minY * CGFloat(image.height),
                                            width: crop.width * CGFloat(image.width), height: crop.height * CGFloat(image.height))
                        image = image.cropping(to: pixels) ?? image
                    }
                    context.saveGState()
                    context.translateBy(x: item.frame.minX, y: item.frame.maxY)
                    context.scaleBy(x: 1, y: -1)
                    context.draw(image, in: CGRect(origin: .zero, size: item.frame.size))
                    context.restoreGState()
                }
            case .text(let string, let size):
                if board.isMindMap {
                    let central = board.parent(of: item.id) == nil
                    let tint = board.branchColor(of: item.id) ?? (central ? item.color : nil)
                    let look = MindShape.node(item.frame)
                    let path = CGPath(roundedRect: look.rect, cornerWidth: look.radius, cornerHeight: look.radius, transform: nil)
                    context.addPath(path)
                    context.setFillColor(colour(tint, alpha: central ? 0.16 : 0.09))
                    context.fillPath()
                    context.addPath(path)
                    context.setStrokeColor(colour(tint, alpha: central ? 0.9 : 0.55))
                    context.setLineWidth(central ? 2 : 1.2)
                    context.strokePath()
                }
                let chosen = item.color.flatMap(HexColor.init).map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1) }
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = item.align == .center ? .center : item.align == .right ? .right : .left
                (string as NSString).draw(with: item.frame.insetBy(dx: 4, dy: 4), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                          attributes: [.font: item.textFont(size: item.textPoints ?? size.points),
                                                       .foregroundColor: chosen ?? ink, .paragraphStyle: paragraph])
            case .drawing(let sketch):
                context.saveGState()
                context.translateBy(x: item.frame.minX, y: item.frame.minY)
                if sketch.size.width > 0, sketch.size.height > 0 {
                    context.scaleBy(x: item.frame.width / sketch.size.width, y: item.frame.height / sketch.size.height)
                }
                StrokePainter.draw(sketch.strokes, in: context, scale: CGSize(width: 1, height: 1))
                context.restoreGState()
            case .font(let specimen):
                let font = NSFont(name: specimen.postScript, size: specimen.points) ?? NSFont.systemFont(ofSize: specimen.points)
                draw(specimen.title, in: CGRect(x: item.frame.minX, y: item.frame.minY, width: item.frame.width, height: 16), size: 11,
                     color: ink.withAlphaComponent(0.55))
                // Black on white and white on black side by side, as on the board.
                let half = (item.frame.width - 6) / 2
                for (k, light) in [true, false].enumerated() {
                    let panel = CGRect(x: item.frame.minX + CGFloat(k) * (half + 6), y: item.frame.minY + 18, width: half, height: item.frame.height - 18)
                    context.addPath(CGPath(roundedRect: panel, cornerWidth: 6, cornerHeight: 6, transform: nil))
                    context.setFillColor(light ? .white : .black)
                    context.fillPath()
                    (specimen.sample as NSString).draw(with: panel.insetBy(dx: 8, dy: 8), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                                      attributes: [.font: font, .foregroundColor: light ? NSColor.black : NSColor.white])
                }
            case .swatch(let hex):
                if let c = HexColor(hex) {
                    context.setFillColor(CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1))
                    context.fill(item.frame)
                    let light = 0.299 * c.red + 0.587 * c.green + 0.114 * c.blue > 0.6
                    draw(hex, in: CGRect(x: item.frame.minX + 8, y: item.frame.maxY - 22, width: item.frame.width - 16, height: 16),
                         size: 11, color: light ? .black : .white)
                }
            }
            if !item.note.isEmpty {
                draw(item.note, in: CGRect(x: item.frame.minX, y: item.frame.maxY + 6, width: max(item.frame.width, 140), height: 40),
                     size: 11, color: ink.withAlphaComponent(0.65))
            }
            context.restoreGState()
        }
        guard let image = context.makeImage() else { throw ExportError.failed }
        return try encode(image, as: .png)
    }

    private static func draw(_ string: String, in rect: CGRect, size: CGFloat, weight: NSFont.Weight = .regular,
                             color: NSColor = .black, alignment: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        (string as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                  attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                               .foregroundColor: color, .paragraphStyle: style])
    }

    private static func encode(_ image: CGImage, as type: UTType, quality: Double = 0.85) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)
        else { throw ExportError.failed }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ExportError.failed }
        return data as Data
    }

    /// Re-encodes as JPEG so the PDF stays a reasonable size.
    private static func compressed(_ image: CGImage) -> CGImage? {
        guard let data = try? encode(image, as: .jpeg),
              let provider = CGDataProvider(data: data as CFData) else { return image }
        return CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
