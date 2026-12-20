import XCTest
@testable import ImageEditor

/// Tests intersection of selection geometry with the image bounds.
final class SelectionClippingTests: XCTestCase {
    private func selection(x: Double, y: Double, width: Double, height: Double,
                           shape: SelectionShape = .rectangle) throws -> Selection {
        Selection(x: x, y: y, geometry: try XCTUnwrap(SelectionGeometry(width: width, height: height)), shape: shape)
    }

    /// Each edge and corner clips the rectangle to the visible image.
    func testRectangleClipsAtEveryEdgeAndCorner() throws {
        for (x, y, expectedX, expectedY, width, height) in [
            (-3.0, 2.0, 0.0, 2.0, 5.0, 6.0),
            (5, 2, 5, 2, 3, 6),
            (2, -3, 2, 0, 6, 3),
            (2, 5, 2, 5, 6, 3),
            (-3, -3, 0, 0, 5, 3),
            (5, 5, 5, 5, 3, 3)
        ] {
            let clipped = try XCTUnwrap(selection(x: x, y: y, width: 8, height: 6)
                .clipped(toImageWidth: 8, height: 8))
            XCTAssertEqual(clipped.x, expectedX)
            XCTAssertEqual(clipped.y, expectedY)
            XCTAssertEqual(clipped.geometry.width, width)
            XCTAssertEqual(clipped.geometry.height, height)
        }
    }

    /// A gesture entirely outside, including one touching an edge, selects no pixels.
    func testNonIntersectingSelectionsReturnNil() throws {
        for (x, y) in [(-8.0, 1.0), (8, 1), (1, -6), (1, 8)] {
            XCTAssertNil(try selection(x: x, y: y, width: 8, height: 6)
                .clipped(toImageWidth: 8, height: 8))
        }
    }

    /// Ellipses and freehand paths keep their original membership after clipping.
    func testClippedShapesPreservePixelCenterMembership() throws {
        let shapes: [SelectionShape] = [
            .ellipse,
            .lasso([CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0.25),
                    CGPoint(x: 0.7, y: 1), CGPoint(x: 0.25, y: 0.4), CGPoint(x: 0, y: 1)])
        ]
        for shape in shapes {
            let original = try selection(x: -4, y: -2, width: 8, height: 8, shape: shape)
            let clipped = try XCTUnwrap(original.clipped(toImageWidth: 8, height: 8))
            XCTAssertEqual(clipped.x, 0)
            XCTAssertEqual(clipped.y, 0)
            XCTAssertEqual(clipped.geometry.width, 4)
            XCTAssertEqual(clipped.geometry.height, 6)
            for y in 0..<8 {
                for x in 0..<8 {
                    let point = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
                    XCTAssertEqual(clipped.contains(imagePoint: point), original.contains(imagePoint: point),
                                   "Membership differs at \\(point) for \\(shape)")
                    if x < 4 && y < 6 {
                        let spans = clipped.shape.pixelSpans(row: y, width: 4, height: 6)
                        XCTAssertEqual(spans.contains(where: { $0.contains(x) }), original.contains(imagePoint: point))
                    }
                }
            }
        }
    }

    /// An already contained selection retains its geometry and shape.
    func testContainedSelectionIsUnchanged() throws {
        let original = try selection(x: 1, y: 2, width: 4, height: 3, shape: .ellipse)
        let clipped = try XCTUnwrap(original.clipped(toImageWidth: 8, height: 8))
        XCTAssertEqual(clipped.x, original.x)
        XCTAssertEqual(clipped.y, original.y)
        XCTAssertEqual(clipped.geometry.width, original.geometry.width)
        XCTAssertEqual(clipped.geometry.height, original.geometry.height)
        XCTAssertEqual(clipped.shape, original.shape)
    }
}
