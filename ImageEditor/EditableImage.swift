import AppKit
import Accelerate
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

/// Holds copied pixels above the image until a paste is committed or canceled.
final class PixelPasteSession {
    let pixelRegion: NSBitmapImageRep
    let image: NSImage
    let initialRectangle: PixelRectangle

    private let imageWidth: Int
    private let imageHeight: Int
    private(set) var offset = PixelOffset(x: 0, y: 0)

    var destinationRectangle: PixelRectangle {
        PixelRectangle(
            x: initialRectangle.x + offset.x,
            y: initialRectangle.y + offset.y,
            width: initialRectangle.width,
            height: initialRectangle.height
        )
    }

    fileprivate init(pixelRegion: NSBitmapImageRep, imageWidth: Int, imageHeight: Int) {
        self.pixelRegion = pixelRegion
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        initialRectangle = PixelRectangle(
            x: (imageWidth - pixelRegion.pixelsWide) / 2,
            y: (imageHeight - pixelRegion.pixelsHigh) / 2,
            width: pixelRegion.pixelsWide,
            height: pixelRegion.pixelsHigh
        )
        let image = NSImage(size: pixelRegion.size)
        image.addRepresentation(pixelRegion)
        self.image = image
    }

    /// Moves the paste preview while keeping all pasted pixels inside the image.
    @discardableResult
    func setOffset(byX x: Int, byY y: Int) -> PixelOffset {
        offset = PixelOffset(
            x: min(max(x, -initialRectangle.x), imageWidth - initialRectangle.maxX),
            y: min(max(y, -initialRectangle.y), imageHeight - initialRectangle.maxY)
        )
        return offset
    }
}

