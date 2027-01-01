import AppKit
import XCTest
@testable import ImageEditor

/// Verifies Levels and tonal Color Balance adjustments and their document history.
final class LevelsAndColorBalanceTests: XCTestCase {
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

    func testLevelsIdentityPreservesPixelsAndAlpha() throws {
        let source = try bitmap([NSColor(deviceRed: 0.2, green: 0.45, blue: 0.8, alpha: 0.35)])
        let result = try XCTUnwrap(ImageAdjustmentProcessor.adjustedBitmap(from: source, values: .init()))
        let actual = try color(result, 0)
        XCTAssertEqual(actual.redComponent, 0.2, accuracy: 0.01)
        XCTAssertEqual(actual.greenComponent, 0.45, accuracy: 0.01)
        XCTAssertEqual(actual.blueComponent, 0.8, accuracy: 0.01)
        XCTAssertEqual(actual.alphaComponent, 0.35, accuracy: 0.01)
    }

    func testLevelsBlackWhitePointsAndGammaMapTonalRangeAndPreserveAlpha() throws {
        let source = try bitmap([
            NSColor(deviceRed: 0.1, green: 0.1, blue: 0.1, alpha: 0.2),
            NSColor(deviceRed: 0.5, green: 0.5, blue: 0.5, alpha: 0.6),
            NSColor(deviceRed: 0.9, green: 0.9, blue: 0.9, alpha: 0.8)
        ])
        let result = try XCTUnwrap(ImageAdjustmentProcessor.adjustedBitmap(from: source,
            values: ImageAdjustmentValues(blackPoint: 0.1, whitePoint: 0.9, gamma: 2)))
        XCTAssertEqual(try color(result, 0).redComponent, 0, accuracy: 0.01)
        XCTAssertEqual(try color(result, 1).redComponent, sqrt(0.5), accuracy: 0.03)
        XCTAssertEqual(try color(result, 2).redComponent, 1, accuracy: 0.01)
        XCTAssertEqual(try color(result, 1).alphaComponent, 0.6, accuracy: 0.01)
    }

    func testLevelsRejectInvalidRangesAndNonFiniteValues() throws {
        let source = try bitmap([.gray])
        XCTAssertNil(ImageAdjustmentProcessor.adjustedBitmap(from: source,
            values: ImageAdjustmentValues(blackPoint: 0.7, whitePoint: 0.3)))
        XCTAssertNil(ImageAdjustmentProcessor.adjustedBitmap(from: source,
            values: ImageAdjustmentValues(gamma: .infinity)))
    }

    func testColorBalanceIdentityPreservesPixels() throws {
        let source = try bitmap([NSColor(deviceRed: 0.25, green: 0.5, blue: 0.75, alpha: 0.4)])
        let result = try XCTUnwrap(ImageAdjustmentProcessor.adjustedBitmap(from: source, values: .init()))
        XCTAssertEqual(try color(result, 0).redComponent, 0.25, accuracy: 0.01)
        XCTAssertEqual(try color(result, 0).greenComponent, 0.5, accuracy: 0.01)
        XCTAssertEqual(try color(result, 0).blueComponent, 0.75, accuracy: 0.01)
        XCTAssertEqual(try color(result, 0).alphaComponent, 0.4, accuracy: 0.01)
    }

    func testColorBalanceTargetsTonalRangesAndPreservesAlpha() throws {
        let source = try bitmap([
            NSColor(deviceRed: 0.1, green: 0.1, blue: 0.1, alpha: 0.2),
            NSColor(deviceRed: 0.5, green: 0.5, blue: 0.5, alpha: 0.5),
            NSColor(deviceRed: 0.9, green: 0.9, blue: 0.9, alpha: 0.8)
        ])
        let values = ImageAdjustmentValues(shadowRed: 0.3, midtoneGreen: 0.2, highlightBlue: 0.25)
        let result = try XCTUnwrap(ImageAdjustmentProcessor.adjustedBitmap(from: source, values: values))
        XCTAssertGreaterThan(try color(result, 0).redComponent, try color(source, 0).redComponent)
        XCTAssertGreaterThan(try color(result, 1).greenComponent, try color(source, 1).greenComponent)
        XCTAssertGreaterThan(try color(result, 2).blueComponent, try color(source, 2).blueComponent)
        for x in 0..<3 {
            XCTAssertEqual(try color(result, x).alphaComponent, try color(source, x).alphaComponent, accuracy: 0.01)
        }
    }

    func testColorBalanceRejectsOutOfRangeOrNonFiniteChannelValues() throws {
        let source = try bitmap([.gray])
        XCTAssertNil(ImageAdjustmentProcessor.adjustedBitmap(from: source,
            values: ImageAdjustmentValues(shadowRed: 1.1)))
        XCTAssertNil(ImageAdjustmentProcessor.adjustedBitmap(from: source,
            values: ImageAdjustmentValues(highlightBlue: .nan)))
    }

    func testLevelsApplyIsUndoableAndAffectsOnlyActiveLayer() throws {
        let editable = try XCTUnwrap(EditableImage(document: ImageDocument.blank(width: 1, height: 1)!))
        let lower = try XCTUnwrap(editable.layers.first)
        lower.bitmap.setColor(NSColor(deviceRed: 0.2, green: 0.2, blue: 0.2, alpha: 1), atX: 0, y: 0)
        let upper = editable.addLayer(name: "Upper")
        upper.bitmap.setColor(NSColor(deviceRed: 0.5, green: 0.5, blue: 0.5, alpha: 1), atX: 0, y: 0)
        let lowerBefore = try color(lower.bitmap, 0).redComponent
        let upperBefore = try color(upper.bitmap, 0).redComponent
        XCTAssertTrue(editable.applyAdjustments(ImageAdjustmentValues(gamma: 2), title: "Levels"))
        XCTAssertEqual(editable.historyEntries.last?.title, "Levels")
        XCTAssertEqual(try color(lower.bitmap, 0).redComponent, lowerBefore, accuracy: 0.01)
        XCTAssertNotEqual(try color(upper.bitmap, 0).redComponent, upperBefore)
        XCTAssertTrue(editable.undoPixelMove())
        XCTAssertEqual(try color(upper.bitmap, 0).redComponent, upperBefore, accuracy: 0.01)
        XCTAssertTrue(editable.redoPixelMove())
        XCTAssertNotEqual(try color(upper.bitmap, 0).redComponent, upperBefore)
    }

    func testColorBalanceApplyIsUndoable() throws {
        let editable = try XCTUnwrap(EditableImage(document: ImageDocument.blank(width: 1, height: 1)!))
        let original = try XCTUnwrap(editable.bitmap.colorAt(x: 0, y: 0)?.usingColorSpace(.deviceRGB))
        XCTAssertTrue(editable.applyAdjustments(ImageAdjustmentValues(shadowRed: 0.2), title: "Color Balance"))
        XCTAssertEqual(editable.historyEntries.last?.title, "Color Balance")
        XCTAssertTrue(editable.undoPixelMove())
        XCTAssertEqual(try color(editable.bitmap, 0).redComponent, original.redComponent, accuracy: 0.01)
        XCTAssertTrue(editable.redoPixelMove())
    }
}
