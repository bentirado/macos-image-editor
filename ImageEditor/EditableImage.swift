import AppKit
import Observation

/// The actual pixel displacement applied to an image region.
struct PixelOffset: Equatable {
    let x: Int
    let y: Int
}

/// An integer pixel rectangle with a top-left image-space origin.
struct PixelRectangle: Equatable {
    let x: Int
    let y: Int
    let width: Int
    let height: Int

    var maxX: Int { x + width }
    var maxY: Int { y + height }
}

/// Holds a snapshot of selected pixels while they are moved over the image.
final class PixelMoveSession {
    let id = UUID()
    let sourceSelection: Selection
    let sourceRectangle: PixelRectangle
    let pixelRegion: NSBitmapImageRep
    let image: NSImage

    private let imageWidth: Int
    private let imageHeight: Int
    private(set) var offset = PixelOffset(x: 0, y: 0)
    private(set) var stateToken = UUID()
    private var savedOffset: PixelOffset?
    private var savedOffsetToken: UUID?

    /// Estimated bytes retained by undo, including the old destination region.
    var undoMemoryCostInBytes: Int {
        let (regionBytes, regionOverflow) = pixelRegion.bytesPerPlane.multipliedReportingOverflow(
            by: pixelRegion.numberOfPlanes
        )
        let (entryBytes, entryOverflow) = regionBytes.multipliedReportingOverflow(by: 2)
        guard !regionOverflow, !entryOverflow, regionBytes > 0 else {
            return Int.max
        }
        return entryBytes
    }

    var destinationRectangle: PixelRectangle {
        PixelRectangle(
            x: sourceRectangle.x + offset.x,
            y: sourceRectangle.y + offset.y,
            width: sourceRectangle.width,
            height: sourceRectangle.height
        )
    }

    fileprivate init(
        sourceSelection: Selection,
        sourceRectangle: PixelRectangle,
        pixelRegion: NSBitmapImageRep,
        imageWidth: Int,
        imageHeight: Int
    ) {
        self.sourceSelection = sourceSelection
        self.sourceRectangle = sourceRectangle
        self.pixelRegion = pixelRegion
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        let image = NSImage(size: pixelRegion.size)
        image.addRepresentation(pixelRegion)
        self.image = image
    }

    /// Updates the floating position while keeping the whole region in the image.
    @discardableResult
    func setOffset(byX x: Int, byY y: Int) -> PixelOffset {
        let newOffset = PixelOffset(
            x: min(max(x, -sourceRectangle.x), imageWidth - sourceRectangle.maxX),
            y: min(max(y, -sourceRectangle.y), imageHeight - sourceRectangle.maxY)
        )
        if newOffset != offset {
            offset = newOffset
            if newOffset == savedOffset, let savedOffsetToken {
                stateToken = savedOffsetToken
            } else {
                stateToken = UUID()
            }
        }
        return offset
    }

    /// Remembers this floating position so returning to it restores its saved token.
    fileprivate func markCurrentPositionSaved() -> UUID {
        savedOffset = offset
        savedOffsetToken = stateToken
        return stateToken
    }
}

/// Owns an editable bitmap copy so pixel operations can leave the source image untouched.
@Observable
final class EditableImage {
    private(set) var bitmap: NSBitmapImageRep
    private var imageWrapper: NSImage
    private(set) var floatingPixelMove: PixelMoveSession?
    @ObservationIgnored
    private let pixelMoveHistory = PixelMoveUndoHistory()

    /// Increments after pixel state or floating-preview state changes.
    private(set) var revision = 0

    /// Selection bounds requested by the latest undo or redo action.
    private(set) var selectionAfterHistoryAction: Selection?

    /// Increments once for each selection restore request for the canvas to consume.
    private(set) var selectionRestoreVersion = 0

    private var committedStateToken: UUID
    private var savedStateToken: UUID

    /// A display-ready wrapper around the current editable bitmap.
    var nsImage: NSImage { imageWrapper }

