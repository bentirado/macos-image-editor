import AppKit
import XCTest
@testable import ImageEditor

/// Verifies the remaining adjustment effects, curve mappings, and history behavior.
final class RemainingAdjustmentsTests: XCTestCase {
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

    func testBlackAndWhiteUsesRec709AndPreservesAlpha() throws {
        let source = try bitmap([NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 0.4)])
        let output = try XCTUnwrap(ImageAdjustmentProcessor.blackAndWhite(source))
        let result = try color(output, 0)
        XCTAssertEqual(result.redComponent, 0.2126, accuracy: 0.02)
        XCTAssertEqual(result.redComponent, result.greenComponent, accuracy: 0.001)
        XCTAssertEqual(result.greenComponent, result.blueComponent, accuracy: 0.001)
        XCTAssertEqual(result.alphaComponent, 0.4, accuracy: 0.01)
    }

    func testInvertColorsPreservesAlphaAndInvertsRGB() throws {
        let source = try bitmap([NSColor(deviceRed: 0.2, green: 0.4, blue: 0.8, alpha: 0.25)])
        let output = try XCTUnwrap(ImageAdjustmentProcessor.invertColors(source))
        let result = try color(output, 0)
        XCTAssertEqual(result.redComponent, 0.8, accuracy: 0.02)
        XCTAssertEqual(result.greenComponent, 0.6, accuracy: 0.02)
        XCTAssertEqual(result.blueComponent, 0.2, accuracy: 0.02)
        XCTAssertEqual(result.alphaComponent, 0.25, accuracy: 0.01)
    }

    func testPosterizeClampsLevelCountAndKeepsAlpha() throws {
        let source = try bitmap([NSColor(deviceRed: 0.5, green: 0.25, blue: 0.9, alpha: 0.3)])
        let output = try XCTUnwrap(ImageAdjustmentProcessor.posterize(source, levels: 2))
        let result = try color(output, 0)
        XCTAssertTrue([0.0, 1.0].contains { abs(result.redComponent - $0) < 0.02 })
        XCTAssertEqual(result.alphaComponent, 0.3, accuracy: 0.01)
        XCTAssertNil(ImageAdjustmentProcessor.posterize(source, levels: 1))
    }

    func testPosterizeAppliesIndependentChannelLevelsAndPreservesAlpha() throws {
        let source = try bitmap([NSColor(deviceRed: 0.42, green: 0.42, blue: 0.42, alpha: 0.35)])
        let values = PosterizeValues(redLevels: 2, greenLevels: 3, blueLevels: 5, isLinked: false)
        let output = try XCTUnwrap(ImageAdjustmentProcessor.posterize(source, values: values))
        let result = try color(output, 0)
        XCTAssertEqual(result.redComponent, 0, accuracy: 0.02)
        XCTAssertEqual(result.greenComponent, 0.5, accuracy: 0.02)
        XCTAssertEqual(result.blueComponent, 0.5, accuracy: 0.02)
        XCTAssertEqual(result.alphaComponent, 0.35, accuracy: 0.01)
    }

    func testLinkedPosterizeSynchronizesAllChannelsAndUnlinkedKeepsIndependentValues() {
        var values = PosterizeValues()
        XCTAssertTrue(values.isLinked)
        XCTAssertEqual(values.redLevels, 16)
        XCTAssertEqual(values.greenLevels, 16)
        XCTAssertEqual(values.blueLevels, 16)
        values.setLevels(7, for: .green)
        XCTAssertEqual(values.redLevels, 7)
        XCTAssertEqual(values.greenLevels, 7)
        XCTAssertEqual(values.blueLevels, 7)

        values.isLinked = false
        values.setLevels(11, for: .blue)
        XCTAssertEqual(values.redLevels, 7)
        XCTAssertEqual(values.greenLevels, 7)
        XCTAssertEqual(values.blueLevels, 11)
    }

    func testSepiaChangesColorAndPreservesAlpha() throws {
        let source = try bitmap([NSColor(deviceRed: 0.2, green: 0.4, blue: 0.6, alpha: 0.45)])
        let output = try XCTUnwrap(ImageAdjustmentProcessor.sepia(source))
        let result = try color(output, 0)
        XCTAssertGreaterThan(result.redComponent, result.greenComponent)
        XCTAssertGreaterThan(result.greenComponent, result.blueComponent)
        XCTAssertEqual(result.alphaComponent, 0.45, accuracy: 0.01)
    }

    func testAutoLevelStretchesEachActiveLayerChannelAndIsUndoable() throws {
        let editable = try XCTUnwrap(EditableImage(document: ImageDocument.blank(width: 2, height: 1)!))
        editable.bitmap.setColor(NSColor(deviceRed: 0.2, green: 0.3, blue: 0.4, alpha: 1), atX: 0, y: 0)
        editable.bitmap.setColor(NSColor(deviceRed: 0.8, green: 0.7, blue: 0.6, alpha: 1), atX: 1, y: 0)
        let before = try color(editable.bitmap, 0)
        XCTAssertTrue(editable.applyAutoLevel())
        XCTAssertEqual(editable.historyEntries.last?.title, "Auto Level")
        XCTAssertEqual(try color(editable.bitmap, 0).redComponent, 0, accuracy: 0.02)
        XCTAssertEqual(try color(editable.bitmap, 1).redComponent, 1, accuracy: 0.02)
        XCTAssertTrue(editable.undoPixelMove())
        XCTAssertEqual(try color(editable.bitmap, 0).redComponent, before.redComponent, accuracy: 0.02)
        XCTAssertTrue(editable.redoPixelMove())
    }

    func testCurveRGBMappingIdentityAndLuminosityRatioPreservation() throws {
        let source = try bitmap([NSColor(deviceRed: 0.2, green: 0.4, blue: 0.6, alpha: 0.5)])
        let identity = CurveAdjustmentValues()
        let same = try XCTUnwrap(ImageAdjustmentProcessor.applyCurve(source, values: identity))
        XCTAssertEqual(try color(same, 0).greenComponent, try color(source, 0).greenComponent, accuracy: 0.01)

        let lifted = CurveAdjustmentValues(transferMap: .luminosity,
            points: [CurvePoint(x: 0, y: 0), CurvePoint(x: 0.5, y: 0.75), CurvePoint(x: 1, y: 1)])
        let result = try XCTUnwrap(ImageAdjustmentProcessor.applyCurve(source, values: lifted))
        let actual = try color(result, 0)
        XCTAssertEqual(actual.redComponent / actual.greenComponent, 0.5, accuracy: 0.04)
        XCTAssertEqual(actual.greenComponent / actual.blueComponent, 2.0 / 3.0, accuracy: 0.04)
        XCTAssertEqual(actual.alphaComponent, 0.5, accuracy: 0.01)
    }

    func testCurveRejectsNonFiniteOrUnorderedControlPoints() throws {
        let source = try bitmap([.gray])
        XCTAssertNil(ImageAdjustmentProcessor.applyCurve(source, values: CurveAdjustmentValues(points: [
            CurvePoint(x: 0, y: 0), CurvePoint(x: 0.8, y: 0.4), CurvePoint(x: 0.7, y: 0.8), CurvePoint(x: 1, y: 1)
        ])))
        XCTAssertNil(ImageAdjustmentProcessor.applyCurve(source, values: CurveAdjustmentValues(points: [
            CurvePoint(x: 0, y: 0), CurvePoint(x: .nan, y: 0.5), CurvePoint(x: 1, y: 1)
        ])))
    }
}
