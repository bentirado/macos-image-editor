import AppKit

/// The actual pixel displacement applied to an image region.
struct PixelOffset: Equatable {
    let x: Int
    let y: Int

    static let zero = PixelOffset(x: 0, y: 0)
}

/// An integer pixel rectangle with a top-left origin.
struct PixelRectangle: Equatable {
    let x: Int
    let y: Int
    let width: Int
    let height: Int

    var maxX: Int { x + width }
    var maxY: Int { y + height }
}

/// Holds selected pixels as a floating region so repeated drags only change its offset.
final class PixelMoveSession {
    private(set) var pixelRegion: NSBitmapImageRep
    private var imageWrapper: NSImage
    let sourceRectangle: PixelRectangle

    private let imageWidth: Int
    private let imageHeight: Int
    private(set) var offset = PixelOffset.zero
    private(set) var sourceHasBeenRemoved = false
    fileprivate var destinationBeforeComposite: NSBitmapImageRep?

    var destinationRectangle: PixelRectangle {
        PixelRectangle(
            x: sourceRectangle.x + offset.x,
            y: sourceRectangle.y + offset.y,
            width: sourceRectangle.width,
            height: sourceRectangle.height
        )
    }

    var hasBeenCommitted: Bool {
        destinationBeforeComposite != nil
    }

    var undoMemoryCostInBytes: Int {
        let sourceCost = Self.memoryCost(of: pixelRegion)
        guard let destinationBeforeComposite else {
            return sourceCost
        }
        let destinationCost = Self.memoryCost(of: destinationBeforeComposite)
        let (combinedCost, overflow) = sourceCost.addingReportingOverflow(destinationCost)
        return overflow ? Int.max : combinedCost
    }

    var nsImage: NSImage {
        imageWrapper
    }

    fileprivate func markSourceAsRemoved() {
        sourceHasBeenRemoved = true
    }

    fileprivate func markSourceAsRestored() {
        sourceHasBeenRemoved = false
    }

    fileprivate init(
        pixelRegion: NSBitmapImageRep,
        sourceRectangle: PixelRectangle,
        imageWidth: Int,
        imageHeight: Int
    ) {
        self.pixelRegion = pixelRegion
        let image = NSImage(size: pixelRegion.size)
        image.addRepresentation(pixelRegion)
        self.imageWrapper = image
        self.sourceRectangle = sourceRectangle
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
    }

    /// Sets the preview displacement, clamped so the whole region remains in the image.
    @discardableResult
    func setOffset(byX x: Int, byY y: Int) -> PixelOffset {
        offset = PixelOffset(
            x: min(max(x, -sourceRectangle.x), imageWidth - sourceRectangle.maxX),
            y: min(max(y, -sourceRectangle.y), imageHeight - sourceRectangle.maxY)
        )
        return offset
    }

    fileprivate func replacePixelRegion(with bitmap: NSBitmapImageRep) {
        pixelRegion = bitmap
        let image = NSImage(size: bitmap.size)
        image.addRepresentation(bitmap)
        imageWrapper = image
    }

    private static func memoryCost(of bitmap: NSBitmapImageRep) -> Int {
        let planeCount = max(1, bitmap.numberOfPlanes)
        let (byteCount, overflow) = bitmap.bytesPerPlane.multipliedReportingOverflow(by: planeCount)
        return overflow ? Int.max : byteCount
    }
}

/// Tracks pixel-move undo sessions within a retained-memory budget.
final class PixelMoveUndoHistory {
    static let defaultMemoryLimitInBytes = 256 * 1024 * 1024

    private(set) var sessions: [PixelMoveSession] = []
    private(set) var undoCursor = 0
    private let memoryLimitInBytes: Int

    var retainedMemoryInBytes: Int {
        sessions.reduce(into: 0) { total, session in
            let (sum, overflow) = total.addingReportingOverflow(session.undoMemoryCostInBytes)
            total = overflow ? Int.max : sum
        }
    }

    init(memoryLimitInBytes: Int) {
        self.memoryLimitInBytes = max(0, memoryLimitInBytes)
    }