    /// Whether this bitmap format can be moved by the pixel tool.
    var supportsPixelMovement: Bool {
        !bitmap.bitmapFormat.contains(.floatingPointSamples)
            && bitmap.bitsPerSample >= 8
            && bitmap.bitsPerSample.isMultiple(of: 8)
            && bitmap.bitsPerPixel.isMultiple(of: 8)
    }

    var pixelSize: CGSize {
        CGSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
    }

    /// Whether the currently visible pixels differ from the last successfully saved state.
    var hasUnsavedChanges: Bool {
        visibleStateToken != savedStateToken
    }

    /// Whether the current state supports undo, including canceling a floating preview.
    var canUndoPixelMove: Bool {
        _ = revision
        return floatingPixelMove != nil || pixelMoveHistory.canUndo
    }

    /// Whether a committed pixel move can be redone in the current state.
    var canRedoPixelMove: Bool {
        _ = revision
        return floatingPixelMove == nil && pixelMoveHistory.canRedo
    }

    /// Moves a selected pixel region, clears its source, and keeps the full
    /// destination region inside the bitmap. Fractional selection edges round
    /// outward so every touched pixel is included. Returns `nil` for invalid
    /// regions or unsupported floating-point bitmap formats.
    func movePixels(in selection: Selection, byX deltaX: Int, byY deltaY: Int) -> PixelOffset? {
        let imageWidth = bitmap.pixelsWide
        let imageHeight = bitmap.pixelsHigh
        let selectionMaxX = selection.x + selection.geometry.width
        let selectionMaxY = selection.y + selection.geometry.height

        guard selection.x.isFinite,
              selection.y.isFinite,
              selectionMaxX.isFinite,
              selectionMaxY.isFinite else {
            return nil
        }

        let sourceX = Int(min(max(floor(selection.x), 0), Double(imageWidth)))
        let sourceY = Int(min(max(floor(selection.y), 0), Double(imageHeight)))
        let sourceMaxX = Int(min(max(ceil(selectionMaxX), 0), Double(imageWidth)))
        let sourceMaxY = Int(min(max(ceil(selectionMaxY), 0), Double(imageHeight)))
        let regionWidth = sourceMaxX - sourceX
        let regionHeight = sourceMaxY - sourceY

        guard regionWidth > 0,
              regionHeight > 0,
              regionWidth <= Int.max / regionHeight else {
            return nil
        }

        let offset = PixelOffset(
            x: min(max(deltaX, -sourceX), imageWidth - sourceMaxX),
            y: min(max(deltaY, -sourceY), imageHeight - sourceMaxY)
        )
        guard offset.x != 0 || offset.y != 0 else {
            return offset
        }

        guard !bitmap.bitmapFormat.contains(.floatingPointSamples),
              bitmap.hasAlpha || bitmap.bitsPerSample <= 16,
              ensureAlphaChannel() else {
            return nil
        }

        guard ensureAlphaChannel() else {
            return nil
        }

        let sourceRectangle = PixelRectangle(x: sourceX, y: sourceY, width: regionWidth, height: regionHeight)
        guard let pixelRegion = makePixelRegion(from: bitmap, rectangle: sourceRectangle) else {
            return nil
        }
        let session = PixelMoveSession(
            sourceSelection: selection,
            sourceRectangle: sourceRectangle,
            pixelRegion: pixelRegion,
            imageWidth: imageWidth,
            imageHeight: imageHeight
        )
        session.setOffset(byX: offset.x, byY: offset.y)
        guard commitPixelMove(session) else {
            return nil
        }
        return offset
    }

    /// Captures a selection once so pointer movement can redraw it without copying pixels each frame.
    func beginPixelMove(in selection: Selection) -> PixelMoveSession? {
        guard supportsPixelMovement,
              let rectangle = pixelRectangle(for: selection),
              ensureAlphaChannel(),
              let pixelRegion = makePixelRegion(from: bitmap, rectangle: rectangle) else {
            return nil
        }

        return PixelMoveSession(
            sourceSelection: selection,
            sourceRectangle: rectangle,
            pixelRegion: pixelRegion,
            imageWidth: bitmap.pixelsWide,
            imageHeight: bitmap.pixelsHigh
        )
    }