/// Owns an editable bitmap copy so pixel operations can leave the source image untouched.
@Observable
final class EditableImage {
    private(set) var bitmap: NSBitmapImageRep
    private var imageWrapper: NSImage
    private(set) var floatingPixelMove: PixelMoveSession?
    private(set) var floatingPixelPaste: PixelPasteSession?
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
        return floatingPixelMove != nil || floatingPixelPaste != nil || pixelMoveHistory.canUndo
    }

    /// Whether a committed pixel move can be redone in the current state.
    var canRedoPixelMove: Bool {
        _ = revision
        return floatingPixelMove == nil && floatingPixelPaste == nil && pixelMoveHistory.canRedo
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

    /// Returns an independent pixel snapshot of a valid selection without changing the image.
    func copyPixels(in selection: Selection) -> NSBitmapImageRep? {
        guard floatingPixelMove == nil, floatingPixelPaste == nil,
              let selectionRectangle = pixelRectangle(for: selection) else { return nil }
        return makePixelRegion(from: bitmap, rectangle: selectionRectangle)
    }

    /// Whether a selection can be copied or cut in the current editor state.
    func canCopyPixels(in selection: Selection?) -> Bool {
        guard floatingPixelMove == nil, floatingPixelPaste == nil,
              let selection else { return false }
        return pixelRectangle(for: selection) != nil
    }

    /// Removes selected pixels after creating the snapshot that should be written to the clipboard.
    @discardableResult
    func cutPixels(in selection: Selection) -> NSBitmapImageRep? {
        guard floatingPixelMove == nil, floatingPixelPaste == nil,
              let rectangle = pixelRectangle(for: selection),
              ensureAlphaChannel(),
              let pixels = makePixelRegion(from: bitmap, rectangle: rectangle) else {
            return nil
        }

        let beforeStateToken = committedStateToken
        let afterStateToken = UUID()
        guard clearPixelRegion(rectangle) else { return nil }
        pixelMoveHistory.recordCut(
            rectangle: rectangle,
            pixels: pixels,
            beforeStateToken: beforeStateToken,
            afterStateToken: afterStateToken
        )
        committedStateToken = afterStateToken
        publishSelectionRestore(for: rectangle)
        refreshImageWrapper()
        revision += 1
        return pixels
    }

    /// Captures a raster image for a centered floating paste preview if it fits the canvas.
    func beginPixelPaste(_ source: NSBitmapImageRep) -> PixelPasteSession? {
        guard floatingPixelMove == nil, floatingPixelPaste == nil,
              source.pixelsWide > 0, source.pixelsHigh > 0,
              source.pixelsWide <= bitmap.pixelsWide,
              source.pixelsHigh <= bitmap.pixelsHigh,
              let region = makeRGBARegion(from: source) else {
            return nil
        }
        return PixelPasteSession(
            pixelRegion: region,
            imageWidth: bitmap.pixelsWide,
            imageHeight: bitmap.pixelsHigh
        )
    }

    /// Makes a floating paste visible without modifying the underlying bitmap.
    func setFloatingPixelPaste(_ session: PixelPasteSession?) {
        floatingPixelPaste = session
        if let session {
            publishSelectionRestore(for: session.destinationRectangle)
        }
        revision += 1
    }

    /// Composites a floating paste over the image and adds it to shared edit history.
    @discardableResult
    func commitFloatingPixelPaste() -> Bool {
        guard let session = floatingPixelPaste else { return true }
        guard ensureAlphaChannel(),
              let previousPixels = makePixelRegion(from: bitmap, rectangle: session.destinationRectangle),
              let compositedPixels = makeSourceOverRegion(session.pixelRegion, over: bitmap, at: session.destinationRectangle),
              copyPixelRegion(from: compositedPixels, toX: session.destinationRectangle.x, y: session.destinationRectangle.y) else {
            return false
        }

        let beforeStateToken = committedStateToken
        let afterStateToken = UUID()
        pixelMoveHistory.recordPaste(
            rectangle: session.destinationRectangle,
            pastedPixels: compositedPixels,
            previousDestinationPixels: previousPixels,
            beforeStateToken: beforeStateToken,
            afterStateToken: afterStateToken
        )
        committedStateToken = afterStateToken
        floatingPixelPaste = nil
        publishSelectionRestore(for: session.destinationRectangle)
        refreshImageWrapper()
        revision += 1
        return true
    }

    /// Discards the floating paste without changing pixels or edit history.
    func cancelFloatingPixelPaste() {
        guard floatingPixelPaste != nil else { return }
        floatingPixelPaste = nil
        publishSelectionClear()
        revision += 1
    }

    /// Keeps a completed move floating so it can be repositioned after the drop.
    func setFloatingPixelMove(_ session: PixelMoveSession?) {
        floatingPixelMove = session
        revision += 1
    }

    /// Commits the floating pixels into the bitmap, ending the move session.
    @discardableResult
    func commitFloatingPixelMove() -> Bool {
        guard floatingPixelPaste == nil else { return false }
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
        if floatingPixelPaste != nil {
            floatingPixelPaste = nil
            publishSelectionClear()
            revision += 1
            return true
        }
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
        case let .cut(cut):
            guard copyPixelRegion(from: cut.pixels, toX: cut.rectangle.x, y: cut.rectangle.y) else { return false }
            committedStateToken = cut.beforeStateToken
            publishSelectionRestore(for: cut.rectangle)
        case let .paste(paste):
            guard copyPixelRegion(from: paste.previousDestinationPixels, toX: paste.rectangle.x, y: paste.rectangle.y) else { return false }
            committedStateToken = paste.beforeStateToken
            publishSelectionRestore(for: paste.rectangle)
        }

        pixelMoveHistory.didUndo()
        refreshImageWrapper()
        revision += 1
        return true
    }

    /// Redoes the latest undone pixel move unless a floating preview is active.
    @discardableResult
    func redoPixelMove() -> Bool {
        guard floatingPixelMove == nil, floatingPixelPaste == nil, let entry = pixelMoveHistory.nextRedo else {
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
        case let .cut(cut):
            guard clearPixelRegion(cut.rectangle) else { return false }
            committedStateToken = cut.afterStateToken
            publishSelectionRestore(for: cut.rectangle)
        case let .paste(paste):
            guard copyPixelRegion(from: paste.pastedPixels, toX: paste.rectangle.x, y: paste.rectangle.y) else { return false }
            committedStateToken = paste.afterStateToken
            publishSelectionRestore(for: paste.rectangle)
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

    /// Adds an alpha sample to opaque bitmap data without converting its color space.
    private func ensureAlphaChannel() -> Bool {
        guard !bitmap.hasAlpha else {
            return true
        }

        if let alphaBitmap = makeFastRGBAColorBitmap(from: bitmap) {
            bitmap = alphaBitmap
            refreshImageWrapper()
            return true
        }

        let sourceSampleCount = bitmap.samplesPerPixel
        let bitsPerSample = bitmap.bitsPerSample
        guard sourceSampleCount > 0, sourceSampleCount < Int.max else { return false }

        let workingBitsPerSample = max(8, min(bitsPerSample, 16))
        let preservesChannelSamples = workingBitsPerSample == bitsPerSample
            && (bitmap.colorSpaceName == .deviceRGB
                || bitmap.colorSpaceName == .calibratedRGB
                || bitmap.colorSpaceName == .deviceWhite
                || bitmap.colorSpaceName == .calibratedWhite)
        let outputSampleCount = preservesChannelSamples ? sourceSampleCount + 1 : 4
        let outputColorSpaceName = preservesChannelSamples ? bitmap.colorSpaceName : .deviceRGB
        guard let alphaBitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: bitmap.pixelsWide,
            pixelsHigh: bitmap.pixelsHigh,
            bitsPerSample: workingBitsPerSample,
            samplesPerPixel: outputSampleCount,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: outputColorSpaceName,
            bitmapFormat: [],
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return false
        }

        let maximumSampleValue = workingBitsPerSample == 16 ? Int(UInt16.max) : Int(UInt8.max)
        var sourceSamples = [Int](repeating: 0, count: sourceSampleCount)
        var destinationSamples = [Int](repeating: 0, count: outputSampleCount)
        let copied = sourceSamples.withUnsafeMutableBufferPointer { sourceBuffer in
            destinationSamples.withUnsafeMutableBufferPointer { destinationBuffer in
                guard let sourcePixel = sourceBuffer.baseAddress,
                      let destinationPixel = destinationBuffer.baseAddress else {
                    return false
                }

                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        if preservesChannelSamples {
                            bitmap.getPixel(sourcePixel, atX: x, y: y)
                            for sampleIndex in 0..<sourceSampleCount {
                                destinationPixel[sampleIndex] = sourcePixel[sampleIndex]
                            }
                        } else {
                            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                                return false
                            }
                            let rgbSamples = [
                                Int((color.redComponent * CGFloat(maximumSampleValue)).rounded()),
                                Int((color.greenComponent * CGFloat(maximumSampleValue)).rounded()),
                                Int((color.blueComponent * CGFloat(maximumSampleValue)).rounded())
                            ]
                            for sampleIndex in 0..<3 {
                                destinationPixel[sampleIndex] = rgbSamples[sampleIndex]
                            }
                        }
                        destinationPixel[outputSampleCount - 1] = maximumSampleValue
                        alphaBitmap.setPixel(destinationPixel, atX: x, y: y)
                    }
                }
                return true
            }
        }

        guard copied else { return false }
        alphaBitmap.size = bitmap.size
        bitmap = alphaBitmap
        refreshImageWrapper()
        return true
    }

    /// Adds opaque alpha to a common packed RGB bitmap by interleaving samples directly.
    private func makeFastRGBAColorBitmap(from source: NSBitmapImageRep) -> NSBitmapImageRep? {
        guard !source.isPlanar,
              source.bitsPerSample == 8,
              source.samplesPerPixel == 3,
              source.bitsPerPixel == 24
                || (source.bitsPerPixel == 32 && source.bitmapFormat.isEmpty),
              source.colorSpaceName == .deviceRGB || source.colorSpaceName == .calibratedRGB,
              let destination = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: source.pixelsWide,
                pixelsHigh: source.pixelsHigh,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: source.colorSpaceName,
                bitmapFormat: [],
                bytesPerRow: 0,
                bitsPerPixel: 0
              ) else {
            return nil
        }

        var sourcePlanes = [UnsafeMutablePointer<UInt8>?](repeating: nil, count: 5)
        var destinationPlanes = [UnsafeMutablePointer<UInt8>?](repeating: nil, count: 5)
        let sourceLoaded = sourcePlanes.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else { return false }
            source.getBitmapDataPlanes(baseAddress)
            return true
        }
        let destinationLoaded = destinationPlanes.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else { return false }
            destination.getBitmapDataPlanes(baseAddress)
            return true
        }

        guard sourceLoaded,
              destinationLoaded,
              let sourceData = sourcePlanes[0],
              let destinationData = destinationPlanes[0] else {
            return nil
        }

        if source.bitsPerPixel == 24 {
            var sourceBuffer = vImage_Buffer(
                data: UnsafeMutableRawPointer(sourceData),
                height: vImagePixelCount(source.pixelsHigh),
                width: vImagePixelCount(source.pixelsWide),
                rowBytes: source.bytesPerRow
            )
            var destinationBuffer = vImage_Buffer(
                data: UnsafeMutableRawPointer(destinationData),
                height: vImagePixelCount(destination.pixelsHigh),
                width: vImagePixelCount(destination.pixelsWide),
                rowBytes: destination.bytesPerRow
            )
            guard vImageConvert_RGB888toRGBA8888(
                &sourceBuffer,
                nil,
                Pixel_8.max,
                &destinationBuffer,
                false,
                vImage_Flags(kvImageNoFlags)
            ) == kvImageNoError else {
                return nil
            }
        } else {
            // Three-sample 32-bit bitmaps with the default byte order have a padding
            // byte per pixel, so RGB888 conversion cannot read them directly. Process
            // disjoint row ranges in parallel while preserving each channel byte exactly.
            let workerCount = min(ProcessInfo.processInfo.activeProcessorCount, source.pixelsHigh)
            let rowsPerWorker = (source.pixelsHigh + workerCount - 1) / workerCount
            DispatchQueue.concurrentPerform(iterations: workerCount) { worker in
                let startY = worker * rowsPerWorker
                let endY = min(startY + rowsPerWorker, source.pixelsHigh)
                guard startY < endY else { return }

                for y in startY..<endY {
                    let sourceRow = sourceData.advanced(by: y * source.bytesPerRow)
                    let destinationRow = destinationData.advanced(by: y * destination.bytesPerRow)
                    for x in 0..<source.pixelsWide {
                        let sourceIndex = x * 4
                        let destinationIndex = x * 4
                        destinationRow[destinationIndex] = sourceRow[sourceIndex]
                        destinationRow[destinationIndex + 1] = sourceRow[sourceIndex + 1]
                        destinationRow[destinationIndex + 2] = sourceRow[sourceIndex + 2]
                        destinationRow[destinationIndex + 3] = UInt8.max
                    }
                }
            }
        }

        destination.size = source.size
        return destination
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

    private func makeRGBARegion(from source: NSBitmapImageRep) -> NSBitmapImageRep? {
        guard let region = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: source.pixelsWide,
            pixelsHigh: source.pixelsHigh,
            bitsPerSample: max(8, min(source.bitsPerSample, 16)),
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }

        for y in 0..<source.pixelsHigh {
            for x in 0..<source.pixelsWide {
                guard let color = source.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                    return nil
                }
                let rgbaColor = NSColor(
                    deviceRed: color.redComponent,
                    green: color.greenComponent,
                    blue: color.blueComponent,
                    alpha: color.alphaComponent
                )
                region.setColor(rgbaColor, atX: x, y: y)
            }
        }
        region.size = CGSize(width: source.pixelsWide, height: source.pixelsHigh)
        return region
    }

    private func makeSourceOverRegion(
        _ source: NSBitmapImageRep,
        over destination: NSBitmapImageRep,
        at rectangle: PixelRectangle
    ) -> NSBitmapImageRep? {
        guard let result = makeContextCompatiblePixelRegion(from: destination, rectangle: rectangle) else {
            return nil
        }

        guard let context = NSGraphicsContext(bitmapImageRep: result) else {
            return makeSourceOverRegionUsingColorConversion(
                source,
                over: destination,
                initialResult: result,
                at: rectangle
            )
        }

        let sourceImage = NSImage(size: NSSize(width: source.pixelsWide, height: source.pixelsHigh))
        sourceImage.addRepresentation(source)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .none
        sourceImage.draw(
            in: NSRect(x: 0, y: 0, width: rectangle.width, height: rectangle.height),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        result.size = CGSize(width: rectangle.width, height: rectangle.height)
        return result
    }

    /// Copies a destination region into a nonplanar, standard-layout bitmap suitable for drawing.
    private func makeContextCompatiblePixelRegion(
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
            isPlanar: false,
            colorSpaceName: bitmap.colorSpaceName,
            bitmapFormat: [],
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }

        let sampleCount = bitmap.samplesPerPixel
        guard sampleCount > 0 else { return nil }
        var pixel = [Int](repeating: 0, count: sampleCount)
        let copied = pixel.withUnsafeMutableBufferPointer { buffer in
            guard let samples = buffer.baseAddress else { return false }
            for y in 0..<rectangle.height {
                for x in 0..<rectangle.width {
                    bitmap.getPixel(samples, atX: rectangle.x + x, y: rectangle.y + y)
                    region.setPixel(samples, atX: x, y: y)
                }
            }
            return true
        }
        guard copied else { return nil }
        region.size = CGSize(width: rectangle.width, height: rectangle.height)
        return region
    }

    /// Composites using AppKit color conversion when the bitmap format cannot back a graphics context.
    private func makeSourceOverRegionUsingColorConversion(
        _ source: NSBitmapImageRep,
        over destination: NSBitmapImageRep,
        initialResult: NSBitmapImageRep,
        at rectangle: PixelRectangle
    ) -> NSBitmapImageRep? {
        for y in 0..<rectangle.height {
            for x in 0..<rectangle.width {
                guard let sourceColor = source.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      let destinationColor = destination.colorAt(x: rectangle.x + x, y: rectangle.y + y)?.usingColorSpace(.deviceRGB) else {
                    return nil
                }
                let sourceAlpha = sourceColor.alphaComponent
                if sourceAlpha <= 0 {
                    continue
                }

                let destinationAlpha = destinationColor.alphaComponent
                let outputAlpha = sourceAlpha + destinationAlpha * (1 - sourceAlpha)
                guard outputAlpha > 0 else {
                    initialResult.setColor(.clear, atX: x, y: y)
                    continue
                }
                let destinationWeight = destinationAlpha * (1 - sourceAlpha)
                let color = NSColor(
                    deviceRed: (sourceColor.redComponent * sourceAlpha + destinationColor.redComponent * destinationWeight) / outputAlpha,
                    green: (sourceColor.greenComponent * sourceAlpha + destinationColor.greenComponent * destinationWeight) / outputAlpha,
                    blue: (sourceColor.blueComponent * sourceAlpha + destinationColor.blueComponent * destinationWeight) / outputAlpha,
                    alpha: outputAlpha
                )
                initialResult.setColor(color, atX: x, y: y)
            }
        }
        initialResult.size = CGSize(width: rectangle.width, height: rectangle.height)
        return initialResult
    }

    /// Applies the current floating paste to an export bitmap without changing editor state.
    func applyFloatingPixelPaste(to exportBitmap: NSBitmapImageRep) -> Bool {
        guard let session = floatingPixelPaste else { return true }
        guard let result = makeSourceOverRegion(session.pixelRegion, over: exportBitmap, at: session.destinationRectangle) else {
            return false
        }
        return Self.copyPixelRegion(
            from: result,
            to: exportBitmap,
            destinationX: session.destinationRectangle.x,
            y: session.destinationRectangle.y
        )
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
        Self.copyPixelRegion(from: source, to: bitmap, destinationX: destinationX, y: destinationY)
    }

    private static func copyPixelRegion(
        from source: NSBitmapImageRep,
        to destination: NSBitmapImageRep,
        destinationX: Int,
        y destinationY: Int
    ) -> Bool {
        let samplesPerPixel = destination.samplesPerPixel
        guard samplesPerPixel > 0,
              source.samplesPerPixel == samplesPerPixel,
              destinationX >= 0,
              destinationY >= 0,
              destinationX + source.pixelsWide <= destination.pixelsWide,
              destinationY + source.pixelsHigh <= destination.pixelsHigh else {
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
                    destination.setPixel(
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
