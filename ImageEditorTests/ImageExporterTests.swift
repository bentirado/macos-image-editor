import AppKit
import XCTest
@testable import ImageEditor

/// Tests PNG encoding of the image state visible in the editor.
final class ImageExporterTests: XCTestCase {

    /// Verifies PNG output preserves the edited bitmap's pixel dimensions and pixels.
    func testPNGDataPreservesEditableBitmapDimensionsAndPixels() throws {
        let editableImage = try makeEditableImage(width: 3, height: 2)
        let blue = NSColor(calibratedRed: 0, green: 0, blue: 1, alpha: 1)
        editableImage.bitmap.setColor(blue, atX: 2, y: 1)

        let data = try XCTUnwrap(ImageExporter.pngData(from: editableImage))
        let exportedBitmap = try XCTUnwrap(NSBitmapImageRep(data: data))

        XCTAssertEqual(exportedBitmap.pixelsWide, 3)
        XCTAssertEqual(exportedBitmap.pixelsHigh, 2)
        assertColor(blue, equals: exportedBitmap.colorAt(x: 2, y: 1))
    }

    /// Verifies a floating move is included in PNG output without ending the editor's move session.
    func testPNGDataIncludesFloatingMoveWithoutMutatingEditingState() throws {
        let editableImage = try makeEditableImage(width: 4, height: 2)
        let red = NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1)
        editableImage.bitmap.setColor(red, atX: 0, y: 0)
        let selection = Selection(
            x: 0,
            y: 0,
            geometry: try XCTUnwrap(SelectionGeometry(width: 1, height: 1))
        )
        let session = try XCTUnwrap(editableImage.beginPixelMove(in: selection))
        session.setOffset(byX: 2, byY: 0)
        editableImage.setFloatingPixelMove(session)
        let sourcePixelBeforeExport = try XCTUnwrap(
            pixelSamples(atX: 0, y: 0, in: editableImage.bitmap)
        )

        let data = try XCTUnwrap(ImageExporter.pngData(from: editableImage))
        let exportedBitmap = try XCTUnwrap(NSBitmapImageRep(data: data))

        XCTAssertEqual(exportedBitmap.pixelsWide, 4)
        XCTAssertEqual(exportedBitmap.pixelsHigh, 2)
        XCTAssertEqual(try XCTUnwrap(exportedBitmap.colorAt(x: 0, y: 0)).alphaComponent, 0, accuracy: 0.01)
        assertColor(red, equals: exportedBitmap.colorAt(x: 2, y: 0))

        XCTAssertNotNil(editableImage.floatingPixelMove)
        XCTAssertEqual(
            pixelSamples(atX: 0, y: 0, in: editableImage.bitmap),
            sourcePixelBeforeExport
        )
    }

    private func makeEditableImage(width: Int, height: Int) throws -> EditableImage {
        let image = NSImage(size: NSSize(width: width, height: height))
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
        bitmap.size = image.size
        image.addRepresentation(bitmap)

        let document = ImageDocument(
            image: image,
            sourceURL: URL(fileURLWithPath: "/tmp/image-exporter-test.png")
        )
        return try XCTUnwrap(EditableImage(document: document))
    }

    private func assertColor(
        _ expected: NSColor,
        equals actualColor: NSColor?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let actual = actualColor?.usingColorSpace(.deviceRGB),
              let expected = expected.usingColorSpace(.deviceRGB) else {
            XCTFail("Expected both colors to use device RGB", file: file, line: line)
            return
        }

        XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.alphaComponent, expected.alphaComponent, accuracy: 0.01, file: file, line: line)
    }

    private func pixelSamples(atX x: Int, y: Int, in bitmap: NSBitmapImageRep) -> [Int]? {
        var samples = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        let didReadPixel = samples.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else {
                return false
            }
            bitmap.getPixel(baseAddress, atX: x, y: y)
            return true
        }
        return didReadPixel ? samples : nil
    }
}
