import AppKit
import XCTest
@testable import ImageEditor

/// Tests layer-stack editing, active-layer operations, and flattened output.
final class LayerStackTests: XCTestCase {

    /// Opening a flattened image creates one editable layer with the original pixels.
    func testOpeningImageCreatesOneLayerWithSourcePixels() throws {
        let sourceImage = NSImage(size: NSSize(width: 3, height: 2))
        let sourceBitmap = try makeBitmap(width: 3, height: 2)
        let sourceColor = color(red: 0.8, green: 0.2, blue: 0.1)
        sourceBitmap.setColor(sourceColor, atX: 2, y: 1)
        sourceImage.addRepresentation(sourceBitmap)
        let editableImage = try XCTUnwrap(EditableImage(document: ImageDocument(
            image: sourceImage,
            sourceURL: URL(fileURLWithPath: "/tmp/layer-stack-test.png")
        )))
        let sourceSamples = try XCTUnwrap(pixelSamples(atX: 2, y: 1, in: sourceBitmap))

        XCTAssertEqual(editableImage.layers.count, 1)
        let layer = try XCTUnwrap(editableImage.layers.first)
        XCTAssertEqual(layer.bitmap.pixelsWide, 3)
        XCTAssertEqual(layer.bitmap.pixelsHigh, 2)
        XCTAssertEqual(try XCTUnwrap(pixelSamples(atX: 2, y: 1, in: layer.bitmap)), sourceSamples)
        XCTAssertEqual(editableImage.activeLayerID, layer.id)
    }

    /// The canvas image preserves visible layer pixels and alpha when only one layer contributes.
    func testCanvasImagePreservesPixelsForSingleVisibleLayer() throws {
        let image = try makeEditableImage(width: 2, height: 1)
        let layer = try XCTUnwrap(image.layers.first)
        let translucent = NSColor(deviceRed: 0.8, green: 0.2, blue: 0.1, alpha: 0.4)
        let opaque = NSColor(deviceRed: 0.1, green: 0.5, blue: 0.9, alpha: 1)
        layer.bitmap.setColor(translucent, atX: 0, y: 0)
        layer.bitmap.setColor(opaque, atX: 1, y: 0)

        let canvasBitmap = try XCTUnwrap(image.nsImage.representations
            .compactMap { $0 as? NSBitmapImageRep }
            .first)

        assertColor(translucent, equals: canvasBitmap.colorAt(x: 0, y: 0))
        assertColor(opaque, equals: canvasBitmap.colorAt(x: 1, y: 0))
    }

    /// New layers are transparent, match the canvas size, and become active above the prior active layer.
    func testAddLayerCreatesTransparentLayerAboveActiveLayer() throws {
        let editableImage = try makeEditableImage(width: 3, height: 2)
        let originalLayer = try XCTUnwrap(editableImage.layers.first)
        let layerColor = color(red: 0.2, green: 0.4, blue: 0.8)
        originalLayer.bitmap.setColor(layerColor, atX: 1, y: 1)
        let originalSamples = try XCTUnwrap(pixelSamples(atX: 1, y: 1, in: originalLayer.bitmap))

        editableImage.addLayer(name: "Overlay")

        XCTAssertEqual(editableImage.layers.count, 2)
        let overlay = try XCTUnwrap(editableImage.layers.last)
        XCTAssertEqual(overlay.name, "Overlay")
        XCTAssertEqual(overlay.bitmap.pixelsWide, 3)
        XCTAssertEqual(overlay.bitmap.pixelsHigh, 2)
        let overlayAlpha = try XCTUnwrap(overlay.bitmap.colorAt(x: 1, y: 1)).alphaComponent
        XCTAssertEqual(overlayAlpha, 0, accuracy: 0.01)
        XCTAssertEqual(editableImage.activeLayerID, overlay.id)
        XCTAssertEqual(try XCTUnwrap(pixelSamples(atX: 1, y: 1, in: originalLayer.bitmap)), originalSamples)
    }

    /// A failed floating-edit commit leaves the layer stack, active layer, and previews untouched.
    func testAddLayerPreservesStateWhenFloatingEditCommitFails() throws {
        let editableImage = try makeEditableImage(width: 3, height: 2)
        let originalLayer = try XCTUnwrap(editableImage.layers.first)
        let selection = Selection(
            x: 0,
            y: 0,
            geometry: try XCTUnwrap(SelectionGeometry(width: 1, height: 1))
        )
        let move = try XCTUnwrap(editableImage.beginPixelMove(in: selection))
        let pasteSource = try makeBitmap(width: 1, height: 1)
        pasteSource.setColor(color(red: 0.2, green: 0.5, blue: 0.9), atX: 0, y: 0)
        let paste = try XCTUnwrap(editableImage.beginPixelPaste(pasteSource))
        editableImage.setFloatingPixelMove(move)
        editableImage.setFloatingPixelPaste(paste)

        let layerIDsBeforeAdd = editableImage.layers.map(\.id)
        let activeLayerIDBeforeAdd = editableImage.activeLayerID

        let returnedLayer = editableImage.addLayer(name: "Should Not Be Added")

        XCTAssertEqual(editableImage.layers.map(\.id), layerIDsBeforeAdd)
        XCTAssertEqual(editableImage.activeLayerID, activeLayerIDBeforeAdd)
        XCTAssertTrue(returnedLayer === originalLayer)
        XCTAssertTrue(editableImage.floatingPixelMove === move)
        XCTAssertTrue(editableImage.floatingPixelPaste === paste)
    }

    /// Renaming a layer preserves its identity, and selecting another layer changes only the active layer.
    func testRenameLayerAndSelectActiveLayer() throws {
        let editableImage = try makeEditableImage(width: 2, height: 2)
        let originalLayer = try XCTUnwrap(editableImage.layers.first)
        editableImage.addLayer(name: "Overlay")
        let overlay = try XCTUnwrap(editableImage.layers.last)

        XCTAssertTrue(editableImage.renameLayer(id: overlay.id, to: "Retouch"))
        XCTAssertEqual(overlay.name, "Retouch")
        XCTAssertTrue(editableImage.setActiveLayer(id: originalLayer.id))
        XCTAssertEqual(editableImage.activeLayerID, originalLayer.id)
        XCTAssertFalse(editableImage.setActiveLayer(id: UUID()))
        XCTAssertFalse(editableImage.renameLayer(id: UUID(), to: "Missing"))
    }

    /// Changing the editing target without changing pixels keeps the rendered composite cache.
    func testSwitchingLayersWithoutPendingEditPreservesRenderedComposite() throws {
        let editableImage = try makeEditableImage(width: 2, height: 2)
        let baseLayer = try XCTUnwrap(editableImage.layers.first)
        baseLayer.bitmap.setColor(color(red: 1, green: 0, blue: 0), atX: 0, y: 0)
        let overlayLayer = editableImage.addLayer(name: "Overlay")
        overlayLayer.bitmap.setColor(color(red: 0, green: 0, blue: 1), atX: 1, y: 1)
        let renderedComposite = editableImage.nsImage

        XCTAssertTrue(editableImage.setActiveLayer(id: baseLayer.id))

        XCTAssertTrue(
            editableImage.nsImage === renderedComposite,
            "Selecting a different editing layer does not change the rendered pixels"
        )
    }

    /// Selecting a layer without editing its pixels does not increment that layer's content revision.
    func testSwitchingLayersDoesNotIncrementContentRevision() throws {
        let editableImage = try makeEditableImage(width: 2, height: 2)
        let baseLayer = try XCTUnwrap(editableImage.layers.first)
        let overlayLayer = editableImage.addLayer(name: "Overlay")
        let overlayRevision = editableImage.revision

        XCTAssertTrue(editableImage.setActiveLayer(id: baseLayer.id))
        let baseRevision = editableImage.revision
        XCTAssertTrue(editableImage.setActiveLayer(id: overlayLayer.id))

        XCTAssertEqual(editableImage.revision, overlayRevision)
        XCTAssertTrue(editableImage.setActiveLayer(id: baseLayer.id))
        XCTAssertEqual(editableImage.revision, baseRevision)
    }

