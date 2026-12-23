import AppKit
import XCTest
@testable import ImageEditor

/// Verifies large paste snapshots fit a small history budget without losing pixels.
final class PixelPasteSnapshotTests: XCTestCase {
    private func bitmap(_ color: NSColor) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bitmapFormat: [.alphaNonpremultiplied], bytesPerRow: 0, bitsPerPixel: 0))
        for y in 0..<64 { for x in 0..<64 { bitmap.setColor(color, atX: x, y: y) } }
        return bitmap
    }

    func testCompressiblePasteRetainsBothSnapshotsWithinBudget() throws {
        let before = try bitmap(NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1))
        let after = try bitmap(NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1))
        let record = PixelPasteUndoRecord(rectangle: PixelRectangle(x: 0, y: 0, width: 64, height: 64),
            pastedPixels: after, previousDestinationPixels: before, beforeStateToken: UUID(),
            afterStateToken: UUID(), memoryLimitInBytes: 4096)
        XCTAssertLessThanOrEqual(record.memoryCostInBytes, 4096)
        XCTAssertEqual(try XCTUnwrap(record.pixelsBeforePaste()?.colorAt(x: 63, y: 63)).redComponent, 1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(record.pixelsAfterPaste()?.colorAt(x: 63, y: 63)).blueComponent, 1, accuracy: 0.01)
    }

    func testCompressiblePastePreservesEarlierHistory() throws {
        let red = try bitmap(NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1))
        let blue = try bitmap(NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1))
        let history = PixelMoveUndoHistory(memoryLimitInBytes: 4096)
        let rectangle = PixelRectangle(x: 0, y: 0, width: 64, height: 64)
        for _ in 0..<2 {
            history.recordPaste(rectangle: rectangle, pastedPixels: blue, previousDestinationPixels: red,
                beforeStateToken: UUID(), afterStateToken: UUID())
        }
        XCTAssertEqual(history.undoCount, 2)
        XCTAssertLessThanOrEqual(history.retainedMemoryInBytes, 4096)
    }
}
