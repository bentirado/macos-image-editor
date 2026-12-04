import AppKit
import XCTest
@testable import ImageEditor

/// Tests clipboard pixel extraction, cut, and floating paste editing.
final class ClipboardEditingTests: XCTestCase {

    /// Copying selected pixels preserves alpha and leaves document state unchanged.
    func testCopyPixelsPreservesAlphaWithoutMutatingDocument() throws {
        let image = try makeEditableImage(width: 3, height: 1)
        setPixel(image.bitmap, x: 1, color: (17, 83, 201, 112))
        let before = samples(image.bitmap)
        let revision = image.revision

        let copied = try XCTUnwrap(image.copyPixels(in: selection(x: 1, width: 1)))

        XCTAssertEqual(copied.pixelsWide, 1)
        XCTAssertEqual(copied.pixelsHigh, 1)
        assertSamplesEqual((17, 83, 201, 112), actual: try pixelSamples(copied, x: 0))
        XCTAssertEqual(samples(image.bitmap), before)
        XCTAssertEqual(image.revision, revision)
        XCTAssertFalse(image.hasUnsavedChanges)
    }

    /// Copy, clipboard round-trip, and paste preserve the selected image-space rows.
    func testCopyAndPastePreserveSelectedRowsFromLoadedBitmap() throws {
        let image = try makeEditableImage(
            width: 3,
            height: 4,
            colors: [
                (240, 20, 30, 255), (240, 20, 30, 255), (240, 20, 30, 255),
                (20, 210, 40, 255), (20, 210, 40, 255), (20, 210, 40, 255),
                (30, 50, 230, 255), (30, 50, 230, 255), (30, 50, 230, 255),
                (230, 210, 20, 255), (230, 210, 20, 255), (230, 210, 20, 255)
            ]
        )
        let selected = try selection(x: 1, y: 0, width: 1, height: 2)

        let copied = try XCTUnwrap(image.copyPixels(in: selected))

        XCTAssertEqual(try pixelSamples(copied, x: 0, y: 0), [240, 20, 30, 255])
        XCTAssertEqual(try pixelSamples(copied, x: 0, y: 1), [20, 210, 40, 255])

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardEditingTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(ImageClipboard.write(copied, to: pasteboard))
        let decoded = try XCTUnwrap(ImageClipboard.read(from: pasteboard))
        XCTAssertEqual(try pixelSamples(decoded, x: 0, y: 0), [240, 20, 30, 255])
        XCTAssertEqual(try pixelSamples(decoded, x: 0, y: 1), [20, 210, 40, 255])

        let pasteSession = try XCTUnwrap(image.beginPixelPaste(decoded))
        XCTAssertEqual(try pixelSamples(pasteSession.pixelRegion, x: 0, y: 0), [240, 20, 30, 255])
        XCTAssertEqual(try pixelSamples(pasteSession.pixelRegion, x: 0, y: 1), [20, 210, 40, 255])
    }

    /// Loading a PNG from disk and copying its opaque colored area keeps pixels visible in the paste snapshot.
    func testCopyAndPastePreservePixelsFromLoadedPNGFile() throws {
        let editableImage = try makeEditableImageFromFile(extension: "png", representation: .png)
        let selected = try selection(x: 1, y: 0, width: 2, height: 2)
        assertDominantColor(red: true, actual: try rgbComponents(editableImage.bitmap, x: 1, y: 0))

        let copied = try XCTUnwrap(editableImage.copyPixels(in: selected))
        assertDominantColor(red: true, actual: try rgbComponents(copied, x: 0, y: 0))
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardEditingTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(ImageClipboard.write(copied, to: pasteboard))
        let decoded = try XCTUnwrap(ImageClipboard.read(from: pasteboard))
        assertDominantColor(red: true, actual: try rgbComponents(decoded, x: 0, y: 0))
        let paste = try XCTUnwrap(editableImage.beginPixelPaste(decoded))

        assertDominantColor(red: true, actual: try rgbComponents(paste.pixelRegion, x: 0, y: 0))
        assertDominantColor(red: true, actual: try rgbComponents(paste.pixelRegion, x: 0, y: 1))
    }

