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

    /// Verifies a floating paste is composited into exported PNG data without committing it to the editor.
    func testPNGDataIncludesFloatingPasteWithoutMutatingEditingState() throws {
        let editableImage = try makeEditableImage(width: 4, height: 2)
        let blue = NSColor(calibratedRed: 0, green: 0, blue: 1, alpha: 1)
        let red = NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 0.5)
        editableImage.bitmap.setColor(blue, atX: 1, y: 0)
        let source = try makeBitmap(width: 1, height: 1, color: red)
        let session = try XCTUnwrap(editableImage.beginPixelPaste(source))
        editableImage.setFloatingPixelPaste(session)
        let sourcePixelBeforeExport = try XCTUnwrap(pixelSamples(atX: 1, y: 0, in: editableImage.bitmap))

        let data = try XCTUnwrap(ImageExporter.pngData(from: editableImage))
        let exportedBitmap = try XCTUnwrap(NSBitmapImageRep(data: data))

        XCTAssertEqual(exportedBitmap.pixelsWide, 4)
        XCTAssertEqual(exportedBitmap.pixelsHigh, 2)
        assertColor(
            NSColor(calibratedRed: 0.5, green: 0, blue: 0.5, alpha: 1),
            equals: exportedBitmap.colorAt(x: 1, y: 0)
        )
        XCTAssertTrue(editableImage.floatingPixelPaste === session)
        XCTAssertEqual(pixelSamples(atX: 1, y: 0, in: editableImage.bitmap), sourcePixelBeforeExport)
    }

    /// Verifies a committed paste remains encodable as PNG after compositing.
    func testPNGDataIncludesCommittedPaste() throws {
        let editableImage = try makeEditableImage(width: 4, height: 2)
        let red = NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1)
        let source = try makeBitmap(width: 1, height: 1, color: red)
        let session = try XCTUnwrap(editableImage.beginPixelPaste(source))
        editableImage.setFloatingPixelPaste(session)
        XCTAssertTrue(editableImage.commitFloatingPixelPaste())

        let data = try XCTUnwrap(ImageExporter.pngData(from: editableImage))
        let exportedBitmap = try XCTUnwrap(NSBitmapImageRep(data: data))

        assertColor(red, equals: exportedBitmap.colorAt(x: session.destinationRectangle.x, y: session.destinationRectangle.y))
    }

    /// Verifies a floating paste remains exportable on a PNG document loaded from disk.
    func testPNGDataIncludesFloatingPasteOnLoadedPNGImage() throws {
        try assertLoadedImageExport(format: .png, fileExtension: "png", commitPaste: false)
    }

    /// Verifies a committed paste remains exportable on a PNG document loaded from disk.
    func testPNGDataIncludesCommittedPasteOnLoadedPNGImage() throws {
        try assertLoadedImageExport(format: .png, fileExtension: "png", commitPaste: true)
    }

    /// Verifies a floating paste remains exportable on a JPEG document loaded from disk.
    func testPNGDataIncludesFloatingPasteOnLoadedJPEGImage() throws {
        try assertLoadedImageExport(format: .jpeg, fileExtension: "jpg", commitPaste: false)
    }

    /// Verifies a committed paste remains exportable on a JPEG document loaded from disk.
    func testPNGDataIncludesCommittedPasteOnLoadedJPEGImage() throws {
        try assertLoadedImageExport(format: .jpeg, fileExtension: "jpg", commitPaste: true)
    }

    private func assertLoadedImageExport(
        format: NSBitmapImageRep.FileType,
        fileExtension: String,
        commitPaste: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let editableImage = try makeEditableImageLoadedFromDisk(format: format, fileExtension: fileExtension)
        let red = NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1)
        let source = try makeBitmap(width: 1, height: 1, color: red)
        let session = try XCTUnwrap(editableImage.beginPixelPaste(source), file: file, line: line)
        editableImage.setFloatingPixelPaste(session)
        if commitPaste {
            XCTAssertTrue(editableImage.commitFloatingPixelPaste(), file: file, line: line)
        }

        let data = try XCTUnwrap(ImageExporter.pngData(from: editableImage), file: file, line: line)
        let exportedBitmap = try XCTUnwrap(NSBitmapImageRep(data: data), file: file, line: line)
        let destination = session.destinationRectangle

        XCTAssertEqual(exportedBitmap.pixelsWide, 8, file: file, line: line)
        XCTAssertEqual(exportedBitmap.pixelsHigh, 4, file: file, line: line)
        assertColor(
            red,
            equals: exportedBitmap.colorAt(x: destination.x, y: destination.y),
            file: file,
            line: line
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

    private func makeBitmap(width: Int, height: Int, color: NSColor) throws -> NSBitmapImageRep {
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
        for y in 0..<height {
            for x in 0..<width {
                bitmap.setColor(color, atX: x, y: y)
            }
        }
        return bitmap
    }

    private func makeEditableImageLoadedFromDisk(
        format: NSBitmapImageRep.FileType,
        fileExtension: String
    ) throws -> EditableImage {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageExporterTests-\(UUID().uuidString)")
            .appendingPathExtension(fileExtension)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let baseImage = try makeBitmap(
            width: 8,
            height: 4,
            color: NSColor(calibratedRed: 0, green: 0, blue: 1, alpha: 1)
        )
        let data = try XCTUnwrap(baseImage.representation(using: format, properties: [:]))
        try data.write(to: fileURL)

        let document = try ImageLoader.load(from: fileURL)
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
