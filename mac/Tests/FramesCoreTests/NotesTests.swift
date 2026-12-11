import XCTest
@testable import FramesCore

final class NotesTests: XCTestCase {
    private func image() -> CanvasItem {
        CanvasItem(content: .image(AssetRef(fileName: "\(UUID().uuidString).png", pixelWidth: 40, pixelHeight: 20)),
                   frame: CGRect(x: 0, y: 0, width: 40, height: 20), note: "Sunset")
    }

    func testTitlePreviewAndTags() {
        let note = Note(text: "# **Lighting** ideas\n\nWarm #golden-hour light, see #nuit and #FFAA00.\n- [ ] book the van")
        XCTAssertEqual(note.title, "Lighting ideas")
        XCTAssertEqual(note.tags, ["golden-hour", "nuit"])
        XCTAssertTrue(note.preview.hasPrefix("Warm #golden-hour"))
    }

    func testLinkURLsRoundTrip() {
        let s = UUID(), e = UUID()
        for link in [NoteLink.section(s), .element(section: s, element: e), .note(e)] {
            XCTAssertEqual(NoteLink(url: link.url), link)
        }
        XCTAssertNil(NoteLink(url: URL(string: "https://example.com")!))
    }

    func testLinksAreFoundInText() {
        var project = Project(name: "P")
        let section = project.sections[0].id
        let item = image()
        project.updateSection(section) {
            var board = Moodboard()
            board.items = [item]
            $0.content = .moodboard(board)
        }
        let link = NoteLink.element(section: section, element: item.id)
        let id = project.addNote(text: "See [this sunset](\(link.url.absoluteString)) for the mood.")
        XCTAssertEqual(project.notes?.first?.links, [link])
        XCTAssertEqual(project.notes(linkingTo: item.id).map(\.id), [id])
        XCTAssertEqual(project.target(of: link)?.kind, .image)
        XCTAssertEqual(project.target(of: link)?.title, "Sunset")
        XCTAssertNil(project.target(of: .element(section: section, element: UUID())))
        XCTAssertEqual(NoteMarkup.plain("See [this sunset](\(link.url.absoluteString))"), "See this sunset")
    }

    func testGroupsCanBeLinked() {
        var project = Project(name: "P")
        let section = project.sections[0].id
        let group = UUID()
        var a = image(), b = image()
        a.groupID = group
        b.groupID = group
        project.updateSection(section) {
            var board = Moodboard()
            board.items = [a, b]
            board.groupStyles = [GroupStyle(id: group, name: "Wardrobe", color: "#FF0000")]
            $0.content = .moodboard(board)
        }
        let target = project.target(of: .element(section: section, element: group))
        XCTAssertEqual(target?.kind, .group)
        XCTAssertEqual(target?.title, "Wardrobe")
    }

    func testCopiedProjectKeepsItsLinks() {
        var project = Project(name: "P")
        let section = project.sections[0].id
        let item = image()
        project.updateSection(section) {
            var board = Moodboard()
            board.items = [item]
            $0.content = .moodboard(board)
        }
        let other = project.addNote(text: "Other")
        project.addNote(text: "[pic](\(NoteLink.element(section: section, element: item.id).url.absoluteString)) and [n](\(NoteLink.note(other).url.absoluteString))")
        var copy = project
        copy.renewIdentifiers()
        let note = copy.notes!.first { $0.text.contains("pic") }!
        XCTAssertEqual(note.links.count, 2)
        for link in note.links { XCTAssertNotNil(copy.target(of: link), "\(link)") }
        XCTAssertFalse(note.text.contains(item.id.uuidString))
    }

    func testOldProjectsDecodeWithoutNotes() throws {
        let data = try JSONEncoder().encode(Project(name: "Old"))
        var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        json["notes"] = nil
        let decoded = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.notes)
    }
}
