import AppKit
import XCTest
@testable import ImageEditor

/// Tests undo and redo behavior for committed and floating pixel moves.
final class PixelMoveHistoryTests: XCTestCase {

    /// Transparent samples leave the destination visible while selected opaque samples move.
    func testMovingTransparentAndTranslucentPixelsCompositesOverDestination() throws {
        let shapes: [SelectionShape] = [
            .rectangle, .ellipse,
            .lasso([CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)])
        ]
        for shape in shapes {
            let image = try makeEditableImage(width: 12, height: 4)
            let blue = NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1)
            let translucent = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 0.5)
            for y in 0..<4 {
                for x in 0..<12 { image.bitmap.setColor(blue, atX: x, y: y) }
                image.bitmap.setColor(.clear, atX: 1, y: y)
                image.bitmap.setColor(translucent, atX: 2, y: y)
            }
            let original = try (0..<4).flatMap { y in try (0..<12).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }
            let selection = Selection(x: 0, y: 0, geometry: try XCTUnwrap(SelectionGeometry(width: 4, height: 4)), shape: shape)
            let move = try XCTUnwrap(image.beginPixelMove(in: selection))
            move.setOffset(byX: 6, byY: 0)
            image.setFloatingPixelMove(move)
            let preview = try XCTUnwrap(image.compositedBitmap(forPixelMovePreview: move))
            XCTAssertEqual(try pixelSamples(preview, x: 7, y: 1), original[12 + 7])
            let blend = try pixelSamples(preview, x: 8, y: 1)
            XCTAssertGreaterThan(blend[0], 80)
            XCTAssertGreaterThan(blend[2], 80)
            XCTAssertEqual(blend[3], 255)
            XCTAssertEqual(try pixelSamples(preview, x: 1, y: 1)[3], 0)
            XCTAssertTrue(image.commitFloatingPixelMove())
            XCTAssertEqual(try pixelSamples(image.bitmap, x: 7, y: 1), original[12 + 7])
            XCTAssertEqual(try pixelSamples(image.bitmap, x: 8, y: 1), blend)
            let committed = try (0..<4).flatMap { y in try (0..<12).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }
            XCTAssertTrue(image.undoPixelMove())
            XCTAssertEqual(try (0..<4).flatMap { y in try (0..<12).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }, original)
            XCTAssertTrue(image.redoPixelMove())
            XCTAssertEqual(try (0..<4).flatMap { y in try (0..<12).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }, committed)
        }
    }

    /// Rotating a floating paste previews and commits the same pixels and supports history.
    func testRotatedPastePreviewCommitAndHistory() throws {
        let image = try makeEditableImage(width: 8, height: 6)
        let source = try makeEditableImage(width: 4, height: 2)
        for y in 0..<6 {
            for x in 0..<8 { image.bitmap.setColor(.blue, atX: x, y: y) }
        }
        for y in 0..<2 {
            for x in 0..<4 { source.bitmap.setColor(color(red: CGFloat(x + 1) / 5, green: CGFloat(y + 1) / 3, blue: 0), atX: x, y: y) }
        }
        let original = try (0..<6).flatMap { y in try (0..<8).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }
        let paste = try XCTUnwrap(image.beginPixelPaste(source.bitmap))
        paste.setRotation(radians: .pi / 2)
        image.setFloatingPixelPaste(paste)
        let preview = try XCTUnwrap(image.compositedBitmap(forPixelPastePreview: paste))
        XCTAssertTrue(image.commitFloatingPixelPaste())
        for y in 0..<6 {
            for x in 0..<8 {
                XCTAssertEqual(try pixelSamples(preview, x: x, y: y), try pixelSamples(image.bitmap, x: x, y: y))
            }
        }
        for y in 0..<2 {
            for x in 0..<4 {
                XCTAssertEqual(try pixelSamples(image.bitmap, x: 4 - y, y: 1 + x), try pixelSamples(source.bitmap, x: x, y: y))
            }
        }
        let committed = try (0..<6).flatMap { y in try (0..<8).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(try (0..<6).flatMap { y in try (0..<8).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }, original)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(try (0..<6).flatMap { y in try (0..<8).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }, committed)
    }

    /// Rotated paste clips at the canvas edge and leaves bounding-box corners untouched.
    func testRotatedPasteClipsAndTracksSavedTransform() throws {
        let image = try makeEditableImage(width: 8, height: 8)
        let source = try makeEditableImage(width: 4, height: 4)
        for y in 0..<8 {
            for x in 0..<8 { image.bitmap.setColor(.blue, atX: x, y: y) }
        }
        for y in 0..<4 {
            for x in 0..<4 { source.bitmap.setColor(.red, atX: x, y: y) }
        }
        let corner = try pixelSamples(image.bitmap, x: 7, y: 7)
        let paste = try XCTUnwrap(image.beginPixelPaste(source.bitmap))
        let saved = paste.markDestinationSaved()
        paste.setRotation(radians: .pi / 4)
        XCTAssertNotEqual(paste.stateToken, saved)
        paste.setOffset(byX: -2, byY: -2)
        image.setFloatingPixelPaste(paste)
        XCTAssertNotNil(image.compositedBitmap(forPixelPastePreview: paste))
        XCTAssertTrue(image.commitFloatingPixelPaste())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 7, y: 7), corner)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 0, y: 0), corner)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 7, y: 7), corner)
    }

    /// Positive rotation is clockwise in top-left image coordinates, around the selection center.
    func testQuarterTurnRotatesNonSquarePixelsAndRestoresOverlappingHistory() throws {
        let image = try makeEditableImage(width: 8, height: 6)
        for y in 0..<6 {
            for x in 0..<8 {
                image.bitmap.setColor(color(red: CGFloat(x + 1) / 9, green: CGFloat(y + 1) / 7, blue: 0), atX: x, y: y)
            }
        }
        let original = try (0..<6).flatMap { y in try (0..<8).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }
        let selection = Selection(x: 2, y: 2, geometry: try XCTUnwrap(SelectionGeometry(width: 4, height: 2)))
        let move = try XCTUnwrap(image.beginPixelMove(in: selection))
        move.setRotation(radians: .pi / 2)
        XCTAssertEqual(move.rotationRadians, .pi / 2, accuracy: 0.00001)
        image.setFloatingPixelMove(move)
        let preview = try XCTUnwrap(image.compositedBitmap(forPixelMovePreview: move))
        for y in 0..<2 {
            for x in 0..<4 {
                XCTAssertEqual(try pixelSamples(preview, x: 4 - y, y: 1 + x), original[(2 + y) * 8 + 2 + x])
            }
        }
        XCTAssertTrue(image.commitFloatingPixelMove())
        let rotated = try (0..<6).flatMap { y in try (0..<8).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(try (0..<6).flatMap { y in try (0..<8).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }, original)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(try (0..<6).flatMap { y in try (0..<8).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }, rotated)
    }

    /// Arbitrary rotation preserves unselected pixels, including corners of the rotated bounds.
    func testFreeRotationPreservesOutsideShapeAndClipsAtCanvasEdge() throws {
        let image = try makeEditableImage(width: 8, height: 8)
        for y in 0..<8 {
            for x in 0..<8 { image.bitmap.setColor(color(red: 0, green: 0.5, blue: 1), atX: x, y: y) }
        }
        let original = try (0..<8).flatMap { y in try (0..<8).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }
        let selection = Selection(x: 1, y: 1, geometry: try XCTUnwrap(SelectionGeometry(width: 4, height: 4)), shape: .ellipse)
        let move = try XCTUnwrap(image.beginPixelMove(in: selection))
        move.setRotation(radians: .pi / 4)
        move.setOffset(byX: -2, byY: 0)
        image.setFloatingPixelMove(move)
        XCTAssertNotNil(image.compositedBitmap(forPixelMovePreview: move))
        XCTAssertTrue(image.commitFloatingPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 7, y: 7), original[7 * 8 + 7])
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1, y: 1), original[1 * 8 + 1])
        let rotated = try (0..<8).flatMap { y in try (0..<8).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(try (0..<8).flatMap { y in try (0..<8).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }, original)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(try (0..<8).flatMap { y in try (0..<8).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }, rotated)
    }

    /// Full turns return to the original transform without creating history.
    func testFullTurnDoesNotCommitAnEdit() throws {
        let image = try makeEditableImage(width: 4, height: 4)
        let selection = Selection(x: 1, y: 1, geometry: try XCTUnwrap(SelectionGeometry(width: 2, height: 2)))
        let move = try XCTUnwrap(image.beginPixelMove(in: selection))
        move.setRotation(radians: 2 * .pi)
        XCTAssertFalse(move.isTransformed)
        image.setFloatingPixelMove(move)
        XCTAssertTrue(image.commitFloatingPixelMove())
        XCTAssertFalse(image.undoPixelMove())
    }

    /// A clipped shaped move clears the outline on commit and redo, and restores it on Undo.
    func testPartiallyOffCanvasShapesClearOutlineAfterCommitAndRedo() throws {
        let shapes: [SelectionShape] = [
            .ellipse,
            .lasso([CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1)])
        ]
        for shape in shapes {
            let image = try makeEditableImage(width: 6, height: 6)
            let selection = Selection(x: 1, y: 1, geometry: try XCTUnwrap(SelectionGeometry(width: 4, height: 4)), shape: shape)
            let move = try XCTUnwrap(image.beginPixelMove(in: selection))
            move.setOffset(byX: -2, byY: 0)
            image.setFloatingPixelMove(move)
            XCTAssertTrue(image.commitFloatingPixelMove())
            XCTAssertNil(image.selectionAfterHistoryAction)
            XCTAssertTrue(image.undoPixelMove())
            XCTAssertEqual(image.selectionAfterHistoryAction?.shape, shape)
            assertOutline(image.selectionAfterHistoryAction, x: 1, y: 1, width: 4, height: 4)
            XCTAssertTrue(image.redoPixelMove())
            XCTAssertNil(image.selectionAfterHistoryAction)
        }
    }

    /// Moving can cross every canvas edge and return without changing the source bitmap.
    func testFloatingMoveCanTravelOutsideEveryEdgeAndReturn() throws {
        let image = try makeEditableImage(width: 4, height: 4)
        let selection = Selection(x: 1, y: 1, geometry: try XCTUnwrap(SelectionGeometry(width: 2, height: 2)))
        let move = try XCTUnwrap(image.beginPixelMove(in: selection))
        for (dx, dy) in [(-3, 0), (3, 0), (0, -3), (0, 3), (-5, -5), (5, 5)] {
            move.setOffset(byX: dx, byY: dy)
            XCTAssertEqual(move.destinationRectangle.x, 1 + dx)
            XCTAssertEqual(move.destinationRectangle.y, 1 + dy)
        }
        move.setOffset(byX: 0, byY: 0)
        XCTAssertFalse(move.isTransformed)
    }

    /// A clipped move retains the original pixel scale and restores overwritten pixels on Undo.
    func testClippedMoveUndoRedoRestoresSourceAndVisibleDestination() throws {
        let image = try makeEditableImage(width: 4, height: 4)
        for y in 0..<4 {
            for x in 0..<4 {
                image.bitmap.setColor(color(red: CGFloat(x + 1) / 5, green: CGFloat(y + 1) / 5, blue: 0), atX: x, y: y)
            }
        }
        let original = try (0..<4).flatMap { y in try (0..<4).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }
        let selection = Selection(x: 1, y: 1, geometry: try XCTUnwrap(SelectionGeometry(width: 2, height: 2)))
        let move = try XCTUnwrap(image.beginPixelMove(in: selection))
        move.setOffset(byX: -2, byY: -2)
        image.setFloatingPixelMove(move)
        let preview = try XCTUnwrap(image.compositedBitmap(forPixelMovePreview: move))
        XCTAssertEqual(try pixelSamples(preview, x: 0, y: 0), original[2 * 4 + 2])
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 0, y: 0), original[0])
        XCTAssertTrue(image.commitFloatingPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 0, y: 0), original[2 * 4 + 2])
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 3, y: 3), original[3 * 4 + 3])
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1, y: 1).last, 0)
        let moved = try (0..<4).flatMap { y in try (0..<4).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(try (0..<4).flatMap { y in try (0..<4).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }, original)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(try (0..<4).flatMap { y in try (0..<4).map { x in try pixelSamples(image.bitmap, x: x, y: y) } }, moved)
    }

    /// Moving completely off canvas removes the source and remains undoable for shaped selections.
    func testFullyOffCanvasEllipseMoveCanUndoAndRedo() throws {
        let image = try makeEditableImage(width: 6, height: 6)
        for y in 0..<6 {
            for x in 0..<6 { image.bitmap.setColor(.red, atX: x, y: y) }
        }
        let original = try pixelSamples(image.bitmap, x: 2, y: 1)
        let selection = Selection(x: 1, y: 1, geometry: try XCTUnwrap(SelectionGeometry(width: 4, height: 4)), shape: .ellipse)
        let move = try XCTUnwrap(image.beginPixelMove(in: selection))
        let corner = try pixelSamples(image.bitmap, x: 1, y: 1)
        move.setOffset(byX: 6, byY: 0)
        image.setFloatingPixelMove(move)
        XCTAssertTrue(image.commitFloatingPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 2, y: 1).last, 0)
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 1, y: 1), corner)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 2, y: 1), original)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertEqual(try pixelSamples(image.bitmap, x: 2, y: 1).last, 0)
    }

    /// Verifies undo and redo restore both the source and an overwritten destination.
    func testUndoAndRedoRestoreCommittedMovePixels() throws {
        let editableImage = try makeEditableImage(width: 4, height: 1)
        let red = color(red: 1, green: 0, blue: 0)
        let green = color(red: 0, green: 1, blue: 0)
        let blue = color(red: 0, green: 0, blue: 1)
        editableImage.bitmap.setColor(red, atX: 0, y: 0)
        editableImage.bitmap.setColor(green, atX: 1, y: 0)
        editableImage.bitmap.setColor(blue, atX: 2, y: 0)
        let originalSource = try pixelSamples(editableImage.bitmap, x: 0, y: 0)
        let originalDestination = try pixelSamples(editableImage.bitmap, x: 2, y: 0)
        let transparentPixel = try pixelSamples(editableImage.bitmap, x: 3, y: 0)

        try commitMove(editableImage, fromX: 0, width: 1, byX: 2)

        assertSamplesEqual(transparentPixel, actual: try pixelSamples(editableImage.bitmap, x: 0, y: 0))
        assertSamplesEqual(originalSource, actual: try pixelSamples(editableImage.bitmap, x: 2, y: 0))
        XCTAssertTrue(editableImage.undoPixelMove())
        assertSamplesEqual(originalSource, actual: try pixelSamples(editableImage.bitmap, x: 0, y: 0))
        assertSamplesEqual(originalDestination, actual: try pixelSamples(editableImage.bitmap, x: 2, y: 0))

        XCTAssertTrue(editableImage.redoPixelMove())
        assertSamplesEqual(transparentPixel, actual: try pixelSamples(editableImage.bitmap, x: 0, y: 0))
        assertSamplesEqual(originalSource, actual: try pixelSamples(editableImage.bitmap, x: 2, y: 0))
    }

    /// Verifies undo cancels an uncommitted preview without making it redoable or consuming older history.
    func testUndoCancelsFloatingPreviewWithoutChangingCommittedHistory() throws {
        let editableImage = try makeEditableImage(width: 3, height: 1)
        let red = color(red: 1, green: 0, blue: 0)
        let green = color(red: 0, green: 1, blue: 0)
        editableImage.bitmap.setColor(red, atX: 0, y: 0)
        editableImage.bitmap.setColor(green, atX: 1, y: 0)
        let originalState = try (0..<3).map { x in
            try pixelSamples(editableImage.bitmap, x: x, y: 0)
        }
        try commitMove(editableImage, fromX: 0, width: 1, byX: 1)
        let committedState = try (0..<3).map { x in
            try pixelSamples(editableImage.bitmap, x: x, y: 0)
        }

        let floatingSession = try makeMoveSession(editableImage, fromX: 1, width: 1, byX: 1)
        editableImage.setFloatingPixelMove(floatingSession)

        XCTAssertTrue(editableImage.undoPixelMove())
        XCTAssertNil(editableImage.floatingPixelMove)
        XCTAssertFalse(editableImage.redoPixelMove())
        for x in 0..<3 {
            assertSamplesEqual(committedState[x], actual: try pixelSamples(editableImage.bitmap, x: x, y: 0))
        }

        // The earlier committed move is still the next undoable action.
        XCTAssertTrue(editableImage.undoPixelMove())
        for x in 0..<3 {
            assertSamplesEqual(originalState[x], actual: try pixelSamples(editableImage.bitmap, x: x, y: 0))
        }
        XCTAssertTrue(editableImage.redoPixelMove())
        for x in 0..<3 {
            assertSamplesEqual(committedState[x], actual: try pixelSamples(editableImage.bitmap, x: x, y: 0))
        }
    }

    /// Verifies a floating move enters undo history when committed.
    func testCommittedFloatingMoveEntersUndoHistory() throws {
        let editableImage = try makeEditableImage(width: 3, height: 1)
        let red = color(red: 1, green: 0, blue: 0)
        editableImage.bitmap.setColor(red, atX: 0, y: 0)
        let originalSource = try pixelSamples(editableImage.bitmap, x: 0, y: 0)
        let transparentPixel = try pixelSamples(editableImage.bitmap, x: 1, y: 0)
        let session = try makeMoveSession(editableImage, fromX: 0, width: 1, byX: 2)
        editableImage.setFloatingPixelMove(session)

        XCTAssertTrue(editableImage.commitFloatingPixelMove())
        XCTAssertNil(editableImage.floatingPixelMove)
        assertSamplesEqual(transparentPixel, actual: try pixelSamples(editableImage.bitmap, x: 0, y: 0))
        assertSamplesEqual(originalSource, actual: try pixelSamples(editableImage.bitmap, x: 2, y: 0))
        XCTAssertTrue(editableImage.undoPixelMove())
        assertSamplesEqual(originalSource, actual: try pixelSamples(editableImage.bitmap, x: 0, y: 0))
        assertSamplesEqual(transparentPixel, actual: try pixelSamples(editableImage.bitmap, x: 2, y: 0))
    }

    /// Verifies committed undo and redo expose integer-pixel outline bounds for the restored region.
    func testUndoAndRedoExposeOutlineBoundsForRestoredPixels() throws {
        let editableImage = try makeEditableImage(width: 5, height: 1)
        let selection = Selection(
            x: 0.25,
            y: 0,
            geometry: try XCTUnwrap(SelectionGeometry(width: 1.5, height: 1))
        )
        let session = try XCTUnwrap(editableImage.beginPixelMove(in: selection))
        session.setOffset(byX: 2, byY: 0)
        editableImage.setFloatingPixelMove(session)
        XCTAssertTrue(editableImage.commitFloatingPixelMove())

        let revisionBeforeUndo = editableImage.revision
        XCTAssertTrue(editableImage.undoPixelMove())
        XCTAssertGreaterThan(editableImage.revision, revisionBeforeUndo)
        assertOutline(editableImage.selectionAfterHistoryAction, x: 0, y: 0, width: 2, height: 1)

        let revisionBeforeRedo = editableImage.revision
        XCTAssertTrue(editableImage.redoPixelMove())
        XCTAssertGreaterThan(editableImage.revision, revisionBeforeRedo)
        assertOutline(editableImage.selectionAfterHistoryAction, x: 2, y: 0, width: 2, height: 1)
    }

    /// Verifies canceling a floating preview exposes the source pixel rectangle for the outline.
    func testUndoFloatingPreviewExposesSourcePixelBounds() throws {
        let editableImage = try makeEditableImage(width: 5, height: 1)
        let selection = Selection(
            x: 1.25,
            y: 0,
            geometry: try XCTUnwrap(SelectionGeometry(width: 1.5, height: 1))
        )
        let session = try XCTUnwrap(editableImage.beginPixelMove(in: selection))
        session.setOffset(byX: 2, byY: 0)
        editableImage.setFloatingPixelMove(session)

        let revisionBeforeUndo = editableImage.revision
        XCTAssertTrue(editableImage.undoPixelMove())
        XCTAssertGreaterThan(editableImage.revision, revisionBeforeUndo)
        assertOutline(editableImage.selectionAfterHistoryAction, x: 1, y: 0, width: 2, height: 1)
    }

    /// Verifies multiple moves undo in reverse order and redo in their original order.
    func testRepeatedCommittedMovesUndoAndRedoInOrder() throws {
        let editableImage = try makeEditableImage(width: 5, height: 1)
        let red = color(red: 1, green: 0, blue: 0)
        let green = color(red: 0, green: 1, blue: 0)
        editableImage.bitmap.setColor(red, atX: 0, y: 0)
        editableImage.bitmap.setColor(green, atX: 1, y: 0)
        let originalRed = try pixelSamples(editableImage.bitmap, x: 0, y: 0)
        let originalGreen = try pixelSamples(editableImage.bitmap, x: 1, y: 0)
        let transparentPixel = try pixelSamples(editableImage.bitmap, x: 4, y: 0)

        try commitMove(editableImage, fromX: 0, width: 1, byX: 2)
        try commitMove(editableImage, fromX: 1, width: 1, byX: 2)

        assertSamplesEqual(originalRed, actual: try pixelSamples(editableImage.bitmap, x: 2, y: 0))
        assertSamplesEqual(originalGreen, actual: try pixelSamples(editableImage.bitmap, x: 3, y: 0))

        XCTAssertTrue(editableImage.undoPixelMove())
        assertSamplesEqual(originalGreen, actual: try pixelSamples(editableImage.bitmap, x: 1, y: 0))
        assertSamplesEqual(transparentPixel, actual: try pixelSamples(editableImage.bitmap, x: 3, y: 0))
        XCTAssertTrue(editableImage.undoPixelMove())
        assertSamplesEqual(originalRed, actual: try pixelSamples(editableImage.bitmap, x: 0, y: 0))
        assertSamplesEqual(transparentPixel, actual: try pixelSamples(editableImage.bitmap, x: 2, y: 0))

        XCTAssertTrue(editableImage.redoPixelMove())
        assertSamplesEqual(originalRed, actual: try pixelSamples(editableImage.bitmap, x: 2, y: 0))
        XCTAssertTrue(editableImage.redoPixelMove())
        assertSamplesEqual(originalGreen, actual: try pixelSamples(editableImage.bitmap, x: 3, y: 0))
    }

    /// Verifies a new committed move after undo clears the redo branch.
    func testNewCommittedMoveInvalidatesRedoHistory() throws {
        let editableImage = try makeEditableImage(width: 5, height: 1)
        editableImage.bitmap.setColor(color(red: 1, green: 0, blue: 0), atX: 0, y: 0)
        editableImage.bitmap.setColor(color(red: 0, green: 1, blue: 0), atX: 1, y: 0)
        let originalGreen = try pixelSamples(editableImage.bitmap, x: 1, y: 0)

        try commitMove(editableImage, fromX: 0, width: 1, byX: 2)
        XCTAssertTrue(editableImage.undoPixelMove())
        try commitMove(editableImage, fromX: 1, width: 1, byX: 3)

        XCTAssertFalse(editableImage.redoPixelMove())
        assertSamplesEqual(originalGreen, actual: try pixelSamples(editableImage.bitmap, x: 4, y: 0))
    }

    /// Verifies zero-offset moves and moves returned to their source do not enter history.
    func testNoOpAndReturnedMovesDoNotEnterHistory() throws {
        let editableImage = try makeEditableImage(width: 2, height: 1)
        editableImage.bitmap.setColor(color(red: 1, green: 0, blue: 0), atX: 0, y: 0)

        let zeroOffsetSession = try makeMoveSession(editableImage, fromX: 0, width: 1, byX: 0)
        editableImage.setFloatingPixelMove(zeroOffsetSession)
        XCTAssertTrue(editableImage.commitFloatingPixelMove())
        XCTAssertFalse(editableImage.undoPixelMove())

        let returnedSession = try makeMoveSession(editableImage, fromX: 0, width: 1, byX: -20)
        returnedSession.setOffset(byX: 0, byY: 0)
        XCTAssertEqual(returnedSession.offset, PixelOffset(x: 0, y: 0))
        editableImage.setFloatingPixelMove(returnedSession)
        XCTAssertTrue(editableImage.commitFloatingPixelMove())
        XCTAssertFalse(editableImage.undoPixelMove())
    }

    /// Verifies history trimming stays within its configured budget, including oversized moves.
    func testUndoHistoryRemainsWithinMemoryBudget() throws {
        let editableImage = try makeEditableImage(width: 8, height: 2)
        let first = try makeMoveSession(editableImage, fromX: 0, width: 1, byX: 1)
        let second = try makeMoveSession(editableImage, fromX: 1, width: 1, byX: 1)
        let third = try makeMoveSession(editableImage, fromX: 2, width: 1, byX: 1)
        let oversized = try makeMoveSession(editableImage, fromX: 3, width: 4, byX: 1)
        let perMoveCost = first.undoMemoryCostInBytes
        let history = PixelMoveUndoHistory(memoryLimitInBytes: perMoveCost * 2)

        history.record(first)
        history.record(second)
        history.record(third)

        XCTAssertLessThanOrEqual(history.retainedMemoryInBytes, perMoveCost * 2)
        XCTAssertEqual(history.undoCount, 2)

        let oversizedHistory = PixelMoveUndoHistory(memoryLimitInBytes: perMoveCost - 1)
        history.didUndo()
        XCTAssertTrue(history.canRedo)
        history.record(oversized)
        XCTAssertFalse(history.canRedo)
        XCTAssertLessThanOrEqual(history.retainedMemoryInBytes, perMoveCost * 2)

        oversizedHistory.record(oversized)
        XCTAssertLessThanOrEqual(oversizedHistory.retainedMemoryInBytes, perMoveCost - 1)
        XCTAssertEqual(oversizedHistory.undoCount, 0)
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
        for y in 0..<height {
            for x in 0..<width {
                bitmap.setColor(.clear, atX: x, y: y)
            }
        }
        image.addRepresentation(bitmap)
        let document = ImageDocument(
            image: image,
            sourceURL: URL(fileURLWithPath: "/tmp/pixel-move-history-test.png")
        )
        return try XCTUnwrap(EditableImage(document: document))
    }

    private func makeMoveSession(
        _ editableImage: EditableImage,
        fromX x: Double,
        width: Double,
        byX offsetX: Int
    ) throws -> PixelMoveSession {
        let selection = Selection(
            x: x,
            y: 0,
            geometry: try XCTUnwrap(SelectionGeometry(width: width, height: 1))
        )
        let session = try XCTUnwrap(editableImage.beginPixelMove(in: selection))
        session.setOffset(byX: offsetX, byY: 0)
        return session
    }

    private func commitMove(
        _ editableImage: EditableImage,
        fromX x: Double,
        width: Double,
        byX offsetX: Int
    ) throws {
        let session = try makeMoveSession(editableImage, fromX: x, width: width, byX: offsetX)
        editableImage.setFloatingPixelMove(session)
        XCTAssertTrue(editableImage.commitFloatingPixelMove())
    }

    private func color(red: CGFloat, green: CGFloat, blue: CGFloat) -> NSColor {
        NSColor(calibratedRed: red, green: green, blue: blue, alpha: 1)
    }

    private func pixelSamples(_ bitmap: NSBitmapImageRep, x: Int, y: Int) throws -> [Int] {
        var samples = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        try samples.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else {
                XCTFail("Expected pixel sample storage")
                return
            }
            bitmap.getPixel(baseAddress, atX: x, y: y)
        }
        return samples
    }

    private func assertSamplesEqual(
        _ expected: [Int],
        actual: [Int],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    private func assertOutline(
        _ selection: Selection?,
        x: Int,
        y: Int,
        width: Int,
        height: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let selection else {
            XCTFail("Expected a selection outline after the history action", file: file, line: line)
            return
        }

        XCTAssertEqual(selection.x, Double(x), file: file, line: line)
        XCTAssertEqual(selection.y, Double(y), file: file, line: line)
        XCTAssertEqual(selection.geometry.width, Double(width), file: file, line: line)
        XCTAssertEqual(selection.geometry.height, Double(height), file: file, line: line)
    }
}