    /// Adds a move, discards redo entries, and removes oldest history beyond the budget.
    /// The newest move remains undoable even when that move alone exceeds the budget.
    func record(_ session: PixelMoveSession) {
        if undoCursor < sessions.count {
            sessions.removeSubrange(undoCursor..<sessions.count)
        }
        sessions.append(session)
        undoCursor = sessions.count
        enforceMemoryLimit()
    }

    /// Updates the retained history after a move records its destination pixels.
    func enforceMemoryLimit() {
        while sessions.count > 1, retainedMemoryInBytes > memoryLimitInBytes {
            sessions.removeFirst()
            undoCursor = max(0, undoCursor - 1)
        }
    }

    func didUndo() {
        undoCursor = max(0, undoCursor - 1)
    }

    func didRedo() {
        undoCursor = min(sessions.count, undoCursor + 1)
    }

    func removeAll() {
        sessions.removeAll()
        undoCursor = 0
    }
}

/// Owns an editable bitmap copy so pixel operations can leave the source image untouched.
final class EditableImage {
    private(set) var bitmap: NSBitmapImageRep
    private var imageWrapper: NSImage
    private(set) var floatingPixelMove: PixelMoveSession?

    var pixelSize: CGSize {
        CGSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
    }

    var supportsPixelMovement: Bool {
        let bitsPerPixel = bitmap.bitsPerPixel
        return !bitmap.bitmapFormat.contains(.floatingPointSamples)
            && bitmap.bitsPerSample >= 8
            && bitsPerPixel >= 8
            && bitsPerPixel.isMultiple(of: 8)
            && (bitmap.hasAlpha || bitmap.bitsPerSample <= 16)
    }

    /// Creates an image wrapper that displays the current editable bitmap.
    var nsImage: NSImage {
        imageWrapper
    }

    /// Keeps the current pixel move floating so it can be redrawn and repositioned.
    func setFloatingPixelMove(_ session: PixelMoveSession?) {
        floatingPixelMove = session
    }

    /// Composites the current floating selection into the bitmap, if one exists.
    @discardableResult
    func commitFloatingPixelMove() -> Bool {
        guard let floatingPixelMove else {
            return true
        }
        guard compositePixelMove(floatingPixelMove) else {
            return false
        }
        self.floatingPixelMove = nil
        return true
    }

    /// Creates a temporary bitmap that includes a floating selection without committing it.
    func makeExportBitmap() -> NSBitmapImageRep? {
        guard var exportBitmap = Self.copyBitmap(bitmap) else {
            return nil
        }
        guard let floatingPixelMove else {
            return exportBitmap
        }

        if !exportBitmap.hasAlpha {
            guard let alphaBitmap = Self.bitmapWithAlpha(exportBitmap) else {
                return nil
            }
            exportBitmap = alphaBitmap
        }
        guard Self.drawPixelRegion(floatingPixelMove, into: exportBitmap) else {
            return nil
        }
        return exportBitmap
    }

    /// Extracts selected pixels into a lightweight drag session.
    /// Fractional selection edges round outward so every touched pixel is included.
    func beginPixelMove(in selection: Selection) -> PixelMoveSession? {
        guard supportsPixelMovement,
              let rectangle = pixelRectangle(for: selection),
              let region = makePixelRegion(from: bitmap, rectangle: rectangle) else {
            return nil
        }

        return PixelMoveSession(
            pixelRegion: region,
            sourceRectangle: rectangle,
            imageWidth: bitmap.pixelsWide,
            imageHeight: bitmap.pixelsHigh
        )
    }

    /// Applies a completed move session to the editable bitmap.
    @discardableResult
    func commitPixelMove(_ session: PixelMoveSession) -> Bool {
        guard session.offset != .zero else {
            return true
        }

        if !bitmap.hasAlpha {
            guard let alphaBitmap = Self.bitmapWithAlpha(bitmap),
                  let alphaRegion = Self.bitmapWithAlpha(session.pixelRegion) else {
                return false
            }
            bitmap = alphaBitmap
            let image = NSImage(size: alphaBitmap.size)
            image.addRepresentation(alphaBitmap)
            imageWrapper = image
            session.replacePixelRegion(with: alphaRegion)
        }

        let destination = session.destinationRectangle
        guard Self.canCopyRegion(
            from: session.pixelRegion,
            to: bitmap,
            width: destination.width,
            height: destination.height
        ),
        Self.clearPixelRegion(bitmap, rectangle: session.sourceRectangle),
        Self.copyPixelRegion(
            from: session.pixelRegion,
            sourceX: 0,
            sourceY: 0,
            to: bitmap,
            destinationX: destination.x,
            destinationY: destination.y,
            width: destination.width,
            height: destination.height
        ) else {
            return false
        }

        return true
    }

