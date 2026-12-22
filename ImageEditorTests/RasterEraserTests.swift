import XCTest
import AppKit
@testable import ImageEditor

/// Tests eraser coverage and its integration with layer history.
final class RasterEraserTests: XCTestCase {
    func testRepeatedSamplesReduceAlphaOnlyOnce() {
        var rgba: [UInt8] = [80, 120, 160, 200]
        let point = CGPoint(x: 0.5, y: 0.5)
        RasterBrush.erase(points: [point, point, point],
                          settings: BrushSettings(size: 1, opacity: 0.5, hardness: 1),
                          width: 1, height: 1, rgba: &rgba, selection: nil)
        XCTAssertEqual(Array(rgba.prefix(3)), [80, 120, 160])
        XCTAssertEqual(Int(rgba[3]), 100, accuracy: 1)
    }

    func testEraseRespectsSelectionAndBounds() throws {
        let geometry = try XCTUnwrap(SelectionGeometry(width: 1, height: 1))
        let selection = Selection(x: 1, y: 0, geometry: geometry)
        var rgba: [UInt8] = Array(repeating: [UInt8(20), 40, 60, 255], count: 3).flatMap { $0 }
        RasterBrush.erase(points: [CGPoint(x: -1, y: 0.5), CGPoint(x: 4, y: 0.5)],
                          settings: BrushSettings(size: 3, opacity: 1, hardness: 1),
                          width: 3, height: 1, rgba: &rgba, selection: selection)
        XCTAssertEqual(rgba[3], 255)
        XCTAssertEqual(rgba[7], 0)
        XCTAssertEqual(rgba[11], 255)
    }

    func testEraseOnlyChangesActiveLayerAndSupportsUndoRedo() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 1,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bitmapFormat: [.alphaNonpremultiplied], bytesPerRow: 0, bitsPerPixel: 0))
        for x in 0..<2 { bitmap.setColor(NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1), atX: x, y: 0) }
        bitmap.size = NSSize(width: 2, height: 1)
        let image = NSImage(size: bitmap.size)
        image.addRepresentation(bitmap)
        let editable = try XCTUnwrap(EditableImage(document: ImageDocument(image: image, sourceURL: URL(fileURLWithPath: "/tmp/eraser.png"))))
        let base = try XCTUnwrap(editable.layers.first)
        let overlay = editable.addLayer(name: "Overlay")
        XCTAssertTrue(editable.paint(points: [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1.5, y: 0.5)],
            settings: BrushSettings(size: 1, opacity: 1, hardness: 1), color: PaintColor(red: 0, green: 0, blue: 1), selection: nil))
        XCTAssertTrue(editable.erase(points: [CGPoint(x: 0.5, y: 0.5)],
            settings: BrushSettings(size: 1, opacity: 1, hardness: 1), selection: nil))
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 0, y: 0)).alphaComponent, 0, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(base.bitmap.colorAt(x: 0, y: 0)).alphaComponent, 1, accuracy: 0.01)
        XCTAssertTrue(editable.undoPixelMove())
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 0, y: 0)).alphaComponent, 1, accuracy: 0.01)
        XCTAssertTrue(editable.redoPixelMove())
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 0, y: 0)).alphaComponent, 0, accuracy: 0.01)
    }
}
