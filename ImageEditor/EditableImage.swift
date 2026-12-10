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
    let id = UUID()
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

/// A named raster layer that retains its pixels and pixel-edit history.
@Observable
final class EditableLayer: Identifiable {
    let id: UUID
    var name: String
    var isVisible: Bool
    fileprivate let state: LayerEditingState

    var bitmap: NSBitmapImageRep { state.bitmap }

    fileprivate init(
        name: String,
        bitmap: NSBitmapImageRep,
        id: UUID = UUID(),
        undoMemoryLimitInBytes: Int = PixelMoveUndoHistory.defaultMemoryLimitInBytes
    ) {
        self.id = id
        self.name = name
        self.isVisible = true
        self.state = LayerEditingState(bitmap: bitmap, undoMemoryLimitInBytes: undoMemoryLimitInBytes)
    }
}

@Observable
fileprivate final class LayerEditingState {
    var bitmap: NSBitmapImageRep
    var imageWrapper: NSImage
    var floatingPixelMove: PixelMoveSession?
    var floatingPixelPaste: PixelPasteSession?
    @ObservationIgnored let pixelMoveHistory: PixelMoveUndoHistory
    var revision = 0
    var selectionAfterHistoryAction: Selection?
    var selectionRestoreVersion = 0
    var committedStateToken: UUID
    var savedStateToken: UUID

    var visibleStateToken: UUID {
        guard let session = floatingPixelMove,
              session.offset != PixelOffset(x: 0, y: 0) else {
            return committedStateToken
        }
        return session.stateToken
    }

    init(
        bitmap: NSBitmapImageRep,
        undoMemoryLimitInBytes: Int = PixelMoveUndoHistory.defaultMemoryLimitInBytes
    ) {
        self.bitmap = bitmap
        pixelMoveHistory = PixelMoveUndoHistory(memoryLimitInBytes: undoMemoryLimitInBytes)
        let image = NSImage(size: bitmap.size)
        image.addRepresentation(bitmap)
        imageWrapper = image
        let initialState = UUID()
        committedStateToken = initialState
        savedStateToken = initialState
    }
}

/// Owns an editable bottom-to-top raster layer stack and pixel operations on its active layer.
@Observable
final class EditableImage {
    private(set) var layers: [EditableLayer]
    private var activeLayerIndex: Int
    private var layerStackStateToken: UUID
    private var savedLayerStackStateToken: UUID
    private let undoMemoryLimitInBytes: Int
    private var cachedCompositeBitmap: NSBitmapImageRep?
    private var cachedCompositeImage: NSImage?
    private var cachedMoveBackground: (sessionID: UUID, image: NSImage)?
    private var cachedMoveForeground: (sessionID: UUID, image: NSImage)?

    private var activeLayer: EditableLayer { layers[activeLayerIndex] }
    private(set) var bitmap: NSBitmapImageRep {
        get { activeLayer.state.bitmap }
        set { activeLayer.state.bitmap = newValue }
    }
    private(set) var floatingPixelMove: PixelMoveSession? {
        get { activeLayer.state.floatingPixelMove }
        set { activeLayer.state.floatingPixelMove = newValue }
    }
    private(set) var floatingPixelPaste: PixelPasteSession? {
        get { activeLayer.state.floatingPixelPaste }
        set { activeLayer.state.floatingPixelPaste = newValue }
    }
    private var pixelMoveHistory: PixelMoveUndoHistory { activeLayer.state.pixelMoveHistory }
    private(set) var revision: Int {
        get { activeLayer.state.revision }
        set { activeLayer.state.revision = newValue }
    }
    private(set) var selectionAfterHistoryAction: Selection? {
        get { activeLayer.state.selectionAfterHistoryAction }
        set { activeLayer.state.selectionAfterHistoryAction = newValue }
    }
    private(set) var selectionRestoreVersion: Int {
        get { activeLayer.state.selectionRestoreVersion }
        set { activeLayer.state.selectionRestoreVersion = newValue }
    }
    private var committedStateToken: UUID {
        get { activeLayer.state.committedStateToken }
        set { activeLayer.state.committedStateToken = newValue }
    }
    private var savedStateToken: UUID {
        get { activeLayer.state.savedStateToken }
        set { activeLayer.state.savedStateToken = newValue }
    }

    /// Returns a cached composite of visible layers, with bottom layers drawn first.
    var nsImage: NSImage {
        if let cachedCompositeImage { return cachedCompositeImage }
        let image = NSImage(size: bitmap.size)
        if let composite = compositedBitmap() {
            image.addRepresentation(composite)
        }
        cachedCompositeImage = image
        return image
    }

    /// Stable identity of the currently active layer.
    var activeLayerID: UUID { activeLayer.id }

    /// Total bitmap memory retained by undo and redo records across all layers.
    var retainedUndoMemoryInBytes: Int {
        layers.reduce(0) { $0 + $1.state.pixelMoveHistory.retainedMemoryInBytes }
    }

    /// Whether the active layer and any floating preview should be visible.
    var activeLayerIsVisible: Bool { activeLayer.isVisible }

    /// Adds a transparent layer directly above the active layer and selects it.
    /// Returns the current active layer when a floating edit cannot be committed.
    @discardableResult
    func addLayer(name: String) -> EditableLayer {
        guard commitFloatingEditForActiveLayer() else {
            return activeLayer
        }
        guard let transparentBitmap = Self.makeTransparentBitmap(
            width: bitmap.pixelsWide,
            height: bitmap.pixelsHigh,
            size: bitmap.size,
            colorSpaceName: bitmap.colorSpaceName
        ) else {
            return activeLayer
        }

        let normalizedName = Self.normalizedLayerName(name)
        let layer = EditableLayer(
            name: normalizedName.isEmpty ? "Layer \(layers.count + 1)" : normalizedName,
            bitmap: transparentBitmap
        )
        recordCurrentCropForNewLayer(layer)
        let insertionIndex = activeLayerIndex + 1
        layers.insert(layer, at: insertionIndex)
        activeLayerIndex = insertionIndex
        rebalanceUndoMemoryLimits()
        prepareSelectionRestoreAfterLayerSwitch()
        publishSelectionClear()
        markLayerStackChanged()
        return layer
    }

    /// Removes a layer unless it is the document's final remaining layer.
    @discardableResult
    func deleteLayer(id: UUID) -> Bool {
        guard layers.count > 1,
              let index = layers.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let isDeletingActiveLayer = index == activeLayerIndex
        if isDeletingActiveLayer {
            layers[index].state.floatingPixelMove = nil
            layers[index].state.floatingPixelPaste = nil
        }
        layers.remove(at: index)
        if index < activeLayerIndex {
            activeLayerIndex -= 1
        } else if isDeletingActiveLayer {
            activeLayerIndex = min(index, layers.count - 1)
            prepareSelectionRestoreAfterLayerSwitch()
            publishSelectionClear()
        }
        rebalanceUndoMemoryLimits()
        markLayerStackChanged()
        return true
    }

    /// Renames a layer while retaining its stable identity.
    @discardableResult
    func renameLayer(id: UUID, to name: String) -> Bool {
        guard let layer = layers.first(where: { $0.id == id }) else { return false }
        let normalizedName = Self.normalizedLayerName(name)
        guard !normalizedName.isEmpty else { return false }
        guard layer.name != normalizedName else { return true }
        layer.name = normalizedName
        markLayerStackChanged()
        return true
    }

