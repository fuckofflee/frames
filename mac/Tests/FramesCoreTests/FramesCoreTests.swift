import XCTest
import ImageIO
import AVFoundation
import UniformTypeIdentifiers
@testable import FramesCore

private func asset(_ w: Int = 1600, _ h: Int = 900) -> AssetRef {
    AssetRef(fileName: UUID().uuidString, pixelWidth: w, pixelHeight: h)
}

private func makeImage(width: Int, height: Int, type: UTType, orientation: Int = 1) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.2, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!,
                               [kCGImagePropertyOrientation: orientation] as CFDictionary)
    XCTAssertTrue(CGImageDestinationFinalize(destination))
    return data as Data
}

private func temporaryRoot() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("frames-test-\(UUID().uuidString)")
}

private func makeVideo(width: Int, height: Int, rotated: Bool = false) async throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
    if rotated { input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(height), ty: 0) }
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
    writer.add(input)
    XCTAssertTrue(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32ARGB, nil, &buffer)
    for frame in 0..<20 {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
    }
    input.markAsFinished()
    await writer.finishWriting()
    return url
}

final class VideoTests: XCTestCase {
    func testImportsVideoWithSizeDurationAndPoster() async throws {
        let store = AssetStore(root: temporaryRoot())
        let ref = try await store.importMedia(at: makeVideo(width: 320, height: 180))
        XCTAssertTrue(ref.isVideo)
        XCTAssertEqual([ref.pixelWidth, ref.pixelHeight], [320, 180])
        XCTAssertEqual(ref.duration ?? 0, 2, accuracy: 0.15)
        XCTAssertNotNil(ThumbnailCache(store: store).image(ref, bucket: 320))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: ref).path))
    }

    func testRotatedVideoReportsDisplayedSize() async throws {
        let store = AssetStore(root: temporaryRoot())
        let ref = try await store.importMedia(at: makeVideo(width: 320, height: 180, rotated: true))
        XCTAssertEqual([ref.pixelWidth, ref.pixelHeight], [180, 320])
    }

    func testBrokenVideoIsRejected() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        try Data("not a video".utf8).write(to: url)
        do {
            _ = try await AssetStore(root: temporaryRoot()).importMedia(at: url)
            XCTFail("should have thrown")
        } catch {}
    }

    func testLibrariesSavedBeforeVideoStillOpen() throws {
        let old = Data(#"{"fileName":"a.png","pixelWidth":4,"pixelHeight":2}"#.utf8)
        XCTAssertFalse(try JSONDecoder().decode(AssetRef.self, from: old).isVideo)
    }
}

