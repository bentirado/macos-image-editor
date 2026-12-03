import AppKit
import XCTest
@testable import ImageEditor

/// Tests PNG clipboard serialization using an isolated named pasteboard.
final class ImageClipboardTests: XCTestCase {

    /// PNG write/read preserves dimensions, color samples, and alpha without touching the general pasteboard.
    func testWriteAndReadRoundTripOnNamedPasteboardPreservesPixelsAndAlpha() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ImageEditorTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        let source = try makeBitmap(
            width: 2,
            height: 1,
            pixels: [
                [22, 90, 177, 128],
                [240, 35, 8, 0]
            ]
        )

        XCTAssertTrue(ImageClipboard.write(source, to: pasteboard))
        let decoded = try XCTUnwrap(ImageClipboard.read(from: pasteboard))

        XCTAssertEqual(decoded.pixelsWide, 2)
        XCTAssertEqual(decoded.pixelsHigh, 1)
        XCTAssertEqual(try samples(decoded, x: 0), [22, 90, 177, 128])
        XCTAssertEqual(try samples(decoded, x: 1), [240, 35, 8, 0])
    }

    private func makeBitmap(width: Int, height: Int, pixels: [[Int]]) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        bitmap.size = NSSize(width: width, height: height)
        for (index, color) in pixels.enumerated() {
            var sampleValues = color
            sampleValues.withUnsafeMutableBufferPointer { buffer in
                guard let baseAddress = buffer.baseAddress else { return }
                bitmap.setPixel(baseAddress, atX: index, y: 0)
            }
        }
        return bitmap
    }

    private func samples(_ bitmap: NSBitmapImageRep, x: Int) throws -> [Int] {
        var sampleValues = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        sampleValues.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            bitmap.getPixel(baseAddress, atX: x, y: 0)
        }
        return sampleValues
    }
}
