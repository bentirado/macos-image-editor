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

/// Keeps localized pixel-move history within a strict bitmap-memory budget.
final class PixelMoveUndoHistory {
    static let defaultMemoryLimitInBytes = 64 * 1024 * 1024

    let memoryLimitInBytes: Int
    private var undoEntries: [PixelMoveUndoRecord] = []
    private var redoEntries: [PixelMoveUndoRecord] = []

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
        redoEntries.removeAll(keepingCapacity: true)
        let beforeToken = beforeStateToken ?? UUID()
        let afterToken = afterStateToken ?? UUID()
        let entry = PixelMoveUndoRecord(
            session: session,
            previousDestinationPixels: previousDestinationPixels,
            beforeStateToken: beforeToken,
            afterStateToken: afterToken
        )

        guard entry.memoryCostInBytes <= memoryLimitInBytes else {
            // An unrecordable edit invalidates older deltas because they may
            // overlap pixels changed by this operation.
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
    var nextUndo: PixelMoveUndoRecord? { undoEntries.last }

    /// Returns the latest redo record without changing stack state.
    var nextRedo: PixelMoveUndoRecord? { redoEntries.last }

    /// Clears both stacks when an edit succeeds but its rollback data cannot be captured.
    func clear() {
        undoEntries.removeAll(keepingCapacity: true)
        redoEntries.removeAll(keepingCapacity: true)
    }
}
