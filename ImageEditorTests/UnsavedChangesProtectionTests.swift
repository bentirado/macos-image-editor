import AppKit
import XCTest
@testable import ImageEditor

/// Tests saved-content tracking for editable images, including floating moves.
final class EditableImageDirtyStateTests: XCTestCase {

    /// Verifies a newly opened editable image starts clean and committed edits mark it dirty.
    func testNewImageStartsCleanAndCommittedMoveMarksItDirty() throws {
        let editableImage = try makeEditableImage()

        XCTAssertFalse(editableImage.hasUnsavedChanges)
        XCTAssertNotNil(editableImage.movePixels(
            in: try selection(x: 0),
            byX: 1,
            byY: 0
        ))
        XCTAssertTrue(editableImage.hasUnsavedChanges)
    }

    /// Verifies marking the current content saved resets dirty state and undoing to it restores clean state.
    func testMarkSavedAndUndoBackToSavedContentRestoreCleanState() throws {
        let editableImage = try makeEditableImage()
        XCTAssertNotNil(editableImage.movePixels(in: try selection(x: 0), byX: 1, byY: 0))
        XCTAssertTrue(editableImage.hasUnsavedChanges)

        editableImage.markSaved()
        XCTAssertFalse(editableImage.hasUnsavedChanges)

        XCTAssertNotNil(editableImage.movePixels(in: try selection(x: 1), byX: 1, byY: 0))
        XCTAssertTrue(editableImage.hasUnsavedChanges)
        XCTAssertTrue(editableImage.undoPixelMove())
        XCTAssertFalse(editableImage.hasUnsavedChanges)
    }

    /// Verifies a floating preview is dirty, undo restores clean state, and saving a preview establishes that visible state as the baseline.
    func testFloatingPreviewDirtyStateTracksVisibleSavedContent() throws {
        let editableImage = try makeEditableImage()
        let session = try makeFloatingMove(editableImage, sourceX: 0, offsetX: 2)
        editableImage.setFloatingPixelMove(session)

        XCTAssertTrue(editableImage.hasUnsavedChanges)
        XCTAssertTrue(editableImage.undoPixelMove())
        XCTAssertFalse(editableImage.hasUnsavedChanges)

        let savedPreview = try makeFloatingMove(editableImage, sourceX: 0, offsetX: 2)
        editableImage.setFloatingPixelMove(savedPreview)
        editableImage.markSaved()
        XCTAssertFalse(editableImage.hasUnsavedChanges)

        savedPreview.setOffset(byX: 1, byY: 0)
        XCTAssertTrue(editableImage.hasUnsavedChanges)
        XCTAssertTrue(editableImage.undoPixelMove())
        XCTAssertTrue(editableImage.hasUnsavedChanges)
    }

    private func makeEditableImage() throws -> EditableImage {
        let image = NSImage(size: NSSize(width: 4, height: 1))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 4,
            pixelsHigh: 1,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        bitmap.size = image.size
        for x in 0..<4 {
            bitmap.setColor(.clear, atX: x, y: 0)
        }
        bitmap.setColor(NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1), atX: 0, y: 0)
        image.addRepresentation(bitmap)
        let document = ImageDocument(
            image: image,
            sourceURL: URL(fileURLWithPath: "/tmp/unsaved-changes-test.png")
        )
        return try XCTUnwrap(EditableImage(document: document))
    }

    private func selection(x: Double) throws -> Selection {
        Selection(x: x, y: 0, geometry: try XCTUnwrap(SelectionGeometry(width: 1, height: 1)))
    }

    private func makeFloatingMove(
        _ editableImage: EditableImage,
        sourceX: Double,
        offsetX: Int
    ) throws -> PixelMoveSession {
        let session = try XCTUnwrap(editableImage.beginPixelMove(in: try selection(x: sourceX)))
        session.setOffset(byX: offsetX, byY: 0)
        return session
    }
}

/// Tests whether the current image may be replaced after an Open Image request.
final class OpenImageReplacementPolicyTests: XCTestCase {

    /// Verifies a clean image can be replaced without prompting for a decision.
    func testCleanImageCanBeReplacedWithoutDecision() {
        XCTAssertTrue(OpenImageReplacementPolicy.shouldReplace(
            hasUnsavedChanges: false,
            choice: nil
        ))
    }

    /// Verifies Discard replaces the current image while Cancel keeps it open.
    func testDiscardReplacesAndCancelKeepsCurrentImage() {
        XCTAssertTrue(OpenImageReplacementPolicy.shouldReplace(
            hasUnsavedChanges: true,
            choice: .discard
        ))
        XCTAssertFalse(OpenImageReplacementPolicy.shouldReplace(
            hasUnsavedChanges: true,
            choice: .cancel
        ))
    }

    /// Verifies Save replaces the current image only after a successful write.
    func testSaveReplacesOnlyAfterSuccessfulSave() {
        XCTAssertTrue(OpenImageReplacementPolicy.shouldReplace(
            hasUnsavedChanges: true,
            choice: .save,
            saveOutcome: .succeeded
        ))
        XCTAssertFalse(OpenImageReplacementPolicy.shouldReplace(
            hasUnsavedChanges: true,
            choice: .save,
            saveOutcome: .cancelled
        ))
        XCTAssertFalse(OpenImageReplacementPolicy.shouldReplace(
            hasUnsavedChanges: true,
            choice: .save,
            saveOutcome: .failed
        ))
    }
}