    /// Loading a JPEG from disk and copying its opaque colored area keeps pixels visible in the paste snapshot.
    func testCopyAndPastePreservePixelsFromLoadedJPEGFile() throws {
        let editableImage = try makeEditableImageFromFile(extension: "jpg", representation: .jpeg)
        let selected = try selection(x: 1, y: 0, width: 2, height: 2)
        assertDominantColor(red: true, actual: try rgbComponents(editableImage.bitmap, x: 1, y: 0), tolerance: 0.25)

        let copied = try XCTUnwrap(editableImage.copyPixels(in: selected))
        assertDominantColor(red: true, actual: try rgbComponents(copied, x: 0, y: 0), tolerance: 0.25)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardEditingTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(ImageClipboard.write(copied, to: pasteboard))
        let decoded = try XCTUnwrap(ImageClipboard.read(from: pasteboard))
        assertDominantColor(red: true, actual: try rgbComponents(decoded, x: 0, y: 0), tolerance: 0.25)
        let paste = try XCTUnwrap(editableImage.beginPixelPaste(decoded))

        assertDominantColor(red: true, actual: try rgbComponents(paste.pixelRegion, x: 0, y: 0), tolerance: 0.25)
        assertDominantColor(red: true, actual: try rgbComponents(paste.pixelRegion, x: 0, y: 1), tolerance: 0.25)
    }

