import AppKit

/// Stores the pixel data needed to undo or redo one committed pixel move.
final class PixelMoveUndoRecord {
    let shape: SelectionShape
    let sourceRectangle: PixelRectangle
    let destinationRectangle: PixelRectangle
    let sourcePixels: NSBitmapImageRep
    let renderedMove: RotatedMove?
    var affectedRectangle: PixelRectangle { renderedMove?.rectangle ?? destinationRectangle }
    let previousDestinationPixels: NSBitmapImageRep?
    let memoryCostInBytes: Int
    let beforeStateToken: UUID
    let afterStateToken: UUID

    init(
        session: PixelMoveSession,
        previousDestinationPixels: NSBitmapImageRep?,
        renderedMove: RotatedMove? = nil,
        beforeStateToken: UUID,
        afterStateToken: UUID
    ) {
        shape = session.shape
        sourceRectangle = session.sourceRectangle
        destinationRectangle = session.destinationRectangle
        sourcePixels = session.pixelRegion
        self.renderedMove = renderedMove
        self.previousDestinationPixels = previousDestinationPixels
        let baseCost = session.undoMemoryCost(previousDestination: previousDestinationPixels)
        let extra = renderedMove.map { $0.pixels.bytesPerPlane * $0.pixels.numberOfPlanes } ?? 0
        let (cost, overflow) = baseCost.addingReportingOverflow(extra)
        memoryCostInBytes = overflow ? Int.max : cost
        self.beforeStateToken = beforeStateToken
        self.afterStateToken = afterStateToken
    }
}

/// Records the pixel dimensions, resolution and color space before a canvas size change.
struct PixelCanvasGeometry {
    let pixelWidth: Int
    let pixelHeight: Int
    let size: NSSize
    let colorSpaceName: NSColorSpaceName

    init(bitmap: NSBitmapImageRep) {
        pixelWidth = bitmap.pixelsWide
        pixelHeight = bitmap.pixelsHigh
        size = bitmap.size
        colorSpaceName = bitmap.colorSpaceName
    }
}

/// Stores the prior bitmap and bounds needed to undo or redo one crop.
final class PixelCropUndoRecord {
    let shape: SelectionShape
    let previousBitmap: NSBitmapImageRep?
    let canvasGeometry: PixelCanvasGeometry
    let cropRectangle: PixelRectangle
    let reconstructFromCurrentBitmap: Bool
    let memoryCostInBytes: Int
    let beforeStateToken: UUID
    let afterStateToken: UUID

    init(
        previousBitmap: NSBitmapImageRep?,
        canvasGeometry: PixelCanvasGeometry,
        cropRectangle: PixelRectangle,
        beforeStateToken: UUID,
        afterStateToken: UUID,
        reconstructFromCurrentBitmap: Bool = false,
        shape: SelectionShape = .rectangle
    ) {
        self.shape = shape
        self.previousBitmap = previousBitmap
        self.canvasGeometry = canvasGeometry
        self.cropRectangle = cropRectangle
        self.reconstructFromCurrentBitmap = reconstructFromCurrentBitmap
        if reconstructFromCurrentBitmap {
            memoryCostInBytes = 0
        } else if let previousBitmap {
            let (memoryCost, overflow) = previousBitmap.bytesPerPlane.multipliedReportingOverflow(
                by: previousBitmap.numberOfPlanes
            )
            memoryCostInBytes = overflow || memoryCost <= 0 ? Int.max : memoryCost
        } else {
            memoryCostInBytes = Int.max
        }
        self.beforeStateToken = beforeStateToken
        self.afterStateToken = afterStateToken
    }
}

/// Stores the pixels removed by a cut so the operation can be restored.
final class PixelCutUndoRecord {
    let shape: SelectionShape
    let rectangle: PixelRectangle
    let pixels: NSBitmapImageRep
    let memoryCostInBytes: Int
    let beforeStateToken: UUID
    let afterStateToken: UUID

    init(rectangle: PixelRectangle, pixels: NSBitmapImageRep, beforeStateToken: UUID, afterStateToken: UUID, shape: SelectionShape = .rectangle) {
        self.shape = shape
        self.rectangle = rectangle
        self.pixels = pixels
        let (cost, overflow) = pixels.bytesPerPlane.multipliedReportingOverflow(by: pixels.numberOfPlanes)
        memoryCostInBytes = overflow || cost <= 0 ? Int.max : cost
        self.beforeStateToken = beforeStateToken
        self.afterStateToken = afterStateToken
    }
}