    /// Composites a floating selection over the bitmap without clearing its original pixels.
    @discardableResult
    func compositePixelMove(_ session: PixelMoveSession) -> Bool {
        guard session.offset != .zero || session.sourceHasBeenRemoved else {
            return true
        }

        if !bitmap.hasAlpha {
            guard let alphaBitmap = Self.bitmapWithAlpha(bitmap),
                  let alphaRegion = Self.bitmapWithAlpha(session.pixelRegion) else {
                return false
            }
            bitmap = alphaBitmap
            let image = NSImage(size: alphaBitmap.size)
            image.addRepresentation(alphaBitmap)
            imageWrapper = image
            session.replacePixelRegion(with: alphaRegion)
        }

        let destination = session.destinationRectangle
        guard destination.x >= 0,
              destination.y >= 0,
              destination.maxX <= bitmap.pixelsWide,
              destination.maxY <= bitmap.pixelsHigh else {
            return false
        }

        if session.destinationBeforeComposite == nil {
            guard let destinationSnapshot = makePixelRegion(from: bitmap, rectangle: destination) else {
                return false
            }
            session.destinationBeforeComposite = destinationSnapshot
        }

        return Self.drawPixelRegion(session, into: bitmap)
    }

    /// Clears the original region once the floating selection begins moving.
    @discardableResult
    func removePixelMoveSource(_ session: PixelMoveSession) -> Bool {
        guard !session.sourceHasBeenRemoved else {
            return true
        }
        guard session.offset != .zero else {
            return true
        }

        if !bitmap.hasAlpha {
            guard let alphaBitmap = Self.bitmapWithAlpha(bitmap),
                  let alphaRegion = Self.bitmapWithAlpha(session.pixelRegion) else {
                return false
            }
            bitmap = alphaBitmap
            let image = NSImage(size: alphaBitmap.size)
            image.addRepresentation(alphaBitmap)
            imageWrapper = image
            session.replacePixelRegion(with: alphaRegion)
        }

        guard Self.clearPixelRegion(bitmap, rectangle: session.sourceRectangle) else {
            return false
        }
        session.markSourceAsRemoved()
        return true
    }

    /// Restores the original source and the pixels underneath a committed destination.
    @discardableResult
    func undoPixelMove(_ session: PixelMoveSession) -> Bool {
        guard session.sourceHasBeenRemoved else {
            return false
        }
        if let destinationSnapshot = session.destinationBeforeComposite,
           !restorePixelRegion(destinationSnapshot, at: session.destinationRectangle) {
            return false
        }
        guard restorePixelRegion(session.pixelRegion, at: session.sourceRectangle) else {
            return false
        }
        session.markSourceAsRestored()
        floatingPixelMove = nil
        return true
    }

    /// Reapplies a pixel move using only the source and destination regions.
    @discardableResult
    func redoPixelMove(_ session: PixelMoveSession) -> Bool {
        guard !session.sourceHasBeenRemoved else {
            return false
        }
        guard removePixelMoveSource(session) else {
            return false
        }
        guard let destinationSnapshot = session.destinationBeforeComposite else {
            floatingPixelMove = session
            return true
        }
        guard restorePixelRegion(destinationSnapshot, at: session.destinationRectangle) else {
            return false
        }
        guard Self.drawPixelRegion(session, into: bitmap) else {
            return false
        }
        floatingPixelMove = nil
        return true
    }