    /// Cutting returns an alpha-preserving snapshot and is undoable and redoable.
    /// The UI must write the snapshot returned by `copyPixels` to NSPasteboard before invoking this mutation.
    func testCutPixelsCanBeUndoneAndRedone() throws {
        let image = try makeEditableImage(width: 3, height: 1)
        setPixel(image.bitmap, x: 1, color: (220, 40, 15, 255))
        let original = try pixelSamples(image.bitmap, x: 1)

        let clipboardSnapshot = try XCTUnwrap(image.copyPixels(in: selection(x: 1, width: 1)))
        assertSamplesEqual(original, actual: try pixelSamples(clipboardSnapshot, x: 0))
        // The command writes clipboardSnapshot to NSPasteboard and calls cutPixels only if that write succeeds.
        let cut = try XCTUnwrap(image.cutPixels(in: selection(x: 1, width: 1)))

        assertSamplesEqual(original, actual: try pixelSamples(cut, x: 0))
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1)[3], 0)
        XCTAssertTrue(image.hasUnsavedChanges)
        XCTAssertTrue(image.undoPixelMove())
        assertSamplesEqual(original, actual: try pixelSamples(image.bitmap, x: 1))
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1)[3], 0)
    }

    /// A paste preview is centered, overlays the image, and does not mutate source pixels.
    func testPastePreviewIsCenteredAndDoesNotMutateDocument() throws {
        let image = try makeEditableImage(width: 5, height: 3)
        setPixel(image.bitmap, x: 0, color: (20, 70, 120, 255))
        setPixel(image.bitmap, x: 1, color: (245, 30, 5, 255))
        let pasted = try makeBitmap(width: 2, height: 1, colors: [(40, 180, 220, 255), (1, 2, 3, 0)])
        let before = samples(image.bitmap)

        let session = try XCTUnwrap(image.beginPixelPaste(pasted))
        image.setFloatingPixelPaste(session)

        XCTAssertEqual(session.destinationRectangle, PixelRectangle(x: 1, y: 1, width: 2, height: 1))
        XCTAssertTrue(image.floatingPixelPaste === session)
        XCTAssertEqual(samples(image.bitmap), before)
        session.setOffset(byX: 99, byY: -99)
        XCTAssertEqual(session.destinationRectangle, PixelRectangle(x: 3, y: 0, width: 2, height: 1))
        XCTAssertEqual(samples(image.bitmap), before)
        XCTAssertFalse(image.hasUnsavedChanges)
    }

    /// Committing a paste overlays opaque pixels while transparent pixels reveal the image below.
    func testCommittedPastePreservesPixelsUnderTransparentSource() throws {
        let image = try makeEditableImage(width: 4, height: 2)
        setPixel(image.bitmap, x: 1, y: 0, color: (230, 20, 30, 255))
        setPixel(image.bitmap, x: 2, y: 0, color: (15, 180, 70, 255))
        let underlyingOpaque = try pixelSamples(image.bitmap, x: 1)
        let underlyingTransparentSource = try pixelSamples(image.bitmap, x: 2)
        let pasted = try makeBitmap(width: 2, height: 1, colors: [(35, 60, 240, 255), (255, 255, 255, 0)])
        let session = try XCTUnwrap(image.beginPixelPaste(pasted))
        image.setFloatingPixelPaste(session)

        XCTAssertTrue(image.commitFloatingPixelPaste())

        assertSamplesEqual((35, 60, 240, 255), actual: try pixelSamples(image.bitmap, x: 1))
        assertSamplesEqual(underlyingTransparentSource, actual: try pixelSamples(image.bitmap, x: 2))
        XCTAssertTrue(image.hasUnsavedChanges)
        XCTAssertTrue(image.undoPixelMove())
        assertSamplesEqual(underlyingOpaque, actual: try pixelSamples(image.bitmap, x: 1))
        assertSamplesEqual(underlyingTransparentSource, actual: try pixelSamples(image.bitmap, x: 2))
        XCTAssertTrue(image.redoPixelMove())
        assertSamplesEqual((35, 60, 240, 255), actual: try pixelSamples(image.bitmap, x: 1))
        assertSamplesEqual(underlyingTransparentSource, actual: try pixelSamples(image.bitmap, x: 2))
    }

    /// Compositing preserves opaque, transparent, and partially transparent source behavior.
    func testCommittedPasteCompositesOpaqueTransparentAndPartialAlphaPixels() throws {
        let image = try makeEditableImage(width: 3, height: 1)
        setColor(image.bitmap, x: 0, y: 0, color: (200, 20, 30, 128))
        setPixel(image.bitmap, x: 1, color: (15, 180, 70, 255))
        setColor(image.bitmap, x: 2, y: 0, color: (0, 0, 200, 128))

        let pasted = try makeBitmap(
            width: 3,
            height: 1,
            colors: [
                (30, 60, 240, 255),
                (0, 0, 0, 0),
                (0, 0, 0, 0)
            ]
        )
        setColor(pasted, x: 1, y: 0, color: (240, 10, 20, 0))
        setColor(pasted, x: 2, y: 0, color: (200, 100, 0, 128))
        image.setFloatingPixelPaste(try XCTUnwrap(image.beginPixelPaste(pasted)))

        XCTAssertTrue(image.commitFloatingPixelPaste())

        assertRGBApproximatelyEqual([30, 60, 240, 255], actual: try rgbComponents(image.bitmap, x: 0, y: 0), tolerance: 0.01)
        assertRGBApproximatelyEqual([15, 180, 70, 255], actual: try rgbComponents(image.bitmap, x: 1, y: 0), tolerance: 0.01)
        assertRGBApproximatelyEqual([134, 67, 67, 192], actual: try rgbComponents(image.bitmap, x: 2, y: 0), tolerance: 0.01)
    }

    /// Committing a paste preserves the vertical order of distinct source rows.
    func testCommittedPastePreservesMultiRowPixelOrder() throws {
        let image = try makeEditableImage(width: 4, height: 4)
        let pasted = try makeBitmap(
            width: 2,
            height: 2,
            colors: [
                (240, 20, 30, 255), (20, 210, 40, 255),
                (30, 50, 230, 255), (230, 210, 20, 255)
            ]
        )
        let session = try XCTUnwrap(image.beginPixelPaste(pasted))
        image.setFloatingPixelPaste(session)

        XCTAssertTrue(image.commitFloatingPixelPaste())

        let destination = session.destinationRectangle
        assertSamplesEqual((240, 20, 30, 255), actual: try pixelSamples(image.bitmap, x: destination.x, y: destination.y))
        assertSamplesEqual((20, 210, 40, 255), actual: try pixelSamples(image.bitmap, x: destination.x + 1, y: destination.y))
        assertSamplesEqual((30, 50, 230, 255), actual: try pixelSamples(image.bitmap, x: destination.x, y: destination.y + 1))
        assertSamplesEqual((230, 210, 20, 255), actual: try pixelSamples(image.bitmap, x: destination.x + 1, y: destination.y + 1))
    }

    /// Measures compositing cost for a large floating paste without enforcing a machine-specific threshold.
    func testMeasureLargePasteCommit() throws {
        let width = 512
        let height = 512
        let image = try makeEditableImage(width: width, height: height)
        let pasted = try makeSolidBitmap(width: width, height: height, color: (240, 30, 20, 255))
        let session = try XCTUnwrap(image.beginPixelPaste(pasted))

        measureMetrics([XCTPerformanceMetric.wallClockTime], automaticallyStartMeasuring: false) {
            image.setFloatingPixelPaste(session)
            startMeasuring()
            let committed = image.commitFloatingPixelPaste()
            stopMeasuring()
            XCTAssertTrue(committed)
            XCTAssertTrue(image.undoPixelMove())
        }
    }

    /// Measures paste commit cost after loading a representative PNG bitmap from disk.
    func testMeasureLargeLoadedPNGPasteCommit() throws {
        let width = 512
        let height = 512
        let baseBitmap = try makeSolidBitmap(width: width, height: height, color: (20, 60, 180, 255))
        let pngData = try XCTUnwrap(baseBitmap.representation(using: .png, properties: [:]))
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipboardEditingTests-\(UUID().uuidString)")
            .appendingPathExtension("png")
        try pngData.write(to: imageURL)
        defer { try? FileManager.default.removeItem(at: imageURL) }

        let document = try ImageLoader.load(from: imageURL)
        let image = try XCTUnwrap(EditableImage(document: document))
        let pasted = try makeSolidBitmap(width: width, height: height, color: (240, 30, 20, 255))
        let session = try XCTUnwrap(image.beginPixelPaste(pasted))

        measureMetrics([XCTPerformanceMetric.wallClockTime], automaticallyStartMeasuring: false) {
            image.setFloatingPixelPaste(session)
            startMeasuring()
            let committed = image.commitFloatingPixelPaste()
            stopMeasuring()
            XCTAssertTrue(committed)
            if let centerPixel = try? rgbComponents(image.bitmap, x: width / 2, y: height / 2) {
                assertDominantColor(red: true, actual: centerPixel)
            } else {
                XCTFail("The committed paste should have readable RGB pixels")
            }
            XCTAssertTrue(image.undoPixelMove())
        }
    }

    /// Canceling a floating paste discards it without changing pixels or adding history.
    func testCancelFloatingPasteLeavesImageAndHistoryUnchanged() throws {
        let image = try makeEditableImage(width: 3, height: 2)
        setPixel(image.bitmap, x: 0, color: (80, 120, 160, 255))
        let before = samples(image.bitmap)
        let pasted = try makeBitmap(width: 1, height: 1, colors: [(255, 0, 0, 255)])
        image.setFloatingPixelPaste(try XCTUnwrap(image.beginPixelPaste(pasted)))

        image.cancelFloatingPixelPaste()

        XCTAssertNil(image.floatingPixelPaste)
        XCTAssertEqual(samples(image.bitmap), before)
        XCTAssertFalse(image.hasUnsavedChanges)
        XCTAssertFalse(image.undoPixelMove())
    }

    /// Paste larger than the document is rejected without mutation or history changes.
    func testPasteLargerThanImageIsRejected() throws {
        let image = try makeEditableImage(width: 2, height: 2)
        let before = samples(image.bitmap)
        let pasted = try makeBitmap(width: 3, height: 1, colors: Array(repeating: (1, 2, 3, 255), count: 3))

        XCTAssertNil(image.beginPixelPaste(pasted))

        XCTAssertEqual(samples(image.bitmap), before)
        XCTAssertFalse(image.hasUnsavedChanges)
        XCTAssertFalse(image.canUndoPixelMove)
    }

    /// Cut and paste participate in the same chronology as an earlier committed pixel move.
    func testCutAndPasteShareUndoRedoChronologyWithMove() throws {
        let image = try makeEditableImage(width: 6, height: 1)
        setPixel(image.bitmap, x: 0, color: (200, 10, 10, 255))
        setPixel(image.bitmap, x: 2, color: (10, 200, 10, 255))
        let first = try pixelSamples(image.bitmap, x: 0)
        let second = try pixelSamples(image.bitmap, x: 2)

        let move = try XCTUnwrap(image.beginPixelMove(in: selection(x: 0, width: 1)))
        move.setOffset(byX: 1, byY: 0)
        image.setFloatingPixelMove(move)
        XCTAssertTrue(image.commitFloatingPixelMove())
        _ = try XCTUnwrap(image.cutPixels(in: selection(x: 2, width: 1)))
        let paste = try makeBitmap(width: 1, height: 1, colors: [(30, 30, 220, 255)])
        image.setFloatingPixelPaste(try XCTUnwrap(image.beginPixelPaste(paste)))
        XCTAssertTrue(image.commitFloatingPixelPaste())

        XCTAssertTrue(image.undoPixelMove()) // undo paste
        XCTAssertTrue(image.undoPixelMove()) // undo cut
        assertSamplesEqual(second, actual: try pixelSamples(image.bitmap, x: 2))
        XCTAssertTrue(image.undoPixelMove()) // undo move
        assertSamplesEqual(first, actual: try pixelSamples(image.bitmap, x: 0))

        XCTAssertTrue(image.redoPixelMove()) // redo move
        XCTAssertTrue(image.redoPixelMove()) // redo cut
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 2)[3], 0)
        XCTAssertTrue(image.redoPixelMove()) // redo paste
    }

    private func makeEditableImage(width: Int, height: Int) throws -> EditableImage {
        let bitmap = try makeBitmap(width: width, height: height, colors: Array(repeating: (0, 0, 0, 0), count: width * height))
        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(bitmap)
        let document = ImageDocument(image: image, sourceURL: URL(fileURLWithPath: "/tmp/clipboard-test.png"))
        return try XCTUnwrap(EditableImage(document: document))
    }

    private func makeEditableImage(
        width: Int,
        height: Int,
        colors: [(Int, Int, Int, Int)]
    ) throws -> EditableImage {
        let bitmap = try makeBitmap(width: width, height: height, colors: colors)
        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(bitmap)
        let document = ImageDocument(image: image, sourceURL: URL(fileURLWithPath: "/tmp/clipboard-test.png"))
        return try XCTUnwrap(EditableImage(document: document))
    }

    private func makeEditableImageFromFile(
        extension fileExtension: String,
        representation format: NSBitmapImageRep.FileType
    ) throws -> EditableImage {
        let bitmap = try makeBitmap(
            width: 4,
            height: 4,
            colors: Array(repeating: (240, 20, 30, 255), count: 8)
                + Array(repeating: (20, 210, 40, 255), count: 8)
        )
        let data = try XCTUnwrap(bitmap.representation(using: format, properties: [.compressionFactor: 1.0]))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipboardEditingTests-\(UUID().uuidString)")
            .appendingPathExtension(fileExtension)
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let document = try ImageLoader.load(from: url)
        return try XCTUnwrap(EditableImage(document: document))
    }

    private func makeBitmap(width: Int, height: Int, colors: [(Int, Int, Int, Int)]) throws -> NSBitmapImageRep {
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
                let index = y * width + x
                let (red, green, blue, alpha) = colors[index]
                var pixel = [red, green, blue, alpha]
                pixel.withUnsafeMutableBufferPointer { buffer in
                    guard let baseAddress = buffer.baseAddress else { return }
                    bitmap.setPixel(baseAddress, atX: x, y: y)
                }
            }
        }
        return bitmap
    }

    private func makeSolidBitmap(
        width: Int,
        height: Int,
        color: (Int, Int, Int, Int)
    ) throws -> NSBitmapImageRep {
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
        var pixel = [color.0, color.1, color.2, color.3]
        pixel.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            for y in 0..<height {
                for x in 0..<width {
                    bitmap.setPixel(baseAddress, atX: x, y: y)
                }
            }
        }
        return bitmap
    }

    private func setPixel(_ bitmap: NSBitmapImageRep, x: Int, y: Int = 0, color: (Int, Int, Int, Int)) {
        var pixel = [color.0, color.1, color.2, color.3]
        pixel.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            bitmap.setPixel(baseAddress, atX: x, y: y)
        }
    }

    private func selection(x: Double, y: Double = 0, width: Double, height: Double = 1) throws -> Selection {
        Selection(x: x, y: y, geometry: try XCTUnwrap(SelectionGeometry(width: width, height: height)))
    }

    private func pixelSamples(_ bitmap: NSBitmapImageRep, x: Int, y: Int = 0) throws -> [Int] {
        var samples = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        samples.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            bitmap.getPixel(baseAddress, atX: x, y: y)
        }
        return samples
    }

    private func rgbComponents(_ bitmap: NSBitmapImageRep, x: Int, y: Int) throws -> [CGFloat] {
        let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
        return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
    }

    private func assertDominantColor(
        red: Bool,
        actual components: [CGFloat],
        tolerance: CGFloat = 0.05,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertGreaterThanOrEqual(components.count, 4, file: file, line: line)
        if red {
            XCTAssertGreaterThan(components[0], 0.7 - tolerance, file: file, line: line)
            XCTAssertLessThan(components[1], 0.3 + tolerance, file: file, line: line)
            XCTAssertLessThan(components[2], 0.3 + tolerance, file: file, line: line)
        }
        XCTAssertGreaterThan(components[3], 0.9 - tolerance, file: file, line: line)
    }

    private func samples(_ bitmap: NSBitmapImageRep) -> [[Int]] {
        (0..<bitmap.pixelsHigh).flatMap { y in
            (0..<bitmap.pixelsWide).map { x in
                var pixel = [Int](repeating: 0, count: bitmap.samplesPerPixel)
                pixel.withUnsafeMutableBufferPointer { buffer in
                    guard let baseAddress = buffer.baseAddress else { return }
                    bitmap.getPixel(baseAddress, atX: x, y: y)
                }
                return pixel
            }
        }
    }

    private func assertSamplesEqual(
        _ expected: (Int, Int, Int, Int),
        actual: [Int],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual, [expected.0, expected.1, expected.2, expected.3], file: file, line: line)
    }

    private func assertSamplesEqual(
        _ expected: [Int],
        actual: [Int],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    private func assertRGBApproximatelyEqual(
        _ expected: [Int],
        actual: [CGFloat],
        tolerance: CGFloat,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.count, 4, file: file, line: line)
        guard actual.count == 4 else { return }
        for index in 0..<4 {
            XCTAssertEqual(actual[index], CGFloat(expected[index]) / 255, accuracy: tolerance, file: file, line: line)
        }
    }

    private func setColor(
        _ bitmap: NSBitmapImageRep,
        x: Int,
        y: Int,
        color: (Int, Int, Int, Int)
    ) {
        bitmap.setColor(
            NSColor(
                deviceRed: CGFloat(color.0) / 255,
                green: CGFloat(color.1) / 255,
                blue: CGFloat(color.2) / 255,
                alpha: CGFloat(color.3) / 255
            ),
            atX: x,
            y: y
        )
    }
}