    /// Keeps a completed move floating so it can be repositioned after the drop.
    func setFloatingPixelMove(_ session: PixelMoveSession?) {
        floatingPixelMove = session
        revision += 1
    }

    /// Commits the floating pixels into the bitmap, ending the move session.
    @discardableResult
    func commitFloatingPixelMove() -> Bool {
        guard let floatingPixelMove else {
            return true
        }

        let offset = floatingPixelMove.offset
        if offset != PixelOffset(x: 0, y: 0) {
            guard commitPixelMove(floatingPixelMove, resultingStateToken: visibleStateToken) else {
                return false
            }
        }

        self.floatingPixelMove = nil
        revision += 1
        return true
    }

    /// Undoes the latest committed pixel move, or cancels a floating preview first.
    @discardableResult
    func undoPixelMove() -> Bool {
        if let session = floatingPixelMove {
            let sourceRectangle = session.sourceRectangle
            self.floatingPixelMove = nil
            publishSelectionRestore(for: sourceRectangle)
            revision += 1
            return true
        }

        guard let entry = pixelMoveHistory.nextUndo else {
            return false
        }

        switch entry {
        case let .move(move):
            guard let previousDestinationPixels = move.previousDestinationPixels,
                  copyPixelRegion(from: move.sourcePixels, toX: move.sourceRectangle.x, y: move.sourceRectangle.y),
                  copyPixelRegion(from: previousDestinationPixels, toX: move.destinationRectangle.x, y: move.destinationRectangle.y) else {
                return false
            }
            committedStateToken = move.beforeStateToken
            publishSelectionRestore(for: move.sourceRectangle)
        case let .crop(crop):
            guard let restoredBitmap = Self.makeBitmapCopy(from: crop.previousBitmap) else {
                return false
            }
            bitmap = restoredBitmap
            committedStateToken = crop.beforeStateToken
            publishSelectionRestore(for: crop.cropRectangle)
        }

        pixelMoveHistory.didUndo()
        refreshImageWrapper()
        revision += 1
        return true
    }

    /// Redoes the latest undone pixel move unless a floating preview is active.
    @discardableResult
    func redoPixelMove() -> Bool {
        guard floatingPixelMove == nil, let entry = pixelMoveHistory.nextRedo else {
            return false
        }

        switch entry {
        case let .move(move):
            guard clearPixelRegion(move.sourceRectangle),
                  copyPixelRegion(from: move.sourcePixels, toX: move.destinationRectangle.x, y: move.destinationRectangle.y) else {
                return false
            }
            committedStateToken = move.afterStateToken
            publishSelectionRestore(for: move.destinationRectangle)
        case let .crop(crop):
            guard let croppedBitmap = makePixelRegion(from: crop.previousBitmap, rectangle: crop.cropRectangle) else {
                return false
            }
            bitmap = croppedBitmap
            committedStateToken = crop.afterStateToken
            publishSelectionClear()
        }

        pixelMoveHistory.didRedo()
        refreshImageWrapper()
        revision += 1
        return true
    }

    /// Whether a selection can be cropped without discarding pixels outside the image.
    func canCrop(to selection: Selection?) -> Bool {
        guard let selection else { return false }
        return cropPixelRectangle(for: selection) != nil
    }

    /// Replaces the editable bitmap with the selected pixel bounds and records the prior image for undo.
    @discardableResult
    func crop(to selection: Selection) -> Bool {
        guard let rectangle = cropPixelRectangle(for: selection) else {
            return false
        }
        guard commitFloatingPixelMove(),
              let croppedBitmap = makePixelRegion(from: bitmap, rectangle: rectangle) else {
            return false
        }

        let beforeStateToken = committedStateToken
        let afterStateToken = UUID()
        pixelMoveHistory.recordCrop(
            previousBitmap: bitmap,
            cropRectangle: rectangle,
            beforeStateToken: beforeStateToken,
            afterStateToken: afterStateToken
        )
        bitmap = croppedBitmap
        committedStateToken = afterStateToken
        publishSelectionClear()
        refreshImageWrapper()
        revision += 1
        return true
    }

