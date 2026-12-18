import AppKit
import XCTest
@testable import ImageEditor

/// Tests clipboard pixel extraction, cut, and floating paste editing.
final class ClipboardEditingTests: XCTestCase {

    /// A concave lasso can select two separate spans on the same pixel row.
    func testLassoCopyCutAndHistoryPreserveUnselectedPixels() throws {
        let image = try makeEditableImage(width: 10, height: 8)
        for y in 0..<8 {
            for x in 0..<10 { setPixel(image.bitmap, x: x, y: y, color: (120, 60, 30, 255)) }
        }
        let original = samples(image.bitmap)
        let shape: SelectionShape = .lasso([
            CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1),
            CGPoint(x: 0.67, y: 1), CGPoint(x: 0.67, y: 0.33),
            CGPoint(x: 0.33, y: 0.33), CGPoint(x: 0.33, y: 1), CGPoint(x: 0, y: 1)
        ])
        let selection = Selection(x: 1, y: 1, geometry: try XCTUnwrap(SelectionGeometry(width: 6, height: 6)), shape: shape)
        XCTAssertTrue(selection.contains(imagePoint: CGPoint(x: 1.5, y: 5.5)))
        XCTAssertFalse(selection.contains(imagePoint: CGPoint(x: 3.5, y: 5.5)))
        XCTAssertTrue(selection.contains(imagePoint: CGPoint(x: 6.5, y: 5.5)))
        let copy = try XCTUnwrap(image.copyPixels(in: selection))
        XCTAssertEqual(try pixelSamples(copy, x: 0, y: 4)[3], 255)
        XCTAssertEqual(try pixelSamples(copy, x: 2, y: 4)[3], 0)
        XCTAssertEqual(try pixelSamples(copy, x: 5, y: 4)[3], 255)
        _ = try XCTUnwrap(image.cutPixels(in: selection))
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1, y: 5)[3], 0)
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 3, y: 5)[3], 255)
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 6, y: 5)[3], 0)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(samples(image.bitmap), original)
        XCTAssertEqual(image.selectionAfterHistoryAction?.shape, shape)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 3, y: 5)[3], 255)
    }

    /// Moving and deleting a freehand selection preserve pixels in its concave gaps.
    func testLassoDeleteMoveAndUndoPreserveGaps() throws {
        let image = try makeEditableImage(width: 12, height: 8)
        for y in 0..<8 {
            for x in 0..<12 { setPixel(image.bitmap, x: x, y: y, color: (100 + x, 60 + y, 30, 255)) }
        }
        let original = samples(image.bitmap)
        let shape: SelectionShape = .lasso([
            CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1),
            CGPoint(x: 0.67, y: 1), CGPoint(x: 0.67, y: 0.33),
            CGPoint(x: 0.33, y: 0.33), CGPoint(x: 0.33, y: 1), CGPoint(x: 0, y: 1)
        ])
        let selection = Selection(x: 1, y: 1, geometry: try XCTUnwrap(SelectionGeometry(width: 6, height: 6)), shape: shape)
        XCTAssertTrue(image.deletePixels(in: selection))
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 3, y: 5), original[5 * 12 + 3])
        XCTAssertTrue(image.undoPixelMove())
        let move = try XCTUnwrap(image.beginPixelMove(in: selection))
        move.setOffset(byX: 3, byY: 0)
        image.setFloatingPixelMove(move)
        XCTAssertTrue(image.commitFloatingPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 3, y: 5), original[5 * 12 + 3])
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 4, y: 5), original[5 * 12 + 1])
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(samples(image.bitmap), original)
        XCTAssertEqual(image.selectionAfterHistoryAction?.shape, shape)
        XCTAssertTrue(image.redoPixelMove())
    }

    /// Ellipse masks use pixel centers and preserve pixels outside the oval on cut and Undo.
    func testEllipseCopyCutAndUndoRespectPixelCenters() throws {
        let image = try makeEditableImage(width: 8, height: 6)
        for y in 0..<6 {
            for x in 0..<8 { setPixel(image.bitmap, x: x, y: y, color: (120, 60, 30, 255)) }
        }
        let original = samples(image.bitmap)
        let oval = Selection(x: 1, y: 1, geometry: try XCTUnwrap(SelectionGeometry(width: 4, height: 4)), shape: .ellipse)
        XCTAssertFalse(oval.contains(imagePoint: CGPoint(x: 1.5, y: 1.5)))
        XCTAssertTrue(oval.contains(imagePoint: CGPoint(x: 2.5, y: 1.5)))
        let copied = try XCTUnwrap(image.copyPixels(in: oval))
        XCTAssertEqual(try pixelSamples(copied, x: 0, y: 0)[3], 0)
        XCTAssertEqual(try pixelSamples(copied, x: 1, y: 0)[3], 255)
        _ = try XCTUnwrap(image.cutPixels(in: oval))
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1, y: 1)[3], 255)
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 2, y: 1)[3], 0)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(samples(image.bitmap), original)
        XCTAssertEqual(image.selectionAfterHistoryAction?.shape, .ellipse)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1, y: 1)[3], 255)
    }

    /// Delete and move leave the bounding rectangle's unselected corners intact.
    func testEllipseDeleteAndMovePreserveOutsidePixels() throws {
        let image = try makeEditableImage(width: 10, height: 6)
        for y in 0..<6 {
            for x in 0..<10 { setPixel(image.bitmap, x: x, y: y, color: (100 + x, 60 + y, 30, 255)) }
        }
        let original = samples(image.bitmap)
        let oval = Selection(x: 1, y: 1, geometry: try XCTUnwrap(SelectionGeometry(width: 4, height: 4)), shape: .ellipse)
        XCTAssertTrue(image.deletePixels(in: oval))
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1, y: 1)[3], 255)
        XCTAssertTrue(image.undoPixelMove())
        let move = try XCTUnwrap(image.beginPixelMove(in: oval))
        move.setOffset(byX: 2, byY: 0)
        image.setFloatingPixelMove(move)
        XCTAssertTrue(image.commitFloatingPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1, y: 1)[3], 255)
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 2, y: 1)[3], 0)
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 6, y: 1), original[1 * 10 + 6])
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(samples(image.bitmap), original)
        XCTAssertEqual(image.selectionAfterHistoryAction?.shape, .ellipse)
        XCTAssertTrue(image.redoPixelMove())
    }

    /// Cropping an ellipse retains its bounds and clears the corners on every layer.
    func testEllipseCropMasksCornersAndRestoresLayersWithHistory() throws {
        let image = try makeEditableImage(width: 6, height: 6)
        for y in 0..<6 {
            for x in 0..<6 { setPixel(image.bitmap, x: x, y: y, color: (120, 60, 30, 255)) }
        }
        let overlay = image.addLayer(name: "Overlay")
        setPixel(overlay.bitmap, x: 1, y: 1, color: (10, 80, 200, 255))
        setPixel(overlay.bitmap, x: 2, y: 1, color: (10, 80, 200, 255))
        let original = image.layers.map { samples($0.bitmap) }
        let oval = Selection(x: 1, y: 1, geometry: try XCTUnwrap(SelectionGeometry(width: 4, height: 4)), shape: .ellipse)
        XCTAssertTrue(image.crop(to: oval))
        XCTAssertEqual(image.pixelSize, CGSize(width: 4, height: 4))
        for layer in image.layers { XCTAssertEqual(try pixelSamples(layer.bitmap, x: 0, y: 0)[3], 0) }
        XCTAssertEqual(try pixelSamples(overlay.bitmap, x: 1, y: 0)[3], 255)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(image.layers.map { samples($0.bitmap) }, original)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(try pixelSamples(overlay.bitmap, x: 0, y: 0)[3], 0)
    }

    /// Deleting clears only the selected active-layer pixels and participates in history.
    func testDeletePixelsPreservesOtherPixelsAndLayersAndSupportsHistory() throws {
        let image = try makeEditableImage(width: 3, height: 1)
        setPixel(image.bitmap, x: 0, color: (30, 60, 90, 255))
        setPixel(image.bitmap, x: 1, color: (200, 40, 80, 128))
        let original = samples(image.bitmap)
        let overlay = image.addLayer(name: "Overlay")
        setPixel(overlay.bitmap, x: 1, color: (10, 180, 40, 255))
        let overlayBefore = samples(overlay.bitmap)
        XCTAssertTrue(image.setActiveLayer(id: image.layers[0].id))

        XCTAssertTrue(image.deletePixels(in: try selection(x: 1, width: 1)))
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1)[3], 0)
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 0), original[0])
        XCTAssertEqual(samples(overlay.bitmap), overlayBefore)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(samples(image.bitmap), original)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1)[3], 0)
    }

    /// An invalid selection or an active floating paste must leave the document untouched.
    func testDeletePixelsRejectsInvalidSelectionAndFloatingPaste() throws {
        let image = try makeEditableImage(width: 3, height: 1)
        setPixel(image.bitmap, x: 1, color: (200, 40, 80, 255))
        let before = samples(image.bitmap)
        XCTAssertFalse(image.deletePixels(in: try selection(x: 3, width: 1)))
        let source = try makeBitmap(width: 1, height: 1, colors: [(10, 20, 30, 255)])
        let paste = try XCTUnwrap(image.beginPixelPaste(source))
        image.setFloatingPixelPaste(paste)
        XCTAssertFalse(image.deletePixels(in: try selection(x: 1, width: 1)))
        XCTAssertTrue(image.floatingPixelPaste === paste)
        XCTAssertEqual(samples(image.bitmap), before)
    }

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

    func testKeepCanvasCentersWiderOrTallerPasteAndSlidesToBothEdges() throws {
        let image = try makeEditableImage(width: 4, height: 4)
        for (width, height, centerX, centerY) in [(8, 2, -2, 1), (2, 8, 1, -2)] {
            let source = try makeSolidBitmap(width: width, height: height, color: (10, 40, 90, 255))
            let paste = try XCTUnwrap(image.beginPixelPaste(source))
            XCTAssertEqual(paste.destinationRectangle, PixelRectangle(x: centerX, y: centerY, width: width, height: height))
            paste.setOffset(byX: -99, byY: -99)
            XCTAssertEqual(paste.destinationRectangle.x, width == 8 ? -4 : 0)
            XCTAssertEqual(paste.destinationRectangle.y, height == 8 ? -4 : 0)
            paste.setOffset(byX: 99, byY: 99)
            XCTAssertEqual(paste.destinationRectangle.x, width == 8 ? 0 : 2)
            XCTAssertEqual(paste.destinationRectangle.y, height == 8 ? 0 : 2)
        }
        XCTAssertEqual(image.pixelSize, CGSize(width: 4, height: 4))
        XCTAssertFalse(image.hasUnsavedChanges)
        XCTAssertFalse(image.canUndoPixelMove)
    }

    /// Each pasted row and column has its own color so wrong clipping offsets are observable.
    func testKeepCanvasExportsAndCommitsVisibleSourceRowsUnderUpperLayer() throws {
        let image = try makeEditableImage(width: 2, height: 3)
        let base = try XCTUnwrap(image.layers.first)
        setPixel(base.bitmap, x: 0, color: (10, 200, 10, 255))
        let upper = image.addLayer(name: "Foreground")
        setPixel(upper.bitmap, x: 1, color: (10, 10, 200, 255))
        XCTAssertTrue(image.setActiveLayer(id: base.id))
        let original = samples(base.bitmap)
        let source = try makeBitmap(width: 4, height: 5, colors: (0..<20).map { ($0 * 10, 30, 40, 255) })
        setPixel(source, x: 0, y: 2, color: (0, 0, 0, 0))

        let paste = try XCTUnwrap(image.beginPixelPaste(source))
        image.setFloatingPixelPaste(paste)
        XCTAssertEqual(paste.destinationRectangle, PixelRectangle(x: -1, y: -1, width: 4, height: 5))
        let centered = try XCTUnwrap(image.bitmapCopyForExport())
        assertSamplesEqual((130, 30, 40, 255), actual: try pixelSamples(centered, x: 0, y: 2))
        paste.setOffset(byX: 1, byY: -1)
        let preview = try XCTUnwrap(image.bitmapCopyForExport())
        XCTAssertEqual(preview.pixelsWide, 2)
        XCTAssertEqual(preview.pixelsHigh, 3)
        assertSamplesEqual((10, 200, 10, 255), actual: try pixelSamples(preview, x: 0))
        assertSamplesEqual((10, 10, 200, 255), actual: try pixelSamples(preview, x: 1))
        assertSamplesEqual((170, 30, 40, 255), actual: try pixelSamples(preview, x: 1, y: 2))
        XCTAssertEqual(samples(base.bitmap), original)

        XCTAssertTrue(image.commitFloatingPixelPaste())
        assertSamplesEqual((90, 30, 40, 255), actual: try pixelSamples(base.bitmap, x: 1))
        XCTAssertEqual(samples(try XCTUnwrap(image.bitmapCopyForExport())), samples(preview))
        let committed = samples(base.bitmap)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(samples(base.bitmap), original)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(samples(base.bitmap), committed)
    }

    /// Compare a clipped resize to the same transform performed entirely in view.
    func testResizedOversizedPasteExportsTheVisiblePartOfTheFullTransform() throws {
        let source = try makeBitmap(width: 6, height: 4, colors: (0..<24).map { ($0 * 10, 50, 20, 255) })
        let reference = try makeEditableImage(width: 6, height: 4)
        let image = try makeEditableImage(width: 2, height: 2)
        for canvas in [reference, image] {
            let paste = try XCTUnwrap(canvas.beginPixelPaste(source))
            paste.resize(from: paste.initialRectangle, corner: .bottomRight,
                         delta: PixelOffset(x: -2, y: -2), maintainAspectRatio: false)
            canvas.setFloatingPixelPaste(paste)
        }
        let transform = try XCTUnwrap(reference.bitmapCopyForExport())
        let visible = try XCTUnwrap(image.bitmapCopyForExport())
        for x in 0..<2 {
            XCTAssertEqual(try pixelSamples(visible, x: x), try pixelSamples(transform, x: x + 2, y: 1))
            XCTAssertEqual(try pixelSamples(visible, x: x, y: 1)[3], 0)
        }
        XCTAssertTrue(image.commitFloatingPixelPaste())
        XCTAssertEqual(samples(image.bitmap), samples(visible))
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertTrue(samples(image.bitmap).allSatisfy { $0[3] == 0 })
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(samples(image.bitmap), samples(visible))
    }

    func testExpandCanvasPreservesEveryLayerAndUndoesAfterFloatingPasteIsCanceled() throws {
        let image = try makeEditableImage(width: 2, height: 3)
        let base = try XCTUnwrap(image.layers.first)
        setPixel(base.bitmap, x: 0, y: 0, color: (180, 25, 55, 255))
        let upper = image.addLayer(name: "Hidden overlay")
        setPixel(upper.bitmap, x: 1, y: 2, color: (10, 30, 80, 128))
        XCTAssertTrue(image.setLayerVisibility(id: upper.id, isVisible: false))
        XCTAssertTrue(image.setActiveLayer(id: base.id))
        image.markSaved()
        let baseBefore = samples(base.bitmap)
        let upperBefore = samples(upper.bitmap)
        let source = try makeSolidBitmap(width: 6, height: 1, color: (5, 90, 15, 255))
        let paste = try XCTUnwrap(image.beginPixelPaste(source, expandingCanvas: true))
        image.setFloatingPixelPaste(paste)

        XCTAssertEqual(paste.destinationRectangle, PixelRectangle(x: 0, y: 1, width: 6, height: 1))
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertNil(image.floatingPixelPaste)
        XCTAssertEqual(image.pixelSize, CGSize(width: 6, height: 3))
        XCTAssertTrue(image.hasUnsavedChanges)

        func assertExpandedLayerPixels() throws {
            XCTAssertEqual(image.layers.map(\.id), [base.id, upper.id])
            XCTAssertEqual(image.activeLayerID, base.id)
            XCTAssertFalse(upper.isVisible)
            for (layer, original) in [(base, baseBefore), (upper, upperBefore)] {
                let expanded = layer.bitmap
                guard expanded.pixelsWide == 6, expanded.pixelsHigh == 3 else {
                    XCTFail("Every layer must expand to 6 × 3")
                    return
                }
                for y in 0..<3 {
                    for x in 0..<6 {
                        let pixel = try pixelSamples(expanded, x: x, y: y)
                        if (2..<4).contains(x) {
                            XCTAssertEqual(pixel, original[y * 2 + x - 2])
                        } else if layer === base {
                            XCTAssertEqual(pixel[3], 0,
                                           "Newly expanded base-layer pixels should remain transparent")
                        } else {
                            XCTAssertEqual(pixel[3], 0,
                                           "New padding on upper layers should remain transparent")
                        }
                    }
                }
            }
        }

        try assertExpandedLayerPixels()
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(image.pixelSize, CGSize(width: 2, height: 3))
        XCTAssertEqual(samples(base.bitmap), baseBefore)
        XCTAssertEqual(samples(upper.bitmap), upperBefore)
        XCTAssertFalse(image.hasUnsavedChanges)
        XCTAssertTrue(image.redoPixelMove())
        try assertExpandedLayerPixels()
    }

    /// Canvas expansion leaves uncovered padding transparent while the floating paste remains above it.
    func testExpandedCanvasKeepsPaddingTransparentBehindFloatingPaste() throws {
        let image = try makeEditableImage(width: 2, height: 3)
        let base = try XCTUnwrap(image.layers.first)
        setPixel(base.bitmap, x: 0, y: 0, color: (180, 25, 55, 255))
        let upper = image.addLayer(name: "Overlay")
        setPixel(upper.bitmap, x: 1, y: 2, color: (10, 30, 80, 255))
        XCTAssertTrue(image.setActiveLayer(id: base.id))

        let source = try makeSolidBitmap(width: 6, height: 1, color: (5, 90, 15, 255))
        let paste = try XCTUnwrap(image.beginPixelPaste(source, expandingCanvas: true))
        image.setFloatingPixelPaste(paste)

        XCTAssertEqual(paste.destinationRectangle, PixelRectangle(x: 0, y: 1, width: 6, height: 1))
        XCTAssertEqual(try pixelSamples(base.bitmap, x: 2, y: 0), [180, 25, 55, 255])
        XCTAssertEqual(try pixelSamples(base.bitmap, x: 0, y: 0)[3], 0)
        XCTAssertEqual(try pixelSamples(upper.bitmap, x: 3, y: 2), [10, 30, 80, 255],
                       "Every layer should use the same centering offset")
        XCTAssertEqual(try pixelSamples(upper.bitmap, x: 3, y: 0)[3], 0,
                       "Upper layers should keep transparent padding")

        let preview = try XCTUnwrap(image.compositedBitmap(forPixelPastePreview: paste))
        XCTAssertEqual(try pixelSamples(preview, x: 0, y: 0)[3], 0,
                       "Uncovered expanded space should stay transparent before the paste is committed")
        XCTAssertEqual(try pixelSamples(preview, x: 3, y: 1), [5, 90, 15, 255],
                       "The floating paste should render over the transparent expanded area")
        XCTAssertEqual(try pixelSamples(preview, x: 3, y: 2), [10, 30, 80, 255],
                       "Existing upper-layer pixels should share the base-layer centering offset")
    }

    /// Resizing centers every layer and leaves the new area transparent through history.
    func testResizeCanvasExpandsAllLayersAndRestoresDimensionsWithHistory() throws {
        let image = try makeEditableImage(width: 2, height: 2)
        let base = try XCTUnwrap(image.layers.first)
        setPixel(base.bitmap, x: 0, y: 0, color: (210, 30, 40, 255))
        let overlay = image.addLayer(name: "Overlay")
        setPixel(overlay.bitmap, x: 1, y: 1, color: (30, 50, 220, 128))
        let baseBefore = samples(base.bitmap)
        let overlayBefore = samples(overlay.bitmap)

        XCTAssertTrue(image.resizeCanvas(width: 5, height: 4))
        XCTAssertEqual(image.pixelSize, CGSize(width: 5, height: 4))
        XCTAssertEqual(try pixelSamples(base.bitmap, x: 1, y: 1), [210, 30, 40, 255])
        XCTAssertEqual(try pixelSamples(overlay.bitmap, x: 2, y: 2), [30, 50, 220, 128])
        for layer in image.layers {
            XCTAssertEqual(try pixelSamples(layer.bitmap, x: 0, y: 0)[3], 0)
            XCTAssertEqual(try pixelSamples(layer.bitmap, x: 4, y: 3)[3], 0)
        }
        let expanded = image.layers.map { samples($0.bitmap) }

        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(image.pixelSize, CGSize(width: 2, height: 2))
        XCTAssertEqual(samples(base.bitmap), baseBefore)
        XCTAssertEqual(samples(overlay.bitmap), overlayBefore)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(image.pixelSize, CGSize(width: 5, height: 4))
        XCTAssertEqual(image.layers.map { samples($0.bitmap) }, expanded)
    }

    /// Shrinking one axis and growing the other remains a single reversible edit.
    func testResizeCanvasCentersMixedDimensionsAndRestoresDiscardedPixels() throws {
        let image = try makeEditableImage(width: 5, height: 4)
        let base = try XCTUnwrap(image.layers.first)
        setPixel(base.bitmap, x: 0, y: 0, color: (200, 20, 30, 255))
        setPixel(base.bitmap, x: 1, y: 0, color: (10, 190, 30, 255))
        setPixel(base.bitmap, x: 3, y: 3, color: (20, 30, 210, 255))
        let overlay = image.addLayer(name: "Overlay")
        setPixel(overlay.bitmap, x: 4, y: 2, color: (80, 90, 100, 255))
        setPixel(overlay.bitmap, x: 2, y: 1, color: (90, 80, 70, 128))
        let original = image.layers.map { samples($0.bitmap) }

        XCTAssertTrue(image.resizeCanvas(width: 3, height: 7))
        XCTAssertEqual(image.pixelSize, CGSize(width: 3, height: 7))
        XCTAssertEqual(try pixelSamples(base.bitmap, x: 0, y: 1), [10, 190, 30, 255])
        XCTAssertEqual(try pixelSamples(base.bitmap, x: 2, y: 4), [20, 30, 210, 255])
        XCTAssertEqual(try pixelSamples(overlay.bitmap, x: 1, y: 2), [90, 80, 70, 128])
        XCTAssertEqual(try pixelSamples(base.bitmap, x: 0, y: 0)[3], 0)
        let resized = image.layers.map { samples($0.bitmap) }

        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(image.pixelSize, CGSize(width: 5, height: 4))
        XCTAssertEqual(image.layers.map { samples($0.bitmap) }, original)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(image.layers.map { samples($0.bitmap) }, resized)
    }

    /// Invalid and unchanged dimensions leave pixels and history untouched.
    func testResizeCanvasRejectsInvalidDimensionsAndLeavesNoOpUnrecorded() throws {
        let image = try makeEditableImage(width: 2, height: 2)
        let original = samples(image.bitmap)
        let revision = image.revision
        for (width, height) in [(0, 2), (2, -1), (Int.max, Int.max), (ImageDocument.maximumBlankPixels + 1, 1)] {
            XCTAssertFalse(image.resizeCanvas(width: width, height: height))
        }
        _ = image.resizeCanvas(width: 2, height: 2)
        XCTAssertEqual(image.revision, revision)
        XCTAssertEqual(samples(image.bitmap), original)
        XCTAssertFalse(image.canUndoPixelMove)
    }

    /// A layer created after resizing remains compatible with earlier canvas history.
    func testResizeCanvasHistorySupportsLayersAddedLater() throws {
        let image = try makeEditableImage(width: 2, height: 2)
        setPixel(image.bitmap, x: 0, y: 0, color: (210, 30, 40, 255))
        XCTAssertTrue(image.resizeCanvas(width: 5, height: 4))
        let added = image.addLayer(name: "Later")

        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(image.layers.count, 1)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(image.pixelSize, CGSize(width: 2, height: 2))
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(image.pixelSize, CGSize(width: 5, height: 4))
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertTrue(image.layers.last === added)
        XCTAssertEqual(added.bitmap.pixelsWide, 5)
        XCTAssertEqual(added.bitmap.pixelsHigh, 4)
        XCTAssertEqual(try pixelSamples(image.layers[0].bitmap, x: 1, y: 1), [210, 30, 40, 255])
    }

    /// Shrinking retains the discarded edges for Undo within a budget smaller than the original bitmap.
    func testResizeCanvasUndoRestoresAllEdgesWithinSmallHistoryBudget() throws {
        let colors = (0..<1024).map { index in
            (index % 32 * 7, index / 32 * 7, (index % 32 + index / 32) * 4, 255)
        }
        let bitmap = try makeBitmap(width: 32, height: 32, colors: colors)
        let source = NSImage(size: bitmap.size)
        source.addRepresentation(bitmap)
        let image = try XCTUnwrap(EditableImage(
            document: ImageDocument(image: source, sourceURL: nil),
            undoMemoryLimitInBytes: 3000
        ))
        let original = samples(image.bitmap)
        XCTAssertGreaterThan(image.bitmap.bytesPerPlane, 3000)

        XCTAssertTrue(image.resizeCanvas(width: 30, height: 30))
        let resized = samples(image.bitmap)
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 0, y: 0), original[33])
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 29, y: 29), original[990])
        XCTAssertLessThanOrEqual(image.retainedUndoMemoryInBytes, 3000)
        XCTAssertTrue(image.undoPixelMove(), "Discarded edges should fit the history budget")
        XCTAssertEqual(samples(image.bitmap), original)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(samples(image.bitmap), resized)
    }

    /// Expansion preserves old pixels exactly and initializes every new base pixel as clear.
    func testCanvasExpansionAddsTransparentPixelsWithoutChangingExistingPixels() throws {
        let image = try makeEditableImage(width: 2, height: 2)
        setPixel(image.bitmap, x: 1, y: 0, color: (180, 25, 55, 255))
        let original = samples(image.bitmap)
        let source = try makeSolidBitmap(width: 4, height: 4, color: (5, 90, 15, 255))

        _ = try XCTUnwrap(image.beginPixelPaste(source, expandingCanvas: true))

        XCTAssertEqual(image.pixelSize, CGSize(width: 4, height: 4))
        for y in 0..<2 {
            for x in 0..<2 {
                XCTAssertEqual(try pixelSamples(image.bitmap, x: x + 1, y: y + 1), original[y * 2 + x],
                               "Expansion must preserve original pixel \(x),\(y)")
            }
        }
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 3, y: 3)[3], 0,
                       "Newly expanded base pixels should be transparent")
    }

    func testExpandHeightCentersPasteAndKeepsCommittedPasteSeparateInHistory() throws {
        let image = try makeEditableImage(width: 4, height: 2)
        setPixel(image.bitmap, x: 3, y: 0, color: (200, 60, 10, 255))
        let source = try makeSolidBitmap(width: 2, height: 6, color: (4, 125, 15, 255))
        let paste = try XCTUnwrap(image.beginPixelPaste(source, expandingCanvas: true))
        image.setFloatingPixelPaste(paste)
        XCTAssertEqual(paste.destinationRectangle, PixelRectangle(x: 1, y: 0, width: 2, height: 6))
        XCTAssertTrue(image.commitFloatingPixelPaste())
        let committed = samples(image.bitmap)
        assertSamplesEqual((4, 125, 15, 255), actual: try pixelSamples(image.bitmap, x: 1, y: 5))

        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(image.pixelSize, CGSize(width: 4, height: 6))
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1, y: 5)[3], 0,
                       "Undoing the paste should reveal the transparent expanded area")
        assertSamplesEqual((200, 60, 10, 255), actual: try pixelSamples(image.bitmap, x: 3, y: 2))
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(image.pixelSize, CGSize(width: 4, height: 2))
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(samples(image.bitmap), committed)
    }

    /// Existing layer content stays centered through expansion, paste undo, and expansion redo.
    func testExpansionCentersExistingPixelsAcrossLayersAndHistory() throws {
        let image = try makeEditableImage(width: 2, height: 2)
        let base = try XCTUnwrap(image.layers.first)
        setPixel(base.bitmap, x: 0, y: 0, color: (210, 30, 40, 255))
        setPixel(base.bitmap, x: 1, y: 1, color: (30, 210, 40, 255))
        let upper = image.addLayer(name: "Overlay")
        setPixel(upper.bitmap, x: 0, y: 1, color: (40, 50, 220, 255))
        XCTAssertTrue(image.setActiveLayer(id: base.id))
        let baseBefore = samples(base.bitmap)
        let upperBefore = samples(upper.bitmap)
        let source = try makeSolidBitmap(width: 5, height: 5, color: (200, 120, 15, 255))

        let paste = try XCTUnwrap(image.beginPixelPaste(source, expandingCanvas: true))
        XCTAssertEqual(image.pixelSize, CGSize(width: 5, height: 5))
        XCTAssertEqual(try pixelSamples(base.bitmap, x: 1, y: 1), [210, 30, 40, 255])
        XCTAssertEqual(try pixelSamples(base.bitmap, x: 2, y: 2), [30, 210, 40, 255])
        XCTAssertEqual(try pixelSamples(upper.bitmap, x: 1, y: 2), [40, 50, 220, 255])
        XCTAssertEqual(try pixelSamples(base.bitmap, x: 0, y: 0)[3], 0,
                       "An odd expansion leaves the extra pixel on the right and bottom")
        XCTAssertEqual(paste.destinationRectangle, PixelRectangle(x: 0, y: 0, width: 5, height: 5))
        image.setFloatingPixelPaste(paste)
        XCTAssertTrue(image.commitFloatingPixelPaste())

        XCTAssertTrue(image.undoPixelMove(), "Undo paste should reveal the centered original content")
        XCTAssertEqual(try pixelSamples(base.bitmap, x: 1, y: 1), [210, 30, 40, 255])
        XCTAssertEqual(try pixelSamples(base.bitmap, x: 2, y: 2), [30, 210, 40, 255])
        XCTAssertEqual(try pixelSamples(upper.bitmap, x: 1, y: 2), [40, 50, 220, 255])

        XCTAssertTrue(image.undoPixelMove(), "The next Undo should restore the original canvas")
        XCTAssertEqual(image.pixelSize, CGSize(width: 2, height: 2))
        XCTAssertEqual(samples(base.bitmap), baseBefore)
        XCTAssertEqual(samples(upper.bitmap), upperBefore)
        XCTAssertTrue(image.redoPixelMove(), "Redo expansion should use the same center offset")
        XCTAssertEqual(try pixelSamples(base.bitmap, x: 1, y: 1), [210, 30, 40, 255])
        XCTAssertEqual(try pixelSamples(upper.bitmap, x: 1, y: 2), [40, 50, 220, 255])
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(try pixelSamples(base.bitmap, x: 2, y: 2), [200, 120, 15, 255])
    }

    /// Adding a layer commits the floating paste; Undo removes the layer before earlier edits.
    func testExpandedPasteCanBeUndoneAfterAddingAnotherLayer() throws {
        let image = try makeEditableImage(width: 4, height: 3)
        let background = image.activeLayerID
        let screenshot = try makeSolidBitmap(width: 8, height: 6, color: (30, 70, 180, 255))
        image.setFloatingPixelPaste(try XCTUnwrap(image.beginPixelPaste(screenshot, expandingCanvas: true)))
        XCTAssertEqual(image.pixelSize, CGSize(width: 8, height: 6))

        let newLayer = image.addLayer(name: "Overlay")
        XCTAssertEqual(image.activeLayerID, newLayer.id)
        XCTAssertNotEqual(newLayer.id, background)
        XCTAssertNil(image.floatingPixelPaste)
        XCTAssertTrue(image.canUndoPixelMove, "Adding a layer must leave Undo enabled")
        XCTAssertTrue(image.undoPixelMove(), "The first Undo should remove the newly added layer")
        XCTAssertEqual(image.layers.count, 1)
        XCTAssertEqual(image.activeLayerID, background)
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 4, y: 3)[3], 255)
        XCTAssertTrue(image.undoPixelMove(), "The next Undo should remove the committed paste")
        XCTAssertEqual(image.pixelSize, CGSize(width: 8, height: 6))
        XCTAssertEqual(try pixelSamples(image.layers[0].bitmap, x: 4, y: 3)[3], 0)
        XCTAssertTrue(image.canUndoPixelMove)
        XCTAssertTrue(image.undoPixelMove(), "The next Undo should restore the original canvas dimensions")
        XCTAssertEqual(image.pixelSize, CGSize(width: 4, height: 3))
        XCTAssertEqual(image.layers.count, 1)
        XCTAssertTrue(image.redoPixelMove(), "Redo should expand the canvas first")
        XCTAssertEqual(image.pixelSize, CGSize(width: 8, height: 6))
        XCTAssertTrue(image.redoPixelMove(), "Redo should restore the pasted pixels")
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 4, y: 3)[3], 255)
        XCTAssertTrue(image.redoPixelMove(), "Redo should restore the added layer last")
        XCTAssertEqual(image.layers.count, 2)
        XCTAssertEqual(image.activeLayerID, newLayer.id)
    }

    /// A screenshot-sized paste should keep its edits undoable when layer creation divides the history budget.
    func testScreenshotSizedExpandedPasteRetainsUndoAfterAddingLayer() throws {
        let image = try makeEditableImage(width: 800, height: 600)
        let screenshot = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 3000, pixelsHigh: 2000,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        screenshot.size = NSSize(width: 1500, height: 1000)
        let bytes = try XCTUnwrap(screenshot.bitmapData)
        for x in 0..<3000 {
            let channel = x * 4
            bytes[channel] = x < 1500 ? 230 : 20
            bytes[channel + 1] = 30
            bytes[channel + 2] = x < 1500 ? 20 : 230
            bytes[channel + 3] = 255
        }
        for y in 1..<2000 {
            (bytes + y * screenshot.bytesPerRow).update(from: bytes, count: screenshot.bytesPerRow)
        }

        image.setFloatingPixelPaste(try XCTUnwrap(image.beginPixelPaste(screenshot, expandingCanvas: true)))
        XCTAssertEqual(image.pixelSize, CGSize(width: 3000, height: 2000))
        image.addLayer(name: "Overlay")
        XCTAssertTrue(image.canUndoPixelMove, "Adding a layer should retain Undo for the committed screenshot")
        XCTAssertLessThanOrEqual(image.retainedUndoMemoryInBytes, 64 * 1024 * 1024)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(image.layers.count, 1)
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1500, y: 1000)[3], 255)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(try pixelSamples(image.layers[0].bitmap, x: 1500, y: 1000)[3], 0)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(image.pixelSize, CGSize(width: 800, height: 600))
    }

    /// Selecting an existing layer commits the paste without hiding the previous layer's history.
    func testExpandedPasteCanBeUndoneAfterSwitchingToExistingLayer() throws {
        let image = try makeEditableImage(width: 800, height: 600)
        let backgroundID = image.activeLayerID
        let overlay = image.addLayer(name: "Overlay")
        XCTAssertTrue(image.setActiveLayer(id: backgroundID))
        let screenshot = try makeSolidBitmap(width: 1200, height: 900, color: (35, 80, 210, 255))
        image.setFloatingPixelPaste(try XCTUnwrap(image.beginPixelPaste(screenshot, expandingCanvas: true)))

        XCTAssertTrue(image.setActiveLayer(id: overlay.id))
        XCTAssertEqual(image.pixelSize, CGSize(width: 1200, height: 900))
        XCTAssertTrue(image.canUndoPixelMove, "Switching layers must retain Undo for the committed paste")
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(try pixelSamples(image.layers[0].bitmap, x: 1000, y: 700)[3], 0)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(image.pixelSize, CGSize(width: 800, height: 600))
        XCTAssertEqual(image.layers.count, 2)
    }

    /// Separate large pastes should retain the newest edit and earlier canvas history within the document budget.
    func testLargePastesOnTwoLayersUndoInEditOrder() throws {
        let image = try makeEditableImage(width: 800, height: 600)
        let screenshot = try makeScreenshotLikeBitmap(width: 3000, height: 2000)
        image.setFloatingPixelPaste(try XCTUnwrap(image.beginPixelPaste(screenshot, expandingCanvas: true)))
        image.addLayer(name: "Layer 2")
        let second = try makeSolidBitmap(width: 1300, height: 1000, color: (15, 160, 50, 255))
        image.setFloatingPixelPaste(try XCTUnwrap(image.beginPixelPaste(second)))
        XCTAssertTrue(image.commitFloatingPixelPaste())

        XCTAssertLessThanOrEqual(image.retainedUndoMemoryInBytes, 64 * 1024 * 1024)
        XCTAssertTrue(image.canUndoPixelMove, "The latest large paste should remain undoable")
        XCTAssertTrue(image.undoPixelMove(), "Undo should remove the Layer 2 paste first")
        XCTAssertEqual(try pixelSamples(image.layers[1].bitmap, x: 1500, y: 1000)[3], 0)
        XCTAssertTrue(image.undoPixelMove(), "The next Undo should remove Layer 2")
        XCTAssertEqual(image.layers.count, 1)
        XCTAssertTrue(image.undoPixelMove(), "The background paste should still be undoable")
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1500, y: 1000)[3], 0)
        XCTAssertTrue(image.undoPixelMove(), "The expansion should still be undoable")
        XCTAssertEqual(image.pixelSize, CGSize(width: 800, height: 600))
    }

    /// Undo follows the latest edited layer, including each layer insertion in the chronology.
    func testPastesAcrossThreeLayersUndoInChronologicalOrder() throws {
        let image = try makeEditableImage(width: 4, height: 3)
        let base = try makeSolidBitmap(width: 8, height: 6, color: (210, 20, 30, 255))
        image.setFloatingPixelPaste(try XCTUnwrap(image.beginPixelPaste(base, expandingCanvas: true)))
        image.addLayer(name: "Layer 2")
        let middle = try makeSolidBitmap(width: 3, height: 2, color: (20, 190, 40, 255))
        image.setFloatingPixelPaste(try XCTUnwrap(image.beginPixelPaste(middle)))
        image.addLayer(name: "Layer 3")
        let top = try makeSolidBitmap(width: 2, height: 2, color: (30, 50, 220, 255))
        image.setFloatingPixelPaste(try XCTUnwrap(image.beginPixelPaste(top)))
        XCTAssertTrue(image.commitFloatingPixelPaste())

        XCTAssertTrue(image.undoPixelMove()) // top paste
        XCTAssertEqual(try pixelSamples(image.layers[2].bitmap, x: 4, y: 3)[3], 0)
        XCTAssertTrue(image.undoPixelMove()) // Layer 3 insertion
        XCTAssertEqual(image.layers.count, 2)
        XCTAssertTrue(image.undoPixelMove()) // middle paste
        XCTAssertEqual(try pixelSamples(image.layers[1].bitmap, x: 4, y: 3)[3], 0)
        XCTAssertTrue(image.undoPixelMove()) // Layer 2 insertion
        XCTAssertEqual(image.layers.count, 1)
        XCTAssertTrue(image.undoPixelMove()) // base paste
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 4, y: 3)[3], 0)
        XCTAssertTrue(image.undoPixelMove()) // expansion
        XCTAssertEqual(image.pixelSize, CGSize(width: 4, height: 3))
    }

    /// A 4K screenshot is larger than a naive two-bitmap Undo record but still needs one Undo step.
    func testFourKScreenshotPasteRemainsUndoableWithinMemoryBudget() throws {
        let image = try makeEditableImage(width: 800, height: 600)
        let screenshot = try makeScreenshotLikeBitmap(width: 4096, height: 2160)
        image.setFloatingPixelPaste(try XCTUnwrap(image.beginPixelPaste(screenshot, expandingCanvas: true)))
        XCTAssertTrue(image.commitFloatingPixelPaste())

        XCTAssertLessThanOrEqual(image.retainedUndoMemoryInBytes, 64 * 1024 * 1024)
        XCTAssertTrue(image.canUndoPixelMove, "A committed 4K paste should be undoable")
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 2048, y: 1080)[3], 0)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(image.pixelSize, CGSize(width: 800, height: 600))
    }

    /// Undo must never shrink an expanded canvas while leaving a committed, unrecorded paste behind.
    func testPasteLargerThanUndoBudgetCannotBeClippedByExpansionUndo() throws {
        let image = try makeEditableImage(width: 800, height: 600)
        // This solid 4100 × 4100 bitmap is cheap to construct, but its RGBA paste snapshot alone
        // exceeds the 64 MiB history budget, even when the prior transparent pixels compress well.
        let screenshot = try makeScreenshotLikeBitmap(width: 4100, height: 4100)
        image.setFloatingPixelPaste(try XCTUnwrap(image.beginPixelPaste(screenshot, expandingCanvas: true)))
        XCTAssertEqual(image.pixelSize, CGSize(width: 4100, height: 4100))
        XCTAssertTrue(image.commitFloatingPixelPaste())

        if image.canUndoPixelMove {
            XCTAssertTrue(image.undoPixelMove())
            XCTAssertEqual(image.pixelSize, CGSize(width: 4100, height: 4100),
                           "Undo must remove or reject the over-budget paste before it shrinks the canvas")
            XCTAssertEqual(try pixelSamples(image.bitmap, x: 2050, y: 2050)[3], 0,
                           "The paste pixels must be restored to transparency before expansion can undo")
        } else {
            XCTAssertFalse(image.canUndoPixelMove,
                           "An unrecordable paste must not leave a dependent expansion Undo action")
        }
        XCTAssertLessThanOrEqual(image.retainedUndoMemoryInBytes, 64 * 1024 * 1024)
    }

    /// Each strip is small. Their combined 8193 × 8193 bounding box exceeds the blank-canvas limit.
    func testOversizedExpansionFailurePreservesPixelsSelectionAndRedo() throws {
        let image = try makeEditableImage(width: 8193, height: 1)
        setPixel(image.bitmap, x: 4, color: (65, 30, 240, 255))
        _ = try XCTUnwrap(image.cutPixels(in: selection(x: 4, width: 1)))
        XCTAssertTrue(image.undoPixelMove())
        let before = samples(image.bitmap)
        let selectionVersion = image.selectionRestoreVersion
        let revision = image.revision
        let source = try makeSolidBitmap(width: 1, height: 8193, color: (90, 10, 25, 255))

        XCTAssertNil(image.beginPixelPaste(source, expandingCanvas: true))

        XCTAssertEqual(image.pixelSize, CGSize(width: 8193, height: 1))
        XCTAssertEqual(samples(image.bitmap), before)
        XCTAssertNil(image.floatingPixelPaste)
        XCTAssertEqual(image.selectionRestoreVersion, selectionVersion)
        XCTAssertEqual(image.revision, revision)
        XCTAssertFalse(image.hasUnsavedChanges)
        XCTAssertFalse(image.canUndoPixelMove)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 4)[3], 0)
    }

    func testExistingFloatingEditPreventsAnotherPaste() throws {
        let image = try makeEditableImage(width: 2, height: 2)
        let first = try makeSolidBitmap(width: 1, height: 1, color: (80, 20, 50, 255))
        let floating = try XCTUnwrap(image.beginPixelPaste(first))
        image.setFloatingPixelPaste(floating)
        let larger = try makeSolidBitmap(width: 8, height: 6, color: (10, 20, 30, 255))
        XCTAssertNil(image.beginPixelPaste(larger))
        XCTAssertNil(image.beginPixelPaste(larger, expandingCanvas: true))
        XCTAssertTrue(image.floatingPixelPaste === floating)
        XCTAssertEqual(image.pixelSize, CGSize(width: 2, height: 2))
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

    /// Fills one row and copies it to avoid per-pixel AppKit calls for screenshot-sized fixtures.
    private func makeScreenshotLikeBitmap(width: Int, height: Int) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = NSSize(width: width / 2, height: height / 2)
        let bytes = try XCTUnwrap(bitmap.bitmapData)
        for x in 0..<width {
            let channel = x * 4
            bytes[channel] = x < width / 2 ? 230 : 20
            bytes[channel + 1] = 30
            bytes[channel + 2] = x < width / 2 ? 20 : 230
            bytes[channel + 3] = 255
        }
        for y in 1..<height {
            (bytes + y * bitmap.bytesPerRow).update(from: bytes, count: bitmap.bytesPerRow)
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
