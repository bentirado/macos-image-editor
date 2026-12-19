import XCTest
import AppKit
@testable import ImageEditor

/// Tests the independent bitmap storage used for image editing.
final class EditableImageTests: XCTestCase {

    /// Verifies that an editable image copies pixels instead of sharing the source bitmap.
    func testCreatesIndependentBitmapCopy() {
        let image = NSImage(size: NSSize(width: 2, height: 1))
        guard let sourceBitmap = NSBitmapImageRep(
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
        ) else {
            XCTFail("Expected to create a source bitmap")
            return
        }
        sourceBitmap.size = image.size
        sourceBitmap.setColor(NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1), atX: 0, y: 0)
        image.addRepresentation(sourceBitmap)
        let document = ImageDocument(
            image: image,
            sourceURL: URL(fileURLWithPath: "/tmp/editable-image.png")
        )

        guard let editableImage = EditableImage(document: document) else {
            XCTFail("Expected an editable bitmap copy")
            return
        }

        func deviceRGBColor(_ color: NSColor?) -> NSColor? {
            color?.usingColorSpace(.deviceRGB)
        }

        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 2, height: 1))
        XCTAssertFalse(editableImage.bitmap === sourceBitmap)
        XCTAssertEqual(
            deviceRGBColor(editableImage.bitmap.colorAt(x: 0, y: 0)),
            deviceRGBColor(sourceBitmap.colorAt(x: 0, y: 0))
        )

        editableImage.bitmap.setColor(NSColor(calibratedRed: 0, green: 0, blue: 1, alpha: 1), atX: 0, y: 0)

        XCTAssertNotEqual(
            deviceRGBColor(editableImage.bitmap.colorAt(x: 0, y: 0)),
            deviceRGBColor(sourceBitmap.colorAt(x: 0, y: 0))
        )
    }

    /// Verifies that planar bitmap data is copied plane by plane.
    func testCreatesIndependentCopyOfPlanarBitmap() {
        let image = NSImage(size: NSSize(width: 2, height: 1))
        guard let sourceBitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 2,
            pixelsHigh: 1,
            bitsPerSample: 8,
            samplesPerPixel: 3,
            hasAlpha: false,
            isPlanar: true,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            XCTFail("Expected to create a planar source bitmap")
            return
        }
        sourceBitmap.size = image.size
        sourceBitmap.setColor(NSColor(calibratedRed: 0, green: 1, blue: 0, alpha: 1), atX: 1, y: 0)
        image.addRepresentation(sourceBitmap)
        let document = ImageDocument(
            image: image,
            sourceURL: URL(fileURLWithPath: "/tmp/planar-image.tiff")
        )

        guard let editableImage = EditableImage(document: document) else {
            XCTFail("Expected an editable copy of the planar bitmap")
            return
        }

        XCTAssertTrue(editableImage.bitmap.isPlanar)
        XCTAssertFalse(editableImage.bitmap === sourceBitmap)
        XCTAssertEqual(
            editableImage.bitmap.colorAt(x: 1, y: 0)?.usingColorSpace(.deviceRGB),
            sourceBitmap.colorAt(x: 1, y: 0)?.usingColorSpace(.deviceRGB)
        )
    }

    /// Verifies that a moved pixel region clears its source and safely handles overlap.
    func testMovePixelsHandlesOverlappingDestinationAndPreservesSourceImage() throws {
        let (document, sourceBitmap) = try makeDocumentBitmap(width: 4, height: 2, hasAlpha: true)
        let red = NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1)
        let green = NSColor(calibratedRed: 0, green: 1, blue: 0, alpha: 1)
        sourceBitmap.setColor(red, atX: 0, y: 0)
        sourceBitmap.setColor(green, atX: 1, y: 0)
        let editableImage = try XCTUnwrap(EditableImage(document: document))
        let selection = Selection(x: 0, y: 0, geometry: try XCTUnwrap(SelectionGeometry(width: 2, height: 1)))

        let offset = editableImage.movePixels(in: selection, byX: 1, byY: 0)

        XCTAssertEqual(offset, PixelOffset(x: 1, y: 0))
        XCTAssertEqual(try XCTUnwrap(editableImage.bitmap.colorAt(x: 0, y: 0)).alphaComponent, 0)
        XCTAssertEqual(try XCTUnwrap(editableImage.bitmap.colorAt(x: 1, y: 0)).usingColorSpace(.deviceRGB)?.redComponent, 1)
        XCTAssertEqual(try XCTUnwrap(editableImage.bitmap.colorAt(x: 2, y: 0)).usingColorSpace(.deviceRGB)?.greenComponent, 1)
        XCTAssertEqual(try XCTUnwrap(sourceBitmap.colorAt(x: 0, y: 0)).usingColorSpace(.deviceRGB)?.redComponent, 1)
    }

    /// Verifies that pixels beyond the bitmap are clipped without shifting the visible pixels.
    func testMovePixelsClipsDestinationToBitmapBounds() throws {
        let (document, sourceBitmap) = try makeDocumentBitmap(width: 4, height: 3, hasAlpha: true)
        sourceBitmap.setColor(NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1), atX: 0, y: 0)
        let editableImage = try XCTUnwrap(EditableImage(document: document))
        let selection = Selection(x: 0, y: 0, geometry: try XCTUnwrap(SelectionGeometry(width: 2, height: 1)))

        let offset = editableImage.movePixels(in: selection, byX: 3, byY: 1)

        XCTAssertEqual(offset, PixelOffset(x: 3, y: 1))
        XCTAssertEqual(try XCTUnwrap(editableImage.bitmap.colorAt(x: 3, y: 1)).usingColorSpace(.deviceRGB)?.redComponent, 1)
        XCTAssertEqual(try XCTUnwrap(editableImage.bitmap.colorAt(x: 0, y: 0)).alphaComponent, 0)
    }

    /// Verifies that moving pixels from an opaque source adds transparency only to the editable copy.
    func testMovePixelsAddsAlphaForOpaqueSource() throws {
        let (document, sourceBitmap) = try makeDocumentBitmap(width: 2, height: 1, hasAlpha: false)
        sourceBitmap.setColor(NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1), atX: 0, y: 0)
        let editableImage = try XCTUnwrap(EditableImage(document: document))
        let selection = Selection(x: 0, y: 0, geometry: try XCTUnwrap(SelectionGeometry(width: 1, height: 1)))

        let offset = editableImage.movePixels(in: selection, byX: 1, byY: 0)

        XCTAssertEqual(offset, PixelOffset(x: 1, y: 0))
        XCTAssertTrue(editableImage.bitmap.hasAlpha)
        XCTAssertEqual(try XCTUnwrap(editableImage.bitmap.colorAt(x: 0, y: 0)).alphaComponent, 0)
        XCTAssertEqual(try XCTUnwrap(editableImage.bitmap.colorAt(x: 1, y: 0)).usingColorSpace(.deviceRGB)?.redComponent, 1)
        XCTAssertFalse(sourceBitmap.hasAlpha)
        XCTAssertEqual(try XCTUnwrap(sourceBitmap.colorAt(x: 0, y: 0)).usingColorSpace(.deviceRGB)?.redComponent, 1)
    }

    /// Beginning a move on an opaque PNG preserves the visible colors in the image and captured selection.
    func testBeginningPixelMovePreservesLoadedOpaquePNGColors() throws {
        let document = try makeLoadedOpaquePNG(width: 5, height: 3, usesPerPixelColors: true)
        let loadedBitmap = try XCTUnwrap(document.bitmapRepresentation)
        XCTAssertFalse(loadedBitmap.hasAlpha, "The fixture must exercise alpha-channel conversion")
        let editableImage = try XCTUnwrap(EditableImage(document: document))
        let selection = Selection(
            x: 1,
            y: 1,
            geometry: try XCTUnwrap(SelectionGeometry(width: 2, height: 2))
        )
        let samplePoints = [(0, 0), (4, 0), (0, 1), (4, 1), (0, 2), (4, 2), (1, 1)]
        let imageColorsBeforeMove = try samplePoints.map { point in
            try deviceRGBComponents(editableImage.bitmap, x: point.0, y: point.1)
        }

        let session = try XCTUnwrap(editableImage.beginPixelMove(in: selection))

        XCTAssertTrue(editableImage.bitmap.hasAlpha)
        for (index, point) in samplePoints.enumerated() {
            assertColorComponentsEqual(
                imageColorsBeforeMove[index],
                actual: try deviceRGBComponents(editableImage.bitmap, x: point.0, y: point.1),
                accuracy: 0.005
            )
        }
        assertColorComponentsEqual(
            imageColorsBeforeMove[6],
            actual: try deviceRGBComponents(session.pixelRegion, x: 0, y: 0),
            accuracy: 0.005
        )
    }

    /// Packed RGB conversion respects padded rows and preserves each channel in the move preview.
    func testBeginningPixelMovePreservesPackedRGBColorsAcrossPaddedRows() throws {
        let width = 5
        let height = 3
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 3,
            hasAlpha: false,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        bitmap.size = NSSize(width: width, height: height)
        XCTAssertEqual(bitmap.bitsPerPixel, 24)
        XCTAssertGreaterThan(bitmap.bytesPerRow, width * 3)

        var pixel = [Int](repeating: 0, count: 3)
        pixel.withUnsafeMutableBufferPointer { buffer in
            guard let samples = buffer.baseAddress else { return }
            for y in 0..<height {
                for x in 0..<width {
                    samples[0] = (x * 41 + y * 17 + 23) % 256
                    samples[1] = (x * 13 + y * 67 + 51) % 256
                    samples[2] = (x * 79 + y * 29 + 7) % 256
                    bitmap.setPixel(samples, atX: x, y: y)
                }
            }
        }
        let image = NSImage(size: bitmap.size)
        image.addRepresentation(bitmap)
        let document = ImageDocument(image: image, sourceURL: URL(fileURLWithPath: "/tmp/packed-rgb.png"))
        let editableImage = try XCTUnwrap(EditableImage(document: document))
        let selection = Selection(
            x: 1,
            y: 1,
            geometry: try XCTUnwrap(SelectionGeometry(width: 2, height: 2))
        )
        let samplePoints = [(0, 0), (4, 0), (0, 1), (4, 1), (0, 2), (4, 2), (1, 1)]
        let colorsBeforeMove = try samplePoints.map { point in
            try deviceRGBComponents(editableImage.bitmap, x: point.0, y: point.1)
        }

        let session = try XCTUnwrap(editableImage.beginPixelMove(in: selection))

        for (index, point) in samplePoints.enumerated() {
            assertColorComponentsEqual(
                colorsBeforeMove[index],
                actual: try deviceRGBComponents(editableImage.bitmap, x: point.0, y: point.1),
                accuracy: 0.005
            )
        }
        assertColorComponentsEqual(
            colorsBeforeMove[6],
            actual: try deviceRGBComponents(session.pixelRegion, x: 0, y: 0),
            accuracy: 0.005
        )
    }

    /// Measures the first move-session setup cost on an opaque PNG loaded from disk.
    func testMeasureBeginningPixelMoveOnLargeLoadedOpaquePNG() throws {
        let document = try makeLoadedOpaquePNG(width: 1024, height: 1024)
        var image: EditableImage?
        let selection = Selection(
            x: 128,
            y: 128,
            geometry: try XCTUnwrap(SelectionGeometry(width: 256, height: 256))
        )

        measureMetrics([XCTPerformanceMetric.wallClockTime], automaticallyStartMeasuring: false) {
            image = try? XCTUnwrap(EditableImage(document: document))
            guard let image else {
                XCTFail("Expected an editable copy of the loaded PNG")
                return
            }
            startMeasuring()
            let session = image.beginPixelMove(in: selection)
            stopMeasuring()
            XCTAssertNotNil(session)
            XCTAssertTrue(image.bitmap.hasAlpha)
        }
    }

    private func makeLoadedOpaquePNG(width: Int, height: Int, usesPerPixelColors: Bool = false) throws -> ImageDocument {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 3,
            hasAlpha: false,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        bitmap.size = NSSize(width: width, height: height)
        var pixel = [Int](repeating: 0, count: 3)
        pixel.withUnsafeMutableBufferPointer { buffer in
            guard let samples = buffer.baseAddress else { return }
            for y in 0..<height {
                for x in 0..<width {
                    if usesPerPixelColors {
                        samples[0] = (x * 41 + y * 17 + 23) % 256
                        samples[1] = (x * 13 + y * 67 + 51) % 256
                        samples[2] = (x * 79 + y * 29 + 7) % 256
                    } else if (x / 128 + y / 128).isMultiple(of: 2) {
                        samples[0] = 230
                        samples[1] = 35
                        samples[2] = 24
                    } else {
                        samples[0] = 24
                        samples[1] = 65
                        samples[2] = 225
                    }
                    bitmap.setPixel(samples, atX: x, y: y)
                }
            }
        }

        let pngData = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("EditableImageTests-\(UUID().uuidString)")
            .appendingPathExtension("png")
        try pngData.write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }
        return try ImageLoader.load(from: fileURL)
    }

    private func deviceRGBComponents(_ bitmap: NSBitmapImageRep, x: Int, y: Int) throws -> [CGFloat] {
        let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
        return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
    }

    private func assertColorComponentsEqual(
        _ expected: [CGFloat],
        actual: [CGFloat],
        accuracy: CGFloat,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (expectedComponent, actualComponent) in zip(expected, actual) {
            XCTAssertEqual(actualComponent, expectedComponent, accuracy: accuracy, file: file, line: line)
        }
    }

    private func makeDocumentBitmap(
        width: Int,
        height: Int,
        hasAlpha: Bool
    ) throws -> (ImageDocument, NSBitmapImageRep) {
        let image = NSImage(size: NSSize(width: width, height: height))
        let samplesPerPixel = hasAlpha ? 4 : 3
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: samplesPerPixel,
            hasAlpha: hasAlpha,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        bitmap.size = image.size
        image.addRepresentation(bitmap)

        return (
            ImageDocument(image: image, sourceURL: URL(fileURLWithPath: "/tmp/pixel-move.png")),
            bitmap
        )
    }
}