    /// Creates an independent bitmap copy from an image document.
    init?(document: ImageDocument) {
        guard let sourceBitmap = document.bitmapRepresentation,
              let editableBitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: sourceBitmap.pixelsWide,
                pixelsHigh: sourceBitmap.pixelsHigh,
                bitsPerSample: sourceBitmap.bitsPerSample,
                samplesPerPixel: sourceBitmap.samplesPerPixel,
                hasAlpha: sourceBitmap.hasAlpha,
                isPlanar: sourceBitmap.isPlanar,
                colorSpaceName: sourceBitmap.colorSpaceName,
                bitmapFormat: sourceBitmap.bitmapFormat,
                bytesPerRow: sourceBitmap.bytesPerRow,
                bitsPerPixel: sourceBitmap.bitsPerPixel
              ),
              Self.copyPixelData(from: sourceBitmap, to: editableBitmap) else {
            return nil
        }

        editableBitmap.size = sourceBitmap.size
        self.bitmap = editableBitmap
        let image = NSImage(size: editableBitmap.size)
        image.addRepresentation(editableBitmap)
        self.imageWrapper = image
        let initialState = UUID()
        self.committedStateToken = initialState
        self.savedStateToken = initialState
    }

    /// Marks the exact currently visible image state as saved.
    func markSaved() {
        if let session = floatingPixelMove,
           session.offset != PixelOffset(x: 0, y: 0) {
            savedStateToken = session.markCurrentPositionSaved()
        } else {
            savedStateToken = committedStateToken
        }
        revision += 1
    }

    /// Creates an independent bitmap snapshot for export without changing the editing state.
    func bitmapCopyForExport() -> NSBitmapImageRep? {
        Self.makeBitmapCopy(from: bitmap)
    }

    private static func makeBitmapCopy(from sourceBitmap: NSBitmapImageRep) -> NSBitmapImageRep? {
        guard let copy = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: sourceBitmap.pixelsWide,
            pixelsHigh: sourceBitmap.pixelsHigh,
            bitsPerSample: sourceBitmap.bitsPerSample,
            samplesPerPixel: sourceBitmap.samplesPerPixel,
            hasAlpha: sourceBitmap.hasAlpha,
            isPlanar: sourceBitmap.isPlanar,
            colorSpaceName: sourceBitmap.colorSpaceName,
            bitmapFormat: sourceBitmap.bitmapFormat,
            bytesPerRow: sourceBitmap.bytesPerRow,
            bitsPerPixel: sourceBitmap.bitsPerPixel
        ), Self.copyPixelData(from: sourceBitmap, to: copy) else {
            return nil
        }

        copy.size = sourceBitmap.size
        return copy
    }

    private static func copyPixelData(
        from source: NSBitmapImageRep,
        to destination: NSBitmapImageRep
    ) -> Bool {
        guard source.numberOfPlanes > 0,
              source.numberOfPlanes == destination.numberOfPlanes,
              source.bytesPerPlane == destination.bytesPerPlane,
              source.numberOfPlanes <= 5 else {
            return false
        }

        var sourcePlanes = [UnsafeMutablePointer<UInt8>?](repeating: nil, count: 5)
        var destinationPlanes = [UnsafeMutablePointer<UInt8>?](repeating: nil, count: 5)

        let sourcePlanesLoaded = sourcePlanes.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else {
                return false
            }
            source.getBitmapDataPlanes(baseAddress)
            return true
        }
        let destinationPlanesLoaded = destinationPlanes.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else {
                return false
            }
            destination.getBitmapDataPlanes(baseAddress)
            return true
        }

        guard sourcePlanesLoaded, destinationPlanesLoaded else {
            return false
        }

        for plane in 0..<source.numberOfPlanes {
            guard let sourceData = sourcePlanes[plane],
                  let destinationData = destinationPlanes[plane] else {
                return false
            }

            destinationData.update(from: sourceData, count: source.bytesPerPlane)
        }

        return true
    }

    /// Converts opaque bitmap data into a working RGBA bitmap before clearing pixels.
    private func ensureAlphaChannel() -> Bool {
        guard !bitmap.hasAlpha else {
            return true
        }

        let bitsPerSample = max(8, min(bitmap.bitsPerSample, 16))
        guard let alphaBitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: bitmap.pixelsWide,
            pixelsHigh: bitmap.pixelsHigh,
            bitsPerSample: bitsPerSample,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return false
        }

        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y) else {
                    return false
                }
                alphaBitmap.setColor(color, atX: x, y: y)
            }
        }

        alphaBitmap.size = bitmap.size
        bitmap = alphaBitmap
        refreshImageWrapper()
        return true
    }

    private func pixelRectangle(for selection: Selection) -> PixelRectangle? {
        let selectionMaxX = selection.x + selection.geometry.width
        let selectionMaxY = selection.y + selection.geometry.height
        guard selection.x.isFinite,
              selection.y.isFinite,
              selectionMaxX.isFinite,
              selectionMaxY.isFinite else {
            return nil
        }

        let sourceX = Int(min(max(floor(selection.x), 0), Double(bitmap.pixelsWide)))
        let sourceY = Int(min(max(floor(selection.y), 0), Double(bitmap.pixelsHigh)))
        let sourceMaxX = Int(min(max(ceil(selectionMaxX), 0), Double(bitmap.pixelsWide)))
        let sourceMaxY = Int(min(max(ceil(selectionMaxY), 0), Double(bitmap.pixelsHigh)))
        let width = sourceMaxX - sourceX
        let height = sourceMaxY - sourceY
        guard width > 0, height > 0 else {
            return nil
        }

        return PixelRectangle(x: sourceX, y: sourceY, width: width, height: height)
    }

    /// Uses floor for the origin and ceil for the maximum edges, rejecting any out-of-image bounds.
    private func cropPixelRectangle(for selection: Selection) -> PixelRectangle? {
        let maxX = selection.x + selection.geometry.width
        let maxY = selection.y + selection.geometry.height
        guard selection.x.isFinite, selection.y.isFinite, maxX.isFinite, maxY.isFinite,
              selection.x >= 0, selection.y >= 0,
              maxX <= Double(bitmap.pixelsWide), maxY <= Double(bitmap.pixelsHigh) else {
            return nil
        }

        let x = Int(floor(selection.x))
        let y = Int(floor(selection.y))
        let edgeX = Int(ceil(maxX))
        let edgeY = Int(ceil(maxY))
        guard edgeX > x, edgeY > y else { return nil }
        return PixelRectangle(x: x, y: y, width: edgeX - x, height: edgeY - y)
    }

    private func makePixelRegion(
        from bitmap: NSBitmapImageRep,
        rectangle: PixelRectangle
    ) -> NSBitmapImageRep? {
        guard let region = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: rectangle.width,
            pixelsHigh: rectangle.height,
            bitsPerSample: bitmap.bitsPerSample,
            samplesPerPixel: bitmap.samplesPerPixel,
            hasAlpha: bitmap.hasAlpha,
            isPlanar: bitmap.isPlanar,
            colorSpaceName: bitmap.colorSpaceName,
            bitmapFormat: bitmap.bitmapFormat,
            bytesPerRow: 0,
            bitsPerPixel: bitmap.bitsPerPixel
        ) else {
            return nil
        }

        let samplesPerPixel = bitmap.samplesPerPixel
        guard samplesPerPixel > 0 else {
            return nil
        }

        var samples = [Int](repeating: 0, count: samplesPerPixel)
        let copied = samples.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else {
                return false
            }
            for row in 0..<rectangle.height {
                for column in 0..<rectangle.width {
                    bitmap.getPixel(
                        baseAddress,
                        atX: rectangle.x + column,
                        y: rectangle.y + row
                    )
                    region.setPixel(baseAddress, atX: column, y: row)
                }
            }
            return true
        }
        guard copied else {
            return nil
        }
        region.size = CGSize(width: rectangle.width, height: rectangle.height)
        return region
    }

    private func clearPixelRegion(_ rectangle: PixelRectangle) -> Bool {
        let samplesPerPixel = bitmap.samplesPerPixel
        guard samplesPerPixel > 0 else {
            return false
        }
        var transparentPixel = [Int](repeating: 0, count: samplesPerPixel)
        return transparentPixel.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else {
                return false
            }
            for row in 0..<rectangle.height {
                for column in 0..<rectangle.width {
                    bitmap.setPixel(
                        baseAddress,
                        atX: rectangle.x + column,
                        y: rectangle.y + row
                    )
                }
            }
            return true
        }
    }

    private func copyPixelRegion(
        from source: NSBitmapImageRep,
        toX destinationX: Int,
        y destinationY: Int
    ) -> Bool {
        let samplesPerPixel = bitmap.samplesPerPixel
        guard samplesPerPixel > 0, source.samplesPerPixel == samplesPerPixel else {
            return false
        }
        var samples = [Int](repeating: 0, count: samplesPerPixel)
        return samples.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else {
                return false
            }
            for row in 0..<source.pixelsHigh {
                for column in 0..<source.pixelsWide {
                    source.getPixel(baseAddress, atX: column, y: row)
                    bitmap.setPixel(
                        baseAddress,
                        atX: destinationX + column,
                        y: destinationY + row
                    )
                }
            }
            return true
        }
    }

    /// Applies a captured move and records the destination pixels needed to undo it.
    private func commitPixelMove(
        _ session: PixelMoveSession,
        resultingStateToken: UUID? = nil
    ) -> Bool {
        guard session.offset != PixelOffset(x: 0, y: 0),
              bitmap.hasAlpha else {
            return false
        }

        let source = session.sourceRectangle
        let destination = session.destinationRectangle
        guard destination.x >= 0,
              destination.y >= 0,
              destination.maxX <= bitmap.pixelsWide,
              destination.maxY <= bitmap.pixelsHigh else {
            return false
        }

        let previousDestinationPixels = makePixelRegion(from: bitmap, rectangle: destination)
        guard clearPixelRegion(source),
              copyPixelRegion(from: session.pixelRegion, toX: destination.x, y: destination.y) else {
            pixelMoveHistory.clear()
            return false
        }

        let beforeStateToken = committedStateToken
        let afterStateToken = resultingStateToken ?? UUID()
        if let previousDestinationPixels {
            pixelMoveHistory.record(
                session,
                previousDestinationPixels: previousDestinationPixels,
                beforeStateToken: beforeStateToken,
                afterStateToken: afterStateToken
            )
        } else {
            pixelMoveHistory.clear()
        }

        committedStateToken = afterStateToken
        refreshImageWrapper()
        revision += 1
        return true
    }

    private func publishSelectionRestore(for rectangle: PixelRectangle) {
        guard let geometry = SelectionGeometry(
            width: Double(rectangle.width),
            height: Double(rectangle.height)
        ) else {
            selectionAfterHistoryAction = nil
            selectionRestoreVersion += 1
            return
        }

        selectionAfterHistoryAction = Selection(
            x: Double(rectangle.x),
            y: Double(rectangle.y),
            geometry: geometry
        )
        selectionRestoreVersion += 1
    }

    private func publishSelectionClear() {
        selectionAfterHistoryAction = nil
        selectionRestoreVersion += 1
    }

    private func refreshImageWrapper() {
        let image = NSImage(size: bitmap.size)
        image.addRepresentation(bitmap)
        imageWrapper = image
    }

    private var visibleStateToken: UUID {
        guard let session = floatingPixelMove,
              session.offset != PixelOffset(x: 0, y: 0) else {
            return committedStateToken
        }

        return session.stateToken
    }
}