    private func restorePixelRegion(_ region: NSBitmapImageRep, at rectangle: PixelRectangle) -> Bool {
        if !bitmap.hasAlpha {
            guard let alphaBitmap = Self.bitmapWithAlpha(bitmap) else {
                return false
            }
            bitmap = alphaBitmap
            let image = NSImage(size: alphaBitmap.size)
            image.addRepresentation(alphaBitmap)
            imageWrapper = image
        }

        let compatibleRegion: NSBitmapImageRep
        if region.hasAlpha {
            compatibleRegion = region
        } else if let alphaRegion = Self.bitmapWithAlpha(region) {
            compatibleRegion = alphaRegion
        } else {
            return false
        }
        return Self.copyPixelRegion(
            from: compatibleRegion,
            sourceX: 0,
            sourceY: 0,
            to: bitmap,
            destinationX: rectangle.x,
            destinationY: rectangle.y,
            width: rectangle.width,
            height: rectangle.height
        )
    }

    private static func drawPixelRegion(_ session: PixelMoveSession, into bitmap: NSBitmapImageRep) -> Bool {
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            return false
        }
        let image = NSImage(size: session.pixelRegion.size)
        image.addRepresentation(session.pixelRegion)
        let destination = session.destinationRectangle
        let targetRect = NSRect(
            x: destination.x,
            y: bitmap.pixelsHigh - destination.maxY,
            width: destination.width,
            height: destination.height
        )

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .none
        image.draw(
            in: targetRect,
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
        NSGraphicsContext.restoreGraphicsState()
        return true
    }

    /// Moves a selected region and returns the displacement actually applied.
    /// This convenience operation is also used by model tests.
    func movePixels(in selection: Selection, byX deltaX: Int, byY deltaY: Int) -> PixelOffset? {
        guard let session = beginPixelMove(in: selection) else {
            return nil
        }
        let offset = session.setOffset(byX: deltaX, byY: deltaY)
        guard commitPixelMove(session) else {
            return nil
        }
        return offset
    }

    private func pixelRectangle(for selection: Selection) -> PixelRectangle? {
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

        return PixelRectangle(
            x: sourceX,
            y: sourceY,
            width: regionWidth,
            height: regionHeight
        )
    }

    private func makePixelRegion(
        from source: NSBitmapImageRep,
        rectangle: PixelRectangle
    ) -> NSBitmapImageRep? {
        guard let region = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: rectangle.width,
            pixelsHigh: rectangle.height,
            bitsPerSample: source.bitsPerSample,
            samplesPerPixel: source.samplesPerPixel,
            hasAlpha: source.hasAlpha,
            isPlanar: source.isPlanar,
            colorSpaceName: source.colorSpaceName,
            bitmapFormat: source.bitmapFormat,
            bytesPerRow: 0,
            bitsPerPixel: source.bitsPerPixel
        ) else {
            return nil
        }

