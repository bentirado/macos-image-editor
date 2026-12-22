import XCTest
@testable import ImageEditor

/// Tests the filled source cutout used when a masked selection moves.
final class SelectionMaskClipTests: XCTestCase {
    func testFilledClipPreservesHolesAndTopLeftImageOrientation() throws {
        let shape = SelectionShape.mask(width: 3, rows: [[0..<3], [0..<1, 2..<3], [0..<3]])
        let rect = CGRect(x: 10, y: 20, width: 60, height: 90)
        let path = try XCTUnwrap(shape.maskClipPath(in: rect))

        XCTAssertTrue(path.contains(CGPoint(x: 20, y: 95)))
        XCTAssertTrue(path.contains(CGPoint(x: 20, y: 65)))
        XCTAssertFalse(path.contains(CGPoint(x: 40, y: 65)))
        XCTAssertTrue(path.contains(CGPoint(x: 60, y: 35)))
        XCTAssertFalse(path.contains(CGPoint(x: 5, y: 65)))
    }

    func testClipUsesTopRowAtCanvasTop() throws {
        let shape = SelectionShape.mask(width: 2, rows: [[0..<1], [1..<2]])
        let path = try XCTUnwrap(shape.maskClipPath(in: CGRect(x: 0, y: 0, width: 20, height: 20)))
        XCTAssertTrue(path.contains(CGPoint(x: 5, y: 15)))
        XCTAssertFalse(path.contains(CGPoint(x: 15, y: 15)))
        XCTAssertTrue(path.contains(CGPoint(x: 15, y: 5)))
        XCTAssertFalse(path.contains(CGPoint(x: 5, y: 5)))
    }
}
