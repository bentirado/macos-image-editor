import AppKit
import XCTest
@testable import ImageEditor

/// Verifies adjustment math, preview isolation, layer scope, and edit history.
final class ImageAdjustmentTests: XCTestCase {
    private func bitmap(_ colors: [NSColor]) throws -> NSBitmapImageRep {
        let result = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: colors.count, pixelsHigh: 1,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        for (x, color) in colors.enumerated() { result.setColor(color, atX: x, y: 0) }
        return result
    }

    private func color(_ bitmap: NSBitmapImageRep, _ x: Int) throws -> NSColor {
        try XCTUnwrap(bitmap.colorAt(x: x, y: 0)?.usingColorSpace(.deviceRGB))
    }

    func testIdentityAdjustmentReturnsUnchangedPixels() throws {
        let source = try bitmap([NSColor(deviceRed: 0.2, green: 0.45, blue: 0.8, alpha: 0.6)])
        let adjusted = try XCTUnwrap(ImageAdjustmentProcessor.adjustedBitmap(from: source, values: .init()))
        let actual = try color(adjusted, 0)
        XCTAssertEqual(actual.redComponent, 0.2, accuracy: 0.01)
        XCTAssertEqual(actual.greenComponent, 0.45, accuracy: 0.01)
        XCTAssertEqual(actual.blueComponent, 0.8, accuracy: 0.01)
        XCTAssertEqual(actual.alphaComponent, 0.6, accuracy: 0.01)
    }

    func testBrightnessContrastAndHueSaturationChangeColorWithoutChangingAlpha() throws {
        let source = try bitmap([NSColor(deviceRed: 0.35, green: 0.5, blue: 0.7, alpha: 0.4)])
        let bright = try XCTUnwrap(ImageAdjustmentProcessor.adjustedBitmap(
            from: source, values: ImageAdjustmentValues(brightness: 0.2)
        ))
        let brightColor = try color(bright, 0)
        XCTAssertGreaterThan(brightColor.redComponent, 0.35)
        XCTAssertEqual(brightColor.alphaComponent, 0.4, accuracy: 0.01)

        let vivid = try XCTUnwrap(ImageAdjustmentProcessor.adjustedBitmap(
            from: source, values: ImageAdjustmentValues(hue: 0.5, saturation: 0.8)
        ))
        let vividColor = try color(vivid, 0)
        XCTAssertNotEqual(vividColor, try color(source, 0))
        XCTAssertEqual(vividColor.alphaComponent, 0.4, accuracy: 0.01)
    }

    func testHueSaturationLightnessChangesBrightnessAndPreservesAlpha() throws {
        let source = try bitmap([NSColor(deviceRed: 0.4, green: 0.2, blue: 0.1, alpha: 0.45)])
        let output = try XCTUnwrap(ImageAdjustmentProcessor.adjustedBitmap(
            from: source, values: ImageAdjustmentValues(lightness: 0.2)
        ))
        let result = try color(output, 0)
        XCTAssertGreaterThan(result.brightnessComponent, try color(source, 0).brightnessComponent)
        XCTAssertEqual(result.alphaComponent, 0.45, accuracy: 0.01)
    }

    func testProcessorRejectsNonFiniteAdjustmentValues() throws {
        let source = try bitmap([.white])
        XCTAssertNil(ImageAdjustmentProcessor.adjustedBitmap(
            from: source, values: ImageAdjustmentValues(brightness: .nan)
        ))
    }

    func testPreviewDoesNotMutateDocumentAndApplyIsOneUndoableActiveLayerEdit() throws {
        let document = try XCTUnwrap(ImageDocument.blank(width: 2, height: 1))
        let editable = try XCTUnwrap(EditableImage(document: document))
        let lower = try XCTUnwrap(editable.layers.first)
        lower.bitmap.setColor(NSColor(deviceRed: 0.3, green: 0.3, blue: 0.3, alpha: 1), atX: 0, y: 0)
        let upper = editable.addLayer(name: "Upper")
        upper.bitmap.setColor(NSColor(deviceRed: 0.2, green: 0.4, blue: 0.7, alpha: 1), atX: 0, y: 0)
        let lowerBefore = try color(lower.bitmap, 0)
        let upperBefore = try color(upper.bitmap, 0)
        let values = ImageAdjustmentValues(brightness: 0.3, contrast: 0.1)

        XCTAssertNotNil(editable.adjustmentPreviewImage(values))
        XCTAssertEqual(try color(lower.bitmap, 0).redComponent, lowerBefore.redComponent, accuracy: 0.01)
        XCTAssertEqual(try color(upper.bitmap, 0).blueComponent, upperBefore.blueComponent, accuracy: 0.01)

        XCTAssertTrue(editable.applyAdjustments(values, title: "Brightness/Contrast"))
        XCTAssertEqual(editable.historyEntries.last?.title, "Brightness/Contrast")
        XCTAssertGreaterThan(try color(upper.bitmap, 0).redComponent, upperBefore.redComponent)
        XCTAssertEqual(try color(lower.bitmap, 0).redComponent, lowerBefore.redComponent, accuracy: 0.01)

        XCTAssertTrue(editable.undoPixelMove())
        XCTAssertEqual(try color(upper.bitmap, 0).redComponent, upperBefore.redComponent, accuracy: 0.01)
        XCTAssertTrue(editable.redoPixelMove())
        XCTAssertGreaterThan(try color(upper.bitmap, 0).redComponent, upperBefore.redComponent)
    }

    func testIdentityAdjustmentDoesNotCreateHistory() throws {
        let document = try XCTUnwrap(ImageDocument.blank(width: 2, height: 1))
        let editable = try XCTUnwrap(EditableImage(document: document))
        XCTAssertFalse(editable.applyAdjustments(.init(), title: "Hue/Saturation"))
        XCTAssertEqual(editable.historyEntries.count, 1)
    }
}
