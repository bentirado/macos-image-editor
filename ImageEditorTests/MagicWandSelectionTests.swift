import XCTest
@testable import ImageEditor

/// Tests color-connected selection in top-left image coordinates.
final class MagicWandSelectionTests: XCTestCase {
    private let red: [UInt8] = [255, 0, 0, 255]
    private let blue: [UInt8] = [0, 0, 255, 255]

    private func select(_ pixels: [[UInt8]], width: Int, height: Int, x: Int, y: Int,
                        tolerance: UInt8 = 20) -> Selection? {
        MagicWandSelection.select(rgba: pixels.flatMap { $0 }, width: width, height: height,
                                  x: x, y: y, tolerance: tolerance)
    }

    func testOnlyFourConnectedMatchingPixelsAreSelected() throws {
        let selection = try XCTUnwrap(select([
            red, red, blue,
            blue, red, blue,
            blue, blue, red
        ], width: 3, height: 3, x: 0, y: 0, tolerance: 0))
        XCTAssertEqual(selection.x, 0)
        XCTAssertEqual(selection.y, 0)
        XCTAssertEqual(selection.geometry.width, 2)
        XCTAssertEqual(selection.geometry.height, 2)
        XCTAssertTrue(selection.contains(imagePoint: CGPoint(x: 1.5, y: 1.5)))
        XCTAssertFalse(selection.contains(imagePoint: CGPoint(x: 0.5, y: 1.5)))
        XCTAssertFalse(selection.contains(imagePoint: CGPoint(x: 2.5, y: 2.5)))
    }

    func testToleranceIncludesAlphaAndIsMeasuredAgainstSeed() throws {
        let pixels: [[UInt8]] = [[100, 100, 100, 255], [120, 100, 100, 255],
                                 [140, 100, 100, 255], [100, 100, 100, 234]]
        let selection = try XCTUnwrap(select(pixels, width: 4, height: 1, x: 0, y: 0))
        XCTAssertEqual(selection.geometry.width, 2)
        XCTAssertTrue(selection.contains(imagePoint: CGPoint(x: 1.5, y: 0.5)))
    }

    func testTransparentPixelsMatchRegardlessOfHiddenRGB() throws {
        let selection = try XCTUnwrap(select([[255, 0, 0, 0], [0, 0, 255, 0], red],
                                             width: 3, height: 1, x: 0, y: 0, tolerance: 0))
        XCTAssertEqual(selection.geometry.width, 2)
    }

    func testMaskScalesWithSelectionBoundary() {
        let shape = SelectionShape.mask(width: 2, rows: [[0..<2], [1..<2]])
        XCTAssertEqual(shape.pixelSpans(row: 0, width: 4, height: 4), [0..<4])
        XCTAssertEqual(shape.pixelSpans(row: 2, width: 4, height: 4), [2..<4])
        XCTAssertEqual(shape.pixelSpans(row: 3, width: 4, height: 4), [2..<4])
    }

    func testInvalidCoordinatesAndBufferReturnNoSelection() {
        XCTAssertNil(select([red], width: 1, height: 1, x: -1, y: 0))
        XCTAssertNil(select([red], width: 1, height: 1, x: 1, y: 0))
        XCTAssertNil(select([red], width: 1, height: 1, x: 0, y: 1))
        XCTAssertNil(select([red], width: 2, height: 1, x: 0, y: 0))
        XCTAssertNil(select([], width: 0, height: 0, x: 0, y: 0))
    }
}
