import XCTest
import CoreGraphics
@testable import FramesCore

final class MindMapBranchTests: XCTestCase {
    func testSideBranchForIdeasBesideEachOther() {
        let parent = CGRect(x: 0, y: 0, width: 100, height: 30)
        XCTAssertFalse(MindShape.branchIsVertical(from: parent, to: CGRect(x: 160, y: 0, width: 80, height: 30)))
        // A column of children far below still hangs from the side.
        XCTAssertFalse(MindShape.branchIsVertical(from: parent, to: CGRect(x: 160, y: 300, width: 80, height: 30)))
    }

    func testTopOrBottomBranchForIdeasAboveOrBelow() {
        let parent = CGRect(x: 0, y: 0, width: 100, height: 30)
        let below = CGRect(x: 20, y: 120, width: 80, height: 30)
        XCTAssertTrue(MindShape.branchIsVertical(from: parent, to: below))
        let path = MindShape.branch(from: parent, to: below)
        XCTAssertEqual(path.currentPoint.y, below.minY - 6, accuracy: 0.001)
        let above = CGRect(x: -20, y: -150, width: 80, height: 30)
        XCTAssertTrue(MindShape.branchIsVertical(from: parent, to: above))
        XCTAssertEqual(MindShape.branch(from: parent, to: above).currentPoint.y, above.maxY + 6, accuracy: 0.001)
    }
}
