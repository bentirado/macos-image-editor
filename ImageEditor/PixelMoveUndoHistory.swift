import AppKit

/// Stores the pixel data needed to undo or redo one committed pixel move.
final class PixelMoveUndoRecord {
    let sourceRectangle: PixelRectangle
    let destinationRectangle: PixelRectangle
    let sourcePixels: NSBitmapImageRep
    let previousDestinationPixels: NSBitmapImageRep?
    let memoryCostInBytes: Int
    let beforeStateToken: UUID
    let afterStateToken: UUID

    init(
        session: PixelMoveSession,
        previousDestinationPixels: NSBitmapImageRep?,
        beforeStateToken: UUID,
        afterStateToken: UUID
    ) {
        sourceRectangle = session.sourceRectangle
        destinationRectangle = session.destinationRectangle
        sourcePixels = session.pixelRegion
        self.previousDestinationPixels = previousDestinationPixels
        memoryCostInBytes = session.undoMemoryCostInBytes
        self.beforeStateToken = beforeStateToken
        self.afterStateToken = afterStateToken
    }
}

/// Stores the prior bitmap and bounds needed to undo or redo one crop.
final class PixelCropUndoRecord {
    let previousBitmap: NSBitmapImageRep
    let cropRectangle: PixelRectangle
    let memoryCostInBytes: Int
    let beforeStateToken: UUID
    let afterStateToken: UUID

    init(
        previousBitmap: NSBitmapImageRep,
        cropRectangle: PixelRectangle,
        beforeStateToken: UUID,
        afterStateToken: UUID
    ) {
        self.previousBitmap = previousBitmap
        self.cropRectangle = cropRectangle
        let (memoryCost, overflow) = previousBitmap.bytesPerPlane.multipliedReportingOverflow(
            by: previousBitmap.numberOfPlanes
        )
        memoryCostInBytes = overflow || memoryCost <= 0 ? Int.max : memoryCost
        self.beforeStateToken = beforeStateToken
        self.afterStateToken = afterStateToken
    }
}

/// Stores the pixels removed by a cut so the operation can be restored.
final class PixelCutUndoRecord {
    let rectangle: PixelRectangle
    let pixels: NSBitmapImageRep
    let memoryCostInBytes: Int
    let beforeStateToken: UUID
    let afterStateToken: UUID

    init(rectangle: PixelRectangle, pixels: NSBitmapImageRep, beforeStateToken: UUID, afterStateToken: UUID) {
        self.rectangle = rectangle
        self.pixels = pixels
        let (cost, overflow) = pixels.bytesPerPlane.multipliedReportingOverflow(by: pixels.numberOfPlanes)
        memoryCostInBytes = overflow || cost <= 0 ? Int.max : cost
        self.beforeStateToken = beforeStateToken
        self.afterStateToken = afterStateToken
    }
}

/// Stores the paste pixels and prior destination for undo and redo.
final class PixelPasteUndoRecord {
    let rectangle: PixelRectangle
    let pastedPixels: NSBitmapImageRep
    let previousDestinationPixels: NSBitmapImageRep
    let memoryCostInBytes: Int
    let beforeStateToken: UUID
    let afterStateToken: UUID

    init(
        rectangle: PixelRectangle,
        pastedPixels: NSBitmapImageRep,
        previousDestinationPixels: NSBitmapImageRep,
        beforeStateToken: UUID,
        afterStateToken: UUID
    ) {
        self.rectangle = rectangle
        self.pastedPixels = pastedPixels
        self.previousDestinationPixels = previousDestinationPixels
        let (pasteCost, pasteOverflow) = pastedPixels.bytesPerPlane.multipliedReportingOverflow(by: pastedPixels.numberOfPlanes)
        let (previousCost, previousOverflow) = previousDestinationPixels.bytesPerPlane.multipliedReportingOverflow(by: previousDestinationPixels.numberOfPlanes)
        let (totalCost, totalOverflow) = pasteCost.addingReportingOverflow(previousCost)
        memoryCostInBytes = pasteOverflow || previousOverflow || totalOverflow || totalCost <= 0 ? Int.max : totalCost
        self.beforeStateToken = beforeStateToken
        self.afterStateToken = afterStateToken
    }
}

/// A chronological image edit that can be undone or redone.
enum PixelEditUndoRecord {
    case move(PixelMoveUndoRecord)
    case crop(PixelCropUndoRecord)
    case cut(PixelCutUndoRecord)
    case paste(PixelPasteUndoRecord)

    var memoryCostInBytes: Int {
        switch self {
        case let .move(record): record.memoryCostInBytes
        case let .crop(record): record.memoryCostInBytes
        case let .cut(record): record.memoryCostInBytes
        case let .paste(record): record.memoryCostInBytes
        }
    }
}