/// Losslessly stores packed bitmap bytes and the layout needed to restore them.
private struct CompressedPixelSnapshot {
    let data: Data
    let width: Int
    let height: Int
    let bitsPerSample: Int
    let samplesPerPixel: Int
    let hasAlpha: Bool
    let colorSpace: NSColorSpaceName
    let format: NSBitmapImageRep.Format
    let bytesPerRow: Int
    let bitsPerPixel: Int
    let size: NSSize
    let expectedBytes: Int

    init?(_ bitmap: NSBitmapImageRep) {
        guard !bitmap.isPlanar, bitmap.numberOfPlanes == 1,
              bitmap.bytesPerPlane > 0, let pointer = bitmap.bitmapData else { return nil }
        let raw = Data(bytes: pointer, count: bitmap.bytesPerPlane)
        guard let compressed = try? (raw as NSData).compressed(using: .lzfse) as Data,
              compressed.count < raw.count else { return nil }
        data = compressed
        width = bitmap.pixelsWide
        height = bitmap.pixelsHigh
        bitsPerSample = bitmap.bitsPerSample
        samplesPerPixel = bitmap.samplesPerPixel
        hasAlpha = bitmap.hasAlpha
        colorSpace = bitmap.colorSpaceName
        format = bitmap.bitmapFormat
        bytesPerRow = bitmap.bytesPerRow
        bitsPerPixel = bitmap.bitsPerPixel
        size = bitmap.size
        expectedBytes = raw.count
    }

    func bitmap() -> NSBitmapImageRep? {
        guard let raw = try? (data as NSData).decompressed(using: .lzfse) as Data,
              raw.count == expectedBytes,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                  bitsPerSample: bitsPerSample, samplesPerPixel: samplesPerPixel, hasAlpha: hasAlpha,
                  isPlanar: false, colorSpaceName: colorSpace, bitmapFormat: format,
                  bytesPerRow: bytesPerRow, bitsPerPixel: bitsPerPixel),
              bitmap.bytesPerPlane == expectedBytes, let destination = bitmap.bitmapData else { return nil }
        raw.withUnsafeBytes { bytes in
            if let source = bytes.baseAddress { memcpy(destination, source, expectedBytes) }
        }
        bitmap.size = size
        return bitmap
    }
}

/// Stores the paste pixels and prior destination for undo and redo.
final class PixelPasteUndoRecord {
    let rectangle: PixelRectangle
    let shape: SelectionShape
    private let pastedPixels: NSBitmapImageRep?
    private let compressedPastedPixels: CompressedPixelSnapshot?
    private let previousDestinationPixels: NSBitmapImageRep?
    private let compressedPreviousPixels: CompressedPixelSnapshot?
    let memoryCostInBytes: Int
    let beforeStateToken: UUID
    let afterStateToken: UUID

    init(
        rectangle: PixelRectangle,
        shape: SelectionShape = .rectangle,
        pastedPixels: NSBitmapImageRep,
        previousDestinationPixels: NSBitmapImageRep,
        beforeStateToken: UUID,
        afterStateToken: UUID,
        memoryLimitInBytes: Int
    ) {
        self.rectangle = rectangle
        self.shape = shape
        let (pasteCost, pasteOverflow) = pastedPixels.bytesPerPlane.multipliedReportingOverflow(by: pastedPixels.numberOfPlanes)
        let (previousCost, previousOverflow) = previousDestinationPixels.bytesPerPlane.multipliedReportingOverflow(by: previousDestinationPixels.numberOfPlanes)
        let (totalCost, totalOverflow) = pasteCost.addingReportingOverflow(previousCost)
        let needsCompression = pasteOverflow || previousOverflow || totalOverflow || totalCost > memoryLimitInBytes
        let compressedPrevious = needsCompression ? CompressedPixelSnapshot(previousDestinationPixels) : nil
        let previousStoredCost = compressedPrevious?.data.count ?? previousCost
        let (remainingCost, remainingOverflow) = pasteCost.addingReportingOverflow(previousStoredCost)
        let needsPasteCompression = needsCompression &&
            (pasteOverflow || previousOverflow || remainingOverflow || remainingCost > memoryLimitInBytes)
        let compressedPaste = needsPasteCompression ? CompressedPixelSnapshot(pastedPixels) : nil
        self.pastedPixels = compressedPaste == nil ? pastedPixels : nil
        compressedPastedPixels = compressedPaste
        self.previousDestinationPixels = compressedPrevious == nil ? previousDestinationPixels : nil
        compressedPreviousPixels = compressedPrevious
        let (cost, overflow) = (compressedPaste?.data.count ?? pasteCost).addingReportingOverflow(compressedPrevious?.data.count ?? previousCost)
        memoryCostInBytes = pasteOverflow || previousOverflow || overflow || cost <= 0 ? Int.max : cost
        self.beforeStateToken = beforeStateToken
        self.afterStateToken = afterStateToken
    }

