import XCTest
@testable import ImageEditor

/// Verifies shape resizing in top-left image coordinates.
final class ShapeResizeGeometryTests: XCTestCase {
    private let bounds = CGRect(x: 20, y: 30, width: 80, height: 40)

    func testCornerHandlesKeepOppositeCornerFixed() {
        let cases: [(ShapeResizeHandle, CGPoint, CGRect)] = [
            (.topLeft, CGPoint(x: 10, y: 15), CGRect(x: 10, y: 15, width: 90, height: 55)),
            (.topRight, CGPoint(x: 120, y: 15), CGRect(x: 20, y: 15, width: 100, height: 55)),
            (.bottomRight, CGPoint(x: 120, y: 90), CGRect(x: 20, y: 30, width: 100, height: 60)),
            (.bottomLeft, CGPoint(x: 10, y: 90), CGRect(x: 10, y: 30, width: 90, height: 60))
        ]
        for (handle, point, expected) in cases {
            XCTAssertEqual(ShapeResizeGeometry.resized(bounds: bounds, handle: handle, to: point, constrained: false), expected)
        }
    }

    func testEdgeHandlesMoveOnlyTheirOwnEdge() {
        let cases: [(ShapeResizeHandle, CGPoint, CGRect)] = [
            (.top, CGPoint(x: 50, y: 10), CGRect(x: 20, y: 10, width: 80, height: 60)),
            (.right, CGPoint(x: 120, y: 45), CGRect(x: 20, y: 30, width: 100, height: 40)),
            (.bottom, CGPoint(x: 50, y: 90), CGRect(x: 20, y: 30, width: 80, height: 60)),
            (.left, CGPoint(x: 10, y: 45), CGRect(x: 10, y: 30, width: 90, height: 40))
        ]
        for (handle, point, expected) in cases {
            XCTAssertEqual(ShapeResizeGeometry.resized(bounds: bounds, handle: handle, to: point, constrained: false), expected)
        }
    }

    func testCornerCanCrossAnchorAndPreserveAspectRatio() {
        XCTAssertEqual(ShapeResizeGeometry.resized(bounds: bounds, handle: .topLeft,
            to: CGPoint(x: 120, y: 90), constrained: false), CGRect(x: 100, y: 70, width: 20, height: 20))
        let resized = ShapeResizeGeometry.resized(bounds: bounds, handle: .bottomRight,
            to: CGPoint(x: 180, y: 90), constrained: true)
        XCTAssertEqual(resized.origin, bounds.origin)
        XCTAssertEqual(resized.width / resized.height, 2, accuracy: 0.001)
    }

    func testNonfinitePointerLeavesBoundsUnchanged() {
        XCTAssertEqual(ShapeResizeGeometry.resized(bounds: bounds, handle: .left,
            to: CGPoint(x: CGFloat.nan, y: 0), constrained: false), bounds)
    }
}
