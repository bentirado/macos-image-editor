import AppKit
import XCTest
@testable import ImageEditor

/// Tests single-pixel pencil coverage and layer history.
final class RasterPencilTests: XCTestCase {
    private let red = PaintColor(red: 1, green: 0, blue: 0, alpha: 0.5)

    func testClickMarksOnlyThePixelUnderPointer() {
        var bytes = [UInt8](repeating: 0, count: 3 * 3 * 4)
        RasterPencil.stroke(points: [CGPoint(x: 1.9, y: 1.1)], color: red, width: 3, height: 3, rgba: &bytes)
        for index in 0..<9 {
            XCTAssertEqual(Array(bytes[(index * 4)..<(index * 4 + 4)]), index == 4 ? [255, 0, 0, 128] : [0, 0, 0, 0])
        }
    }

    func testReversedDiagonalClipsToCanvasAndSelection() throws {
        let geometry = try XCTUnwrap(SelectionGeometry(width: 2, height: 2))
        let selection = Selection(x: 1, y: 1, geometry: geometry)
        var bytes = [UInt8](repeating: 0, count: 4 * 4 * 4)
        RasterPencil.stroke(points: [CGPoint(x: 5.5, y: 5.5), CGPoint(x: -2.5, y: -2.5)],
            color: red, width: 4, height: 4, rgba: &bytes, selection: selection)
        for index in 0..<16 {
            XCTAssertEqual(bytes[index * 4 + 3], index == 5 || index == 10 ? 128 : 0)
        }
    }

    func testRepeatedSamplesKeepSingleCoverageAndInvalidBufferIsUnchanged() {
        let point = CGPoint(x: 0.5, y: 0.5)
        var bytes: [UInt8] = [0, 0, 0, 0]
        RasterPencil.stroke(points: [point, point, point], color: red, width: 1, height: 1, rgba: &bytes)
        XCTAssertEqual(bytes, [255, 0, 0, 128])
        RasterPencil.stroke(points: [point], color: red, width: 2, height: 1, rgba: &bytes)
        XCTAssertEqual(bytes, [255, 0, 0, 128])
    }

    func testPencilEditsOnlyActiveLayerAndSupportsUndoRedo() throws {
        let document = try XCTUnwrap(ImageDocument.blank(width: 3, height: 3))
        let image = try XCTUnwrap(EditableImage(document: document))
        let base = try XCTUnwrap(image.layers.first)
        let overlay = image.addLayer(name: "Pencil")
        XCTAssertTrue(image.paint(points: [CGPoint(x: 1.5, y: 1.5)],
            settings: BrushSettings(size: 1, opacity: 1, hardness: 1), color: red, selection: nil, pencil: true))
        XCTAssertEqual(try XCTUnwrap(base.bitmap.colorAt(x: 1, y: 1)).redComponent, 1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 1, y: 1)).alphaComponent, 0.5, accuracy: 0.01)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 1, y: 1)).alphaComponent, 0, accuracy: 0.01)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 1, y: 1)).alphaComponent, 0.5, accuracy: 0.01)
    }
}
