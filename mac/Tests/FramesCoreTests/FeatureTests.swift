import XCTest
import PDFKit
import ImageIO
import UniformTypeIdentifiers
@testable import FramesCore

private func root() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("frames-feature-\(UUID().uuidString)")
}

private func ref(_ w: Int = 400, _ h: Int = 200) -> AssetRef {
    AssetRef(fileName: "\(UUID().uuidString).png", pixelWidth: w, pixelHeight: h)
}

private func twoColourPNG() -> Data {
    let c = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 150, height: 100))
    c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); c.fill(CGRect(x: 150, y: 0, width: 50, height: 100))
    let data = NSMutableData()
    let d = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, nil)
    CGImageDestinationFinalize(d)
    return data as Data
}

private func item(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 100, _ h: CGFloat = 50) -> CanvasItem {
    CanvasItem(content: .image(ref(Int(w), Int(h))), frame: CGRect(x: x, y: y, width: w, height: h))
}

final class UpgradeTests: XCTestCase {
    /// A library in the exact shape written before these features existed.
    func testEarlierLibrariesStillOpen() throws {
        let old = #"""
        {"version":1,"selectedProjectID":"55E7C90D-8CD9-4189-AE42-8C0219B7F1A8","projects":[{"id":"55E7C90D-8CD9-4189-AE42-8C0219B7F1A8","name":"Old","selectedSectionID":"75C4F4A4-9182-4CD0-86B3-1BD66F7FCE0B","sections":[
        {"id":"75C4F4A4-9182-4CD0-86B3-1BD66F7FCE0B","name":"Storyboard","content":{"storyboard":{"_0":{"aspect":"widescreen","frameSize":"medium","showsNotes":true,"frames":[{"id":"11111111-1111-1111-1111-111111111111","note":"n","showsWholeImage":false,"asset":{"fileName":"a.png","pixelWidth":4,"pixelHeight":2}}]}}}},
        {"id":"22222222-2222-2222-2222-222222222222","name":"Mood","content":{"moodboard":{"_0":{"viewport":{"offset":[0,0],"scale":1},"items":[{"id":"33333333-3333-3333-3333-333333333333","note":"","frame":[[1,2],[3,4]],"content":{"text":{"_0":"hi","_1":"medium"}}}]}}}}]}]}
        """#
        let library = try JSONDecoder().decode(Library.self, from: Data(old.utf8))
        XCTAssertEqual(library.projects[0].sections.count, 2)
    }
}

final class ArrangeTests: XCTestCase {
    func testAlignDistributeAndGroup() {
        var board = Moodboard()
        board.items = [item(0, 0), item(130, 40), item(500, 90)]
        let ids = Set(board.items.map(\.id))
        board.align(ids, .top)
        XCTAssertEqual(Set(board.items.map(\.frame.minY)), [0])
        board.distribute(ids, .horizontal)
        XCTAssertEqual(board.items.map(\.frame.minX), [0, 250, 500])
        board.group([board.items[0].id, board.items[1].id])
        XCTAssertEqual(board.expandingGroups([board.items[0].id]).count, 2)
        board.ungroup([board.items[1].id])
        XCTAssertEqual(board.expandingGroups([board.items[0].id]).count, 1)
    }

    func testAutoArrangeKeepsProportionsWithoutOverlap() {
        var board = Moodboard()
        board.items = [item(0, 0, 300, 100), item(5, 5, 80, 200), item(10, 10, 100, 100), item(0, 0, 400, 100), item(1, 1, 90, 60)]
        let before = board.items.map { $0.frame.width / $0.frame.height }
        board.autoArrange(Set(board.items.map(\.id)))
        for (i, a) in board.items.enumerated() {
            XCTAssertEqual(a.frame.width / a.frame.height, before[i], accuracy: 0.001)
            for b in board.items.dropFirst(i + 1) { XCTAssertFalse(a.frame.insetBy(dx: 1, dy: 1).intersects(b.frame)) }
        }
    }

    func testSnapping() {
        let snap = CanvasGeometry.snap(CGRect(x: 103, y: 500, width: 50, height: 50),
                                       to: [CGRect(x: 0, y: 0, width: 100, height: 100)], threshold: 6)
        XCTAssertEqual(snap.offset, CGSize(width: -3, height: 0))
        XCTAssertEqual(snap.vertical, 100)
        XCTAssertNil(snap.horizontal)
    }

    func testShiftStretchesAndOptionCropsWithThePictureStill() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 100)
        let free = CanvasGeometry.resize(rect, corner: .bottomRight, by: CGSize(width: 50, height: -20), rotation: 0, free: true)
        XCTAssertEqual(free, CGRect(x: 100, y: 100, width: 250, height: 80))
        let a = CanvasGeometry.cropResize(rect, corner: .topLeft, by: CGSize(width: 50, height: 10), rotation: 0, crop: nil)
        XCTAssertEqual(a.frame, CGRect(x: 150, y: 110, width: 150, height: 90))
        XCTAssertEqual(a.crop!.minX, 0.25, accuracy: 1e-9)
        XCTAssertEqual(a.crop!.height, 0.9, accuracy: 1e-9)
        let b = CanvasGeometry.cropResize(a.frame, corner: .topLeft, by: CGSize(width: -500, height: -500), rotation: 0, crop: a.crop)
        XCTAssertEqual(b.frame.minX, 100, accuracy: 1e-9)
        XCTAssertEqual(b.frame.width, 200, accuracy: 1e-9)
        XCTAssertNil(b.crop)
    }

    func testRotatedResizeKeepsOppositeCornerStill() {
        let rect = CGRect(x: 10, y: 20, width: 200, height: 100)
        for angle in [0.0, 30, 90, 215] {
            let out = CanvasGeometry.resize(rect, corner: .bottomRight, by: CGSize(width: 40, height: 55), rotation: angle)
            func topLeft(_ r: CGRect) -> CGPoint {
                let v = CanvasGeometry.rotate(CGSize(width: -r.width / 2, height: -r.height / 2), degrees: angle)
                return CGPoint(x: r.midX + v.width, y: r.midY + v.height)
            }
            XCTAssertEqual(topLeft(out).x, topLeft(rect).x, accuracy: 0.001)
            XCTAssertEqual(topLeft(out).y, topLeft(rect).y, accuracy: 0.001)
            XCTAssertEqual(out.width / out.height, 2, accuracy: 0.001)
        }
        let quarter = CanvasGeometry.bounds(rect, rotation: 90)
        XCTAssertEqual(quarter.width, 100, accuracy: 0.001)
    }
}

final class WorkflowTests: XCTestCase {
    func testSendBetweenSections() {
        var library = Library()
        let p = library.addBoardProject(named: "A")
        var mood = UUID()
        library.updateProject(p) { mood = $0.addMoodboard(named: "M") }
        let board = SectionAddress(project: p, section: library.projects[0].sections[0].id)
        let canvas = SectionAddress(project: p, section: mood)
        library.updateProject(p) { $0.updateSection(board.section) {
            var s = Storyboard(); s.insert([ref(), ref()]); s.frames[0].note = "keep"; $0.content = .storyboard(s)
        } }
        guard case .storyboard(let start) = library.section(at: board)!.content else { return XCTFail() }
        XCTAssertEqual(library.transfer([start.frames[0].id], from: board, to: canvas, move: false), 1)
        XCTAssertEqual(library.section(at: board)!.assets.count, 2)
        library.updateProject(p) { $0.updateSection(mood) {
            guard case .moodboard(var m) = $0.content else { return }
            m.items.append(CanvasItem(content: .text("t", .small), frame: .zero)); $0.content = .moodboard(m)
        } }
        guard case .moodboard(let m) = library.section(at: canvas)!.content else { return XCTFail() }
        XCTAssertEqual(m.items[0].note, "keep")
        XCTAssertEqual(library.transfer(Set(m.items.map(\.id)), from: canvas, to: board, move: true), 1)
        guard case .moodboard(let left) = library.section(at: canvas)!.content else { return XCTFail() }
        XCTAssertEqual(left.items.count, 1, "text can't go to a storyboard, so it stays")
        XCTAssertEqual(library.section(at: board)!.assets.count, 3)
    }

    func testSearch() {
        var library = Library()
        let p = library.addBoardProject(named: "Night film")
        let a = ref()
        library.updateProject(p) { $0.updateSection($0.sections[0].id) {
            var s = Storyboard(); s.insert([a, ref()]); s.frames[1].shot = ShotDetails(size: "Close-up", lens: "85mm"); $0.content = .storyboard(s)
        } }
        library.setInfo(AssetInfo(author: "Ana", tags: AssetInfo.tags(from: "neon, rain, Neon")), for: a.fileName)
        XCTAssertEqual(library.info(for: a).tags, ["neon", "rain"])
        XCTAssertEqual(library.search("NEON rain").count, 1)
        XCTAssertEqual(library.search("85mm night").count, 1)
        XCTAssertEqual(library.search("night").count, 2)
        XCTAssertTrue(library.search("  ").isEmpty)
        XCTAssertTrue(library.search("neon 85mm").isEmpty)
    }

    func testTimeline() {
        var board = Storyboard()
        board.insert([ref(), ref(), ref()])
        board.frames[1].shot = ShotDetails(duration: 1.5)
        let line = Timeline(board)
        XCTAssertEqual(line.total, 7.5)
        XCTAssertEqual(line.start(of: 2), 4.5)
        XCTAssertEqual([line.index(at: 0), line.index(at: 3), line.index(at: 4.6), line.index(at: 99)], [0, 1, 2, 2])
    }

    func testPalette() throws {
        let store = AssetStore(root: root())
        let a = try store.importImage(data: twoColourPNG())
        let image = try XCTUnwrap(ThumbnailCache(store: store).image(a, bucket: 320))
        let colours = PaletteExtractor.colors(in: image)
        XCTAssertEqual(colours.first!.red, 1, accuracy: 0.05)
        XCTAssertTrue(colours.contains { $0.blue > 0.9 && $0.red < 0.1 })
    }

    func testPaletteFindsAVividSubjectOnADarkBackground() throws {
        // A shaded red disc over a mostly black picture, like a flower filmed at night.
        let side = 120
        let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.02, green: 0.02, blue: 0.03, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        for step in 0..<6 {
            let shade = 0.55 + Double(step) * 0.08
            context.setFillColor(CGColor(srgbRed: shade, green: 0.12, blue: 0.22, alpha: 1))
            let inset = CGFloat(30 + step * 4)
            context.fillEllipse(in: CGRect(x: inset, y: inset, width: CGFloat(side) - 2 * inset, height: CGFloat(side) - 2 * inset))
        }
        let image = try XCTUnwrap(context.makeImage())
        let colours = PaletteExtractor.colors(in: image)
        XCTAssertTrue(colours.prefix(2).contains { $0.red > 0.5 && $0.green < 0.25 }, "\(colours.map(\.string))")
        // Cropped to the disc's centre, the black is gone.
        let centre = PaletteExtractor.colors(in: image, crop: CGRect(x: 0.45, y: 0.45, width: 0.1, height: 0.1))
        XCTAssertFalse(centre.contains { $0.red < 0.1 && $0.green < 0.1 && $0.blue < 0.1 })
    }

    func testExports() throws {
        let store = AssetStore(root: root())
        let cache = ThumbnailCache(store: store)
        let a = try store.importImage(data: twoColourPNG())
        var board = Storyboard()
        board.insert(Array(repeating: a, count: 20))
        board.frames[0].note = "Opening shot"
        board.frames[0].shot = ShotDetails(size: "Wide", duration: 4)
        let pdf = try XCTUnwrap(PDFDocument(data: BoardExporter.storyboardPDF(board, title: "My Film", library: Library(), thumbnails: cache)))
        XCTAssertGreaterThan(pdf.pageCount, 1)
        XCTAssertTrue(pdf.string!.contains("Opening shot"))
        XCTAssertTrue(pdf.string!.contains("My Film"))
        var mood = Moodboard()
        mood.items = [CanvasItem(content: .image(a), frame: CGRect(x: 0, y: 0, width: 200, height: 100), note: "n", rotation: 20,
                                 crop: CGRect(x: 0, y: 0, width: 0.5, height: 1)),
                      CanvasItem(content: .swatch("#00FF00"), frame: CGRect(x: 300, y: 0, width: 100, height: 100)),
                      CanvasItem(content: .text("Hello", .large), frame: CGRect(x: 0, y: 200, width: 200, height: 50))]
        let png = try BoardExporter.moodboardPNG(mood, dark: false, thumbnails: cache)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        XCTAssertGreaterThan(CGImageSourceCreateImageAtIndex(source, 0, nil)!.width, 800)
        if let out = ProcessInfo.processInfo.environment["EXPORT_DIR"] {
            try png.write(to: URL(fileURLWithPath: out + "/mood.png"))
            try BoardExporter.storyboardPDF(board, title: "My Film", library: Library(), thumbnails: cache)
                .write(to: URL(fileURLWithPath: out + "/board.pdf"))
        }
        XCTAssertThrowsError(try BoardExporter.moodboardPNG(Moodboard(), dark: true, thumbnails: cache))
    }

    func testBackupRoundTrip() throws {
        let first = AssetStore(root: root()), second = AssetStore(root: root())
        let a = try first.importImage(data: twoColourPNG())
        var library = Library()
        let p = library.addBoardProject(named: "Film")
        library.updateProject(p) { $0.updateSection($0.sections[0].id) {
            var s = Storyboard(); s.insert([a]); $0.content = .storyboard(s)
        } }
        library.setInfo(AssetInfo(tags: ["x"]), for: a.fileName)
        let folder = root()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("film.framesproject")
        try ProjectBackup.write(library.projects[0], from: library, assets: first, to: file)
        try ProjectBackup.write(library.projects[0], from: library, assets: first, to: file) // overwrite
        let restored = try ProjectBackup.read(file, assets: second)
        XCTAssertNotEqual(restored.project.id, p)
        XCTAssertEqual(restored.project.sections[0].assets, [a])
        XCTAssertEqual(restored.info[a.fileName]?.tags, ["x"])
        XCTAssertEqual(try Data(contentsOf: second.url(for: a)), try Data(contentsOf: first.url(for: a)))
        try Data("nope".utf8).write(to: file)
        XCTAssertThrowsError(try ProjectBackup.read(file, assets: second))
    }

    func testBackupRejectsPathsOutsideTheArchive() throws {
        let store = AssetStore(root: root())
        var library = Library()
        let p = library.addBoardProject(named: "Evil")
        library.updateProject(p) { $0.updateSection($0.sections[0].id) {
            var s = Storyboard(); s.insert([AssetRef(fileName: "../escape.png", pixelWidth: 1, pixelHeight: 1)]); $0.content = .storyboard(s)
        } }
        let work = root()
        try FileManager.default.createDirectory(at: work.appendingPathComponent("in/Assets"), withIntermediateDirectories: true)
        let project = try JSONSerialization.jsonObject(with: JSONEncoder().encode(library.projects[0]))
        try JSONSerialization.data(withJSONObject: ["version": 1, "project": project, "info": [:]])
            .write(to: work.appendingPathComponent("in/project.json"))
        try Data("x".utf8).write(to: work.appendingPathComponent("in/escape.png"))
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", work.appendingPathComponent("in").path, work.appendingPathComponent("e.framesproject").path]
        try zip.run(); zip.waitUntilExit()
        XCTAssertThrowsError(try ProjectBackup.read(work.appendingPathComponent("e.framesproject"), assets: store))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.directory.deletingLastPathComponent().appendingPathComponent("escape.png").path))
    }
}
