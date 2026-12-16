import XCTest
@testable import FramesCore

final class MindMapTests: XCTestCase {
    private func node(_ y: CGFloat = 0, x: CGFloat = 0) -> CanvasItem {
        CanvasItem(content: .text("idea", .small), frame: CGRect(x: x, y: y, width: 100, height: 30))
    }

    func testNewMindMapHasACentralIdea() {
        let board = Moodboard.newMindMap()
        XCTAssertTrue(board.isMindMap)
        XCTAssertEqual(board.items.count, 1)
        if case .moodboard(let made) = SectionKind.mindmap.content() { XCTAssertTrue(made.isMindMap) } else { XCTFail() }
    }

    func testChildrenBalanceAroundTheCentreAndAreSpaced() {
        var board = Moodboard.newMindMap()
        let centre = board.items[0]
        for _ in 0..<4 { board.addChild(node(), to: centre.id) }
        board.layoutMindMap()
        let kids = board.items.dropFirst()
        XCTAssertEqual(kids.filter { $0.frame.minX > centre.frame.maxX }.count, 2)
        XCTAssertEqual(kids.filter { $0.frame.maxX < centre.frame.minX }.count, 2)
        // No two ideas overlap.
        let frames = board.items.map(\.frame)
        for i in frames.indices { for j in frames.indices where i < j { XCTAssertFalse(frames[i].intersects(frames[j])) } }
        // The centre does not move.
        XCTAssertEqual(board.items[0].frame, centre.frame)
    }

    func testDraggingASiblingUpReordersIt() {
        var board = Moodboard.newMindMap()
        let centre = board.items[0].id
        let a = node(), b = node()
        board.addChild(a, to: centre)
        board.addSibling(b, after: a.id)
        board.layoutMindMap()
        XCTAssertEqual(board.children(of: centre), [a.id, b.id])
        board.update(b.id) { $0.frame.origin.y -= 200 }
        board.layoutMindMap()
        XCTAssertEqual(board.children(of: centre), [b.id, a.id])
    }

    func testAnIdeaLetGoOnAnotherIsMovedOffItButStaysNear() {
        var board = Moodboard.newMindMap()
        let centre = board.items[0].id
        let a = node(), b = node()
        board.addChild(a, to: centre)
        board.addChild(b, to: centre)
        guard let target = board.items.first(where: { $0.id == a.id })?.frame else { return XCTFail() }
        board.update(b.id) { $0.frame.origin = CGPoint(x: target.minX + 10, y: target.minY + 5) }
        board.settle([b.id])
        let moved = board.items.first { $0.id == b.id }!.frame
        XCTAssertFalse(moved.intersects(target))
        XCTAssertLessThan(abs(moved.minX - target.minX), 60)
        XCTAssertLessThan(abs(moved.minY - target.minY), 80)
    }

    func testLinkingRefusesLoopsAndMovesTheBranch() {
        var board = Moodboard.newMindMap()
        let centre = board.items[0].id
        let a = node(), b = node()
        board.addChild(a, to: centre)
        board.addChild(b, to: a.id)
        XCTAssertFalse(board.link(a.id, to: b.id))
        XCTAssertTrue(board.link(b.id, to: centre))
        XCTAssertEqual(board.parent(of: b.id), centre)
        XCTAssertEqual(board.links?.count, 2)
    }

    func testRemovingAnIdeaKeepsItsChildrenOnTheMap() {
        var board = Moodboard.newMindMap()
        let centre = board.items[0].id
        let a = node(), b = node()
        board.addChild(a, to: centre)
        board.addChild(b, to: a.id)
        board.toggleCollapsed(a.id)
        board.remove([a.id])
        XCTAssertEqual(board.parent(of: b.id), centre)
        XCTAssertNil(board.collapsed)
    }

    func testFoldingHidesTheBranch() {
        var board = Moodboard.newMindMap()
        let centre = board.items[0].id
        let a = node(), b = node(), c = node()
        board.addChild(a, to: centre)
        board.addChild(b, to: a.id)
        board.addChild(c, to: b.id)
        board.toggleCollapsed(a.id)
        XCTAssertEqual(board.hiddenIDs, [b.id, c.id])
    }

    func testBranchesTakeTheirMainBranchColour() {
        var board = Moodboard.newMindMap()
        let centre = board.items[0].id
        let a = node(), b = node(), c = node()
        board.addChild(a, to: centre)
        board.addChild(b, to: centre)
        board.addChild(c, to: b.id)
        XCTAssertNil(board.branchColor(of: centre))
        XCTAssertEqual(board.branchColor(of: a.id), Moodboard.branchColors[0])
        XCTAssertEqual(board.branchColor(of: c.id), Moodboard.branchColors[1])
    }

    func testFramedGroupsAndCopiesKeepTheirShape() {
        var board = Moodboard.newMindMap()
        let centre = board.items[0].id
        let a = node(), b = node()
        board.addChild(a, to: centre)
        board.addChild(b, to: centre)
        let group = board.frameGroup([a.id, b.id], name: "Pair", color: "#2F7DE0")
        XCTAssertNotNil(group)
        XCTAssertEqual(board.groupStyles?.first?.name, "Pair")
        // Grouping a group again keeps its name, colour and fill.
        board.updateGroupStyle(group!) { $0.opacity = 0.4 }
        XCTAssertEqual(board.frameGroup([a.id, b.id], name: "Other", color: "#E0402F"), group)
        XCTAssertEqual(board.groupStyles, [GroupStyle(id: group!, name: "Pair", color: "#2F7DE0", opacity: 0.4)])
        XCTAssertEqual(board.groupStyles?.first?.fill, 0.4)
        board.ungroup([a.id])
        XCTAssertNil(board.groupStyles)

        var project = Project(name: "P")
        project.updateSection(project.sections[0].id) { $0.content = .moodboard(board) }
        project.renewIdentifiers()
        guard case .moodboard(let copy) = project.sections[0].content else { return XCTFail() }
        XCTAssertEqual(copy.links?.count, 2)
        XCTAssertTrue(copy.links!.allSatisfy { link in copy.items.contains { $0.id == link.child } })
    }

    func testOldBoardsStillDecode() throws {
        let old = #"{"items":[],"viewport":{"offset":[0,0],"scale":1}}"#
        let board = try JSONDecoder().decode(Moodboard.self, from: Data(old.utf8))
        XCTAssertNil(board.links)
        XCTAssertFalse(board.isMindMap)
    }
}
