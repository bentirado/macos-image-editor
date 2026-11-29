import XCTest
import AppKit
@testable import ImageEditor

/// Tests writing editable bitmap data as PNG files.
final class ImageExporterTests: XCTestCase {
    func testWritePNGPreservesPixelColorsAndTransparency() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 2,
            pixelsHigh: 1,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        bitmap.setColor(NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1), atX: 0, y: 0)
        bitmap.setColor(NSColor(calibratedRed: 0, green: 1, blue: 0, alpha: 0), atX: 1, y: 0)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("png")
        defer { try? FileManager.default.removeItem(at: url) }

        try ImageExporter.writePNG(bitmap, to: url)

        let data = try Data(contentsOf: url)
        let exportedBitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
        let exportedRed = try XCTUnwrap(
            try XCTUnwrap(exportedBitmap.colorAt(x: 0, y: 0)).usingColorSpace(.deviceRGB)
        )
        let exportedTransparent = try XCTUnwrap(exportedBitmap.colorAt(x: 1, y: 0))
        XCTAssertEqual(exportedRed.redComponent, 1, accuracy: 0.01)
        XCTAssertEqual(exportedRed.alphaComponent, 1, accuracy: 0.01)
        XCTAssertEqual(exportedTransparent.alphaComponent, 0, accuracy: 0.01)
    }
}
