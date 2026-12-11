import XCTest
import CoreText
@testable import FramesCore

final class PaletteFontTests: XCTestCase {
    func testPaletteCategoriesAndBoxes() {
        var palette = ColourPalette.starter
        let accents = palette.categories[1].id
        palette.add(["#ff0000", "#FF0000", "00ff00", "nonsense"], to: palette.categories[0].id)
        XCTAssertEqual(palette.categories[0].colors.map(\.hex), ["#FF0000", "#00FF00"], "repeats and bad values are skipped")
        XCTAssertEqual(palette.categories[0].slots(row: 6), 6)
        palette.add((0..<6).map { String(format: "#%02X0000", $0 * 20) }, to: palette.categories[1].id)
        XCTAssertEqual(palette.categories[1].colors.count, 6)
        XCTAssertEqual(palette.categories[1].slots(row: 6), 12, "there is always an empty box to fill")

        let red = palette.categories[0].colors[0].id
        palette.move(red, to: accents, at: 0)
        XCTAssertEqual(palette.categories[1].colors.first?.id, red)
        XCTAssertEqual(palette.categories[0].colors.count, 1)
        let created = palette.addCategory(named: "Undertones")
        palette.moveCategory(created, to: 0)
        XCTAssertEqual(palette.categories.first?.name, "Undertones")
        palette.update(red) { $0.name = "Signal" }
        palette.remove(red)
        XCTAssertFalse(palette.categories.flatMap(\.colors).contains { $0.id == red })
    }

    func testColoursReachThePaletteWhicheverSectionIsOpen() {
        var project = Project(name: "P")
        let mood = project.selectedSectionID
        let made = project.addToPalette(["#123456"])
        XCTAssertEqual(project.sections.count, 2, "a palette is made when there is none")
        XCTAssertEqual(project.sections[1].kind, .palette)
        project.selectedSectionID = mood
        let again = project.addToPalette(["#654321"])
        XCTAssertEqual(again.section, made.section)
        XCTAssertEqual(project.sections.count, 2)
        guard case .palette(let p) = project.sections[1].content else { return XCTFail() }
        XCTAssertEqual(p.categories[0].colors.count, 2)
    }

    func testProjectColourAndNewSectionKinds() throws {
        var library = Library()
        let id = library.addProject(named: "Brand")
        library.updateProject(id) { $0.color = "#FF5A1F" }
        for kind in SectionKind.allCases { library.updateProject(id) { $0.addSection(kind) } }
        let again = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(library))
        XCTAssertEqual(again, library)
        XCTAssertEqual(again.projects[0].color, "#FF5A1F")
        XCTAssertEqual(again.projects[0].sections.map(\.kind), [.moodboard, .moodboard, .storyboard, .palette, .typography, .mindmap])
    }

    func testFontFilesAreFoundRegisteredAndLaidOutInLines() throws {
        let folder = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental", isDirectory: true)
        let found = FontCatalog.scan(folder, limit: 30)
        try XCTSkipIf(found.isEmpty, "no system fonts to read")
        let first = try XCTUnwrap(found.first)
        XCTAssertTrue(FontCatalog.register(first.url))
        XCTAssertTrue(FontCatalog.register(first.url), "registering twice is fine")
        XCTAssertNotNil(CTFontCreateWithName(first.postScript as CFString, 20, nil))
        XCTAssertTrue(FontCatalog.scan(URL(fileURLWithPath: "/nonexistent")).isEmpty)

        var board = Moodboard()
        board.purpose = .typography
        let specimens = FontCatalog.specimens(Array(found.prefix(5)))
        board.addSpecimens(specimens, at: CGPoint(x: 100, y: 50))
        board.lineMode = true
        board.arrangeLines()
        let frames = board.items.map(\.frame)
        XCTAssertEqual(Set(frames.map(\.minX)).count, 1, "one column")
        for (a, b) in zip(frames, frames.dropFirst()) { XCTAssertGreaterThan(b.minY, a.maxY - 0.01) }
        // New fonts join the lines while the mode is on.
        board.addSpecimens([FontSpecimen(postScript: "Zapfino", family: "Zapfino", style: "")], at: .zero)
        XCTAssertEqual(Set(board.items.map(\.frame.minX)).count, 1)
        XCTAssertEqual(board.items.count, 6)
    }

    func testPinPagesAreNotFetched() async {
        do {
            _ = try await ArenaClient().mediaFile(for: URL(string: "https://www.pinterest.com/pin/123/")!)
            XCTFail("a pin page has no picture to download")
        } catch { XCTAssertEqual(error as? ArenaError, .notMedia) }
    }
}