    /// Moves a layer to a bottom-to-top stack index.
    @discardableResult
    func moveLayer(id: UUID, toIndex destinationIndex: Int) -> Bool {
        guard let sourceIndex = layers.firstIndex(where: { $0.id == id }),
              layers.indices.contains(destinationIndex) else {
            return false
        }
        guard sourceIndex != destinationIndex else { return true }
        let activeID = activeLayerID
        let layer = layers.remove(at: sourceIndex)
        layers.insert(layer, at: destinationIndex)
        activeLayerIndex = layers.firstIndex(where: { $0.id == activeID }) ?? activeLayerIndex
        markLayerStackChanged()
        return true
    }

    /// Changes whether a layer contributes to the rendered and exported composite.
    @discardableResult
    func setLayerVisibility(id: UUID, isVisible: Bool) -> Bool {
        guard let layer = layers.first(where: { $0.id == id }) else { return false }
        guard layer.isVisible != isVisible else { return true }
        layer.isVisible = isVisible
        markLayerStackChanged()
        return true
    }

    /// Selects a layer as the target for pixel operations.
    @discardableResult
    func setActiveLayer(id: UUID) -> Bool {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return false }
        guard index != activeLayerIndex else { return true }
        guard commitFloatingEditForActiveLayer() else { return false }
        activeLayerIndex = index
        prepareSelectionRestoreAfterLayerSwitch()
        publishSelectionClear()
        return true
    }

    /// Returns a transparent bitmap containing visible layers composited bottom-to-top.
    func compositedBitmap() -> NSBitmapImageRep? {
        compositedBitmap(excludingActiveLayerRegion: nil)
    }

    /// Returns the full layer composite with a floating move rendered at its active-layer position.
    /// The source layers are read only; the preview is assembled into a separate bitmap.
    func compositedBitmap(forPixelMovePreview session: PixelMoveSession) -> NSBitmapImageRep? {
        guard session.destinationRectangle.x >= 0,
              session.destinationRectangle.y >= 0,
              session.destinationRectangle.maxX <= bitmap.pixelsWide,
              session.destinationRectangle.maxY <= bitmap.pixelsHigh,
              let preview = makeCompositeBitmap(
                excludingActiveLayerRegion: session.sourceRectangle,
                throughLayerIndex: nil,
                inserting: session
              ) else {
            return nil
        }
        return preview
    }

    /// Returns the full layer composite with a floating paste rendered at its active-layer position.
    /// The source layers are read only; the preview is assembled into a separate bitmap.
    func compositedBitmap(forPixelPastePreview session: PixelPasteSession) -> NSBitmapImageRep? {
        guard session.destinationRectangle.x >= 0,
              session.destinationRectangle.y >= 0,
              session.destinationRectangle.maxX <= bitmap.pixelsWide,
              session.destinationRectangle.maxY <= bitmap.pixelsHigh,
              let preview = makeCompositeBitmap(
                excludingActiveLayerRegion: nil,
                throughLayerIndex: nil,
                insertingPaste: session
              ) else {
            return nil
        }
        return preview
    }

    /// Returns the canvas background with the active moving pixels removed from their source.
    func nsImage(forPixelMovePreview session: PixelMoveSession) -> NSImage? {
        if let cachedMoveBackground, cachedMoveBackground.sessionID == session.id {
            return cachedMoveBackground.image
        }
        guard let bitmap = makeCompositeBitmap(
            excludingActiveLayerRegion: session.sourceRectangle,
            throughLayerIndex: activeLayerIndex
        ) else {
            return nil
        }
        let image = NSImage(size: bitmap.size)
        image.addRepresentation(bitmap)
        cachedMoveBackground = (session.id, image)
        return image
    }

    /// Returns the composite through the active layer underneath a floating paste.
    func nsImage(forPixelPastePreview session: PixelPasteSession) -> NSImage? {
        if let cachedMoveBackground, cachedMoveBackground.sessionID == session.id {
            return cachedMoveBackground.image
        }
        guard let bitmap = makeCompositeBitmap(
            excludingActiveLayerRegion: nil,
            throughLayerIndex: activeLayerIndex
        ) else {
            return nil
        }
        let image = NSImage(size: bitmap.size)
        image.addRepresentation(bitmap)
        cachedMoveBackground = (session.id, image)
        return image
    }

    /// Returns the cached transparent composite of layers above the moving layer.
    func nsImage(abovePixelMovePreview session: PixelMoveSession) -> NSImage? {
        nsImage(aboveActiveLayerPreviewWithID: session.id)
    }

    /// Returns the transparent composite of visible layers above a floating paste.
    func nsImage(abovePixelPastePreview session: PixelPasteSession) -> NSImage? {
        nsImage(aboveActiveLayerPreviewWithID: session.id)
    }

    private func nsImage(aboveActiveLayerPreviewWithID sessionID: UUID) -> NSImage? {
        if let cachedMoveForeground, cachedMoveForeground.sessionID == sessionID {
            return cachedMoveForeground.image
        }
        guard activeLayerIndex + 1 < layers.count,
              let bitmap = makeTransparentCompositeBitmap(),
              Self.clearBitmap(bitmap) else {
            return nil
        }
        for layer in layers[(activeLayerIndex + 1)...] where layer.isVisible {
            guard Self.composite(layer.bitmap, over: bitmap) else { return nil }
        }
        bitmap.size = self.bitmap.size
        let image = NSImage(size: bitmap.size)
        image.addRepresentation(bitmap)
        cachedMoveForeground = (sessionID, image)
        return image
    }

    private func compositedBitmap(excludingActiveLayerRegion excludedRegion: PixelRectangle?) -> NSBitmapImageRep? {
        if excludedRegion == nil, let cachedCompositeBitmap {
            return Self.makeBitmapCopy(from: cachedCompositeBitmap)
        }
        return makeCompositeBitmap(excludingActiveLayerRegion: excludedRegion, throughLayerIndex: nil)
    }

    private func makeCompositeBitmap(
        excludingActiveLayerRegion excludedRegion: PixelRectangle?,
        throughLayerIndex: Int?,
        inserting session: PixelMoveSession? = nil,
        insertingPaste pasteSession: PixelPasteSession? = nil
    ) -> NSBitmapImageRep? {
        guard let composite = makeTransparentCompositeBitmap(),
              Self.clearBitmap(composite) else {
            return nil
        }

        for (index, layer) in layers.enumerated() where layer.isVisible {
            if let throughLayerIndex, index > throughLayerIndex { break }
            let skippedRectangle = index == activeLayerIndex ? excludedRegion : nil
            guard Self.composite(layer.bitmap, over: composite, skipping: skippedRectangle) else {
                return nil
            }
            if index == activeLayerIndex, let session {
                guard overlayPixelRegion(
                    session.pixelRegion,
                    at: session.destinationRectangle,
                    over: composite
                ) else {
                    return nil
                }
            }
            if index == activeLayerIndex, let pasteSession {
                guard overlayPixelRegion(
                    pasteSession.pixelRegion,
                    at: pasteSession.destinationRectangle,
                    over: composite
                ) else {
                    return nil
                }
            }
        }

        composite.size = bitmap.size
        if excludedRegion == nil, throughLayerIndex == nil, session == nil {
            cachedCompositeBitmap = composite
        }
        return Self.makeBitmapCopy(from: composite)
    }

    private func makeTransparentCompositeBitmap() -> NSBitmapImageRep? {
        let compositeColorSpace: NSColorSpaceName =
            bitmap.colorSpaceName == .calibratedRGB ? .calibratedRGB : .deviceRGB
        return NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: bitmap.pixelsWide,
            pixelsHigh: bitmap.pixelsHigh,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: compositeColorSpace,
            bitmapFormat: [.alphaNonpremultiplied],
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
    }

    private static func clearBitmap(_ bitmap: NSBitmapImageRep) -> Bool {
        guard let data = bitmap.bitmapData else { return false }
        let (byteCount, overflow) = bitmap.bytesPerRow.multipliedReportingOverflow(by: bitmap.pixelsHigh)
        guard !overflow else { return false }
        data.update(repeating: 0, count: byteCount)
        return true
    }

    private func overlayPixelRegion(
        _ source: NSBitmapImageRep,
        at rectangle: PixelRectangle,
        over destination: NSBitmapImageRep
    ) -> Bool {
        guard let result = makeSourceOverRegion(source, over: destination, at: rectangle) else {
            return false
        }
        return Self.copyPixelRegion(
            from: result,
            to: destination,
            destinationX: rectangle.x,
            y: rectangle.y
        )
    }

    private func markLayerStackChanged() {
        layerStackStateToken = UUID()
        invalidateCompositeCache()
        revision += 1
    }

    private func prepareSelectionRestoreAfterLayerSwitch() {
        let latestVersion = layers.map(\.state.selectionRestoreVersion).max() ?? 0
        activeLayer.state.selectionRestoreVersion = latestVersion
        activeLayer.state.selectionAfterHistoryAction = nil
    }

    private func invalidateCompositeCache() {
        cachedCompositeBitmap = nil
        cachedCompositeImage = nil
        cachedMoveBackground = nil
        cachedMoveForeground = nil
    }

    /// Gives a layer added after a crop a matching document-wide undo record.
    private func recordCurrentCropForNewLayer(_ layer: EditableLayer) {
        let retainedCrops = layers
            .map { $0.state.pixelMoveHistory.undoableCropRecords }
            .max(by: { $0.count < $1.count }) ?? []
        guard !retainedCrops.isEmpty else {
            return
        }

        let stateToken = layer.state.committedStateToken
        for cropRecord in retainedCrops {
            layer.state.pixelMoveHistory.recordReconstructedCrop(
                canvasGeometry: cropRecord.canvasGeometry,
                cropRectangle: cropRecord.cropRectangle,
                stateToken: stateToken
            )
        }
    }

    /// Commits the one floating edit supported by the active layer, or fails without changing layers.
    private func commitFloatingEditForActiveLayer() -> Bool {
        let hasFloatingMove = floatingPixelMove != nil
        let hasFloatingPaste = floatingPixelPaste != nil
        guard !(hasFloatingMove && hasFloatingPaste) else { return false }
        if hasFloatingMove {
            return commitFloatingPixelMove()
        }
        if hasFloatingPaste {
            return commitFloatingPixelPaste()
        }
        return true
    }

    private static func normalizedLayerName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func composite(
        _ source: NSBitmapImageRep,
        over destination: NSBitmapImageRep,
        skipping excludedRectangle: PixelRectangle? = nil
    ) -> Bool {
        guard source.pixelsWide == destination.pixelsWide,
              source.pixelsHigh == destination.pixelsHigh,
              destination.samplesPerPixel == 4,
              destination.hasAlpha else {
            return false
        }

        if let acceleratedResult = compositeUsingVImage(
            source,
            over: destination,
            skipping: excludedRectangle
        ) {
            return acceleratedResult
        }

        let supportsDirectSamples = source.bitsPerSample == 8
            && !source.isPlanar
            && (source.colorSpaceName == .deviceRGB || source.colorSpaceName == .calibratedRGB)
            && source.samplesPerPixel == (source.hasAlpha ? 4 : 3)
            && (source.bitsPerPixel == 24 || source.bitsPerPixel == 32)
            && (source.hasAlpha
                ? (source.bitmapFormat.isEmpty || source.bitmapFormat == [.alphaNonpremultiplied])
                : source.bitmapFormat.isEmpty)
        if supportsDirectSamples,
           compositeDirectRGBSamples(source, over: destination, skipping: excludedRectangle) {
            return true
        }
        guard !supportsDirectSamples else {
            return false
        }
        guard source.bitsPerSample == 8,
              !source.isPlanar,
              (source.colorSpaceName == .deviceRGB || source.colorSpaceName == .calibratedRGB),
              source.samplesPerPixel == (source.hasAlpha ? 4 : 3) else {
            return compositeUsingColorConversion(source, over: destination, skipping: excludedRectangle)
        }

        let sourceSamplesPerPixel = source.samplesPerPixel
        var sourceSamples = [Int](repeating: 0, count: sourceSamplesPerPixel)
        var destinationSamples = [Int](repeating: 0, count: destination.samplesPerPixel)
        return sourceSamples.withUnsafeMutableBufferPointer { sourceBuffer in
            destinationSamples.withUnsafeMutableBufferPointer { destinationBuffer in
                guard let sourcePixel = sourceBuffer.baseAddress,
                      let destinationPixel = destinationBuffer.baseAddress else {
                    return false
                }

                let sourceMaximum = Double(UInt8.max)
                let sourceAlphaIndex = source.hasAlpha
                    ? (source.bitmapFormat.contains(.alphaFirst) ? 0 : sourceSamplesPerPixel - 1)
                    : -1
                let sourceColorStart = sourceAlphaIndex == 0 ? 1 : 0
                let sourcePremultiplied = source.hasAlpha
                    && !source.bitmapFormat.contains(.alphaNonpremultiplied)

                for y in 0..<source.pixelsHigh {
                    for x in 0..<source.pixelsWide {
                        if let excludedRectangle,
                           x >= excludedRectangle.x, x < excludedRectangle.maxX,
                           y >= excludedRectangle.y, y < excludedRectangle.maxY {
                            continue
                        }
                        source.getPixel(sourcePixel, atX: x, y: y)
                        destination.getPixel(destinationPixel, atX: x, y: y)

                        let sourceAlpha = sourceAlphaIndex >= 0
                            ? Double(sourcePixel[sourceAlphaIndex]) / sourceMaximum
                            : 1
                        guard sourceAlpha > 0 else { continue }

                        let destinationAlpha = Double(destinationPixel[3]) / sourceMaximum
                        let outputAlpha = sourceAlpha + destinationAlpha * (1 - sourceAlpha)
                        guard outputAlpha > 0 else { continue }
                        for channel in 0..<3 {
                            var sourceComponent = Double(sourcePixel[sourceColorStart + channel]) / sourceMaximum
                            if sourcePremultiplied, sourceAlpha > 0 {
                                sourceComponent = min(sourceComponent / sourceAlpha, 1)
                            }
                            let destinationComponent = Double(destinationPixel[channel]) / sourceMaximum
                            let outputComponent = (
                                sourceComponent * sourceAlpha
                                    + destinationComponent * destinationAlpha * (1 - sourceAlpha)
                            ) / outputAlpha
                            destinationPixel[channel] = Int((outputComponent * sourceMaximum).rounded())
                        }
                        destinationPixel[3] = Int((outputAlpha * sourceMaximum).rounded())
                        destination.setPixel(destinationPixel, atX: x, y: y)
                    }
                }
                return true
            }
        }
    }

    /// Uses vImage for common 8-bit RGB layouts, keeping an RGBA bitmap at the editor boundary.
    private static func compositeUsingVImage(
        _ source: NSBitmapImageRep,
        over destination: NSBitmapImageRep,
        skipping excludedRectangle: PixelRectangle?
    ) -> Bool? {
        guard source.bitsPerSample == 8,
              !source.isPlanar,
              (source.colorSpaceName == .deviceRGB || source.colorSpaceName == .calibratedRGB),
              source.samplesPerPixel == (source.hasAlpha ? 4 : 3),
              source.bitsPerPixel == 24 || source.bitsPerPixel == 32,
              (source.hasAlpha
                  ? (!source.bitmapFormat.contains(.alphaFirst)
                      && (source.bitmapFormat.isEmpty || source.bitmapFormat == [.alphaNonpremultiplied]))
                  : source.bitmapFormat.isEmpty),
              destination.bitsPerSample == 8,
              destination.samplesPerPixel == 4,
              destination.bitsPerPixel == 32,
              !destination.isPlanar,
              destination.bitmapFormat == [.alphaNonpremultiplied],
              let sourceData = source.bitmapData,
              let destinationData = destination.bitmapData else {
            return nil
        }

        let width = source.pixelsWide
        let height = source.pixelsHigh
        guard width > 0, height > 0,
              width <= Int.max / 4,
              height <= Int.max / (width * 4) else {
            return false
        }
        let scratchRowBytes = width * 4
        let tileHeight = min(64, height)
        let tileByteCount = scratchRowBytes * tileHeight
        var sourceARGB = [UInt8](repeating: 0, count: tileByteCount)
        var destinationARGB = [UInt8](repeating: 0, count: tileByteCount)
        let vImageFlags = vImage_Flags(kvImageDoNotTile)
        let rgbaToARGB: [UInt8] = [3, 0, 1, 2]
        let destinationToARGB: [UInt8] = [3, 0, 1, 2]
        let argbToDestination: [UInt8] = [1, 2, 3, 0]

        let result = sourceARGB.withUnsafeMutableBytes { sourceScratchRawBuffer -> Bool in
            destinationARGB.withUnsafeMutableBytes { destinationScratchRawBuffer -> Bool in
                guard let sourceScratchData = sourceScratchRawBuffer.baseAddress,
                      let destinationScratchData = destinationScratchRawBuffer.baseAddress else {
                    return false
                }

                let sourceScratchBytes = sourceScratchData.assumingMemoryBound(to: UInt8.self)
                let sourceStride = source.bitsPerPixel / 8

                for startY in stride(from: 0, to: height, by: tileHeight) {
                    let rows = min(tileHeight, height - startY)
                    var tileSourceBuffer = vImage_Buffer(
                        data: UnsafeMutableRawPointer(sourceData.advanced(by: startY * source.bytesPerRow)),
                        height: vImagePixelCount(rows),
                        width: vImagePixelCount(width),
                        rowBytes: source.bytesPerRow
                    )
                    var tileDestinationBuffer = vImage_Buffer(
                        data: UnsafeMutableRawPointer(destinationData.advanced(by: startY * destination.bytesPerRow)),
                        height: vImagePixelCount(rows),
                        width: vImagePixelCount(width),
                        rowBytes: destination.bytesPerRow
                    )
                    var tileSourceScratch = vImage_Buffer(
                        data: sourceScratchData,
                        height: vImagePixelCount(rows),
                        width: vImagePixelCount(width),
                        rowBytes: scratchRowBytes
                    )
                    var tileDestinationScratch = vImage_Buffer(
                        data: destinationScratchData,
                        height: vImagePixelCount(rows),
                        width: vImagePixelCount(width),
                        rowBytes: scratchRowBytes
                    )

                    if source.samplesPerPixel == 4 {
                        let converted = rgbaToARGB.withUnsafeBufferPointer { map -> Bool in
                            guard let mapAddress = map.baseAddress else { return false }
                            return vImagePermuteChannels_ARGB8888(
                                &tileSourceBuffer,
                                &tileSourceScratch,
                                mapAddress,
                                vImageFlags
                            ) == kvImageNoError
                        }
                        guard converted else { return false }
                        if source.bitmapFormat.isEmpty,
                           vImageUnpremultiplyData_ARGB8888(
                            &tileSourceScratch,
                            &tileSourceScratch,
                            vImageFlags
                           ) != kvImageNoError {
                            return false
                        }
                    } else if source.bitsPerPixel == 24 {
                        guard vImageConvert_RGB888toARGB8888(
                            &tileSourceBuffer,
                            nil,
                            Pixel_8.max,
                            &tileSourceScratch,
                            false,
                            vImageFlags
                        ) == kvImageNoError else {
                            return false
                        }
                    } else {
                        // Three-sample 32-bit input has a padding byte; expand this tile explicitly.
                        for row in 0..<rows {
                            let input = sourceData.advanced(by: (startY + row) * source.bytesPerRow)
                            let output = sourceScratchBytes.advanced(by: row * scratchRowBytes)
                            for x in 0..<width {
                                let sourceIndex = x * sourceStride
                                let destinationIndex = x * 4
                                output[destinationIndex] = 255
                                output[destinationIndex + 1] = input[sourceIndex]
                                output[destinationIndex + 2] = input[sourceIndex + 1]
                                output[destinationIndex + 3] = input[sourceIndex + 2]
                            }
                        }
                    }

                    if let excludedRectangle {
                        for row in 0..<rows {
                            let imageY = startY + row
                            guard imageY >= excludedRectangle.y, imageY < excludedRectangle.maxY else { continue }
                            let output = sourceScratchBytes.advanced(by: row * scratchRowBytes)
                            for x in max(0, excludedRectangle.x)..<min(width, excludedRectangle.maxX) {
                                output[x * 4] = 0
                            }
                        }
                    }

                    let destinationConverted = destinationToARGB.withUnsafeBufferPointer { map -> Bool in
                        guard let mapAddress = map.baseAddress else { return false }
                        return vImagePermuteChannels_ARGB8888(
                            &tileDestinationBuffer,
                            &tileDestinationScratch,
                            mapAddress,
                            vImageFlags
                        ) == kvImageNoError
                    }
                    guard destinationConverted,
                          vImageAlphaBlend_ARGB8888(
                            &tileSourceScratch,
                            &tileDestinationScratch,
                            &tileDestinationScratch,
                            vImageFlags
                          ) == kvImageNoError else {
                        return false
                    }
                    let outputConverted = argbToDestination.withUnsafeBufferPointer { map -> Bool in
                        guard let mapAddress = map.baseAddress else { return false }
                        return vImagePermuteChannels_ARGB8888(
                            &tileDestinationScratch,
                            &tileDestinationBuffer,
                            mapAddress,
                            vImageFlags
                        ) == kvImageNoError
                    }
                    guard outputConverted else { return false }
                }
                return true
            }
        }
        return result
    }

    /// Composites common packed RGB pixels using disjoint row ranges to avoid per-pixel AppKit calls.
    private static func compositeDirectRGBSamples(
        _ source: NSBitmapImageRep,
        over destination: NSBitmapImageRep,
        skipping excludedRectangle: PixelRectangle?
    ) -> Bool {
        guard let sourceData = source.bitmapData,
              let destinationData = destination.bitmapData,
              source.pixelsWide > 0,
              source.pixelsHigh > 0,
              source.bitsPerPixel / 8 >= source.samplesPerPixel,
              destination.bitsPerPixel == 32 else {
            return false
        }

        let sourcePixelStride = source.bitsPerPixel / 8
        let sourceAlphaIndex = source.hasAlpha ? 3 : -1
        let sourcePremultiplied = source.hasAlpha
            && !source.bitmapFormat.contains(.alphaNonpremultiplied)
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
                    if let excludedRectangle,
                       x >= excludedRectangle.x, x < excludedRectangle.maxX,
                       y >= excludedRectangle.y, y < excludedRectangle.maxY {
                        continue
                    }

                    let sourceIndex = x * sourcePixelStride
                    let destinationIndex = x * 4
                    let sourceAlpha = sourceAlphaIndex >= 0
                        ? Int(sourceRow[sourceIndex + sourceAlphaIndex])
                        : 255
                    guard sourceAlpha > 0 else { continue }

                    if sourceAlpha == 255 {
                        destinationRow[destinationIndex] = sourceRow[sourceIndex]
                        destinationRow[destinationIndex + 1] = sourceRow[sourceIndex + 1]
                        destinationRow[destinationIndex + 2] = sourceRow[sourceIndex + 2]
                        destinationRow[destinationIndex + 3] = 255
                        continue
                    }

                    let destinationAlpha = Int(destinationRow[destinationIndex + 3])
                    let outputAlphaNumerator = sourceAlpha * 255 + destinationAlpha * (255 - sourceAlpha)
                    guard outputAlphaNumerator > 0 else { continue }

                    for channel in 0..<3 {
                        let sourceComponent = Int(sourceRow[sourceIndex + channel])
                        let destinationComponent = Int(destinationRow[destinationIndex + channel])
                        let sourceContribution = sourcePremultiplied
                            ? sourceComponent * 65_025
                            : sourceComponent * sourceAlpha * 255
                        let destinationContribution = destinationComponent * destinationAlpha * (255 - sourceAlpha)
                        let outputComponent = (sourceContribution + destinationContribution + outputAlphaNumerator / 2)
                            / outputAlphaNumerator
                        destinationRow[destinationIndex + channel] = UInt8(min(max(outputComponent, 0), 255))
                    }
                    destinationRow[destinationIndex + 3] = UInt8((outputAlphaNumerator + 127) / 255)
                }
            }
        }
        return true
    }

    private static func compositeUsingColorConversion(
        _ source: NSBitmapImageRep,
        over destination: NSBitmapImageRep,
        skipping excludedRectangle: PixelRectangle?
    ) -> Bool {
        for y in 0..<source.pixelsHigh {
            for x in 0..<source.pixelsWide {
                if let excludedRectangle,
                   x >= excludedRectangle.x, x < excludedRectangle.maxX,
                   y >= excludedRectangle.y, y < excludedRectangle.maxY {
                    continue
                }
                guard let sourceColor = source.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                    return false
                }
                let sourceAlpha = sourceColor.alphaComponent
                guard sourceAlpha > 0 else { continue }
                guard let destinationColor = destination.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                    return false
                }

                let destinationAlpha = destinationColor.alphaComponent
                let outputAlpha = sourceAlpha + destinationAlpha * (1 - sourceAlpha)
                guard outputAlpha > 0 else { continue }
                let destinationWeight = destinationAlpha * (1 - sourceAlpha)
                destination.setColor(
                    NSColor(
                        deviceRed: (sourceColor.redComponent * sourceAlpha + destinationColor.redComponent * destinationWeight) / outputAlpha,
                        green: (sourceColor.greenComponent * sourceAlpha + destinationColor.greenComponent * destinationWeight) / outputAlpha,
                        blue: (sourceColor.blueComponent * sourceAlpha + destinationColor.blueComponent * destinationWeight) / outputAlpha,
                        alpha: outputAlpha
                    ),
                    atX: x,
                    y: y
                )
            }
        }
        return true
    }

    private static func makeTransparentBitmap(
        width: Int,
        height: Int,
        size: NSSize,
        colorSpaceName: NSColorSpaceName
    ) -> NSBitmapImageRep? {
        guard width > 0, height > 0,
              let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: colorSpaceName == .calibratedRGB ? .calibratedRGB : .deviceRGB,
                bitmapFormat: [.alphaNonpremultiplied],
                bytesPerRow: 0,
                bitsPerPixel: 0
              ), let data = bitmap.bitmapData else {
            return nil
        }
        data.update(repeating: 0, count: bitmap.bytesPerRow * height)
        bitmap.size = size
        return bitmap
    }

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
        layerStackStateToken != savedLayerStackStateToken
            || layers.contains { $0.state.visibleStateToken != $0.state.savedStateToken }
    }

    /// Whether the current state supports undo, including canceling a floating preview.
    var canUndoPixelMove: Bool {
        _ = revision
        if floatingPixelMove != nil || floatingPixelPaste != nil {
            return true
        }
        guard let nextUndo = pixelMoveHistory.nextUndo else {
            return false
        }
        if case let .crop(crop) = nextUndo {
            return canUndoDocumentCrop(crop)
        }
        return true
    }

    /// Whether a committed pixel move can be redone in the current state.
    var canRedoPixelMove: Bool {
        _ = revision
        guard floatingPixelMove == nil,
              floatingPixelPaste == nil,
              let nextRedo = pixelMoveHistory.nextRedo else {
            return false
        }
        if case let .crop(crop) = nextRedo {
            return canRedoDocumentCrop(crop)
        }
        return true
    }

    private func canUndoDocumentCrop(_ crop: PixelCropUndoRecord) -> Bool {
        layers.allSatisfy { layer in
            guard case let .crop(layerCrop)? = layer.state.pixelMoveHistory.nextUndo else {
                return false
            }
            return layerCrop.cropRectangle == crop.cropRectangle
        }
    }

    private func canRedoDocumentCrop(_ crop: PixelCropUndoRecord) -> Bool {
        layers.allSatisfy { layer in
            guard case let .crop(layerCrop)? = layer.state.pixelMoveHistory.nextRedo else {
                return false
            }
            return layerCrop.cropRectangle == crop.cropRectangle
        }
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
              let previousPixels = makePixelRegion(from: bitmap, rectangle: session.destinationRectangle) else {
            return false
        }

        let compositedPixels: NSBitmapImageRep?
        if Self.hasMatchingPackedLayout(session.pixelRegion, previousPixels),
           Self.isFullyTransparent(previousPixels) {
            // Source-over onto a transparent destination is the source itself. Keeping this
            // exact bitmap avoids both AppKit compositing and another full-region copy.
            compositedPixels = session.pixelRegion
        } else {
            compositedPixels = makeSourceOverRegion(
                session.pixelRegion,
                over: bitmap,
                at: session.destinationRectangle
            )
        }

        guard let compositedPixels,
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
        if case let .crop(crop) = entry {
            return undoDocumentCrop(using: crop)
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
        case .crop:
            return false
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
        if case let .crop(crop) = entry {
            return redoDocumentCrop(using: crop)
        }

        switch entry {
        case let .move(move):
            guard clearPixelRegion(move.sourceRectangle),
                  copyPixelRegion(from: move.sourcePixels, toX: move.destinationRectangle.x, y: move.destinationRectangle.y) else {
                return false
            }
            committedStateToken = move.afterStateToken
            publishSelectionRestore(for: move.destinationRectangle)
        case .crop:
            return false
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

    private func undoDocumentCrop(using primaryRecord: PixelCropUndoRecord) -> Bool {
        let originalCanvasGeometry = layers.compactMap({ layer -> PixelCropCanvasGeometry? in
            guard case let .crop(record)? = layer.state.pixelMoveHistory.nextUndo,
                  record.cropRectangle == primaryRecord.cropRectangle,
                  !record.reconstructFromCurrentBitmap else {
                return nil
            }
            return record.canvasGeometry
        }).first
            ?? primaryRecord.canvasGeometry

        var restorations: [(EditableLayer, PixelCropUndoRecord, NSBitmapImageRep)] = []
        for layer in layers {
            guard case let .crop(record)? = layer.state.pixelMoveHistory.nextUndo,
                  record.cropRectangle == primaryRecord.cropRectangle else {
                return false
            }

            let bitmap: NSBitmapImageRep?
            if record.reconstructFromCurrentBitmap {
                bitmap = Self.makeTransparentBitmap(
                    width: originalCanvasGeometry.pixelWidth,
                    height: originalCanvasGeometry.pixelHeight,
                    size: originalCanvasGeometry.size,
                    colorSpaceName: layer.state.bitmap.colorSpaceName
                ).flatMap { expandedBitmap in
                    guard Self.copyPixelRegion(
                        from: layer.state.bitmap,
                        to: expandedBitmap,
                        destinationX: record.cropRectangle.x,
                        y: record.cropRectangle.y
                    ) else {
                        return nil
                    }
                    return expandedBitmap
                }
            } else {
                if let previousBitmap = record.previousBitmap {
                    bitmap = Self.makeBitmapCopy(from: previousBitmap)
                } else {
                    bitmap = nil
                }
            }
            guard let bitmap else { return false }
            restorations.append((layer, record, bitmap))
        }

        for (layer, record, bitmap) in restorations {
            layer.state.bitmap = bitmap
            layer.state.committedStateToken = record.beforeStateToken
            layer.state.pixelMoveHistory.didUndo()
            refreshImageWrapper(for: layer)
        }
        publishSelectionRestore(for: primaryRecord.cropRectangle)
        invalidateCompositeCache()
        revision += 1
        return true
    }

    private func redoDocumentCrop(using primaryRecord: PixelCropUndoRecord) -> Bool {
        var crops: [(EditableLayer, PixelCropUndoRecord, NSBitmapImageRep)] = []
        for layer in layers {
            guard case let .crop(record)? = layer.state.pixelMoveHistory.nextRedo,
                  record.cropRectangle == primaryRecord.cropRectangle else {
                return false
            }
            guard let bitmapForRedo = record.reconstructFromCurrentBitmap
                ? layer.state.bitmap
                : record.previousBitmap else {
                return false
            }
            guard let croppedBitmap = makePixelRegion(from: bitmapForRedo, rectangle: record.cropRectangle) else {
                return false
            }
            crops.append((layer, record, croppedBitmap))
        }

        for (layer, record, croppedBitmap) in crops {
            layer.state.bitmap = croppedBitmap
            layer.state.committedStateToken = record.afterStateToken
            layer.state.pixelMoveHistory.didRedo()
            refreshImageWrapper(for: layer)
        }
        publishSelectionClear()
        invalidateCompositeCache()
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
        guard commitFloatingPixelMove(), commitFloatingPixelPaste() else {
            return false
        }

        var croppedLayers: [(EditableLayer, NSBitmapImageRep)] = []
        for layer in layers {
            guard let croppedBitmap = makePixelRegion(from: layer.bitmap, rectangle: rectangle) else {
                return false
            }
            croppedLayers.append((layer, croppedBitmap))
        }

        for (layer, croppedBitmap) in croppedLayers {
            let state = layer.state
            let beforeStateToken = state.committedStateToken
            let afterStateToken = UUID()
            state.pixelMoveHistory.recordCrop(
                previousBitmap: state.bitmap,
                cropRectangle: rectangle,
                beforeStateToken: beforeStateToken,
                afterStateToken: afterStateToken
            )
            state.bitmap = croppedBitmap
            state.committedStateToken = afterStateToken
            refreshImageWrapper(for: layer)
        }
        publishSelectionClear()
        invalidateCompositeCache()
        revision += 1
        return true
    }

    /// Creates an independent bitmap copy from an image document.
    init?(
        document: ImageDocument,
        undoMemoryLimitInBytes: Int = PixelMoveUndoHistory.defaultMemoryLimitInBytes
    ) {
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
        let layerName = document.sourceURL.deletingPathExtension().lastPathComponent
        self.undoMemoryLimitInBytes = max(0, undoMemoryLimitInBytes)
        layers = [EditableLayer(
            name: layerName,
            bitmap: editableBitmap,
            undoMemoryLimitInBytes: self.undoMemoryLimitInBytes
        )]
        activeLayerIndex = 0
        let initialState = UUID()
        layerStackStateToken = initialState
        savedLayerStackStateToken = initialState
    }

    /// Shares the document budget evenly across layers and trims oldest records when
    /// adding or removing a layer changes each layer's assigned capacity.
    private func rebalanceUndoMemoryLimits() {
        guard !layers.isEmpty else { return }
        let layerCount = layers.count
        let baseShare = undoMemoryLimitInBytes / layerCount
        let remainder = undoMemoryLimitInBytes % layerCount
        for (index, layer) in layers.enumerated() {
            let limit = baseShare + (index < remainder ? 1 : 0)
            layer.state.pixelMoveHistory.setMemoryLimit(limit)
        }
    }

    /// Marks the exact currently visible image state as saved.
    func markSaved() {
        for layer in layers {
            let state = layer.state
            if let session = state.floatingPixelMove,
               session.offset != PixelOffset(x: 0, y: 0) {
                state.savedStateToken = session.markCurrentPositionSaved()
            } else {
                state.savedStateToken = state.committedStateToken
            }
        }
        savedLayerStackStateToken = layerStackStateToken
        revision += 1
    }

    /// Creates an independent bitmap snapshot for export without changing the editing state.
    func bitmapCopyForExport() -> NSBitmapImageRep? {
        guard activeLayer.isVisible, let floatingPixelMove else {
            return compositedBitmap()
        }
        return compositedBitmap(forPixelMovePreview: floatingPixelMove)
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

        if let copiedRows = copyPackedPixelRows(from: bitmap, into: region, rectangle: rectangle) {
            guard copiedRows else { return nil }
            region.size = CGSize(width: rectangle.width, height: rectangle.height)
            return region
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

    /// Copies packed byte-aligned bitmap rows directly, avoiding per-pixel AppKit calls.
    /// Returns nil when either bitmap layout is unsupported, false on invalid storage bounds,
    /// and true after all selected rows have been copied.
    private func copyPackedPixelRows(
        from source: NSBitmapImageRep,
        into destination: NSBitmapImageRep,
        rectangle: PixelRectangle
    ) -> Bool? {
        guard !source.isPlanar,
              !destination.isPlanar,
              source.bitsPerPixel > 0,
              source.bitsPerPixel.isMultiple(of: 8),
              destination.bitsPerPixel == source.bitsPerPixel,
              source.bitsPerSample == destination.bitsPerSample,
              source.samplesPerPixel == destination.samplesPerPixel,
              source.hasAlpha == destination.hasAlpha,
              source.colorSpaceName == destination.colorSpaceName,
              source.bitmapFormat == destination.bitmapFormat else {
            return nil
        }

        guard rectangle.x >= 0,
              rectangle.y >= 0,
              rectangle.width > 0,
              rectangle.height > 0,
              rectangle.x <= source.pixelsWide - rectangle.width,
              rectangle.y <= source.pixelsHigh - rectangle.height else {
            return false
        }

        let bytesPerPixel = source.bitsPerPixel / 8
        let (sourcePixelOffset, sourceOffsetOverflow) = rectangle.x.multipliedReportingOverflow(by: bytesPerPixel)
        let (copyByteCount, copySizeOverflow) = rectangle.width.multipliedReportingOverflow(by: bytesPerPixel)
        let (sourceRowEnd, sourceEndOverflow) = sourcePixelOffset.addingReportingOverflow(copyByteCount)
        guard !sourceOffsetOverflow,
              !copySizeOverflow,
              !sourceEndOverflow,
              source.bytesPerRow >= sourceRowEnd,
              destination.bytesPerRow >= copyByteCount,
              let sourceData = source.bitmapData,
              let destinationData = destination.bitmapData else {
            return false
        }

        for row in 0..<rectangle.height {
            let (sourceRowOffset, sourceRowOverflow) = (rectangle.y + row).multipliedReportingOverflow(by: source.bytesPerRow)
            let (destinationRowOffset, destinationRowOverflow) = row.multipliedReportingOverflow(by: destination.bytesPerRow)
            let (sourceByteOffset, sourceByteOverflow) = sourceRowOffset.addingReportingOverflow(sourcePixelOffset)
            guard !sourceRowOverflow,
                  !destinationRowOverflow,
                  !sourceByteOverflow else {
                return false
            }

            destinationData.advanced(by: destinationRowOffset).update(
                from: sourceData.advanced(by: sourceByteOffset),
                count: copyByteCount
            )
        }
        return true
    }

    private func makeRGBARegion(from source: NSBitmapImageRep) -> NSBitmapImageRep? {
        let fastPathColorSpace = supportsFastRGBARegion(from: source) ? source.colorSpaceName : nil
        guard let region = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: source.pixelsWide,
            pixelsHigh: source.pixelsHigh,
            bitsPerSample: max(8, min(source.bitsPerSample, 16)),
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: fastPathColorSpace ?? .deviceRGB,
            bitmapFormat: [.alphaNonpremultiplied],
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }

        if fastPathColorSpace != nil,
           let fastConversion = makeFastRGBARegion(from: source, into: region) {
            guard fastConversion else { return nil }
            region.size = CGSize(width: source.pixelsWide, height: source.pixelsHigh)
            return region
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

    /// Checks that a bitmap can be copied into a matching RGB color space with the packed fast path.
    private func supportsFastRGBARegion(from source: NSBitmapImageRep) -> Bool {
        guard source.bitsPerSample == 8,
              !source.isPlanar,
              source.colorSpaceName == .deviceRGB || source.colorSpaceName == .calibratedRGB,
              source.samplesPerPixel == 3 || source.samplesPerPixel == 4 else {
            return false
        }
        if source.samplesPerPixel == 3 {
            return source.bitmapFormat.isEmpty
                && (source.bitsPerPixel == 24 || source.bitsPerPixel == 32)
        }
        return source.bitsPerPixel == 32
            && (source.bitmapFormat.isEmpty
                || source.bitmapFormat == [.alphaNonpremultiplied]
                || source.bitmapFormat == [.alphaFirst]
                || source.bitmapFormat == [.alphaFirst, .alphaNonpremultiplied])
    }

    /// Converts common packed 8-bit RGB bitmap layouts without allocating an AppKit color per pixel.
    /// Returns nil when the source layout needs the color-managed fallback.
    private func makeFastRGBARegion(
        from source: NSBitmapImageRep,
        into destination: NSBitmapImageRep
    ) -> Bool? {
        guard source.bitsPerSample == 8,
              !source.isPlanar,
              source.colorSpaceName == .deviceRGB || source.colorSpaceName == .calibratedRGB,
              (source.samplesPerPixel == 3 || source.samplesPerPixel == 4),
              (source.bitsPerPixel == 24 || source.bitsPerPixel == 32),
              let sourceData = source.bitmapData,
              let destinationData = destination.bitmapData else {
            return nil
        }

        let width = source.pixelsWide
        let height = source.pixelsHigh
        guard width > 0, height > 0, width <= Int.max / 4 else { return false }

        if source.samplesPerPixel == 3 {
            guard source.bitmapFormat.isEmpty else { return nil }
            if source.bitsPerPixel == 24 {
                var sourceBuffer = vImage_Buffer(
                    data: UnsafeMutableRawPointer(sourceData),
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: source.bytesPerRow
                )
                var destinationBuffer = vImage_Buffer(
                    data: UnsafeMutableRawPointer(destinationData),
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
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
                    return false
                }
                return true
            }

            // Some PNG decoders use a padding byte for three-channel 32-bit rows.
            guard source.bitsPerPixel == 32,
                  source.bytesPerRow >= width * 4,
                  destination.bytesPerRow >= width * 4 else { return false }
            let workerCount = min(ProcessInfo.processInfo.activeProcessorCount, height)
            let rowsPerWorker = (height + workerCount - 1) / workerCount
            DispatchQueue.concurrentPerform(iterations: workerCount) { worker in
                let startY = worker * rowsPerWorker
                let endY = min(startY + rowsPerWorker, height)
                for y in startY..<endY {
                    let sourceRow = sourceData.advanced(by: y * source.bytesPerRow)
                    let destinationRow = destinationData.advanced(by: y * destination.bytesPerRow)
                    for x in 0..<width {
                        let pixelOffset = x * 4
                        destinationRow[pixelOffset] = sourceRow[pixelOffset]
                        destinationRow[pixelOffset + 1] = sourceRow[pixelOffset + 1]
                        destinationRow[pixelOffset + 2] = sourceRow[pixelOffset + 2]
                        destinationRow[pixelOffset + 3] = UInt8.max
                    }
                }
            }
            return true
        }

        guard source.samplesPerPixel == 4,
              source.bitsPerPixel == 32,
              source.bytesPerRow >= width * 4,
              destination.bytesPerRow >= width * 4 else { return nil }

        let isAlphaFirst = source.bitmapFormat.contains(.alphaFirst)
        let isNonpremultiplied = source.bitmapFormat.contains(.alphaNonpremultiplied)
        guard source.bitmapFormat.isEmpty
                || source.bitmapFormat == [.alphaNonpremultiplied]
                || source.bitmapFormat == [.alphaFirst]
                || source.bitmapFormat == [.alphaFirst, .alphaNonpremultiplied] else {
            return nil
        }

        if !isAlphaFirst && isNonpremultiplied {
            // This is already the destination's channel order and alpha representation.
            for y in 0..<height {
                destinationData.advanced(by: y * destination.bytesPerRow).update(
                    from: sourceData.advanced(by: y * source.bytesPerRow),
                    count: width * 4
                )
            }
            return true
        }

        let tileHeight = min(64, height)
        let scratchRowBytes = width * 4
        guard tileHeight <= Int.max / scratchRowBytes else { return false }
        let tileByteCount = scratchRowBytes * tileHeight
        var sourceScratch = [UInt8](repeating: 0, count: tileByteCount)
        let sourceToARGB: [UInt8] = isAlphaFirst ? [0, 1, 2, 3] : [3, 0, 1, 2]
        let argbToRGBA: [UInt8] = [1, 2, 3, 0]
        let flags = vImage_Flags(kvImageDoNotTile)

        return sourceScratch.withUnsafeMutableBytes { scratchRawBuffer in
            guard let scratchData = scratchRawBuffer.baseAddress else { return false }

            for startY in stride(from: 0, to: height, by: tileHeight) {
                let rows = min(tileHeight, height - startY)
                var sourceBuffer = vImage_Buffer(
                    data: UnsafeMutableRawPointer(sourceData.advanced(by: startY * source.bytesPerRow)),
                    height: vImagePixelCount(rows),
                    width: vImagePixelCount(width),
                    rowBytes: source.bytesPerRow
                )
                var scratchBuffer = vImage_Buffer(
                    data: scratchData,
                    height: vImagePixelCount(rows),
                    width: vImagePixelCount(width),
                    rowBytes: scratchRowBytes
                )
                let convertedToARGB = sourceToARGB.withUnsafeBufferPointer { map in
                    guard let mapAddress = map.baseAddress else { return false }
                    return vImagePermuteChannels_ARGB8888(
                        &sourceBuffer,
                        &scratchBuffer,
                        mapAddress,
                        flags
                    ) == kvImageNoError
                }
                guard convertedToARGB else { return false }
                if !isNonpremultiplied,
                   vImageUnpremultiplyData_ARGB8888(
                    &scratchBuffer,
                    &scratchBuffer,
                    flags
                   ) != kvImageNoError {
                    return false
                }

                var destinationBuffer = vImage_Buffer(
                    data: UnsafeMutableRawPointer(destinationData.advanced(by: startY * destination.bytesPerRow)),
                    height: vImagePixelCount(rows),
                    width: vImagePixelCount(width),
                    rowBytes: destination.bytesPerRow
                )
                let convertedToRGBA = argbToRGBA.withUnsafeBufferPointer { map in
                    guard let mapAddress = map.baseAddress else { return false }
                    return vImagePermuteChannels_ARGB8888(
                        &scratchBuffer,
                        &destinationBuffer,
                        mapAddress,
                        flags
                    ) == kvImageNoError
                }
                guard convertedToRGBA else { return false }
            }
            return true
        }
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

    /// Detects transparent packed RGBA regions without invoking AppKit once per pixel.
    private static func isFullyTransparent(_ bitmap: NSBitmapImageRep) -> Bool {
        guard bitmap.bitsPerSample == 8,
              !bitmap.isPlanar,
              bitmap.samplesPerPixel == 4,
              bitmap.bitsPerPixel == 32,
              !bitmap.bitmapFormat.contains(.alphaFirst),
              (bitmap.bitmapFormat.isEmpty || bitmap.bitmapFormat == [.alphaNonpremultiplied]),
              bitmap.colorSpaceName == .deviceRGB || bitmap.colorSpaceName == .calibratedRGB,
              let data = bitmap.bitmapData else {
            return false
        }
        for y in 0..<bitmap.pixelsHigh {
            let row = data.advanced(by: y * bitmap.bytesPerRow)
            for x in 0..<bitmap.pixelsWide where row[x * 4 + 3] != 0 {
                return false
            }
        }
        return true
    }

    private static func hasMatchingPackedLayout(
        _ lhs: NSBitmapImageRep,
        _ rhs: NSBitmapImageRep
    ) -> Bool {
        !lhs.isPlanar
            && !rhs.isPlanar
            && lhs.bitsPerSample == rhs.bitsPerSample
            && lhs.samplesPerPixel == rhs.samplesPerPixel
            && lhs.bitsPerPixel == rhs.bitsPerPixel
            && lhs.hasAlpha == rhs.hasAlpha
            && lhs.colorSpaceName == rhs.colorSpaceName
            && lhs.bitmapFormat == rhs.bitmapFormat
            && lhs.pixelsWide == rhs.pixelsWide
            && lhs.pixelsHigh == rhs.pixelsHigh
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

        if let copiedRows = copyPackedPixelRows(from: bitmap, into: region, rectangle: rectangle) {
            guard copiedRows else { return nil }
            region.size = CGSize(width: rectangle.width, height: rectangle.height)
            return region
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
        guard activeLayer.isVisible, let session = floatingPixelPaste else { return true }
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
        if let clearedPackedRows = clearPackedPixelRows(in: rectangle) {
            return clearedPackedRows
        }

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

    /// Clears selected byte-aligned bitmap rows without making an AppKit pixel call per pixel.
    /// Returns nil for unsupported layouts so callers can use the color-aware fallback.
    private func clearPackedPixelRows(in rectangle: PixelRectangle) -> Bool? {
        guard !bitmap.isPlanar,
              bitmap.bitsPerPixel > 0,
              bitmap.bitsPerPixel.isMultiple(of: 8) else {
            return nil
        }

        guard rectangle.x >= 0,
              rectangle.y >= 0,
              rectangle.width > 0,
              rectangle.height > 0,
              rectangle.width <= bitmap.pixelsWide,
              rectangle.height <= bitmap.pixelsHigh,
              rectangle.x <= bitmap.pixelsWide - rectangle.width,
              rectangle.y <= bitmap.pixelsHigh - rectangle.height,
              let bitmapData = bitmap.bitmapData else {
            return false
        }

        let bytesPerPixel = bitmap.bitsPerPixel / 8
        let (startByte, startOverflow) = rectangle.x.multipliedReportingOverflow(by: bytesPerPixel)
        let (byteCount, countOverflow) = rectangle.width.multipliedReportingOverflow(by: bytesPerPixel)
        let (rowEnd, endOverflow) = startByte.addingReportingOverflow(byteCount)
        guard !startOverflow,
              !countOverflow,
              !endOverflow,
              bitmap.bytesPerRow >= rowEnd else {
            return false
        }

        for row in 0..<rectangle.height {
            let (sourceRow, rowOverflow) = (rectangle.y + row).multipliedReportingOverflow(by: bitmap.bytesPerRow)
            let (byteOffset, offsetOverflow) = sourceRow.addingReportingOverflow(startByte)
            guard !rowOverflow, !offsetOverflow else { return false }
            bitmapData.advanced(by: byteOffset).update(repeating: 0, count: byteCount)
        }
        return true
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
        if let copiedRows = copyPackedPixelRows(
            from: source,
            to: destination,
            destinationX: destinationX,
            destinationY: destinationY
        ) {
            return copiedRows
        }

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

    /// Copies rows directly when source and destination use identical packed pixel layouts.
    /// Returns nil for unsupported formats so the caller can use AppKit's pixel conversion path.
    private static func copyPackedPixelRows(
        from source: NSBitmapImageRep,
        to destination: NSBitmapImageRep,
        destinationX: Int,
        destinationY: Int
    ) -> Bool? {
        guard !source.isPlanar,
              !destination.isPlanar,
              source.bitsPerPixel > 0,
              source.bitsPerPixel.isMultiple(of: 8),
              source.bitsPerPixel == destination.bitsPerPixel,
              source.bitsPerSample == destination.bitsPerSample,
              source.samplesPerPixel == destination.samplesPerPixel,
              source.hasAlpha == destination.hasAlpha,
              source.colorSpaceName == destination.colorSpaceName,
              source.bitmapFormat == destination.bitmapFormat else {
            return nil
        }

        guard source.pixelsWide > 0,
              source.pixelsHigh > 0,
              destinationX >= 0,
              destinationY >= 0,
              source.pixelsWide <= destination.pixelsWide - destinationX,
              source.pixelsHigh <= destination.pixelsHigh - destinationY else {
            return false
        }

        let bytesPerPixel = source.bitsPerPixel / 8
        let (destinationPixelOffset, destinationOffsetOverflow) = destinationX.multipliedReportingOverflow(by: bytesPerPixel)
        let (copyByteCount, copySizeOverflow) = source.pixelsWide.multipliedReportingOverflow(by: bytesPerPixel)
        let (destinationRowEnd, rowEndOverflow) = destinationPixelOffset.addingReportingOverflow(copyByteCount)
        guard !destinationOffsetOverflow,
              !copySizeOverflow,
              !rowEndOverflow,
              source.bytesPerRow >= copyByteCount,
              destination.bytesPerRow >= destinationRowEnd,
              let sourceData = source.bitmapData,
              let destinationData = destination.bitmapData else {
            return false
        }

        for row in 0..<source.pixelsHigh {
            let (sourceRowOffset, sourceRowOverflow) = row.multipliedReportingOverflow(by: source.bytesPerRow)
            let (destinationRow, destinationRowOverflow) = (destinationY + row)
                .multipliedReportingOverflow(by: destination.bytesPerRow)
            let (destinationByteOffset, byteOffsetOverflow) = destinationRow
                .addingReportingOverflow(destinationPixelOffset)
            guard !sourceRowOverflow,
                  !destinationRowOverflow,
                  !byteOffsetOverflow else {
                return false
            }

            destinationData.advanced(by: destinationByteOffset).update(
                from: sourceData.advanced(by: sourceRowOffset),
                count: copyByteCount
            )
        }
        return true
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
        refreshImageWrapper(for: activeLayer)
        invalidateCompositeCache()
    }

    private func refreshImageWrapper(for layer: EditableLayer) {
        let image = NSImage(size: layer.bitmap.size)
        image.addRepresentation(layer.bitmap)
        layer.state.imageWrapper = image
    }

    private var visibleStateToken: UUID {
        guard let session = floatingPixelMove,
              session.offset != PixelOffset(x: 0, y: 0) else {
            return committedStateToken
        }

        return session.stateToken
    }
}