    /// Switching layers commits a floating paste to its original layer before activating the target.
    func testSwitchingLayersCommitsFloatingPasteToOriginalLayer() throws {
        let editableImage = try makeEditableImage(width: 3, height: 1)
        let originalLayer = try XCTUnwrap(editableImage.layers.first)
        let targetLayer = editableImage.addLayer(name: "Target")
        XCTAssertTrue(editableImage.setActiveLayer(id: originalLayer.id))

        let blue = color(red: 0, green: 0, blue: 1)
        let pasteSource = try makeBitmap(width: 1, height: 1)
        pasteSource.setColor(blue, atX: 0, y: 0)
        let paste = try XCTUnwrap(editableImage.beginPixelPaste(pasteSource))
        editableImage.setFloatingPixelPaste(paste)
        XCTAssertTrue(editableImage.floatingPixelPaste === paste)
        assertColor(blue, equals: paste.pixelRegion.colorAt(x: 0, y: 0))
        XCTAssertEqual(try XCTUnwrap(originalLayer.bitmap.colorAt(x: 1, y: 0)).alphaComponent, 0, accuracy: 0.01)

        XCTAssertTrue(editableImage.setActiveLayer(id: targetLayer.id))

        XCTAssertEqual(editableImage.activeLayerID, targetLayer.id)
        XCTAssertNil(editableImage.floatingPixelPaste)
        XCTAssertTrue(editableImage.setActiveLayer(id: originalLayer.id))
        XCTAssertNil(editableImage.floatingPixelPaste)
        assertColor(blue, equals: originalLayer.bitmap.colorAt(x: 1, y: 0))
        XCTAssertEqual(try XCTUnwrap(originalLayer.bitmap.colorAt(x: 0, y: 0)).alphaComponent, 0, accuracy: 0.01)
    }

    /// Deleting the active layer discards its floating paste and selects the remaining layer.
    func testDeletingActiveLayerDiscardsFloatingPasteAndSelectsRemainingLayer() throws {
        let editableImage = try makeEditableImage(width: 3, height: 1)
        let remainingLayer = try XCTUnwrap(editableImage.layers.first)
        let red = color(red: 1, green: 0, blue: 0)
        for x in 0..<3 {
            remainingLayer.bitmap.setColor(red, atX: x, y: 0)
        }
        let remainingSamples = try XCTUnwrap(pixelSamples(atX: 1, y: 0, in: remainingLayer.bitmap))
        let deletedLayer = editableImage.addLayer(name: "Paste Preview")

        let pasteSource = try makeBitmap(width: 1, height: 1)
        pasteSource.setColor(color(red: 0, green: 0, blue: 1), atX: 0, y: 0)
        let paste = try XCTUnwrap(editableImage.beginPixelPaste(pasteSource))
        editableImage.setFloatingPixelPaste(paste)
        XCTAssertTrue(editableImage.floatingPixelPaste === paste)
        assertColor(color(red: 0, green: 0, blue: 1), equals: paste.pixelRegion.colorAt(x: 0, y: 0))
        XCTAssertEqual(try XCTUnwrap(deletedLayer.bitmap.colorAt(x: 1, y: 0)).alphaComponent, 0, accuracy: 0.01)

        XCTAssertTrue(editableImage.deleteLayer(id: deletedLayer.id))

        XCTAssertEqual(editableImage.layers.map(\.id), [remainingLayer.id])
        XCTAssertEqual(editableImage.activeLayerID, remainingLayer.id)
        XCTAssertNil(editableImage.floatingPixelPaste)
        XCTAssertNil(editableImage.selectionAfterHistoryAction)
        XCTAssertEqual(try XCTUnwrap(pixelSamples(atX: 1, y: 0, in: remainingLayer.bitmap)), remainingSamples)
        XCTAssertEqual(try XCTUnwrap(deletedLayer.bitmap.colorAt(x: 1, y: 0)).alphaComponent, 0, accuracy: 0.01)
        assertColor(red, equals: try XCTUnwrap(editableImage.compositedBitmap()).colorAt(x: 1, y: 0))
    }

    /// Layer visibility and bottom-to-top ordering determine source-over compositing.
    func testCompositedBitmapRespectsVisibilityAndLayerOrder() throws {
        let editableImage = try makeEditableImage(width: 1, height: 1)
        let lowerLayer = try XCTUnwrap(editableImage.layers.first)
        let red = color(red: 1, green: 0, blue: 0)
        let blue = color(red: 0, green: 0, blue: 1)
        lowerLayer.bitmap.setColor(red, atX: 0, y: 0)
        editableImage.addLayer(name: "Blue")
        let upperLayer = try XCTUnwrap(editableImage.layers.last)
        upperLayer.bitmap.setColor(blue, atX: 0, y: 0)

        var composite = try XCTUnwrap(editableImage.compositedBitmap())
        assertColor(blue, equals: composite.colorAt(x: 0, y: 0))

        XCTAssertTrue(editableImage.setLayerVisibility(id: upperLayer.id, isVisible: false))
        composite = try XCTUnwrap(editableImage.compositedBitmap())
        assertColor(red, equals: composite.colorAt(x: 0, y: 0))

        XCTAssertTrue(editableImage.setLayerVisibility(id: upperLayer.id, isVisible: true))
        XCTAssertTrue(editableImage.moveLayer(id: upperLayer.id, toIndex: 0))
        composite = try XCTUnwrap(editableImage.compositedBitmap())
        assertColor(red, equals: composite.colorAt(x: 0, y: 0))
    }

    /// Translucent layers use source-over color and alpha when composited over opaque and transparent pixels.
    func testCompositedBitmapUsesSourceOverForTranslucentPixels() throws {
        let opaqueDocument = try makeEditableImage(width: 1, height: 1)
        let baseLayer = try XCTUnwrap(opaqueDocument.layers.first)
        baseLayer.bitmap.setColor(color(red: 1, green: 0, blue: 0), atX: 0, y: 0)
        let translucentBlueLayer = opaqueDocument.addLayer(name: "Translucent blue")
        translucentBlueLayer.bitmap.setColor(
            NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 0.5),
            atX: 0,
            y: 0
        )

        let opaqueComposite = try XCTUnwrap(opaqueDocument.compositedBitmap())
        assertColor(
            NSColor(deviceRed: 0.5, green: 0, blue: 0.5, alpha: 1),
            equals: opaqueComposite.colorAt(x: 0, y: 0)
        )