final class ArenaTests: XCTestCase {
    private let json = #"""
    {"meta":{"current_page":1,"has_more_pages":true},"data":[
     {"id":1,"type":"Image","title":"A","image":{"src":"https://x.test/o.jpg","content_type":"image/jpeg","small":{"src":"https://x.test/s.jpg"}}},
     {"id":2,"type":"Text","title":null,"image":null,"content":{"plain":"Hello"}},
     {"id":3,"type":"Attachment","attachment":{"url":"https://x.test/v.mp4","content_type":"video/mp4"}},
     {"id":4,"type":"Attachment","attachment":{"url":"https://x.test/d.pdf","content_type":"application/pdf"},"image":null},
     {"id":5,"type":"Channel","slug":"inner","title":"Inner","counts":{"contents":3}},
     {"id":6,"type":"Image","image":{"src":"http://x.test/insecure.jpg"}},
     {"nonsense":true}
    ]}
    """#

    func testDecodesChannelContents() throws {
        let page = try JSONDecoder().decode(ArenaPage<ArenaEntry>.self, from: Data(json.utf8))
        XCTAssertEqual(page.nextPage, 2)
        XCTAssertEqual(page.items.count, 6)
        let blocks = page.items.compactMap { if case .block(let b) = $0 { b } else { nil } }
        XCTAssertEqual(blocks[0].media, .image(URL(string: "https://x.test/o.jpg")!, mimeType: "image/jpeg"))
        XCTAssertEqual(blocks[0].thumbnail?.lastPathComponent, "s.jpg")
        XCTAssertEqual(blocks[1].media, .text("Hello"))
        XCTAssertEqual(blocks[2].media, .video(URL(string: "https://x.test/v.mp4")!, mimeType: "video/mp4"))
        XCTAssertNil(blocks[3].media)
        XCTAssertNil(blocks[4].media, "only https files are fetched")
    }

    func testReadsChannelLinks() {
        XCTAssertEqual(ArenaClient.slug(from: "https://www.are.na/some-one/My-Channel"), "my-channel")
        XCTAssertEqual(ArenaClient.slug(from: " are.na/a/b-c "), "b-c")
        XCTAssertEqual(ArenaClient.slug(from: "arena-influences"), "arena-influences")
        for bad in ["", "https://example.com/a/b", "are.na/only", "a b", "..", "x?y=1"] {
            XCTAssertNil(ArenaClient.slug(from: bad), bad)
        }
    }

    func testRecognisesBlockAddresses() {
        func id(_ s: String) -> Int? { ArenaClient.blockID(from: URL(string: s)!) }
        XCTAssertEqual(id("https://www.are.na/block/123"), 123)
        XCTAssertEqual(id("https://are.na/someone/channel/block/45?x=1"), 45)
        XCTAssertNil(id("https://www.are.na/someone/channel"))
        XCTAssertNil(id("https://www.are.na/block/abc"))
        XCTAssertNil(id("https://evil.test/block/123"))
    }

    func testTokenIsSentOnlyWhenPresent() {
        XCTAssertNil(ArenaClient().request("me").value(forHTTPHeaderField: "Authorization"))
        let request = ArenaClient(token: "abc").request("me")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        XCTAssertEqual(request.url?.host(), "api.are.na")
    }
}

final class ModelTests: XCTestCase {
    func testNewProjectStartsWithAMoodboard() {
        var project = Project(name: "Film")
        XCTAssertEqual(project.sections.map(\.name), ["Moodboard"])
        XCTAssertEqual(project.sections[0].kind, .moodboard)
        project.deleteSection(project.sections[0].id)
        XCTAssertEqual(project.sections.count, 1, "a project keeps at least one section")
        let storyboard = project.addSection(.storyboard)
        project.deleteSection(project.sections[0].id)
        XCTAssertEqual(project.sections.map(\.id), [storyboard])
    }

    func testSectionLifecycle() {
        var project = Project(name: "Film")
        let a = project.addMoodboard(named: "Lighting")
        let b = project.addSection(.palette, named: "Type")
        project.renameSection(a, to: "  Light  ")
        project.renameSection(b, to: "   ")
        project.moveSection(b, to: 0)
        XCTAssertEqual(project.sections.map(\.name), ["Type", "Moodboard", "Light"])
        project.selectedSectionID = a
        project.deleteSection(a)
        XCTAssertEqual(project.sections.count, 2)
        XCTAssertTrue(project.sections.contains { $0.id == project.selectedSectionID })
    }

    private func threeSections() -> (Project, UUID, UUID, UUID) {
        var project = Project(name: "Film")
        let a = project.sections[0].id
        let b = project.addSection(.storyboard)
        let c = project.addSection(.palette)
        return (project, a, b, c)
    }

    func testClosingATabHidesItButKeepsTheSection() {
        var (project, a, b, c) = threeSections()
        project.selectSection(a)
        project.closeSection(b)
        XCTAssertEqual(project.sections.map(\.id), [a, b, c])
        XCTAssertEqual(project.openSections.map(\.id), [a, c])
        XCTAssertEqual(project.selectedSectionID, a)
    }

    func testClosingTheShownTabMovesOnAndTheLastTabStaysOpen() {
        var (project, a, b, c) = threeSections()
        project.selectSection(b)
        project.closeSection(b)
        XCTAssertEqual(project.selectedSectionID, c)
        project.closeSection(c)
        XCTAssertEqual(project.selectedSectionID, a)
        project.closeSection(a)
        XCTAssertEqual(project.openSections.map(\.id), [a])
        XCTAssertEqual(project.closedSectionIDs, [b, c])
    }

    func testChoosingASectionFromTheSidebarOpensItsTabAgain() {
        var (project, a, b, _) = threeSections()
        project.selectSection(a)
        project.closeSection(b)
        project.selectSection(b)
        XCTAssertEqual(project.openSections.count, 3)
        XCTAssertNil(project.closedSectionIDs)
    }

    func testDeletingASectionRemovesItForGoodAndForgetsItWasClosed() {
        var (project, a, b, c) = threeSections()
        project.selectSection(a)
        project.closeSection(b)
        project.deleteSection(b)
        XCTAssertEqual(project.sections.map(\.id), [a, c])
        XCTAssertNil(project.closedSectionIDs)
        project.selectSection(c)
        project.closeSection(c)
        project.deleteSection(a)
        XCTAssertEqual(project.sections.map(\.id), [c])
        XCTAssertEqual(project.selectedSectionID, c)
        XCTAssertEqual(project.openSections.count, 1)
    }

    func testClosedTabsSurviveSavingAndOldFilesStillOpen() throws {
        var (project, a, b, _) = threeSections()
        project.selectSection(a)
        project.closeSection(b)
        let again = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(again.closedSectionIDs, [b])
        // A project written before tabs could be closed has no such list.
        let plain = Project(name: "Old")
        let text = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        XCTAssertFalse(text.contains("closedSectionIDs"))
        XCTAssertNil(try JSONDecoder().decode(Project.self, from: Data(text.utf8)).closedSectionIDs)
    }

    func testACopyOfAProjectHasAllItsTabsOpen() {
        var (project, a, b, _) = threeSections()
        project.selectSection(a)
        project.closeSection(b)
        project.renewIdentifiers()
        XCTAssertNil(project.closedSectionIDs)
    }

    func testStoryboardOrdering() {
        var board = Storyboard()
        board.insert([asset(), asset(), asset()])
        let ids = board.frames.map(\.id)
        board.move(ids[0], to: 2)
        XCTAssertEqual(board.frames.map(\.id), [ids[1], ids[2], ids[0]])
        board.move(ids[0], to: 99)
        XCTAssertEqual(board.frames.last?.id, ids[0])
        board.insert([asset()], at: 1)
        XCTAssertEqual(board.frames.count, 4)
        board.remove([ids[0]])
        XCTAssertEqual(board.frames.count, 3)
    }

    func testStacking() {
        var board = Moodboard()
        board.items = (0..<3).map { CanvasItem(content: .image(asset()), frame: CGRect(x: $0, y: 0, width: 10, height: 10)) }
        let first = board.items[0].id
        board.bringToFront([first])
        XCTAssertEqual(board.items.last?.id, first)
        board.sendToBack([first])
        XCTAssertEqual(board.items.first?.id, first)
    }

    /// + and - step past the next overlapping item, skipping ones elsewhere on the board.
    func testLayerSteps() {
        var board = Moodboard()
        let frames = [CGRect(x: 0, y: 0, width: 100, height: 100), CGRect(x: 500, y: 0, width: 100, height: 100),
                      CGRect(x: 50, y: 10, width: 100, height: 100), CGRect(x: 60, y: 5, width: 100, height: 100)]
        board.items = frames.map { CanvasItem(content: .image(asset()), frame: $0) }
        let ids = board.items.map(\.id)
        XCTAssertTrue(board.bringForward([ids[0]]))
        XCTAssertEqual(board.items.map(\.id), [ids[1], ids[2], ids[0], ids[3]])
        board.bringForward([ids[0]])
        XCTAssertEqual(board.items.map(\.id), [ids[1], ids[2], ids[3], ids[0]])
        XCTAssertFalse(board.bringForward([ids[0]]))
        XCTAssertTrue(board.sendBackward([ids[0]]))
        XCTAssertEqual(board.items.map(\.id), [ids[1], ids[2], ids[0], ids[3]])
    }
}

final class GeometryTests: XCTestCase {
    func testGridCellsAreUniformAndFitWidth() {
        for width in stride(from: CGFloat(320), through: 2000, by: 37) {
            let grid = GridMetrics(width: width, targetWidth: 260, aspect: 16 / 9, noteHeight: 50)
            let used = CGFloat(grid.columns) * grid.cellWidth + CGFloat(grid.columns - 1) * grid.spacing
            XCTAssertLessThanOrEqual(used, width)
            XCTAssertGreaterThan(used, width - CGFloat(grid.columns))
        }
    }

    func testGridHitTesting() {
        let grid = GridMetrics(width: 820, targetWidth: 260, aspect: 16 / 9, noteHeight: 40)
        XCTAssertEqual(grid.columns, 3)
        for i in 0..<7 {
            let o = grid.origin(of: i)
            let middle = CGPoint(x: o.x + grid.cellWidth / 2 - 1, y: o.y + 10)
            XCTAssertEqual(grid.slot(at: middle, count: 7), i)
            XCTAssertEqual(grid.insertionIndex(at: middle, count: 7), i)
            XCTAssertEqual(grid.frameIndex(at: middle, count: 7), i)
        }
        XCTAssertEqual(grid.slot(at: CGPoint(x: 5000, y: 5000), count: 7), 6)
        XCTAssertEqual(grid.insertionIndex(at: CGPoint(x: 5000, y: 5000), count: 7), 7)
        XCTAssertNil(grid.frameIndex(at: CGPoint(x: 5000, y: 5000), count: 7))
    }

    func testResizeKeepsProportionAndAnchor() {
        let rect = CGRect(x: 100, y: 100, width: 300, height: 200)
        for corner in Corner.allCases {
            for delta in [CGSize(width: 80, height: -10), CGSize(width: -900, height: -900), CGSize(width: 900, height: 900)] {
                let r = CanvasGeometry.resize(rect, corner: corner, by: delta)
                XCTAssertEqual(r.width / r.height, 1.5, accuracy: 0.0001)
                XCTAssertEqual(corner.isLeft ? r.maxX : r.minX, corner.isLeft ? rect.maxX : rect.minX, accuracy: 0.0001)
                XCTAssertEqual(corner.isTop ? r.maxY : r.minY, corner.isTop ? rect.maxY : rect.minY, accuracy: 0.0001)
                XCTAssertGreaterThanOrEqual(min(r.width, r.height), CanvasGeometry.minimumSide - 0.0001)
            }
        }
    }

    func testPlacementPreservesProportions() {
        let assets = [asset(4000, 1000), asset(1000, 3000), asset(500, 500)]
        let rects = CanvasGeometry.placement(for: assets, around: CGPoint(x: 50, y: 70))
        for (a, r) in zip(assets, rects) { XCTAssertEqual(r.width / r.height, a.aspectRatio, accuracy: 0.0001) }
        XCTAssertEqual(CanvasGeometry.union(rects).midX, 50, accuracy: 0.0001)
        XCTAssertEqual(CanvasGeometry.union(rects).midY, 70, accuracy: 0.0001)
    }

    func testZoomKeepsAnchorStill() {
        let v = Viewport(offset: CGPoint(x: 30, y: -20), scale: 0.5)
        let anchor = CGPoint(x: 400, y: 300)
        let z = v.zoomed(to: 2, anchor: anchor)
        XCTAssertEqual(z.toCanvas(anchor).x, v.toCanvas(anchor).x, accuracy: 0.0001)
        XCTAssertEqual(z.toCanvas(anchor).y, v.toCanvas(anchor).y, accuracy: 0.0001)
    }
}

final class HexColorTests: XCTestCase {
    func testRoundTripAndRejection() {
        XCTAssertEqual(HexColor("#EDFF00")?.string, "#EDFF00")
        XCTAssertEqual(HexColor("0a84ff")?.string, "#0A84FF")
        XCTAssertEqual(HexColor(red: 1.4, green: -1, blue: 0).string, "#FF0000")
        for bad in ["", "#FFF", "#GGGGGG", "+12345"] { XCTAssertNil(HexColor(bad), bad) }
    }
}

final class PersistenceTests: XCTestCase {
    func testImportsCommonFormats() throws {
        let store = AssetStore(root: temporaryRoot())
        for type in [UTType.jpeg, .png, .tiff, .heic, .gif] {
            let ref = try store.importImage(data: makeImage(width: 64, height: 32, type: type))
            XCTAssertEqual([ref.pixelWidth, ref.pixelHeight], [64, 32], type.identifier)
            XCTAssertNotNil(ThumbnailCache(store: store).image(ref, bucket: 320), type.identifier)
        }
        XCTAssertThrowsError(try store.importImage(data: Data("hello".utf8)))
    }

    func testRotatedPhotoReportsDisplayedSize() throws {
        let store = AssetStore(root: temporaryRoot())
        let ref = try store.importImage(data: makeImage(width: 64, height: 32, type: .jpeg, orientation: 6))
        XCTAssertEqual([ref.pixelWidth, ref.pixelHeight], [32, 64])
    }

    func testLargeImageIsDownsampled() throws {
        let store = AssetStore(root: temporaryRoot())
        let ref = try store.importImage(data: makeImage(width: 6000, height: 4000, type: .jpeg))
        let thumb = try XCTUnwrap(ThumbnailCache(store: store).image(ref, bucket: 640))
        XCTAssertEqual(thumb.width, 640)
    }

    @MainActor func testEverythingSurvivesRelaunch() throws {
        let root = temporaryRoot()
        let store = LibraryStore(root: root)
        let projectID = try XCTUnwrap(store.library.selectedProjectID)
        let storyboardID = store.storyboardID()
        let ref = try store.assets.importImage(data: makeImage(width: 40, height: 20, type: .png))
        let orphan = try store.assets.importImage(data: makeImage(width: 40, height: 20, type: .png))
        store.editStoryboard(storyboardID, in: projectID) {
            $0.insert([ref]); $0.frames[0].note = "Wide shot"; $0.aspect = .scope
        }
        var moodID = UUID()
        store.edit { $0.updateProject(projectID) { moodID = $0.addMoodboard(named: "Colour") } }
        store.editMoodboard(moodID, in: projectID) {
            $0.items = [CanvasItem(content: .image(ref), frame: CGRect(x: -12.5, y: 40, width: 333, height: 166.5), note: "n"),
                        CanvasItem(content: .text("Mood", .large), frame: CGRect(x: 1, y: 2, width: 200, height: 40))]
        }
        store.setViewport(Viewport(offset: CGPoint(x: 5, y: 6), scale: 0.75), section: moodID, in: projectID)
        store.flush()

        let reopened = LibraryStore(root: root)
        XCTAssertEqual(reopened.library, store.library)
        XCTAssertTrue(FileManager.default.fileExists(atPath: reopened.assets.url(for: ref).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.assets.url(for: orphan).path))
    }

    @MainActor func testUndoRedoAndCoalescing() throws {
        let store = LibraryStore(root: temporaryRoot())
        let id = try XCTUnwrap(store.library.selectedProjectID)
        for name in ["F", "Fi", "Fil"] {
            store.edit(coalescing: "name") { $0.updateProject(id) { $0.name = name } }
        }
        store.undo()
        XCTAssertEqual(store.library.selectedProject?.name, "Untitled Project")
        store.redo()
        XCTAssertEqual(store.library.selectedProject?.name, "Fil")
        store.edit { $0.deleteProject(id) }
        XCTAssertTrue(store.library.projects.isEmpty)
        store.undo()
        XCTAssertEqual(store.library.projects.map(\.id), [id])
    }

    @MainActor func testUnreadableLibraryIsBackedUpAndAssetsKept() throws {
        let root = temporaryRoot()
        let assets = AssetStore(root: root)
        let ref = try assets.importImage(data: makeImage(width: 8, height: 8, type: .png))
        try Data("{broken".utf8).write(to: LibraryRepository(root: root).fileURL)
        let store = LibraryStore(root: root)
        XCTAssertNotNil(store.warning)
        XCTAssertTrue(FileManager.default.fileExists(atPath: assets.url(for: ref).path))
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertTrue(files.contains { $0.hasPrefix("library-unreadable-") })
    }
}