/// Keeps image-edit history within a strict bitmap-memory budget.
final class PixelMoveUndoHistory {
    static let defaultMemoryLimitInBytes = 64 * 1024 * 1024

    let memoryLimitInBytes: Int
    private var undoEntries: [PixelEditUndoRecord] = []
    private var redoEntries: [PixelEditUndoRecord] = []

    var undoCount: Int { undoEntries.count }
    var canUndo: Bool { !undoEntries.isEmpty }
    var canRedo: Bool { !redoEntries.isEmpty }
    var retainedMemoryInBytes: Int {
        undoEntries.reduce(0) { $0 + $1.memoryCostInBytes }
            + redoEntries.reduce(0) { $0 + $1.memoryCostInBytes }
    }

    init(memoryLimitInBytes: Int = defaultMemoryLimitInBytes) {
        self.memoryLimitInBytes = max(0, memoryLimitInBytes)
    }

    /// Records a move, evicting oldest undo entries to stay within the budget.
    func record(
        _ session: PixelMoveSession,
        previousDestinationPixels: NSBitmapImageRep? = nil,
        beforeStateToken: UUID? = nil,
        afterStateToken: UUID? = nil
    ) {
        guard session.offset != PixelOffset(x: 0, y: 0) else {
            return
        }
        let entry = PixelMoveUndoRecord(
            session: session,
            previousDestinationPixels: previousDestinationPixels,
            beforeStateToken: beforeStateToken ?? UUID(),
            afterStateToken: afterStateToken ?? UUID()
        )
        record(.move(entry))
    }

    /// Records a crop, retaining the prior bitmap for dimension and pixel restoration.
    func recordCrop(
        previousBitmap: NSBitmapImageRep,
        cropRectangle: PixelRectangle,
        beforeStateToken: UUID,
        afterStateToken: UUID
    ) {
        let entry = PixelCropUndoRecord(
            previousBitmap: previousBitmap,
            cropRectangle: cropRectangle,
            beforeStateToken: beforeStateToken,
            afterStateToken: afterStateToken
        )
        record(.crop(entry))
    }

    /// Records a cut and its removed pixels in the shared image-edit chronology.
    func recordCut(rectangle: PixelRectangle, pixels: NSBitmapImageRep, beforeStateToken: UUID, afterStateToken: UUID) {
        record(.cut(PixelCutUndoRecord(
            rectangle: rectangle,
            pixels: pixels,
            beforeStateToken: beforeStateToken,
            afterStateToken: afterStateToken
        )))
    }

    /// Records a committed paste and its prior destination pixels.
    func recordPaste(
        rectangle: PixelRectangle,
        pastedPixels: NSBitmapImageRep,
        previousDestinationPixels: NSBitmapImageRep,
        beforeStateToken: UUID,
        afterStateToken: UUID
    ) {
        record(.paste(PixelPasteUndoRecord(
            rectangle: rectangle,
            pastedPixels: pastedPixels,
            previousDestinationPixels: previousDestinationPixels,
            beforeStateToken: beforeStateToken,
            afterStateToken: afterStateToken
        )))
    }

    private func record(_ entry: PixelEditUndoRecord) {
        redoEntries.removeAll(keepingCapacity: true)
        guard entry.memoryCostInBytes <= memoryLimitInBytes else {
            // An unrecordable edit invalidates older deltas that may depend on it.
            undoEntries.removeAll(keepingCapacity: true)
            return
        }

        while retainedMemoryInBytes > memoryLimitInBytes - entry.memoryCostInBytes,
              !undoEntries.isEmpty {
            undoEntries.removeFirst()
        }

        guard retainedMemoryInBytes <= memoryLimitInBytes - entry.memoryCostInBytes else {
            undoEntries.removeAll(keepingCapacity: true)
            return
        }
        undoEntries.append(entry)
    }

    /// Moves the latest entry to the redo stack after a successful undo.
    func didUndo() {
        guard let entry = undoEntries.popLast() else {
            return
        }
        redoEntries.append(entry)
    }

    /// Moves the latest redo entry back to undo after a successful redo.
    func didRedo() {
        guard let entry = redoEntries.popLast() else {
            return
        }
        undoEntries.append(entry)
    }

    /// Returns the latest undo record without changing stack state.
    var nextUndo: PixelEditUndoRecord? { undoEntries.last }

    /// Returns the latest redo record without changing stack state.
    var nextRedo: PixelEditUndoRecord? { redoEntries.last }

    /// Clears both stacks when an edit succeeds but its rollback data cannot be captured.
    func clear() {
        undoEntries.removeAll(keepingCapacity: true)
        redoEntries.removeAll(keepingCapacity: true)
    }
}