    func pixelsBeforePaste() -> NSBitmapImageRep? {
        previousDestinationPixels ?? compressedPreviousPixels?.bitmap()
    }

    func pixelsAfterPaste() -> NSBitmapImageRep? {
        pastedPixels ?? compressedPastedPixels?.bitmap()
    }
}

/// Transparent padding is reproducible. Only layers converted from an opaque pixel format
/// need to retain a bitmap to restore their original samples and layout exactly.
struct CanvasExpansionRecord {
    let id: UUID
    let original: PixelCanvasGeometry
    let originalOffset: PixelOffset
    let expandedWidth: Int
    let expandedHeight: Int
    let originalOpaqueBitmap: NSBitmapImageRep?
    let beforeStateToken: UUID
    let afterStateToken: UUID

    var memoryCostInBytes: Int {
        guard let bitmap = originalOpaqueBitmap else { return 0 }
        let (bytes, overflow) = bitmap.bytesPerPlane.multipliedReportingOverflow(by: bitmap.numberOfPlanes)
        return overflow || bytes <= 0 ? Int.max : bytes
    }
}

/// Stores a strip of pixels removed by a canvas resize.
struct CanvasResizeRemovedRegion {
    let rectangle: PixelRectangle
    let pixels: NSBitmapImageRep

    var memoryCostInBytes: Int {
        let (bytes, overflow) = pixels.bytesPerPlane.multipliedReportingOverflow(by: pixels.numberOfPlanes)
        return overflow || bytes <= 0 ? Int.max : bytes
    }
}

/// Retains discarded strips for a centered canvas resize that removes content.
struct CanvasResizeRecord {
    let id: UUID
    let original: PixelCanvasGeometry
    let offset: PixelOffset
    let width: Int
    let height: Int
    let previousBitmap: NSBitmapImageRep?
    let removedRegions: [CanvasResizeRemovedRegion]
    let beforeStateToken: UUID
    let afterStateToken: UUID

    var memoryCostInBytes: Int {
        if let bitmap = previousBitmap {
            let (bytes, overflow) = bitmap.bytesPerPlane.multipliedReportingOverflow(by: bitmap.numberOfPlanes)
            return overflow || bytes <= 0 ? Int.max : bytes
        }
        return removedRegions.reduce(0) { total, region in
            let (bytes, overflow) = total.addingReportingOverflow(region.memoryCostInBytes)
            return overflow ? Int.max : bytes
        }
    }
}

/// A chronological image edit that can be undone or redone.
enum PixelEditUndoRecord {
    case move(PixelMoveUndoRecord)
    case crop(PixelCropUndoRecord)
    case expansion(CanvasExpansionRecord)
    case resize(CanvasResizeRecord)
    case cut(PixelCutUndoRecord)
    case paste(PixelPasteUndoRecord)

    var memoryCostInBytes: Int {
        switch self {
        case let .move(record): record.memoryCostInBytes
        case let .crop(record): record.memoryCostInBytes
        case let .expansion(record): record.memoryCostInBytes
        case let .resize(record): record.memoryCostInBytes
        case let .cut(record): record.memoryCostInBytes
        case let .paste(record): record.memoryCostInBytes
        }
    }
}

/// Keeps image-edit history within a strict bitmap-memory budget.
final class PixelMoveUndoHistory {
    static let defaultMemoryLimitInBytes = 64 * 1024 * 1024

    private(set) var memoryLimitInBytes: Int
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