        let transparentDocument = try makeEditableImage(width: 1, height: 1)
        let transparentBlueLayer = transparentDocument.addLayer(name: "Translucent blue")
        transparentBlueLayer.bitmap.setColor(
            NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 0.5),
            atX: 0,
            y: 0
        )

        let transparentComposite = try XCTUnwrap(transparentDocument.compositedBitmap())
        assertColor(
            NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 0.5),
            equals: transparentComposite.colorAt(x: 0, y: 0)
        )
    }

    /// Layer opacity defaults to full strength and changes the visible composite without changing source pixels.
    func testLayerOpacityChangesCompositeAndPreservesLayerPixels() throws {
        let editableImage = try makeEditableImage(width: 1, height: 1)
        let baseLayer = try XCTUnwrap(editableImage.layers.first)
        baseLayer.bitmap.setColor(color(red: 1, green: 0, blue: 0), atX: 0, y: 0)
        let overlay = editableImage.addLayer(name: "Blue")
        overlay.bitmap.setColor(color(red: 0, green: 0, blue: 1), atX: 0, y: 0)
        let sourceSamples = try XCTUnwrap(pixelSamples(atX: 0, y: 0, in: overlay.bitmap))

        XCTAssertEqual(overlay.opacity, 1, accuracy: 0.0001)
        XCTAssertTrue(editableImage.setLayerOpacity(id: overlay.id, opacity: 0.5))

        let composite = try XCTUnwrap(editableImage.compositedBitmap())
        assertColor(color(red: 0.5, green: 0, blue: 0.5), equals: composite.colorAt(x: 0, y: 0))
        XCTAssertEqual(try XCTUnwrap(pixelSamples(atX: 0, y: 0, in: overlay.bitmap)), sourceSamples)
    }

    /// Opacity changes are undoable and redoable as layer-stack edits.
    func testLayerOpacityParticipatesInUndoAndRedo() throws {
        let editableImage = try makeEditableImage(width: 1, height: 1)
        let layer = try XCTUnwrap(editableImage.layers.first)

        XCTAssertTrue(editableImage.setLayerOpacity(id: layer.id, opacity: 0.35))
        XCTAssertEqual(layer.opacity, 0.35, accuracy: 0.0001)
        XCTAssertTrue(editableImage.undoPixelMove())
        XCTAssertEqual(layer.opacity, 1, accuracy: 0.0001)
        XCTAssertTrue(editableImage.redoPixelMove())
        XCTAssertEqual(layer.opacity, 0.35, accuracy: 0.0001)
    }

    /// History entries expose a labeled, symbol-backed timeline and move the current marker on selection.
    func testHistoryEntriesDescribeCanvasFlipAndTrackCurrentState() throws {
        let image = try makeEditableImage(width: 2, height: 1)

        var entries = image.historyEntries
        XCTAssertEqual(entries.map(\.title), ["Opened Image"])
        XCTAssertEqual(entries.map(\.symbol), ["photo"])
        XCTAssertTrue(entries[0].isCurrent)

        XCTAssertTrue(image.flipCanvas(horizontally: true))
        entries = image.historyEntries
        XCTAssertEqual(entries.map(\.title), ["Opened Image", "Flip Horizontal"])
        XCTAssertEqual(entries.map(\.symbol), ["photo", "arrow.left.and.right"])
        XCTAssertFalse(entries[0].isCurrent)
        XCTAssertTrue(entries[1].isCurrent)

        XCTAssertTrue(image.selectHistoryEntry(id: entries[0].id))
        entries = image.historyEntries
        XCTAssertTrue(entries[0].isCurrent)
        XCTAssertFalse(entries[1].isCurrent)
    }

    /// Repeated live opacity updates appear as one history action after the adjustment finishes.
    func testHistoryEntriesGroupLiveOpacityAdjustmentIntoOneAction() throws {
        let image = try makeEditableImage(width: 1, height: 1)
        let layer = try XCTUnwrap(image.layers.first)

        image.beginLayerOpacityAdjustment(id: layer.id)
        XCTAssertTrue(image.setLayerOpacity(id: layer.id, opacity: 0.8))
        XCTAssertTrue(image.setLayerOpacity(id: layer.id, opacity: 0.6))
        XCTAssertTrue(image.setLayerOpacity(id: layer.id, opacity: 0.4))
        image.finishLayerOpacityAdjustment()

        let entries = image.historyEntries
        XCTAssertEqual(entries.map(\.title), ["Opened Image", "Layer Opacity"])
        XCTAssertEqual(entries.map(\.symbol), ["photo", "circle.lefthalf.filled"])
        XCTAssertFalse(entries[0].isCurrent)
        XCTAssertTrue(entries[1].isCurrent)
    }

    /// History selection rejects invalid IDs and jumps across multiple undo and redo steps.
    func testHistorySelectionRejectsInvalidIDsAndJumpsAcrossMultipleSteps() throws {
        let image = try makeEditableImage(width: 2, height: 1)
        let layer = try XCTUnwrap(image.layers.first)
        let secondLayer = image.addLayer(name: "Overlay")
        XCTAssertTrue(image.setLayerOpacity(id: secondLayer.id, opacity: 0.5))
        XCTAssertTrue(image.flipCanvas(horizontally: true))
        XCTAssertTrue(image.flipLayer(id: layer.id, horizontally: false))

        XCTAssertFalse(image.selectHistoryEntry(id: -1))
        XCTAssertFalse(image.selectHistoryEntry(id: 99))
        XCTAssertEqual(image.historyEntries.filter(\.isCurrent).map(\.title), ["Flip Layer Vertical"])

        XCTAssertTrue(image.selectHistoryEntry(id: 1), "Jumping backward should undo several newer actions")
        XCTAssertEqual(image.historyEntries.filter(\.isCurrent).map(\.title), ["Add Layer"])
        XCTAssertEqual(secondLayer.opacity, 1, accuracy: 0.0001)

        XCTAssertTrue(image.selectHistoryEntry(id: 3), "Jumping forward should redo multiple actions")
        XCTAssertEqual(image.historyEntries.filter(\.isCurrent).map(\.title), ["Flip Horizontal"])
        XCTAssertEqual(secondLayer.opacity, 0.5, accuracy: 0.0001)
    }

    /// Reordering finishes a live opacity change, which remains undoable after the stack move.
    func testReorderingLayerFinishesLiveOpacityAdjustment() throws {
        let editableImage = try makeEditableImage(width: 1, height: 1)
        let lowerLayer = try XCTUnwrap(editableImage.layers.first)
        let upperLayer = editableImage.addLayer(name: "Upper")

        editableImage.beginLayerOpacityAdjustment(id: upperLayer.id)
        XCTAssertTrue(editableImage.setLayerOpacity(id: upperLayer.id, opacity: 0.4))
        XCTAssertTrue(editableImage.moveLayer(id: upperLayer.id, toIndex: 0))
        XCTAssertEqual(editableImage.layers.map(\.id), [upperLayer.id, lowerLayer.id])

        XCTAssertTrue(editableImage.undoPixelMove(), "Undo should restore the opacity")
        XCTAssertEqual(upperLayer.opacity, 1, accuracy: 0.0001)
        XCTAssertEqual(editableImage.layers.map(\.id), [upperLayer.id, lowerLayer.id])

        XCTAssertTrue(editableImage.redoPixelMove(), "Redo should restore the opacity")
        XCTAssertEqual(upperLayer.opacity, 0.4, accuracy: 0.0001)
        XCTAssertEqual(editableImage.layers.map(\.id), [upperLayer.id, lowerLayer.id])
    }

    /// Editing opacity on an inactive layer preserves the active target and updates compositing.
    func testChangingInactiveLayerOpacityPreservesActiveLayerAndUpdatesComposite() throws {
        let editableImage = try makeEditableImage(width: 1, height: 1)
        let lowerLayer = try XCTUnwrap(editableImage.layers.first)
        lowerLayer.bitmap.setColor(color(red: 1, green: 0, blue: 0), atX: 0, y: 0)
        let upperLayer = editableImage.addLayer(name: "Upper")
        upperLayer.bitmap.setColor(color(red: 0, green: 0, blue: 1), atX: 0, y: 0)
        XCTAssertTrue(editableImage.setActiveLayer(id: lowerLayer.id))

        XCTAssertTrue(editableImage.setLayerOpacity(id: upperLayer.id, opacity: 0.5))

        XCTAssertEqual(editableImage.activeLayerID, lowerLayer.id)
        assertColor(color(red: 0.5, green: 0, blue: 0.5), equals: try XCTUnwrap(editableImage.compositedBitmap()).colorAt(x: 0, y: 0))
    }

    /// Invalid opacity inputs are safely clamped or rejected without changing a layer to a non-finite value.
    func testLayerOpacityRejectsNonfiniteAndClampsFiniteValues() throws {
        let editableImage = try makeEditableImage(width: 1, height: 1)
        let layer = try XCTUnwrap(editableImage.layers.first)

        XCTAssertFalse(editableImage.setLayerOpacity(id: layer.id, opacity: .nan))
        XCTAssertEqual(layer.opacity, 1, accuracy: 0.0001)
        XCTAssertTrue(editableImage.setLayerOpacity(id: layer.id, opacity: -0.5))
        XCTAssertEqual(layer.opacity, 0, accuracy: 0.0001)
        XCTAssertTrue(editableImage.setLayerOpacity(id: layer.id, opacity: 1.5))
        XCTAssertEqual(layer.opacity, 1, accuracy: 0.0001)
    }

    /// Layer flips target the requested layer and participate in document undo and redo.
    func testLayerFlipHorizontalAndVerticalAreUndoable() throws {
        let image = try makeEditableImage(width: 2, height: 2)
        let background = try XCTUnwrap(image.layers.first)
        background.bitmap.setColor(color(red: 1, green: 0, blue: 0), atX: 0, y: 0)
        let upper = image.addLayer(name: "Upper")
        upper.bitmap.setColor(color(red: 0, green: 0, blue: 1), atX: 0, y: 0)
        let activeID = image.activeLayerID

        XCTAssertTrue(image.flipLayer(id: background.id, horizontally: true))
        assertColor(color(red: 1, green: 0, blue: 0), equals: background.bitmap.colorAt(x: 1, y: 0))
        XCTAssertEqual(image.activeLayerID, activeID)
        XCTAssertTrue(image.undoPixelMove())
        assertColor(color(red: 1, green: 0, blue: 0), equals: background.bitmap.colorAt(x: 0, y: 0))
        XCTAssertTrue(image.redoPixelMove())
        assertColor(color(red: 1, green: 0, blue: 0), equals: background.bitmap.colorAt(x: 1, y: 0))
        XCTAssertEqual(try XCTUnwrap(background.bitmap.colorAt(x: 1, y: 0)).alphaComponent, 1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(upper.bitmap.colorAt(x: 0, y: 0)).alphaComponent, 1, accuracy: 0.01,
                       "Flipping the background must leave the upper layer untouched")

        XCTAssertTrue(image.flipLayer(id: upper.id, horizontally: false))
        assertColor(color(red: 0, green: 0, blue: 1), equals: upper.bitmap.colorAt(x: 0, y: 1))
        XCTAssertEqual(image.activeLayerID, activeID)
    }

    /// Canvas flips transform every layer, preserve dimensions and active layer, and support undo and redo.
    func testCanvasFlipsTransformAllLayersAndAreUndoable() throws {
        let image = try makeEditableImage(width: 3, height: 2)
        let background = try XCTUnwrap(image.layers.first)
        background.bitmap.setColor(color(red: 1, green: 0, blue: 0), atX: 0, y: 0)
        let upper = image.addLayer(name: "Upper")
        upper.bitmap.setColor(color(red: 0, green: 0, blue: 1), atX: 2, y: 1)
        let activeID = image.activeLayerID

        XCTAssertTrue(image.flipCanvas(horizontally: true))
        assertColor(color(red: 1, green: 0, blue: 0), equals: background.bitmap.colorAt(x: 2, y: 0))
        assertColor(color(red: 0, green: 0, blue: 1), equals: upper.bitmap.colorAt(x: 0, y: 1))
        XCTAssertEqual(background.bitmap.pixelsWide, 3)
        XCTAssertEqual(background.bitmap.pixelsHigh, 2)
        XCTAssertEqual(image.activeLayerID, activeID)

        XCTAssertTrue(image.undoPixelMove())
        assertColor(color(red: 1, green: 0, blue: 0), equals: background.bitmap.colorAt(x: 0, y: 0))
        assertColor(color(red: 0, green: 0, blue: 1), equals: upper.bitmap.colorAt(x: 2, y: 1))
        XCTAssertTrue(image.redoPixelMove())
        assertColor(color(red: 1, green: 0, blue: 0), equals: background.bitmap.colorAt(x: 2, y: 0))
        assertColor(color(red: 0, green: 0, blue: 1), equals: upper.bitmap.colorAt(x: 0, y: 1))

        XCTAssertTrue(image.flipCanvas(horizontally: false))
        assertColor(color(red: 1, green: 0, blue: 0), equals: background.bitmap.colorAt(x: 2, y: 1))
        assertColor(color(red: 0, green: 0, blue: 1), equals: upper.bitmap.colorAt(x: 0, y: 0))
        XCTAssertEqual(image.activeLayerID, activeID)
    }

    /// Alpha-first RGB pixels retain their channel order and source-over values in a layer composite.
    func testCompositingAlphaFirstPremultipliedRGBPreservesColorsAndAlpha() throws {
        let source = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 1,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bitmapFormat: [.alphaFirst], bytesPerRow: 0, bitsPerPixel: 32
        ))
        let sourceData = try XCTUnwrap(source.bitmapData)
        let sourceSamples: [UInt8] = [255, 204, 51, 102, 128, 102, 26, 51, 0, 0, 0, 0, 64, 0, 64, 0]
        sourceSamples.withUnsafeBufferPointer { samples in
            if let base = samples.baseAddress { sourceData.update(from: base, count: samples.count) }
        }
        let image = NSImage(size: NSSize(width: 4, height: 1))
        image.addRepresentation(source)
        let editable = try XCTUnwrap(EditableImage(document: ImageDocument(image: image, sourceURL: nil)))
        let top = try XCTUnwrap(editable.layers.first)
        let bottom = editable.addLayer(name: "Blue background")
        let bottomData = try XCTUnwrap(bottom.bitmap.bitmapData)
        let background: [UInt8] = [0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 0, 0]
        background.withUnsafeBufferPointer { samples in
            if let base = samples.baseAddress { bottomData.update(from: base, count: samples.count) }
        }
        XCTAssertTrue(editable.moveLayer(id: bottom.id, toIndex: 0))
        XCTAssertEqual(editable.layers.map(\.id), [bottom.id, top.id])

        let composite = try XCTUnwrap(editable.compositedBitmap())
        let result = try XCTUnwrap(composite.bitmapData)
        let expected: [[Int]] = [[204, 51, 102, 255], [102, 26, 178, 255], [0, 0, 255, 255], [0, 255, 0, 64]]
        for (x, pixel) in expected.enumerated() {
            for channel in 0..<4 {
                XCTAssertEqual(Int(result[x * 4 + channel]), pixel[channel], accuracy: 2,
                               "Pixel \(x), channel \(channel)")
            }
        }
    }

    /// Straight alpha-first RGB samples are blended once, including over transparent pixels.
    func testCompositingAlphaFirstNonpremultipliedRGBPreservesColorsAndAlpha() throws {
        let source = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 1,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bitmapFormat: [.alphaFirst, .alphaNonpremultiplied],
            bytesPerRow: 0, bitsPerPixel: 32
        ))
        let sourceData = try XCTUnwrap(source.bitmapData)
        let sourceSamples: [UInt8] = [255, 204, 51, 102, 128, 204, 51, 102, 0, 204, 51, 102, 64, 0, 255, 0]
        sourceSamples.withUnsafeBufferPointer { samples in
            if let base = samples.baseAddress { sourceData.update(from: base, count: samples.count) }
        }
        let image = NSImage(size: NSSize(width: 4, height: 1))
        image.addRepresentation(source)
        let editable = try XCTUnwrap(EditableImage(document: ImageDocument(image: image, sourceURL: nil)))
        let top = try XCTUnwrap(editable.layers.first)
        let bottom = editable.addLayer(name: "Blue background")
        let bottomData = try XCTUnwrap(bottom.bitmap.bitmapData)
        let background: [UInt8] = [0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 0, 0]
        background.withUnsafeBufferPointer { samples in
            if let base = samples.baseAddress { bottomData.update(from: base, count: samples.count) }
        }
        XCTAssertTrue(editable.moveLayer(id: bottom.id, toIndex: 0))
        XCTAssertEqual(editable.layers.map(\.id), [bottom.id, top.id])

        let composite = try XCTUnwrap(editable.compositedBitmap())
        let result = try XCTUnwrap(composite.bitmapData)
        let expected: [[Int]] = [[204, 51, 102, 255], [102, 26, 178, 255], [0, 0, 255, 255], [0, 255, 0, 64]]
        for (x, pixel) in expected.enumerated() {
            for channel in 0..<4 {
                XCTAssertEqual(Int(result[x * 4 + channel]), pixel[channel], accuracy: 2,
                               "Pixel \(x), channel \(channel)")
            }
        }
    }

    /// PNG export preserves source-over RGB and alpha values for a translucent layer.
    func testPNGExportPreservesTranslucentSourceOverPixelSamples() throws {
        let editableImage = try makeEditableImage(width: 1, height: 1)
        let baseLayer = try XCTUnwrap(editableImage.layers.first)
        baseLayer.bitmap.setColor(color(red: 1, green: 0, blue: 0), atX: 0, y: 0)
        let translucentBlueLayer = editableImage.addLayer(name: "Translucent blue")
        translucentBlueLayer.bitmap.setColor(
            NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 0.5),
            atX: 0,
            y: 0
        )

        let data = try XCTUnwrap(ImageExporter.pngData(from: editableImage))
        let exported = try XCTUnwrap(NSBitmapImageRep(data: data))
        let samples = try XCTUnwrap(pixelSamples(atX: 0, y: 0, in: exported))
        XCTAssertEqual(samples.count, 4)
        XCTAssertEqual(samples[0], 128, accuracy: 2)
        XCTAssertEqual(samples[1], 0, accuracy: 1)
        XCTAssertEqual(samples[2], 128, accuracy: 2)
        XCTAssertEqual(samples[3], 255, accuracy: 1)
    }

    /// Histories across every layer share one configurable document-wide retained-memory budget.
    func testUndoMemoryBudgetIsSharedAcrossLayers() throws {
        let editableImage = try makeEditableImage(width: 8, height: 1, undoMemoryLimitInBytes: 192)
        let firstLayer = try XCTUnwrap(editableImage.layers.first)
        firstLayer.bitmap.setColor(color(red: 1, green: 0, blue: 0), atX: 0, y: 0)
        try commitOnePixelMove(editableImage, fromX: 0, byX: 1)

        let secondLayer = editableImage.addLayer(name: "Second")
        secondLayer.bitmap.setColor(color(red: 0, green: 1, blue: 0), atX: 2, y: 0)
        try commitOnePixelMove(editableImage, fromX: 2, byX: 1)

        let thirdLayer = editableImage.addLayer(name: "Third")
        thirdLayer.bitmap.setColor(color(red: 0, green: 0, blue: 1), atX: 4, y: 0)
        try commitOnePixelMove(editableImage, fromX: 4, byX: 1)

        XCTAssertLessThanOrEqual(editableImage.retainedUndoMemoryInBytes, 192)
        XCTAssertGreaterThan(editableImage.retainedUndoMemoryInBytes, 0)
    }

    /// PNG export flattens visible layers in stack order without changing the layer data.
    func testPNGExportFlattensVisibleLayers() throws {
        let editableImage = try makeEditableImage(width: 1, height: 1)
        let lowerLayer = try XCTUnwrap(editableImage.layers.first)
        let red = color(red: 1, green: 0, blue: 0)
        let blue = color(red: 0, green: 0, blue: 1)
        lowerLayer.bitmap.setColor(red, atX: 0, y: 0)
        editableImage.addLayer(name: "Blue")
        let upperLayer = try XCTUnwrap(editableImage.layers.last)
        upperLayer.bitmap.setColor(blue, atX: 0, y: 0)
        XCTAssertTrue(editableImage.setLayerVisibility(id: upperLayer.id, isVisible: false))
        let expectedComposite = try XCTUnwrap(editableImage.compositedBitmap())
        let expectedSamples = try XCTUnwrap(pixelSamples(atX: 0, y: 0, in: expectedComposite))
        let hiddenLayerSamples = try XCTUnwrap(pixelSamples(atX: 0, y: 0, in: upperLayer.bitmap))

        let data = try XCTUnwrap(ImageExporter.pngData(from: editableImage))
        let exported = try XCTUnwrap(NSBitmapImageRep(data: data))

        XCTAssertEqual(exported.pixelsWide, 1)
        XCTAssertEqual(exported.pixelsHigh, 1)
        XCTAssertEqual(try XCTUnwrap(pixelSamples(atX: 0, y: 0, in: exported)), expectedSamples)
        XCTAssertEqual(try XCTUnwrap(pixelSamples(atX: 0, y: 0, in: upperLayer.bitmap)), hiddenLayerSamples)
    }

    /// Hidden active layers do not contribute a floating move to the PNG composite.
    func testPNGExportExcludesFloatingMoveFromHiddenActiveLayer() throws {
        let editableImage = try makeEditableImage(width: 3, height: 1)
        let lowerLayer = try XCTUnwrap(editableImage.layers.first)
        let red = color(red: 1, green: 0, blue: 0)
        for x in 0..<3 {
            lowerLayer.bitmap.setColor(red, atX: x, y: 0)
        }

        let upperLayer = editableImage.addLayer(name: "Overlay")
        upperLayer.bitmap.setColor(color(red: 0, green: 0, blue: 1), atX: 0, y: 0)
        let selection = Selection(
            x: 0,
            y: 0,
            geometry: try XCTUnwrap(SelectionGeometry(width: 1, height: 1))
        )
        let move = try XCTUnwrap(editableImage.beginPixelMove(in: selection))
        _ = move.setOffset(byX: 1, byY: 0)
        editableImage.setFloatingPixelMove(move)
        XCTAssertTrue(editableImage.setLayerVisibility(id: upperLayer.id, isVisible: false))
        let expected = try XCTUnwrap(editableImage.compositedBitmap())

        let data = try XCTUnwrap(ImageExporter.pngData(from: editableImage))
        let exported = try XCTUnwrap(NSBitmapImageRep(data: data))

        for x in 0..<3 {
            XCTAssertEqual(
                try XCTUnwrap(pixelSamples(atX: x, y: 0, in: exported)),
                try XCTUnwrap(pixelSamples(atX: x, y: 0, in: expected))
            )
        }
    }

    /// Hidden active layers do not contribute a floating paste to the PNG composite.
    func testPNGExportExcludesFloatingPasteFromHiddenActiveLayer() throws {
        let editableImage = try makeEditableImage(width: 3, height: 1)
        let lowerLayer = try XCTUnwrap(editableImage.layers.first)
        for x in 0..<3 {
            lowerLayer.bitmap.setColor(color(red: 1, green: 0, blue: 0), atX: x, y: 0)
        }
        let upperLayer = editableImage.addLayer(name: "Overlay")
        let pasteSource = try makeBitmap(width: 1, height: 1)
        pasteSource.setColor(color(red: 0, green: 0, blue: 1), atX: 0, y: 0)
        let paste = try XCTUnwrap(editableImage.beginPixelPaste(pasteSource))
        editableImage.setFloatingPixelPaste(paste)
        XCTAssertTrue(editableImage.setLayerVisibility(id: upperLayer.id, isVisible: false))
        let expected = try XCTUnwrap(editableImage.compositedBitmap())

        let data = try XCTUnwrap(ImageExporter.pngData(from: editableImage))
        let exported = try XCTUnwrap(NSBitmapImageRep(data: data))

        for x in 0..<3 {
            XCTAssertEqual(
                try XCTUnwrap(pixelSamples(atX: x, y: 0, in: exported)),
                try XCTUnwrap(pixelSamples(atX: x, y: 0, in: expected))
            )
        }
    }

    /// Pixel edits affect only the active layer and expose lower-layer pixels at cleared areas.
    func testPixelMoveEditsOnlyActiveLayer() throws {
        let editableImage = try makeEditableImage(width: 3, height: 1)
        let lowerLayer = try XCTUnwrap(editableImage.layers.first)
        let red = color(red: 1, green: 0, blue: 0)
        let blue = color(red: 0, green: 0, blue: 1)
        for x in 0..<3 {
            lowerLayer.bitmap.setColor(red, atX: x, y: 0)
        }

        editableImage.addLayer(name: "Blue")
        let upperLayer = try XCTUnwrap(editableImage.layers.last)
        upperLayer.bitmap.setColor(blue, atX: 0, y: 0)
        let compositeBeforeMove = try XCTUnwrap(editableImage.compositedBitmap())
        assertColor(blue, equals: compositeBeforeMove.colorAt(x: 0, y: 0))
        let selection = Selection(
            x: 0,
            y: 0,
            geometry: try XCTUnwrap(SelectionGeometry(width: 1, height: 1))
        )

        XCTAssertEqual(editableImage.movePixels(in: selection, byX: 1, byY: 0), PixelOffset(x: 1, y: 0))

        let sourceAlpha = try XCTUnwrap(upperLayer.bitmap.colorAt(x: 0, y: 0)).alphaComponent
        XCTAssertEqual(sourceAlpha, 0, accuracy: 0.01)
        assertColor(blue, equals: upperLayer.bitmap.colorAt(x: 1, y: 0))
        assertColor(red, equals: lowerLayer.bitmap.colorAt(x: 0, y: 0))
        assertColor(red, equals: lowerLayer.bitmap.colorAt(x: 1, y: 0))
        let compositeAfterMove = try XCTUnwrap(editableImage.compositedBitmap())
        assertColor(red, equals: compositeAfterMove.colorAt(x: 0, y: 0))
        assertColor(blue, equals: compositeAfterMove.colorAt(x: 1, y: 0))
    }

    /// A floating move on a lower layer stays behind opaque pixels on visible upper layers.
    func testFloatingMovePreviewKeepsUpperLayerAboveLowerLayerMove() throws {
        let editableImage = try makeEditableImage(width: 2, height: 1)
        let lowerLayer = try XCTUnwrap(editableImage.layers.first)
        let movedRed = color(red: 1, green: 0, blue: 0)
        let underlayGreen = color(red: 0, green: 1, blue: 0)
        let upperBlue = color(red: 0, green: 0, blue: 1)
        lowerLayer.bitmap.setColor(movedRed, atX: 0, y: 0)
        lowerLayer.bitmap.setColor(underlayGreen, atX: 1, y: 0)
        let upperLayer = editableImage.addLayer(name: "Upper")
        upperLayer.bitmap.setColor(upperBlue, atX: 1, y: 0)
        XCTAssertTrue(editableImage.setActiveLayer(id: lowerLayer.id))
        let lowerSourceBefore = try XCTUnwrap(pixelSamples(atX: 0, y: 0, in: lowerLayer.bitmap))
        let lowerDestinationBefore = try XCTUnwrap(pixelSamples(atX: 1, y: 0, in: lowerLayer.bitmap))
        let upperPixelsBefore = try XCTUnwrap(pixelSamples(atX: 1, y: 0, in: upperLayer.bitmap))
        let selection = Selection(
            x: 0,
            y: 0,
            geometry: try XCTUnwrap(SelectionGeometry(width: 1, height: 1))
        )
        let session = try XCTUnwrap(editableImage.beginPixelMove(in: selection))
        _ = session.setOffset(byX: 1, byY: 0)
        editableImage.setFloatingPixelMove(session)

        let preview = try XCTUnwrap(editableImage.compositedBitmap(forPixelMovePreview: session))

        assertColor(upperBlue, equals: preview.colorAt(x: 1, y: 0))
        XCTAssertEqual(try XCTUnwrap(pixelSamples(atX: 0, y: 0, in: lowerLayer.bitmap)), lowerSourceBefore)
        XCTAssertEqual(try XCTUnwrap(pixelSamples(atX: 1, y: 0, in: lowerLayer.bitmap)), lowerDestinationBefore)
        XCTAssertEqual(try XCTUnwrap(pixelSamples(atX: 1, y: 0, in: upperLayer.bitmap)), upperPixelsBefore)
    }

    /// A floating move on an upper layer remains above lower-layer pixels and does not mutate either layer.
    func testFloatingMovePreviewKeepsUpperLayerMoveAboveLowerLayer() throws {
        let editableImage = try makeEditableImage(width: 2, height: 1)
        let lowerLayer = try XCTUnwrap(editableImage.layers.first)
        let lowerGreen = color(red: 0, green: 1, blue: 0)
        let movedBlue = color(red: 0, green: 0, blue: 1)
        lowerLayer.bitmap.setColor(lowerGreen, atX: 0, y: 0)
        lowerLayer.bitmap.setColor(lowerGreen, atX: 1, y: 0)
        let upperLayer = editableImage.addLayer(name: "Upper")
        upperLayer.bitmap.setColor(movedBlue, atX: 0, y: 0)
        let lowerSourceBefore = try XCTUnwrap(pixelSamples(atX: 0, y: 0, in: lowerLayer.bitmap))
        let lowerDestinationBefore = try XCTUnwrap(pixelSamples(atX: 1, y: 0, in: lowerLayer.bitmap))
        let upperPixelsBefore = try XCTUnwrap(pixelSamples(atX: 0, y: 0, in: upperLayer.bitmap))
        XCTAssertTrue(editableImage.setActiveLayer(id: upperLayer.id))
        let selection = Selection(
            x: 0,
            y: 0,
            geometry: try XCTUnwrap(SelectionGeometry(width: 1, height: 1))
        )
        let session = try XCTUnwrap(editableImage.beginPixelMove(in: selection))
        _ = session.setOffset(byX: 1, byY: 0)
        editableImage.setFloatingPixelMove(session)

        let preview = try XCTUnwrap(editableImage.compositedBitmap(forPixelMovePreview: session))

        assertColor(movedBlue, equals: preview.colorAt(x: 1, y: 0))
        XCTAssertEqual(try XCTUnwrap(pixelSamples(atX: 0, y: 0, in: lowerLayer.bitmap)), lowerSourceBefore)
        XCTAssertEqual(try XCTUnwrap(pixelSamples(atX: 1, y: 0, in: lowerLayer.bitmap)), lowerDestinationBefore)
        XCTAssertEqual(try XCTUnwrap(pixelSamples(atX: 0, y: 0, in: upperLayer.bitmap)), upperPixelsBefore)
    }

    /// A floating paste on a lower layer stays behind opaque pixels on visible upper layers.
    func testFloatingPastePreviewKeepsUpperLayerAboveLowerLayerPaste() throws {
        let editableImage = try makeEditableImage(width: 4, height: 1)
        let baseLayer = try XCTUnwrap(editableImage.layers.first)
        let copiedRed = color(red: 1, green: 0, blue: 0)
        let upperBlue = color(red: 0, green: 0, blue: 1)
        baseLayer.bitmap.setColor(copiedRed, atX: 0, y: 0)
        let copiedPixels = try XCTUnwrap(editableImage.copyPixels(in: Selection(
            x: 0,
            y: 0,
            geometry: try XCTUnwrap(SelectionGeometry(width: 1, height: 1))
        )))

        let layer2 = editableImage.addLayer(name: "Layer 2")
        layer2.bitmap.setColor(upperBlue, atX: 2, y: 0)
        let layer3 = editableImage.addLayer(name: "Layer 3")
        XCTAssertTrue(editableImage.moveLayer(id: layer3.id, toIndex: 1))
        XCTAssertEqual(editableImage.layers.map(\.id), [baseLayer.id, layer3.id, layer2.id])

        let paste = try XCTUnwrap(editableImage.beginPixelPaste(copiedPixels))
        XCTAssertEqual(paste.destinationRectangle.x, 1)
        _ = paste.setOffset(byX: 1, byY: 0)
        editableImage.setFloatingPixelPaste(paste)

        let preview = try XCTUnwrap(editableImage.compositedBitmap(forPixelPastePreview: paste))

        assertColor(upperBlue, equals: preview.colorAt(x: 2, y: 0))
        assertColor(copiedRed, equals: paste.pixelRegion.colorAt(x: 0, y: 0))
        XCTAssertEqual(try XCTUnwrap(layer3.bitmap.colorAt(x: 2, y: 0)).alphaComponent, 0, accuracy: 0.01)
        assertColor(upperBlue, equals: layer2.bitmap.colorAt(x: 2, y: 0))
    }

    /// Measures first-draw cost for a selected region in a 1024×1024 two-layer image.
    func testMeasureLargeLayerMovePreviewComposite() throws {
        let sourceBitmap = try makeBitmap(width: 1024, height: 1024)
        let sourceImage = NSImage(size: sourceBitmap.size)
        sourceImage.addRepresentation(sourceBitmap)
        let document = ImageDocument(
            image: sourceImage,
            sourceURL: URL(fileURLWithPath: "/tmp/layer-preview-performance.png")
        )
        let selection = Selection(
            x: 128,
            y: 128,
            geometry: try XCTUnwrap(SelectionGeometry(width: 256, height: 256))
        )

        measureMetrics([XCTPerformanceMetric.wallClockTime], automaticallyStartMeasuring: false) {
            let editableImage = try? XCTUnwrap(EditableImage(document: document))
            guard let editableImage else {
                XCTFail("Expected an editable image")
                return
            }
            editableImage.addLayer(name: "Overlay")
            guard let session = editableImage.beginPixelMove(in: selection) else {
                XCTFail("Expected a floating pixel-move session")
                return
            }

            startMeasuring()
            let previewImage = editableImage.nsImage(forPixelMovePreview: session)
            stopMeasuring()

            XCTAssertNotNil(previewImage)
        }
    }

    /// Measures compositor memory and setup scaling on a 4K two-layer image without a timing threshold.
    func testMeasureFourKLayerMovePreviewComposite() throws {
        let sourceBitmap = try makeBitmap(width: 4096, height: 4096)
        let sourceImage = NSImage(size: sourceBitmap.size)
        sourceImage.addRepresentation(sourceBitmap)
        let document = ImageDocument(
            image: sourceImage,
            sourceURL: URL(fileURLWithPath: "/tmp/layer-preview-4k-performance.png")
        )
        let selection = Selection(
            x: 512,
            y: 512,
            geometry: try XCTUnwrap(SelectionGeometry(width: 1024, height: 1024))
        )

        measureMetrics([XCTPerformanceMetric.wallClockTime], automaticallyStartMeasuring: false) {
            let editableImage = try? XCTUnwrap(EditableImage(document: document))
            guard let editableImage else {
                XCTFail("Expected an editable image")
                return
            }
            editableImage.addLayer(name: "Overlay")
            guard let session = editableImage.beginPixelMove(in: selection) else {
                XCTFail("Expected a floating pixel-move session")
                return
            }

            startMeasuring()
            let previewImage = editableImage.nsImage(forPixelMovePreview: session)
            stopMeasuring()

            XCTAssertNotNil(previewImage)
        }
    }

    /// Records the cost of rebuilding a dense 512×512 composite from four visible layers.
    /// This benchmark intentionally records a metric without enforcing a machine-specific limit.
    func testMeasureFourVisibleLayerCompositeRebuild() throws {
        let sourceBitmap = try makeBitmap(width: 512, height: 512)
        let sourceImage = NSImage(size: sourceBitmap.size)
        sourceImage.addRepresentation(sourceBitmap)
        let document = ImageDocument(
            image: sourceImage,
            sourceURL: URL(fileURLWithPath: "/tmp/layer-stack-composite-performance.png")
        )
        let editableImage = try XCTUnwrap(EditableImage(document: document))
        let colors = [
            color(red: 0.9, green: 0.1, blue: 0.1),
            color(red: 0.1, green: 0.9, blue: 0.1),
            color(red: 0.1, green: 0.1, blue: 0.9),
            color(red: 0.9, green: 0.8, blue: 0.1)
        ]
        var measuredLayers = [EditableLayer]()
        measuredLayers.append(try XCTUnwrap(editableImage.layers.first))
        for index in 1..<4 {
            measuredLayers.append(editableImage.addLayer(name: "Benchmark \(index + 1)"))
        }
        for (index, layer) in measuredLayers.enumerated() {
            let layerColor = colors[index]
            for y in 0..<512 {
                for x in 0..<512 {
                    layer.bitmap.setColor(layerColor, atX: x, y: y)
                }
            }
        }

        var upperLayerIsVisible = true
        let upperLayerID = try XCTUnwrap(measuredLayers.last).id
        measureMetrics([XCTPerformanceMetric.wallClockTime], automaticallyStartMeasuring: false) {
            upperLayerIsVisible.toggle()
            _ = editableImage.setLayerVisibility(
                id: upperLayerID,
                isVisible: upperLayerIsVisible
            )

            startMeasuring()
            let composite = editableImage.compositedBitmap()
            stopMeasuring()

            XCTAssertNotNil(composite)
        }
    }

    /// Cropping resizes and offsets every layer together so their alignment is preserved.
    func testCropAppliesToEveryLayerAndPreservesAlignment() throws {
        let editableImage = try makeEditableImage(width: 4, height: 3)
        let lowerLayer = try XCTUnwrap(editableImage.layers.first)
        let lowerColor = color(red: 0.9, green: 0.1, blue: 0.1)
        lowerLayer.bitmap.setColor(lowerColor, atX: 2, y: 1)
        editableImage.addLayer(name: "Overlay")
        let upperLayer = try XCTUnwrap(editableImage.layers.last)
        let upperColor = color(red: 0.1, green: 0.9, blue: 0.1)
        upperLayer.bitmap.setColor(upperColor, atX: 2, y: 1)
        let crop = Selection(
            x: 1,
            y: 1,
            geometry: try XCTUnwrap(SelectionGeometry(width: 2, height: 2))
        )

        XCTAssertTrue(editableImage.crop(to: crop))

        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 2, height: 2))
        XCTAssertEqual(lowerLayer.bitmap.pixelsWide, 2)
        XCTAssertEqual(upperLayer.bitmap.pixelsHigh, 2)
        assertColor(lowerColor, equals: lowerLayer.bitmap.colorAt(x: 1, y: 0))
        assertColor(upperColor, equals: upperLayer.bitmap.colorAt(x: 1, y: 0))
    }

    /// Undo removes a later layer before the crop; Redo restores the crop then its aligned layer.
    func testUndoAndRedoCropAfterAddingLayerPreservesLayerAlignment() throws {
        let editableImage = try makeEditableImage(width: 4, height: 3)
        let crop = Selection(
            x: 1,
            y: 1,
            geometry: try XCTUnwrap(SelectionGeometry(width: 2, height: 2))
        )
        XCTAssertTrue(editableImage.crop(to: crop))

        let addedLayer = editableImage.addLayer(name: "After crop")
        let green = color(red: 0, green: 1, blue: 0)
        addedLayer.bitmap.setColor(green, atX: 1, y: 0)

        XCTAssertTrue(editableImage.canUndoPixelMove)
        XCTAssertTrue(editableImage.undoPixelMove(), "Undo should remove the layer added after crop")
        XCTAssertEqual(editableImage.layers.count, 1)
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 2, height: 2))
        XCTAssertTrue(editableImage.undoPixelMove(), "The prior crop should undo next")
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 4, height: 3))

        XCTAssertTrue(editableImage.canRedoPixelMove)
        XCTAssertTrue(editableImage.redoPixelMove(), "Redo should restore the crop first")
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 2, height: 2))
        XCTAssertTrue(editableImage.redoPixelMove(), "Redo should restore the added layer last")
        XCTAssertEqual(editableImage.layers.map(\.id).last, addedLayer.id)
        XCTAssertEqual(addedLayer.bitmap.pixelsWide, 2)
        XCTAssertEqual(addedLayer.bitmap.pixelsHigh, 2)
        assertColor(green, equals: addedLayer.bitmap.colorAt(x: 1, y: 0))
        XCTAssertEqual(try XCTUnwrap(addedLayer.bitmap.colorAt(x: 0, y: 0)).alphaComponent, 0, accuracy: 0.01)
    }

    /// Undo removes the added layer before earlier crops; Redo restores its aligned, transparent pixels.
    func testUndoAndRedoMultipleCropsAfterAddingLayerPreservesAlignmentAndTransparency() throws {
        let editableImage = try makeEditableImage(width: 8, height: 6)
        let firstCrop = Selection(
            x: 1,
            y: 1,
            geometry: try XCTUnwrap(SelectionGeometry(width: 6, height: 4))
        )
        let secondCrop = Selection(
            x: 2,
            y: 1,
            geometry: try XCTUnwrap(SelectionGeometry(width: 3, height: 2))
        )
        XCTAssertTrue(editableImage.crop(to: firstCrop))
        XCTAssertTrue(editableImage.crop(to: secondCrop))

        let addedLayer = editableImage.addLayer(name: "After two crops")
        let retainedColor = color(red: 0.2, green: 0.7, blue: 0.9)
        addedLayer.bitmap.setColor(retainedColor, atX: 1, y: 0)

        XCTAssertTrue(editableImage.undoPixelMove(), "The added layer should undo first")
        XCTAssertEqual(editableImage.layers.count, 1)
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 3, height: 2))
        XCTAssertTrue(editableImage.undoPixelMove(), "The most recent crop should undo next")
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 6, height: 4))

        XCTAssertTrue(editableImage.canUndoPixelMove, "The earlier crop should remain undoable")
        XCTAssertTrue(editableImage.undoPixelMove(), "The first crop should undo after the second")
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 8, height: 6))

        XCTAssertTrue(editableImage.redoPixelMove(), "Redo should reapply the first crop")
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 6, height: 4))
        XCTAssertTrue(editableImage.redoPixelMove(), "Redo should then reapply the second crop")
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 3, height: 2))
        XCTAssertTrue(editableImage.redoPixelMove(), "Redo should restore the added layer last")
        XCTAssertEqual(editableImage.layers.map(\.id).last, addedLayer.id)
        assertColor(retainedColor, equals: addedLayer.bitmap.colorAt(x: 1, y: 0))
        XCTAssertEqual(
            try XCTUnwrap(addedLayer.bitmap.colorAt(x: 2, y: 1)).alphaComponent,
            0,
            accuracy: 0.01
        )
    }

    /// Undo removes a new layer before earlier pixel movement and crop, regardless of active layer.
    func testCropUndoAvailabilityFollowsPerLayerEditOrderAfterAddingLayer() throws {
        let editableImage = try makeEditableImage(width: 5, height: 2)
        let originalLayer = try XCTUnwrap(editableImage.layers.first)
        originalLayer.bitmap.setColor(color(red: 1, green: 0, blue: 0), atX: 1, y: 0)
        let crop = Selection(
            x: 1,
            y: 0,
            geometry: try XCTUnwrap(SelectionGeometry(width: 3, height: 2))
        )
        XCTAssertTrue(editableImage.crop(to: crop))

        let movedColor = try XCTUnwrap(originalLayer.bitmap.colorAt(x: 0, y: 0))
        XCTAssertEqual(editableImage.movePixels(in: Selection(
            x: 0,
            y: 0,
            geometry: try XCTUnwrap(SelectionGeometry(width: 1, height: 1))
        ), byX: 1, byY: 0), PixelOffset(x: 1, y: 0))
        XCTAssertEqual(
            try XCTUnwrap(originalLayer.bitmap.colorAt(x: 1, y: 0)).redComponent,
            movedColor.redComponent,
            accuracy: 0.01
        )

        let addedLayer = editableImage.addLayer(name: "After edit")
        XCTAssertTrue(editableImage.canUndoPixelMove)
        XCTAssertTrue(editableImage.undoPixelMove(), "The new layer should undo first")
        XCTAssertEqual(editableImage.layers.map(\.id), [originalLayer.id])
        XCTAssertEqual(editableImage.activeLayerID, originalLayer.id)
        XCTAssertTrue(editableImage.undoPixelMove(), "The later move on the original layer should undo first")
        XCTAssertTrue(editableImage.canUndoPixelMove, "The document crop is now the next shared action")
        XCTAssertTrue(editableImage.undoPixelMove(), "The crop should undo after the later move")
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 5, height: 2))
        XCTAssertTrue(editableImage.redoPixelMove(), "Redo should restore the crop first")
        XCTAssertTrue(editableImage.redoPixelMove(), "Redo should restore the moved pixels next")
        XCTAssertTrue(editableImage.redoPixelMove(), "Redo should restore the added layer last")
        XCTAssertEqual(editableImage.layers.map(\.id), [originalLayer.id, addedLayer.id])
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 3, height: 2))
        XCTAssertEqual(try XCTUnwrap(originalLayer.bitmap.colorAt(x: 1, y: 0)).redComponent,
                       movedColor.redComponent, accuracy: 0.01)
        XCTAssertEqual(
            try XCTUnwrap(addedLayer.bitmap.colorAt(x: 0, y: 0)).alphaComponent,
            0,
            accuracy: 0.01
        )
    }

    /// Deleting the active layer selects an adjacent layer, and the final layer cannot be deleted.
    func testDeleteLayerSelectsRemainingLayerAndPreservesMinimumOne() throws {
        let editableImage = try makeEditableImage(width: 2, height: 2)
        let originalLayer = try XCTUnwrap(editableImage.layers.first)
        editableImage.addLayer(name: "Overlay")
        let overlay = try XCTUnwrap(editableImage.layers.last)

        XCTAssertTrue(editableImage.deleteLayer(id: overlay.id))
        XCTAssertEqual(editableImage.layers.map { $0.id }, [originalLayer.id])
        XCTAssertEqual(editableImage.activeLayerID, originalLayer.id)
        XCTAssertFalse(editableImage.deleteLayer(id: originalLayer.id))
        XCTAssertEqual(editableImage.layers.count, 1)
    }

    /// Undo restores a deleted layer before undoing its original addition; Redo reverses both steps.
    func testDeletingNewLayerCanBeUndoneAndRedone() throws {
        let editableImage = try makeEditableImage(width: 3, height: 1)
        let layer = editableImage.addLayer(name: "Temporary")
        XCTAssertTrue(editableImage.canUndoPixelMove)

        XCTAssertTrue(editableImage.deleteLayer(id: layer.id))

        XCTAssertEqual(editableImage.layers.count, 1)
        XCTAssertTrue(editableImage.canUndoPixelMove)
        XCTAssertTrue(editableImage.undoPixelMove(), "Undo should restore the deleted layer")
        XCTAssertEqual(editableImage.layers.map(\.id).last, layer.id)
        XCTAssertTrue(editableImage.undoPixelMove(), "The next Undo should remove its original addition")
        XCTAssertEqual(editableImage.layers.count, 1)
        XCTAssertFalse(editableImage.canUndoPixelMove)
        XCTAssertTrue(editableImage.redoPixelMove(), "Redo should add the layer again")
        XCTAssertEqual(editableImage.layers.map(\.id).last, layer.id)
        XCTAssertTrue(editableImage.redoPixelMove(), "Redo should delete it again")
        XCTAssertEqual(editableImage.layers.count, 1)
    }

    /// Undo restores a deleted edited layer, then reaches its edit and earlier Background history.
    func testUndoDeletedEditedLayerReachesEarlierBackgroundEdit() throws {
        let editableImage = try makeEditableImage(width: 5, height: 1)
        let background = try XCTUnwrap(editableImage.layers.first)
        background.bitmap.setColor(color(red: 1, green: 0, blue: 0), atX: 0, y: 0)
        try commitOnePixelMove(editableImage, fromX: 0, byX: 1)
        let temporary = editableImage.addLayer(name: "Temporary")
        temporary.bitmap.setColor(color(red: 0, green: 0, blue: 1), atX: 2, y: 0)
        try commitOnePixelMove(editableImage, fromX: 2, byX: 1)
        XCTAssertTrue(editableImage.deleteLayer(id: temporary.id))

        XCTAssertTrue(editableImage.canUndoPixelMove)
        XCTAssertTrue(editableImage.undoPixelMove(), "Undo should restore the deleted edited layer")
        XCTAssertEqual(editableImage.layers.map(\.id), [background.id, temporary.id])
        assertColor(color(red: 0, green: 0, blue: 1), equals: temporary.bitmap.colorAt(x: 3, y: 0))
        XCTAssertTrue(editableImage.undoPixelMove(), "Undo should reverse the restored layer's edit")
        assertColor(color(red: 0, green: 0, blue: 1), equals: temporary.bitmap.colorAt(x: 2, y: 0))
        XCTAssertTrue(editableImage.undoPixelMove(), "Undo should remove the layer addition")
        XCTAssertTrue(editableImage.undoPixelMove(), "Undo should reach the earlier Background edit")
        XCTAssertEqual(editableImage.layers.map(\.id), [background.id])
        assertColor(color(red: 1, green: 0, blue: 0), equals: background.bitmap.colorAt(x: 0, y: 0))
        XCTAssertEqual(try XCTUnwrap(background.bitmap.colorAt(x: 1, y: 0)).alphaComponent, 0, accuracy: 0.01)
    }

    private func makeEditableImage(
        width: Int,
        height: Int,
        undoMemoryLimitInBytes: Int? = nil
    ) throws -> EditableImage {
        let image = NSImage(size: NSSize(width: width, height: height))
        let bitmap = try makeBitmap(width: width, height: height)
        bitmap.size = image.size
        image.addRepresentation(bitmap)
        let document = ImageDocument(
            image: image,
            sourceURL: URL(fileURLWithPath: "/tmp/layer-stack-test.png")
        )
        if let undoMemoryLimitInBytes {
            return try XCTUnwrap(EditableImage(
                document: document,
                undoMemoryLimitInBytes: undoMemoryLimitInBytes
            ))
        }
        return try XCTUnwrap(EditableImage(document: document))
    }

    private func commitOnePixelMove(_ editableImage: EditableImage, fromX: Int, byX: Int) throws {
        let selection = Selection(
            x: Double(fromX),
            y: 0,
            geometry: try XCTUnwrap(SelectionGeometry(width: 1, height: 1))
        )
        let session = try XCTUnwrap(editableImage.beginPixelMove(in: selection))
        _ = session.setOffset(byX: byX, byY: 0)
        editableImage.setFloatingPixelMove(session)
        XCTAssertTrue(editableImage.commitFloatingPixelMove())
    }

    private func makeBitmap(width: Int, height: Int) throws -> NSBitmapImageRep {
        try XCTUnwrap(NSBitmapImageRep(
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
    }

    private func color(red: CGFloat, green: CGFloat, blue: CGFloat) -> NSColor {
        NSColor(deviceRed: red, green: green, blue: blue, alpha: 1)
    }

    private func pixelSamples(atX x: Int, y: Int, in bitmap: NSBitmapImageRep) -> [Int]? {
        var samples = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        let copied = samples.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else { return false }
            bitmap.getPixel(baseAddress, atX: x, y: y)
            return true
        }
        return copied ? samples : nil
    }

    private func assertColor(
        _ expected: NSColor,
        equals actualColor: NSColor?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let actual = actualColor?.usingColorSpace(.deviceRGB),
              let expected = expected.usingColorSpace(.deviceRGB) else {
            XCTFail("Expected device RGB colors", file: file, line: line)
            return
        }
        XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.alphaComponent, expected.alphaComponent, accuracy: 0.01, file: file, line: line)
    }
}