        region.size = NSSize(width: rectangle.width, height: rectangle.height)
        guard Self.copyPixelRegion(
            from: source,
            sourceX: rectangle.x,
            sourceY: rectangle.y,
            to: region,
            destinationX: 0,
            destinationY: 0,
            width: rectangle.width,
            height: rectangle.height
        ) else {
            return nil
        }
        return region
    }

    private static func bitmapPlanes(of bitmap: NSBitmapImageRep) -> [UnsafeMutablePointer<UInt8>?]? {
        guard bitmap.numberOfPlanes > 0, bitmap.numberOfPlanes <= 5 else {
            return nil
        }

        var planes = [UnsafeMutablePointer<UInt8>?](repeating: nil, count: 5)
        let loaded = planes.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else {
                return false
            }
            bitmap.getBitmapDataPlanes(baseAddress)
            return true
        }
        return loaded ? planes : nil
    }

    private static func canCopyRegion(
        from source: NSBitmapImageRep,
        to destination: NSBitmapImageRep,
        width: Int,
        height: Int
    ) -> Bool {
        guard width > 0,
              height > 0,
              source.numberOfPlanes == destination.numberOfPlanes,
              source.numberOfPlanes > 0,
              source.numberOfPlanes <= 5,
              source.bitsPerPixel == destination.bitsPerPixel,
              source.bitsPerPixel >= 8,
              source.bitsPerPixel.isMultiple(of: 8),
              width <= Int.max / (source.bitsPerPixel / 8) else {
            return false
        }

        let rowByteCount = width * (source.bitsPerPixel / 8)
        return rowByteCount <= source.bytesPerRow
            && rowByteCount <= destination.bytesPerRow
    }

    @discardableResult
    private static func copyPixelRegion(
        from source: NSBitmapImageRep,
        sourceX: Int,
        sourceY: Int,
        to destination: NSBitmapImageRep,
        destinationX: Int,
        destinationY: Int,
        width: Int,
        height: Int
    ) -> Bool {
        guard sourceX >= 0,
              sourceY >= 0,
              destinationX >= 0,
              destinationY >= 0,
              sourceX <= source.pixelsWide - width,
              sourceY <= source.pixelsHigh - height,
              destinationX <= destination.pixelsWide - width,
              destinationY <= destination.pixelsHigh - height,
              canCopyRegion(from: source, to: destination, width: width, height: height),
              let sourcePlanes = bitmapPlanes(of: source),
              let destinationPlanes = bitmapPlanes(of: destination) else {
            return false
        }

        let bytesPerPixel = source.bitsPerPixel / 8
        let byteCount = width * bytesPerPixel
        for plane in 0..<source.numberOfPlanes {
            guard let sourceData = sourcePlanes[plane],
                  let destinationData = destinationPlanes[plane] else {
                return false
            }

            for row in 0..<height {
                let sourceOffset = (sourceY + row) * source.bytesPerRow + sourceX * bytesPerPixel
                let destinationOffset = (destinationY + row) * destination.bytesPerRow
                    + destinationX * bytesPerPixel
                destinationData.advanced(by: destinationOffset).update(
                    from: sourceData.advanced(by: sourceOffset),
                    count: byteCount
                )
            }
        }
        return true
    }

    private static func clearPixelRegion(
        _ bitmap: NSBitmapImageRep,
        rectangle: PixelRectangle
    ) -> Bool {
        guard rectangle.x >= 0,
              rectangle.y >= 0,
              rectangle.maxX <= bitmap.pixelsWide,
              rectangle.maxY <= bitmap.pixelsHigh,
              canCopyRegion(from: bitmap, to: bitmap, width: rectangle.width, height: rectangle.height),
              let planes = bitmapPlanes(of: bitmap) else {
            return false
        }

        let bytesPerPixel = bitmap.bitsPerPixel / 8
        let byteCount = rectangle.width * bytesPerPixel
        for plane in 0..<bitmap.numberOfPlanes {
            guard let data = planes[plane] else {
                return false
            }

            for row in 0..<rectangle.height {
                let offset = (rectangle.y + row) * bitmap.bytesPerRow + rectangle.x * bytesPerPixel
                data.advanced(by: offset).update(repeating: 0, count: byteCount)
            }
        }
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

    private static func copyBitmap(_ source: NSBitmapImageRep) -> NSBitmapImageRep? {
        guard let copy = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: source.pixelsWide,
            pixelsHigh: source.pixelsHigh,
            bitsPerSample: source.bitsPerSample,
            samplesPerPixel: source.samplesPerPixel,
            hasAlpha: source.hasAlpha,
            isPlanar: source.isPlanar,
            colorSpaceName: source.colorSpaceName,
            bitmapFormat: source.bitmapFormat,
            bytesPerRow: source.bytesPerRow,
            bitsPerPixel: source.bitsPerPixel
        ),
        Self.copyPixelData(from: source, to: copy) else {
            return nil
        }
        copy.size = source.size
        return copy
    }

    /// Converts an opaque bitmap into an RGBA representation using AppKit's drawing pipeline.
    private static func bitmapWithAlpha(_ source: NSBitmapImageRep) -> NSBitmapImageRep? {
        guard !source.hasAlpha else {
            return source
        }

        let bitsPerSample = max(8, min(source.bitsPerSample, 16))
        guard let alphaBitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: source.pixelsWide,
            pixelsHigh: source.pixelsHigh,
            bitsPerSample: bitsPerSample,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ),
        let context = NSGraphicsContext(bitmapImageRep: alphaBitmap) else {
            return nil
        }

        let imageRect = NSRect(x: 0, y: 0, width: source.pixelsWide, height: source.pixelsHigh)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .none
        let didDraw = source.draw(
            in: imageRect,
            from: imageRect,
            operation: .copy,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
        NSGraphicsContext.restoreGraphicsState()

        guard didDraw else {
            return nil
        }
        alphaBitmap.size = source.size
        return alphaBitmap
    }
}