    /// Shrinks retained history to a newly assigned share of the document budget.
    func setMemoryLimit(_ memoryLimitInBytes: Int) {
        self.memoryLimitInBytes = max(0, memoryLimitInBytes)
        while retainedMemoryInBytes > self.memoryLimitInBytes,
              !undoEntries.isEmpty {
            undoEntries.removeFirst()
        }
        while retainedMemoryInBytes > self.memoryLimitInBytes,
              !redoEntries.isEmpty {
            redoEntries.removeFirst()
        }
    }

    /// Records a move, evicting oldest undo entries to stay within the budget.
    func record(
        _ session: PixelMoveSession,
        previousDestinationPixels: NSBitmapImageRep? = nil,
        renderedMove: RotatedMove? = nil,
        beforeStateToken: UUID? = nil,
        afterStateToken: UUID? = nil
    ) {
        guard session.isTransformed else {
            return
        }
        let entry = PixelMoveUndoRecord(
            session: session,
            previousDestinationPixels: previousDestinationPixels,
            renderedMove: renderedMove,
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
        afterStateToken: UUID,
        shape: SelectionShape = .rectangle
    ) {
        let entry = PixelCropUndoRecord(
            previousBitmap: previousBitmap,
            canvasGeometry: PixelCanvasGeometry(bitmap: previousBitmap),
            cropRectangle: cropRectangle,
            beforeStateToken: beforeStateToken,
            afterStateToken: afterStateToken,
            shape: shape
        )
        record(.crop(entry))
    }

    /// Records a shared crop for a newly added layer without retaining its bitmap.
    func recordReconstructedCrop(
        canvasGeometry: PixelCanvasGeometry,
        cropRectangle: PixelRectangle,
        stateToken: UUID,
        shape: SelectionShape = .rectangle
    ) {
        let entry = PixelCropUndoRecord(
            previousBitmap: nil,
            canvasGeometry: canvasGeometry,
            cropRectangle: cropRectangle,
            beforeStateToken: stateToken,
            afterStateToken: stateToken,
            reconstructFromCurrentBitmap: true,
            shape: shape
        )
        record(.crop(entry))
    }

    /// Records a cut and its removed pixels in the shared image-edit chronology.
    func recordCut(rectangle: PixelRectangle, pixels: NSBitmapImageRep, beforeStateToken: UUID, afterStateToken: UUID, shape: SelectionShape = .rectangle) {
        record(.cut(PixelCutUndoRecord(
            rectangle: rectangle,
            pixels: pixels,
            beforeStateToken: beforeStateToken,
            afterStateToken: afterStateToken,
            shape: shape
        )))
    }

    /// Records a committed paste and its prior destination pixels.
    func recordPaste(
        rectangle: PixelRectangle,
        shape: SelectionShape = .rectangle,
        pastedPixels: NSBitmapImageRep,
        previousDestinationPixels: NSBitmapImageRep,
        beforeStateToken: UUID,
        afterStateToken: UUID,
        compressionThresholdInBytes: Int? = nil
    ) {
        record(.paste(PixelPasteUndoRecord(
            rectangle: rectangle,
            shape: shape,
            pastedPixels: pastedPixels,
            previousDestinationPixels: previousDestinationPixels,
            beforeStateToken: beforeStateToken,
            afterStateToken: afterStateToken,
            memoryLimitInBytes: compressionThresholdInBytes ?? memoryLimitInBytes
        )))
    }

    func recordExpansion(_ expansion: CanvasExpansionRecord) {
        record(.expansion(expansion))
    }

    func recordResize(_ resize: CanvasResizeRecord) {
        record(.resize(resize))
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

    /// A newly added layer follows the same retained canvas-size changes in chronological order.
    var undoableCanvasEdits: [PixelEditUndoRecord] {
        undoEntries.filter {
            switch $0 {
            case .crop, .expansion, .resize: true
            default: false
            }
        }
    }

    /// Returns the latest redo record without changing stack state.
    var nextRedo: PixelEditUndoRecord? { redoEntries.last }

    /// Drops an oldest edit when another layer needs the shared document budget.
    @discardableResult
    func discardOldestUndo() -> Bool {
        guard !undoEntries.isEmpty else { return false }
        undoEntries.removeFirst()
        return true
    }

    func clearRedo() {
        redoEntries.removeAll(keepingCapacity: true)
    }

    /// Clears both stacks when an edit succeeds but its rollback data cannot be captured.
    func clear() {
        undoEntries.removeAll(keepingCapacity: true)
        redoEntries.removeAll(keepingCapacity: true)
    }
}
