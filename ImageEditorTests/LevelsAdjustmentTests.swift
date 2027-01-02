import AppKit
import XCTest
@testable import ImageEditor

/// Verifies Levels adjustments and their document history.
final class LevelsAdjustmentTests: XCTestCase {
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

    func testLevelsInputGammaAndOutputBoundsMapPixelsAndPreserveAlpha() throws {
        let source = try bitmap([NSColor(deviceRed: 0.1, green: 0.5, blue: 0.9, alpha: 0.4)])
        let values = LevelsAdjustmentValues(inputBlack: 0, inputWhite: 1, gamma: 1,
                                            outputBlack: 0.2, outputWhite: 0.8)
        let output = try XCTUnwrap(ImageAdjustmentProcessor.adjustedBitmap(from: source, levels: values))
        let result = try color(output, 0)
        XCTAssertEqual(result.redComponent, 0.26, accuracy: 0.025)
        XCTAssertEqual(result.greenComponent, 0.5, accuracy: 0.02)
        XCTAssertEqual(result.blueComponent, 0.74, accuracy: 0.025)
        XCTAssertEqual(result.alphaComponent, 0.4, accuracy: 0.01)
    }

    func testLevelsChannelSelectionLeavesDisabledChannelsUnchanged() throws {
        let source = try bitmap([NSColor(deviceRed: 0.2, green: 0.4, blue: 0.6, alpha: 1)])
        let values = LevelsAdjustmentValues(inputBlack: 0, inputWhite: 1, gamma: 2,
                                            outputBlack: 0, outputWhite: 1,
                                            channels: [.red])
        let result = try color(try XCTUnwrap(ImageAdjustmentProcessor.adjustedBitmap(from: source, levels: values)), 0)
        XCTAssertEqual(result.redComponent, sqrt(0.2), accuracy: 0.02)
        XCTAssertEqual(result.greenComponent, 0.4, accuracy: 0.01)
        XCTAssertEqual(result.blueComponent, 0.6, accuracy: 0.01)
    }

    func testAutoLevelsOnlyChangesInputBoundsAndPreservesGammaAndOutput() throws {
        let source = try bitmap([
            NSColor(deviceRed: 0.2, green: 0.1, blue: 0.3, alpha: 1),
            NSColor(deviceRed: 0.8, green: 0.9, blue: 0.7, alpha: 1)
        ])
        let initial = LevelsAdjustmentValues(inputBlack: 0.05, inputWhite: 0.95, gamma: 1.7,
                                             outputBlack: 0.1, outputWhite: 0.9)
        let automatic = try XCTUnwrap(ImageAdjustmentProcessor.autoLevels(for: source, preserving: initial))
        XCTAssertEqual(automatic.inputBlack, 0.1, accuracy: 0.02)
        XCTAssertEqual(automatic.inputWhite, 0.9, accuracy: 0.02)
        XCTAssertEqual(automatic.gamma, 1.7, accuracy: 0.001)
        XCTAssertEqual(automatic.outputBlack, 0.1, accuracy: 0.001)
        XCTAssertEqual(automatic.outputWhite, 0.9, accuracy: 0.001)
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

}
