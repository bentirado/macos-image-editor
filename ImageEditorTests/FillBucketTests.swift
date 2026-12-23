import XCTest
import AppKit
@testable import ImageEditor

/// Tests contiguous fills, selection clipping, and layer history.
final class FillBucketTests: XCTestCase {
    private func makeImage(_ colors: [NSColor]) throws -> EditableImage {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: colors.count, pixelsHigh: 1,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bitmapFormat: [.alphaNonpremultiplied], bytesPerRow: 0, bitsPerPixel: 0))
        for (x, color) in colors.enumerated() { bitmap.setColor(color, atX: x, y: 0) }
        bitmap.size = NSSize(width: colors.count, height: 1)
        let image = NSImage(size: bitmap.size)
        image.addRepresentation(bitmap)
        return try XCTUnwrap(EditableImage(document: ImageDocument(image: image, sourceURL: nil)))
    }

    func testFillOnlyChangesConnectedMatchingPixelsAndSupportsUndoRedo() throws {
        let red = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
        let black = NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 1)
        let editable = try makeImage([red, red, black, red])
        let layer = try XCTUnwrap(editable.layers.first)
        XCTAssertTrue(editable.fill(at: CGPoint(x: 0, y: 0), color: PaintColor(red: 0, green: 1, blue: 0)))
        XCTAssertEqual(try XCTUnwrap(layer.bitmap.colorAt(x: 1, y: 0)).greenComponent, 1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(layer.bitmap.colorAt(x: 3, y: 0)).redComponent, 1, accuracy: 0.01)
        XCTAssertTrue(editable.undoPixelMove())
        XCTAssertEqual(try XCTUnwrap(layer.bitmap.colorAt(x: 1, y: 0)).redComponent, 1, accuracy: 0.01)
        XCTAssertTrue(editable.redoPixelMove())
        XCTAssertEqual(try XCTUnwrap(layer.bitmap.colorAt(x: 1, y: 0)).greenComponent, 1, accuracy: 0.01)
    }

    func testFillClipsToSelectionAndOnlyChangesActiveLayer() throws {
        let white = NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1)
        let editable = try makeImage([white, white, white])
        let base = try XCTUnwrap(editable.layers.first)
        let overlay = editable.addLayer(name: "Overlay")
        let geometry = try XCTUnwrap(SelectionGeometry(width: 1, height: 1))
        let selection = Selection(x: 0, y: 0, geometry: geometry)
        XCTAssertTrue(editable.fill(at: CGPoint(x: 0, y: 0), color: PaintColor(red: 0, green: 0, blue: 1), selection: selection))
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 0, y: 0)).alphaComponent, 1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 1, y: 0)).alphaComponent, 0, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(base.bitmap.colorAt(x: 0, y: 0)).redComponent, 1, accuracy: 0.01)
    }

    func testInvalidAndUnchangedFillDoNotCreateHistory() throws {
        let editable = try makeImage([NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)])
        let red = PaintColor(red: 1, green: 0, blue: 0)
        XCTAssertFalse(editable.fill(at: CGPoint(x: -1, y: 0), color: red))
        XCTAssertFalse(editable.fill(at: .zero, color: red))
        XCTAssertFalse(editable.undoPixelMove())
    }

    func testLargeUniformFillAndHistoryPreserveCorners() throws {
        let document = try XCTUnwrap(ImageDocument.blank(width: 2048, height: 1536))
        let editable = try XCTUnwrap(EditableImage(document: document))
        let layer = try XCTUnwrap(editable.layers.first)
        XCTAssertTrue(editable.fill(at: CGPoint(x: 1024, y: 768), color: PaintColor(red: 0, green: 0, blue: 1)))
        XCTAssertEqual(try XCTUnwrap(layer.bitmap.colorAt(x: 2047, y: 1535)).blueComponent, 1, accuracy: 0.01)
        XCTAssertTrue(editable.undoPixelMove())
        XCTAssertEqual(try XCTUnwrap(layer.bitmap.colorAt(x: 0, y: 0)).redComponent, 1, accuracy: 0.01)
        XCTAssertTrue(editable.redoPixelMove())
        XCTAssertEqual(try XCTUnwrap(layer.bitmap.colorAt(x: 2047, y: 1535)).redComponent, 0, accuracy: 0.01)
    }

    func testOversizedUniformFillCanUndoAndRedo() throws {
        let document = try XCTUnwrap(ImageDocument.blank(width: 4200, height: 4200))
        let editable = try XCTUnwrap(EditableImage(document: document))
        let layer = try XCTUnwrap(editable.layers.first)
        XCTAssertTrue(editable.fill(at: CGPoint(x: 2100, y: 2100), color: PaintColor(red: 0, green: 0, blue: 1)))
        XCTAssertEqual(try XCTUnwrap(layer.bitmap.colorAt(x: 4199, y: 4199)).redComponent, 0, accuracy: 0.01)
        XCTAssertTrue(editable.undoPixelMove())
        XCTAssertEqual(try XCTUnwrap(layer.bitmap.colorAt(x: 0, y: 0)).redComponent, 1, accuracy: 0.01)
        XCTAssertTrue(editable.redoPixelMove())
        XCTAssertEqual(try XCTUnwrap(layer.bitmap.colorAt(x: 4199, y: 4199)).blueComponent, 1, accuracy: 0.01)
    }

    func testFillPreservesReplacementAlphaAndSeparatesDifferentAlpha() throws {
        let translucent = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 0.5)
        let opaque = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
        let editable = try makeImage([translucent, translucent, opaque])
        let layer = try XCTUnwrap(editable.layers.first)
        XCTAssertTrue(editable.fill(at: .zero, color: PaintColor(red: 0, green: 1, blue: 0, alpha: 0.25)))
        let filled = try XCTUnwrap(layer.bitmap.colorAt(x: 1, y: 0))
        XCTAssertEqual(filled.alphaComponent, 0.25, accuracy: 0.02)
        XCTAssertEqual(filled.greenComponent, 1, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(layer.bitmap.colorAt(x: 2, y: 0)).alphaComponent, 1, accuracy: 0.01)
    }

    func testRegionSelectionHandlesAlphaFirstAndPremultipliedBitmaps() throws {
        for format: NSBitmapImageRep.Format in [[], [.alphaFirst], [.alphaNonpremultiplied], [.alphaFirst, .alphaNonpremultiplied]] {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 1,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bitmapFormat: format, bytesPerRow: 0, bitsPerPixel: 0))
            let red = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 0.5)
            bitmap.setColor(red, atX: 0, y: 0)
            bitmap.setColor(red, atX: 1, y: 0)
            bitmap.setColor(NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1), atX: 2, y: 0)
            let region = try XCTUnwrap(MagicWandSelection.select(bitmap: bitmap, x: 0, y: 0))
            XCTAssertTrue(region.contains(imagePoint: CGPoint(x: 1.5, y: 0.5)))
            XCTAssertFalse(region.contains(imagePoint: CGPoint(x: 2.5, y: 0.5)))
        }
    }
}
