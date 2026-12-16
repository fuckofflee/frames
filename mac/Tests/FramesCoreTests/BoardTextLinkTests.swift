import XCTest
@testable import FramesCore

final class BoardTextLinkTests: XCTestCase {
    private let id = UUID()
    private var url: String { NoteLink.element(section: UUID(), element: id).url.absoluteString }

    func testLinksChosenWordsLeavingSpacesOutside() {
        let linked = BoardText.linking("see the blue sky", range: NSRange(location: 3, length: 10), to: url).text
        XCTAssertEqual(linked, "see [the blue](\(url)) sky")
        XCTAssertEqual(BoardText.plain(linked), "see the blue sky")
    }

    func testReplacesALinkTheWordsTouch() {
        let once = BoardText.linking("a red car", range: NSRange(location: 2, length: 3), to: url).text
        let twice = BoardText.linking(once, range: NSRange(location: 3, length: 2), to: "https://x.y").text
        XCTAssertEqual(twice, "a [red](https://x.y) car")
    }

    func testRemovesLinks() {
        let once = BoardText.linking("a red car", range: NSRange(location: 2, length: 3), to: url).text
        XCTAssertEqual(BoardText.unlinking(once, around: NSRange(location: 4, length: 0)), "a red car")
        XCTAssertEqual(BoardText.unlinking(once, to: id), "a red car")
    }

    func testLinkedWordsCarryTheirAddress() {
        let once = BoardText.linking("a red car", range: NSRange(location: 2, length: 3), to: url).text
        let shown = BoardText.attributed(once, family: nil, bold: false, italic: false, size: 20)
        XCTAssertEqual(shown.string, "a red car")
        XCTAssertEqual(shown.attribute(BoardText.linkKey, at: 3, effectiveRange: nil) as? String, url)
    }
}
