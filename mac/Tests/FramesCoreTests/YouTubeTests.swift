import XCTest
@testable import FramesCore

final class YouTubeTests: XCTestCase {
    func testFindsTheVideoInEveryKindOfAddress() {
        let id = "dQw4w9WgXcQ"
        for address in ["https://www.youtube.com/watch?v=\(id)&t=42s", "https://m.youtube.com/watch?feature=share&v=\(id)",
                        "https://youtu.be/\(id)?si=abc", "https://www.youtube.com/shorts/\(id)",
                        "https://www.youtube-nocookie.com/embed/\(id)", "https://i.ytimg.com/vi/\(id)/hqdefault.jpg?sqp=x",
                        "https://i.ytimg.com/vi_webp/\(id)/maxresdefault.webp"] {
            XCTAssertEqual(YouTube.videoID(from: URL(string: address)!), id, address)
        }
        for address in ["https://www.youtube.com/", "https://www.youtube.com/watch?v=short", "https://www.youtube.com/@channel",
                        "https://example.com/watch?v=\(id)", "https://www.youtube.com/results?search_query=x"] {
            XCTAssertNil(YouTube.videoID(from: URL(string: address)!), address)
        }
    }

    func testThumbnailsAndPages() {
        XCTAssertEqual(YouTube.thumbnailCandidates(for: "dQw4w9WgXcQ").first?.absoluteString,
                       "https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg")
        XCTAssertEqual(YouTube.watchURL(for: "dQw4w9WgXcQ", at: 83.6).absoluteString,
                       "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=83s")
        XCTAssertEqual(YouTube.videoTitle(fromPageTitle: "(3) Some film - YouTube"), "Some film")
        XCTAssertNil(YouTube.videoTitle(fromPageTitle: "YouTube"))
        XCTAssertEqual(YouTube.startSeconds(in: URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=83s")!), 83)
        XCTAssertEqual(YouTube.startSeconds(in: URL(string: "https://youtu.be/dQw4w9WgXcQ?t=1m23s")!), 83)
        XCTAssertEqual(YouTube.startSeconds(in: URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")!), 0)
        XCTAssertTrue(YouTube.isSite(URL(string: "https://music.youtube.com/")!))
        XCTAssertFalse(YouTube.isSite(URL(string: "https://notyoutube.com/")!))
    }

    func testAnOfflineCopyTakesTheThumbnailsPlace() {
        var library = Library()
        let p = library.addProject(named: "P")
        var mood = UUID()
        library.updateProject(p) { mood = $0.addMoodboard(named: "M") }
        let thumbnail = AssetRef(fileName: "thumb.jpg", pixelWidth: 1280, pixelHeight: 720)
        let video = URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")!
        library.setInfo(AssetInfo(source: video, title: "Film", video: video), for: thumbnail.fileName)
        library.updateProject(p) { $0.updateSection(mood) {
            var m = Moodboard()
            m.items.append(CanvasItem(content: .image(thumbnail), frame: CGRect(x: 0, y: 0, width: 320, height: 180),
                                      crop: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)))
            $0.content = .moodboard(m)
        } }
        let copy = AssetRef(fileName: "copy.mp4", pixelWidth: 1920, pixelHeight: 1080, duration: 12)
        library.replaceAsset(named: thumbnail.fileName, with: copy)
        let section = library.section(at: SectionAddress(project: p, section: mood))!
        guard case .moodboard(let m) = section.content else { return XCTFail() }
        XCTAssertEqual(m.items[0].asset, copy)
        XCTAssertNotNil(m.items[0].crop, "same shape, so the crop is kept")
        XCTAssertEqual(library.info(for: copy).video, video)
        XCTAssertEqual(library.info(for: copy).title, "Film")
    }
}
