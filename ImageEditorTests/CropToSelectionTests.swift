import AppKit
import XCTest
@testable import ImageEditor

/// Tests crop bounds, pixel content, history restoration, and invalid selections.
final class CropToSelectionTests: XCTestCase {

    /// Verifies cropping to a pixel rectangle replaces the canvas image and can be undone and redone.
    func testCropReplacesImageAndUndoRedoRestorePixelsDimensionsAndSelection() throws {
        let editableImage = try makeEditableImage(width: 4, height: 3)
        let originalPixels = pixelSnapshot(editableImage.bitmap)
        let selection = try makeSelection(x: 1, y: 1, width: 2, height: 2)
        let initialRestoreVersion = editableImage.selectionRestoreVersion

        XCTAssertTrue(editableImage.crop(to: selection))
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 2, height: 2))
        XCTAssertTrue(editableImage.hasUnsavedChanges)
        XCTAssertNil(editableImage.selectionAfterHistoryAction)
        XCTAssertGreaterThan(editableImage.selectionRestoreVersion, initialRestoreVersion)
        XCTAssertTrue(editableImage.canUndoPixelMove)

        let croppedPixels = pixelSnapshot(editableImage.bitmap)
        for y in 0..<2 {
            for x in 0..<2 {
                XCTAssertEqual(croppedPixels[y][x], originalPixels[y + 1][x + 1])
            }
        }

        let restoreVersionBeforeUndo = editableImage.selectionRestoreVersion
        XCTAssertTrue(editableImage.undoPixelMove())
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 4, height: 3))
        XCTAssertEqual(pixelSnapshot(editableImage.bitmap), originalPixels)
        assertOutline(editableImage.selectionAfterHistoryAction, x: 1, y: 1, width: 2, height: 2)
        XCTAssertGreaterThan(editableImage.selectionRestoreVersion, restoreVersionBeforeUndo)

        let restoreVersionBeforeRedo = editableImage.selectionRestoreVersion
        XCTAssertTrue(editableImage.redoPixelMove())
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 2, height: 2))
        XCTAssertEqual(pixelSnapshot(editableImage.bitmap), croppedPixels)
        XCTAssertNil(editableImage.selectionAfterHistoryAction)
        XCTAssertGreaterThan(editableImage.selectionRestoreVersion, restoreVersionBeforeRedo)
    }

    /// Verifies crop commits a floating preview and preserves that move as its own undo action.
    func testCropCommitsFloatingMoveAndUndoRestoresPostMoveState() throws {
        let editableImage = try makeEditableImage(width: 4, height: 3)
        let originalPixels = pixelSnapshot(editableImage.bitmap)
        let moveSelection = try makeSelection(x: 0, y: 0, width: 1, height: 1)
        let session = try XCTUnwrap(editableImage.beginPixelMove(in: moveSelection))
        session.setOffset(byX: 1, byY: 0)
        editableImage.setFloatingPixelMove(session)

        var postMovePixels = originalPixels
        postMovePixels[0][0] = [0, 0, 0, 0]
        postMovePixels[0][1] = originalPixels[0][0]
        let cropSelection = try makeSelection(x: 1, y: 0, width: 2, height: 1)

        XCTAssertTrue(editableImage.crop(to: cropSelection))
        XCTAssertNil(editableImage.floatingPixelMove)
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 2, height: 1))
        XCTAssertEqual(pixelSnapshot(editableImage.bitmap), [[postMovePixels[0][1], postMovePixels[0][2]]])

        XCTAssertTrue(editableImage.undoPixelMove())
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 4, height: 3))
        XCTAssertEqual(pixelSnapshot(editableImage.bitmap), postMovePixels)
        assertOutline(editableImage.selectionAfterHistoryAction, x: 1, y: 0, width: 2, height: 1)
        XCTAssertTrue(editableImage.canUndoPixelMove, "The committed preview move should remain independently undoable")

        XCTAssertTrue(editableImage.undoPixelMove())
        XCTAssertEqual(pixelSnapshot(editableImage.bitmap), originalPixels)
    }

    /// Verifies an invalid crop leaves pixels, dimensions, revision, and history unchanged.
    func testInvalidEmptyAndOutOfBoundsCropsAreNoOps() throws {
        let editableImage = try makeEditableImage(width: 4, height: 3)
        let originalPixels = pixelSnapshot(editableImage.bitmap)

        let invalidSelections = [
            Selection(x: .nan, y: 0, geometry: try XCTUnwrap(SelectionGeometry(width: 1, height: 1))),
            try makeSelection(x: -0.5, y: 0, width: 1, height: 1),
            try makeSelection(x: 3.5, y: 0, width: 1, height: 1),
            try makeSelection(x: 4, y: 0, width: 0.25, height: 1),
        ]
        let revision = editableImage.revision
        let selectionRestoreVersion = editableImage.selectionRestoreVersion

        for selection in invalidSelections {
            XCTAssertFalse(editableImage.crop(to: selection))
            XCTAssertEqual(editableImage.pixelSize, CGSize(width: 4, height: 3))
        XCTAssertEqual(pixelSnapshot(editableImage.bitmap), originalPixels)
            XCTAssertEqual(editableImage.revision, revision)
            XCTAssertEqual(editableImage.selectionRestoreVersion, selectionRestoreVersion)
            XCTAssertFalse(editableImage.canUndoPixelMove)
            XCTAssertFalse(editableImage.canRedoPixelMove)
        }
    }

    /// Verifies a new crop after undo discards the previous redo branch.
    func testNewCropAfterUndoClearsRedoHistory() throws {
        let editableImage = try makeEditableImage(width: 4, height: 3)
        let firstSelection = try makeSelection(x: 0, y: 0, width: 2, height: 2)
        let secondSelection = try makeSelection(x: 2, y: 1, width: 2, height: 2)

        XCTAssertTrue(editableImage.crop(to: firstSelection))
        XCTAssertTrue(editableImage.undoPixelMove())
        XCTAssertTrue(editableImage.canRedoPixelMove)

        XCTAssertTrue(editableImage.crop(to: secondSelection))
        XCTAssertFalse(editableImage.canRedoPixelMove)
        XCTAssertFalse(editableImage.redoPixelMove())
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 2, height: 2))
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

        var pixel = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        for y in 0..<height {
            for x in 0..<width {
                pixel[0] = 20 + x * 30
                pixel[1] = 25 + y * 40
                pixel[2] = 40 + x * 10 + y
                pixel[3] = 255
                pixel.withUnsafeMutableBufferPointer { buffer in
                    guard let baseAddress = buffer.baseAddress else { return }
                    bitmap.setPixel(baseAddress, atX: x, y: y)
                }
            }
        }
        image.addRepresentation(bitmap)
        let document = ImageDocument(
            image: image,
            sourceURL: URL(fileURLWithPath: "/tmp/crop-to-selection-test.png")
        )
        return try XCTUnwrap(EditableImage(document: document))
    }

    private func makeSelection(x: Double, y: Double, width: Double, height: Double) throws -> Selection {
        Selection(x: x, y: y, geometry: try XCTUnwrap(SelectionGeometry(width: width, height: height)))
    }

    private func pixelSnapshot(_ bitmap: NSBitmapImageRep) -> [[[Int]]] {
        (0..<bitmap.pixelsHigh).map { y in
            (0..<bitmap.pixelsWide).map { x in
                var samples = [Int](repeating: 0, count: bitmap.samplesPerPixel)
                samples.withUnsafeMutableBufferPointer { buffer in
                    guard let baseAddress = buffer.baseAddress else { return }
                    bitmap.getPixel(baseAddress, atX: x, y: y)
                }
                return samples
            }
        }
    }

    private func assertOutline(
        _ actual: Selection?,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let actual else {
            XCTFail("Expected the restored crop selection outline", file: file, line: line)
            return
        }
        XCTAssertEqual(actual.x, x, file: file, line: line)
        XCTAssertEqual(actual.y, y, file: file, line: line)
        XCTAssertEqual(actual.geometry.width, width, file: file, line: line)
        XCTAssertEqual(actual.geometry.height, height, file: file, line: line)
    }
}
