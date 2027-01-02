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

/// A labeled, selectable state in the document's undo timeline.
struct ImageHistoryEntry: Identifiable {
    let id: Int
    let title: String
    let symbol: String
    let isCurrent: Bool
}

/// A named raster layer that retains its pixels and pixel-edit history.
@Observable
final class EditableLayer: Identifiable {
    let id: UUID
    var name: String
    var isVisible: Bool
    var opacity = 1.0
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
        if let move = floatingPixelMove, move.isTransformed { return move.stateToken }
        if let paste = floatingPixelPaste, paste.isResized || paste.hasSavedDestination { return paste.stateToken }
        return committedStateToken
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
    private enum DocumentHistoryAction {
        case layerAddition(layer: EditableLayer, index: Int, previousActiveID: UUID,
                           beforeStackToken: UUID, afterStackToken: UUID)
        case layerDeletion(layer: EditableLayer, index: Int, previousActiveID: UUID,
                           afterActiveID: UUID, beforeStackToken: UUID, afterStackToken: UUID)
        case layerOpacity(layerID: UUID, before: Double, after: Double,
                          beforeStackToken: UUID, afterStackToken: UUID)
        case layerFlip(layerID: UUID, horizontally: Bool, beforeStateToken: UUID, afterStateToken: UUID)
        case canvasFlip(horizontally: Bool, beforeStateTokens: [UUID], afterStateTokens: [UUID])
        case layerEdit(UUID, title: String, symbol: String)
        case canvasEdit(UUID, title: String, symbol: String)
    }

    private(set) var layers: [EditableLayer]
    private var activeLayerIndex: Int
    private var layerStackStateToken: UUID
    private var savedLayerStackStateToken: UUID
    private let undoMemoryLimitInBytes: Int
    private var documentUndo: [DocumentHistoryAction] = []
    private var documentRedo: [DocumentHistoryAction] = []
    private var layerOpacityAdjustment: (layerID: UUID, beforeOpacity: Double, beforeStackToken: UUID)?
    private var cachedCompositeBitmap: NSBitmapImageRep?
    private var cachedCompositeImage: NSImage?
    private var cachedMoveBackground: (sessionID: UUID, image: NSImage)?
    private var cachedMoveForeground: (sessionID: UUID, image: NSImage)?

    /// Tracks the line preview owned by the canvas until it is committed or canceled.
    var hasPendingShape = false
    @ObservationIgnored var commitPendingShape: (() -> Void)?
    var hasPendingLine = false
    @ObservationIgnored var commitPendingLine: (() -> Void)?
    var hasPendingText = false
    @ObservationIgnored var commitPendingText: (() -> Void)?

    /// Commits the canvas preview before an operation changes the document.
    func finishPendingLine() {
        if hasPendingLine { commitPendingLine?() }
        if hasPendingShape { commitPendingShape?() }
        if hasPendingText { commitPendingText?() }
    }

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
        let visibleLayers = layers.filter(\.isVisible)
        if visibleLayers.count == 1, let layer = visibleLayers.first, layer.opacity == 1 {
            cachedCompositeImage = layer.state.imageWrapper
            return layer.state.imageWrapper
        }
        let image = NSImage(size: bitmap.size)
        if let composite = compositedBitmap() {
            image.addRepresentation(composite)
        }
        cachedCompositeImage = image
        return image
    }

    /// Chronological undo timeline and redo branch, including the opened document state.
    var historyEntries: [ImageHistoryEntry] {
        _ = revision
        let actions = documentUndo + Array(documentRedo.reversed())
        return [ImageHistoryEntry(id: 0, title: "Opened Image", symbol: "photo", isCurrent: documentUndo.isEmpty)]
            + actions.enumerated().map { index, action in
                let descriptor = historyDescriptor(for: action)
                return ImageHistoryEntry(id: index + 1, title: descriptor.title,
                                         symbol: descriptor.symbol, isCurrent: index + 1 == documentUndo.count)
            }
    }

    /// Moves the current document state to the selected timeline entry using normal undo/redo.
    @discardableResult
    func selectHistoryEntry(id: Int) -> Bool {
        finishLayerOpacityAdjustment()
        finishPendingLine()
        guard id >= 0, id <= documentUndo.count + documentRedo.count else { return false }
        while documentUndo.count > id {
            guard undoPixelMove() else { return false }
        }
        while documentUndo.count < id {
            guard redoPixelMove() else { return false }
        }
        return true
    }

    private func historyDescriptor(for action: DocumentHistoryAction) -> (title: String, symbol: String) {
        switch action {
        case .layerAddition: ("Add Layer", "plus.square")
        case .layerDeletion: ("Delete Layer", "minus.square")
        case .layerOpacity: ("Layer Opacity", "circle.lefthalf.filled")
        case let .layerFlip(_, horizontal, _, _): (horizontal ? "Flip Layer Horizontal" : "Flip Layer Vertical", horizontal ? "arrow.left.and.right" : "arrow.up.and.down")
        case let .canvasFlip(horizontal, _, _): (horizontal ? "Flip Horizontal" : "Flip Vertical", horizontal ? "arrow.left.and.right" : "arrow.up.and.down")
        case let .layerEdit(_, title, symbol), let .canvasEdit(_, title, symbol): (title, symbol)
        }
    }

    /// Stable identity of the currently active layer.
    var activeLayerID: UUID { activeLayer.id }

    /// Total bitmap memory retained by undo and redo records across all layers.
    var retainedUndoMemoryInBytes: Int {
        let attached = layers.reduce(0) { $0 + $1.state.pixelMoveHistory.retainedMemoryInBytes }
        let detached = detachedHistoryLayers().reduce(0) { $0 + $1.state.pixelMoveHistory.retainedMemoryInBytes }
        return attached + detached
    }

    /// Layer actions retain removed layers so their earlier edits can still be undone.
    private func detachedHistoryLayers() -> [EditableLayer] {
        var retained: [UUID: EditableLayer] = [:]
        for action in documentUndo + documentRedo {
            let layer: EditableLayer
            switch action {
            case let .layerAddition(added, _, _, _, _): layer = added
            case let .layerDeletion(deleted, _, _, _, _, _): layer = deleted
            case .layerOpacity, .layerFlip, .canvasFlip, .layerEdit, .canvasEdit: continue
            }
            if !layers.contains(where: { $0.id == layer.id }) { retained[layer.id] = layer }
        }
        return Array(retained.values)
    }

    /// Whether the active layer and any floating preview should be visible.
    var activeLayerIsVisible: Bool { activeLayer.isVisible }

    /// Opacity used by canvas paths that draw the active layer separately during previews.
    var activeLayerOpacity: Double { activeLayer.opacity }
    private var opacityPreviewCache: (layerID: UUID, revision: Int, opacity: Double, image: NSImage)?
    var activeLayerOpacityPreviewImage: NSImage {
        if let cache = opacityPreviewCache, cache.layerID == activeLayer.id,
           cache.revision == activeLayer.state.revision, cache.opacity == activeLayer.opacity {
            return cache.image
        }
        let rendered = NSImage(size: activeLayerImage.size)
        rendered.lockFocus()
        activeLayerImage.draw(in: NSRect(origin: .zero, size: activeLayerImage.size), from: .zero,
                              operation: .sourceOver, fraction: activeLayer.opacity)
        rendered.unlockFocus()
        opacityPreviewCache = (activeLayer.id, activeLayer.state.revision, activeLayer.opacity, rendered)
        return rendered
    }

    /// Adds a transparent layer directly above the active layer and selects it.
    /// Returns the current active layer when a floating edit cannot be committed.
    @discardableResult
    func addLayer(name: String) -> EditableLayer {
        finishLayerOpacityAdjustment()
        finishPendingLine()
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
        recordCanvasHistoryForNewLayer(layer)
        let insertionIndex = activeLayerIndex + 1
        let previousActiveID = activeLayer.id
        let beforeStackToken = layerStackStateToken
        let afterStackToken = UUID()
        layers.insert(layer, at: insertionIndex)
        activeLayerIndex = insertionIndex
        rebalanceUndoMemoryLimits()
        recordDocumentAction(.layerAddition(layer: layer, index: insertionIndex,
                                            previousActiveID: previousActiveID,
                                            beforeStackToken: beforeStackToken,
                                            afterStackToken: afterStackToken))
        prepareSelectionRestoreAfterLayerSwitch()
        publishSelectionClear()
        layerStackStateToken = afterStackToken
        invalidateCompositeCache()
        revision += 1
        return layer
    }

    /// Removes a layer unless it is the document's final remaining layer.
    @discardableResult
    func deleteLayer(id: UUID) -> Bool {
        finishLayerOpacityAdjustment()
        finishPendingLine()
        guard layers.count > 1,
              let index = layers.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let removed = layers[index]
        let previousActiveID = activeLayer.id
        let beforeStackToken = layerStackStateToken
        let afterStackToken = UUID()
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
        recordDocumentAction(.layerDeletion(layer: removed, index: index,
                                            previousActiveID: previousActiveID,
                                            afterActiveID: activeLayer.id,
                                            beforeStackToken: beforeStackToken,
                                            afterStackToken: afterStackToken))
        layerStackStateToken = afterStackToken
        invalidateCompositeCache()
        revision += 1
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
        finishLayerOpacityAdjustment()
        finishPendingLine()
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
        finishPendingLine()
        guard let layer = layers.first(where: { $0.id == id }) else { return false }
        guard layer.isVisible != isVisible else { return true }
        layer.isVisible = isVisible
        markLayerStackChanged()
        return true
    }

    /// Changes a layer's compositing opacity and records the change in document history.
    @discardableResult
    func setLayerOpacity(id: UUID, opacity: Double) -> Bool {
        finishPendingLine()
        guard opacity.isFinite, let layer = layers.first(where: { $0.id == id }) else { return false }
        if let adjustment = layerOpacityAdjustment, adjustment.layerID != id {
            finishLayerOpacityAdjustment()
        }
        let value = min(1, max(0, opacity))
        guard layer.opacity != value else { return true }
        if layerOpacityAdjustment == nil {
            layerOpacityAdjustment = (id, layer.opacity, layerStackStateToken)
        }
        layer.opacity = value
        layerStackStateToken = UUID()
        invalidateCompositeCache()
        revision += 1
        return true
    }

    /// Flips one layer's pixels without changing the editing target.
    @discardableResult
    func flipLayer(id: UUID, horizontally: Bool) -> Bool {
        finishLayerOpacityAdjustment()
        finishPendingLine()
        guard let layer = layers.first(where: { $0.id == id }) else { return false }
        if layer.id == activeLayer.id, !commitFloatingEditForActiveLayer() { return false }

        let beforeStateToken = layer.state.committedStateToken
        guard let flippedBitmap = Self.flippedBitmapCopy(from: layer.bitmap, horizontally: horizontally) else {
            return false
        }
        let afterStateToken = UUID()
        layer.state.bitmap = flippedBitmap
        layer.state.committedStateToken = afterStateToken
        refreshImageWrapper(for: layer)
        invalidateCompositeCache()
        if layer.id != activeLayer.id { layer.state.revision += 1 }
        revision += 1
        appendDocumentAction(.layerFlip(
            layerID: id,
            horizontally: horizontally,
            beforeStateToken: beforeStateToken,
            afterStateToken: afterStateToken
        ))
        return true
    }

    /// Flips every layer's pixels while preserving the canvas dimensions and active layer.
    @discardableResult
    func flipCanvas(horizontally: Bool) -> Bool {
        finishLayerOpacityAdjustment()
        finishPendingLine()
        guard commitFloatingEditForActiveLayer() else { return false }

        let beforeTokens = layers.map(\.state.committedStateToken)
        let afterTokens = layers.map { _ in UUID() }
        guard applyCanvasFlip(horizontally: horizontally, stateTokens: afterTokens) else { return false }
        appendDocumentAction(.canvasFlip(
            horizontally: horizontally,
            beforeStateTokens: beforeTokens,
            afterStateTokens: afterTokens
        ))
        return true
    }

    /// Builds every flipped layer before committing any, so failures cannot leave a partial transform.
    private func applyCanvasFlip(horizontally: Bool, stateTokens: [UUID]) -> Bool {
        guard stateTokens.count == layers.count else { return false }
        var flippedBitmaps: [NSBitmapImageRep] = []
        flippedBitmaps.reserveCapacity(layers.count)
        for layer in layers {
            guard let flippedBitmap = Self.flippedBitmapCopy(
                from: layer.bitmap,
                horizontally: horizontally
            ) else { return false }
            flippedBitmaps.append(flippedBitmap)
        }

        for index in layers.indices {
            let layer = layers[index]
            layer.state.bitmap = flippedBitmaps[index]
            layer.state.committedStateToken = stateTokens[index]
            refreshImageWrapper(for: layer)
            if layer.id != activeLayer.id { layer.state.revision += 1 }
        }
        invalidateCompositeCache()
        publishSelectionClear()
        revision += 1
        return true
    }

    /// Starts grouping live slider updates into one undoable opacity change.
    func beginLayerOpacityAdjustment(id: UUID) {
        finishLayerOpacityAdjustment()
        guard let layer = layers.first(where: { $0.id == id }) else { return }
        layerOpacityAdjustment = (id, layer.opacity, layerStackStateToken)
    }

    /// Records a completed slider adjustment as one document history action.
    func finishLayerOpacityAdjustment() {
        guard let adjustment = layerOpacityAdjustment else { return }
        layerOpacityAdjustment = nil
        guard let layer = layers.first(where: { $0.id == adjustment.layerID }) else { return }
        guard layer.opacity != adjustment.beforeOpacity else {
            layerStackStateToken = adjustment.beforeStackToken
            return
        }
        appendDocumentAction(.layerOpacity(
            layerID: adjustment.layerID,
            before: adjustment.beforeOpacity,
            after: layer.opacity,
            beforeStackToken: adjustment.beforeStackToken,
            afterStackToken: layerStackStateToken
        ))
        revision += 1
    }

    /// Selects a layer as the target for pixel operations.
    @discardableResult
    func setActiveLayer(id: UUID) -> Bool {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return false }
        guard index != activeLayerIndex else { return true }
        finishLayerOpacityAdjustment()
        finishPendingLine()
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
        guard session.isTransformed else { return compositedBitmap() }
        guard let destination = moveRaster(session) else { return nil }
        guard let layer = Self.makeBitmapCopy(from: bitmap),
              clearSelectionRegion(session.sourceRectangle, shape: session.shape, in: layer),
              applyMoveRaster(destination, in: layer) else {
            return nil
        }
        return makeCompositeBitmap(excludingActiveLayerRegion: nil, throughLayerIndex: nil, previewLayer: layer)
    }

    /// Composites a paste on a private copy of its own layer, below any upper layers.
    func compositedBitmap(forPixelPastePreview session: PixelPasteSession) -> NSBitmapImageRep? {
        guard let raster = pasteRaster(session),
              let visible = visibleMoveRectangle(raster.rectangle),
              let layer = Self.makeBitmapCopy(from: bitmap),
              let pixels = pastePixels(raster, visible: visible),
              Self.copyPixelRegion(
                from: pixels, to: layer,
                destinationX: visible.x, y: visible.y
              ) else { return nil }
        return makeCompositeBitmap(excludingActiveLayerRegion: nil, throughLayerIndex: nil, previewLayer: layer)
    }

    /// The canvas clips the active layer separately for every cutout, including translations.
    func nsImage(forPixelMovePreview session: PixelMoveSession) -> NSImage? {
        previewBackground(for: session.id, throughLayerIndex: activeLayerIndex - 1)
    }

    var activeLayerImage: NSImage { activeLayer.state.imageWrapper }

    /// Returns the composite through the active layer underneath a floating paste.
    func nsImage(forPixelPastePreview session: PixelPasteSession) -> NSImage? {
        previewBackground(for: session.id, throughLayerIndex: activeLayerIndex)
    }

    private func previewBackground(for sessionID: UUID, throughLayerIndex: Int) -> NSImage? {
        if let cachedMoveBackground, cachedMoveBackground.sessionID == sessionID {
            return cachedMoveBackground.image
        }
        guard let bitmap = makeCompositeBitmap(
            excludingActiveLayerRegion: nil,
            throughLayerIndex: throughLayerIndex
        ) else { return nil }
        let image = NSImage(size: bitmap.size)
        image.addRepresentation(bitmap)
        cachedMoveBackground = (sessionID, image)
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

    /// Returns the cached composite through the active layer for brush previews.
    func imageThroughBrushLayer(id: UUID) -> NSImage? {
        previewBackground(for: id, throughLayerIndex: activeLayerIndex)
    }

    /// Returns the layers above a brush stroke for correct preview ordering.
    func imageAboveBrushPreview(id: UUID) -> NSImage? {
        guard activeLayerIsVisible else { return nil }
        return nsImage(aboveActiveLayerPreviewWithID: id)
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
            guard Self.composite(layer.bitmap, over: bitmap, opacity: layer.opacity) else { return nil }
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
        previewLayer: NSBitmapImageRep? = nil
    ) -> NSBitmapImageRep? {
        guard let composite = makeTransparentCompositeBitmap(),
              Self.clearBitmap(composite) else {
            return nil
        }

        for (index, layer) in layers.enumerated() where layer.isVisible {
            if let throughLayerIndex, index > throughLayerIndex { break }
            let skippedRectangle = index == activeLayerIndex ? excludedRegion : nil
            let pixels = index == activeLayerIndex ? previewLayer ?? layer.bitmap : layer.bitmap
            guard Self.composite(pixels, over: composite, skipping: skippedRectangle, opacity: layer.opacity) else {
                return nil
            }
        }

        composite.size = bitmap.size
        if excludedRegion == nil, throughLayerIndex == nil, previewLayer == nil {
            cachedCompositeBitmap = composite
            return Self.makeBitmapCopy(from: composite)
        }
        return composite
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

    /// Reverses pixel order in place while preserving the bitmap's exact sample bytes.
    private static func flip(_ bitmap: NSBitmapImageRep, horizontally: Bool) -> Bool {
        guard bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else { return false }
        if !bitmap.isPlanar, bitmap.bitsPerPixel.isMultiple(of: 8),
           let data = bitmap.bitmapData {
            let bytesPerPixel = bitmap.bitsPerPixel / 8
            guard bytesPerPixel > 0 else { return false }
            if horizontally {
                for y in 0..<bitmap.pixelsHigh {
                    let row = data.advanced(by: y * bitmap.bytesPerRow)
                    for x in 0..<(bitmap.pixelsWide / 2) {
                        let left = row.advanced(by: x * bytesPerPixel)
                        let right = row.advanced(by: (bitmap.pixelsWide - 1 - x) * bytesPerPixel)
                        for byte in 0..<bytesPerPixel {
                            let value = left[byte]
                            left[byte] = right[byte]
                            right[byte] = value
                        }
                    }
                }
            } else {
                for y in 0..<(bitmap.pixelsHigh / 2) {
                    let top = data.advanced(by: y * bitmap.bytesPerRow)
                    let bottom = data.advanced(by: (bitmap.pixelsHigh - 1 - y) * bitmap.bytesPerRow)
                    for byte in 0..<bitmap.bytesPerRow {
                        let value = top[byte]
                        top[byte] = bottom[byte]
                        bottom[byte] = value
                    }
                }
            }
            return true
        }

        let sampleCount = bitmap.samplesPerPixel
        guard sampleCount > 0 else { return false }
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let otherX = horizontally ? bitmap.pixelsWide - 1 - x : x
                let otherY = horizontally ? y : bitmap.pixelsHigh - 1 - y
                guard (horizontally ? x < bitmap.pixelsWide / 2 : y < bitmap.pixelsHigh / 2) else { continue }
                var first = [Int](repeating: 0, count: sampleCount)
                var second = [Int](repeating: 0, count: sampleCount)
                first.withUnsafeMutableBufferPointer { buffer in
                    if let address = buffer.baseAddress { bitmap.getPixel(address, atX: x, y: y) }
                }
                second.withUnsafeMutableBufferPointer { buffer in
                    if let address = buffer.baseAddress { bitmap.getPixel(address, atX: otherX, y: otherY) }
                }
                first.withUnsafeMutableBufferPointer { buffer in
                    if let address = buffer.baseAddress { bitmap.setPixel(address, atX: otherX, y: otherY) }
                }
                second.withUnsafeMutableBufferPointer { buffer in
                    if let address = buffer.baseAddress { bitmap.setPixel(address, atX: x, y: y) }
                }
            }
        }
        return true
    }

    private func markLayerStackChanged() {
        finishLayerOpacityAdjustment()
        layerStackStateToken = UUID()
        invalidateCompositeCache()
        revision += 1
    }

    /// Keeps the order of edits across layers while their pixel snapshots stay in layer histories.
    private func recordDocumentAction(_ action: DocumentHistoryAction) {
        finishLayerOpacityAdjustment()
        appendDocumentAction(action)
    }

    private func appendDocumentAction(_ action: DocumentHistoryAction) {
        documentRedo.removeAll(keepingCapacity: true)
        for layer in layers + detachedHistoryLayers() { layer.state.pixelMoveHistory.clearRedo() }
        documentUndo.append(action)
        trimDocumentHistoryToBudget()
    }

    /// A partially applied edit cannot safely use any older cross-layer rollback data.
    private func clearDocumentHistory() {
        for layer in layers + detachedHistoryLayers() { layer.state.pixelMoveHistory.clear() }
        documentUndo.removeAll(keepingCapacity: true)
        documentRedo.removeAll(keepingCapacity: true)
    }

    private func trimDocumentHistoryToBudget() {
        while retainedUndoMemoryInBytes > undoMemoryLimitInBytes, !documentUndo.isEmpty {
            let oldest = documentUndo.removeFirst()
            switch oldest {
            case .layerAddition, .layerDeletion:
                break
            case .layerOpacity, .layerFlip, .canvasFlip:
                break
            case let .layerEdit(layerID, _, _):
                let layer = (layers + detachedHistoryLayers()).first(where: { $0.id == layerID })
                _ = layer?.state.pixelMoveHistory.discardOldestUndo()
            case .canvasEdit:
                for layer in layers + detachedHistoryLayers() {
                    _ = layer.state.pixelMoveHistory.discardOldestUndo()
                }
            }
        }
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

    /// A new transparent layer participates in earlier changes to document dimensions.
    private func recordCanvasHistoryForNewLayer(_ layer: EditableLayer) {
        let canvasEdits = layers.map { $0.state.pixelMoveHistory.undoableCanvasEdits }
            .max(by: { $0.count < $1.count }) ?? []
        let history = layer.state.pixelMoveHistory
        let token = layer.state.committedStateToken
        for edit in canvasEdits {
            switch edit {
            case let .crop(crop):
                history.recordReconstructedCrop(canvasGeometry: crop.canvasGeometry, cropRectangle: crop.cropRectangle,
                                                stateToken: token, shape: crop.shape)
            case let .expansion(expansion):
                history.recordExpansion(CanvasExpansionRecord(
                    id: expansion.id, original: expansion.original, originalOffset: expansion.originalOffset,
                    expandedWidth: expansion.expandedWidth, expandedHeight: expansion.expandedHeight,
                    originalOpaqueBitmap: nil,
                    beforeStateToken: token, afterStateToken: token
                ))
            case let .resize(resize):
                history.recordResize(CanvasResizeRecord(
                    id: resize.id, original: resize.original, offset: resize.offset,
                    width: resize.width, height: resize.height, previousBitmap: nil,
                    removedRegions: [],
                    beforeStateToken: token, afterStateToken: token
                ))
            default: break
            }
        }
    }

    /// Commits the one floating edit supported by the active layer, or fails without changing layers.
    private func commitFloatingEditForActiveLayer() -> Bool {
        finishPendingLine()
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
        skipping excludedRectangle: PixelRectangle? = nil,
        opacity: Double = 1
    ) -> Bool {
        guard opacity.isFinite else { return false }
        if opacity <= 0 { return true }
        guard source.pixelsWide == destination.pixelsWide,
              source.pixelsHigh == destination.pixelsHigh,
              destination.samplesPerPixel == 4,
              destination.hasAlpha else {
            return false
        }

        if let acceleratedResult = compositeUsingVImage(
            source,
            over: destination,
            skipping: excludedRectangle,
            opacity: opacity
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
           compositeDirectRGBSamples(source, over: destination, skipping: excludedRectangle, opacity: opacity) {
            return true
        }
        guard !supportsDirectSamples else {
            return false
        }
        guard source.bitsPerSample == 8,
              !source.isPlanar,
              (source.colorSpaceName == .deviceRGB || source.colorSpaceName == .calibratedRGB),
              source.samplesPerPixel == (source.hasAlpha ? 4 : 3) else {
            return compositeUsingColorConversion(source, over: destination, skipping: excludedRectangle, opacity: opacity)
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

                        let rawSourceAlpha = sourceAlphaIndex >= 0
                            ? Double(sourcePixel[sourceAlphaIndex]) / sourceMaximum
                            : 1
                        let sourceAlpha = rawSourceAlpha * opacity
                        guard sourceAlpha > 0 else { continue }

                        let destinationAlpha = Double(destinationPixel[3]) / sourceMaximum
                        let outputAlpha = sourceAlpha + destinationAlpha * (1 - sourceAlpha)
                        guard outputAlpha > 0 else { continue }
                        for channel in 0..<3 {
                            var sourceComponent = Double(sourcePixel[sourceColorStart + channel]) / sourceMaximum
                            if sourcePremultiplied, rawSourceAlpha > 0 {
                                sourceComponent = min(sourceComponent / rawSourceAlpha, 1)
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
        skipping excludedRectangle: PixelRectangle?,
        opacity: Double
    ) -> Bool? {
        guard source.bitsPerSample == 8,
              !source.isPlanar,
              (source.colorSpaceName == .deviceRGB || source.colorSpaceName == .calibratedRGB),
              source.samplesPerPixel == (source.hasAlpha ? 4 : 3),
              source.bitsPerPixel == 24 || source.bitsPerPixel == 32,
              (source.hasAlpha
                  ? (source.bitmapFormat.isEmpty
                      || source.bitmapFormat == [.alphaNonpremultiplied]
                      || source.bitmapFormat == [.alphaFirst]
                      || source.bitmapFormat == [.alphaFirst, .alphaNonpremultiplied])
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
        let sourceToARGB: [UInt8] = source.bitmapFormat.contains(.alphaFirst) ? [0, 1, 2, 3] : [3, 0, 1, 2]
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
                        let converted = sourceToARGB.withUnsafeBufferPointer { map -> Bool in
                            guard let mapAddress = map.baseAddress else { return false }
                            return vImagePermuteChannels_ARGB8888(
                                &tileSourceBuffer,
                                &tileSourceScratch,
                                mapAddress,
                                vImageFlags
                            ) == kvImageNoError
                        }
                        guard converted else { return false }
                        // vImageAlphaBlend expects straight alpha regardless of channel order.
                        if !source.bitmapFormat.contains(.alphaNonpremultiplied),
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

                    if opacity < 1 {
                        for row in 0..<rows {
                            let output = sourceScratchBytes.advanced(by: row * scratchRowBytes)
                            for x in 0..<width {
                                let alphaIndex = x * 4
                                output[alphaIndex] = UInt8((Double(output[alphaIndex]) * opacity).rounded())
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
        skipping excludedRectangle: PixelRectangle?,
        opacity: Double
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
                    let rawSourceAlpha = sourceAlphaIndex >= 0
                        ? Int(sourceRow[sourceIndex + sourceAlphaIndex])
                        : 255
                    let sourceAlpha = Int((Double(rawSourceAlpha) * opacity).rounded())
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
        skipping excludedRectangle: PixelRectangle?,
        opacity: Double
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
                let sourceAlpha = sourceColor.alphaComponent * opacity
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

    private static func scaledBitmap(_ source: NSBitmapImageRep, width: Int, height: Int) -> NSBitmapImageRep? {
        guard let target = makeTransparentBitmap(width: width, height: height, size: NSSize(width: width, height: height),
                                                 colorSpaceName: .deviceRGB) else { return nil }
        // Avoid relying on NSGraphicsContext for a bitmap-to-bitmap resize. AppKit may not
        // provide that context in non-UI callers (including preview/history tests), which
        // would make an otherwise valid gradient preview disappear entirely.
        guard width > 0, height > 0, source.pixelsWide > 0, source.pixelsHigh > 0 else { return nil }
        let supportsDirectSamples = source.bitsPerSample == 8
            && !source.isPlanar
            && (source.colorSpaceName == .deviceRGB || source.colorSpaceName == .calibratedRGB)
            && source.samplesPerPixel == (source.hasAlpha ? 4 : 3)
            && (source.bitsPerPixel == 24 || source.bitsPerPixel == 32)
            && (source.hasAlpha
                ? (source.bitmapFormat.isEmpty
                    || source.bitmapFormat == [.alphaNonpremultiplied]
                    || source.bitmapFormat == [.alphaFirst]
                    || source.bitmapFormat == [.alphaFirst, .alphaNonpremultiplied])
                : source.bitmapFormat.isEmpty)

        if supportsDirectSamples, let sourceData = source.bitmapData, let targetData = target.bitmapData {
            let sourceBytesPerPixel = source.bitsPerPixel / 8
            let sourceAlphaIndex = source.hasAlpha
                ? (source.bitmapFormat.contains(.alphaFirst) ? 0 : 3)
                : -1
            let sourceColorStart = sourceAlphaIndex == 0 ? 1 : 0
            let sourcePremultiplied = source.hasAlpha
                && !source.bitmapFormat.contains(.alphaNonpremultiplied)
            let sourceXs = (0..<width).map {
                min(source.pixelsWide - 1, Int((Double($0) + 0.5) * Double(source.pixelsWide) / Double(width)))
            }
            let sourceYs = (0..<height).map {
                min(source.pixelsHigh - 1, Int((Double($0) + 0.5) * Double(source.pixelsHigh) / Double(height)))
            }
            for y in 0..<height {
                let sourceRow = sourceData.advanced(by: sourceYs[y] * source.bytesPerRow)
                let targetRow = targetData.advanced(by: y * target.bytesPerRow)
                for x in 0..<width {
                    let sourceIndex = sourceXs[x] * sourceBytesPerPixel
                    let targetIndex = x * 4
                    let alpha = sourceAlphaIndex >= 0 ? Int(sourceRow[sourceIndex + sourceAlphaIndex]) : 255
                    targetRow[targetIndex + 3] = UInt8(alpha)
                    for channel in 0..<3 {
                        let component = Int(sourceRow[sourceIndex + sourceColorStart + channel])
                        targetRow[targetIndex + channel] = UInt8(sourcePremultiplied && alpha > 0
                            ? min(255, (component * 255 + alpha / 2) / alpha)
                            : (sourcePremultiplied ? 0 : component))
                    }
                }
            }
        } else {
            // Preserve support for uncommon AppKit bitmap encodings through color conversion.
            for y in 0..<height {
                let sourceY = min(source.pixelsHigh - 1, Int((Double(y) + 0.5) * Double(source.pixelsHigh) / Double(height)))
                for x in 0..<width {
                    let sourceX = min(source.pixelsWide - 1, Int((Double(x) + 0.5) * Double(source.pixelsWide) / Double(width)))
                    guard let color = source.colorAt(x: sourceX, y: sourceY)?.usingColorSpace(.deviceRGB) else { return nil }
                    target.setColor(color, atX: x, y: y)
                }
            }
        }
        return target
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

    /// Whether the tracked editing state differs from the last successfully saved state.
    var hasUnsavedChanges: Bool {
        layerStackStateToken != savedLayerStackStateToken
            || layers.contains { $0.state.visibleStateToken != $0.state.savedStateToken }
    }

    /// Discarding the document also loses pasted pixels that are still a preview.
    var requiresSaveConfirmation: Bool {
        hasPendingShape || hasPendingLine || hasPendingText || hasUnsavedChanges || layers.contains { $0.state.floatingPixelPaste?.hasSavedDestination == false }
    }

    /// Whether the current state supports undo, including canceling a floating preview.
    var canUndoPixelMove: Bool {
        _ = revision
        if hasPendingShape || hasPendingLine || hasPendingText || floatingPixelMove != nil || floatingPixelPaste != nil {
            return true
        }
        return !documentUndo.isEmpty
    }

    /// Whether a committed pixel move can be redone in the current state.
    var canRedoPixelMove: Bool {
        _ = revision
        return floatingPixelMove == nil && floatingPixelPaste == nil && !documentRedo.isEmpty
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

    /// Moves a selected pixel region, clearing its source and clipping the destination
    /// to the bitmap. Fractional selection edges round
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

        let offset = PixelOffset(x: deltaX, y: deltaY)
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
        guard let rawRegion = makePixelRegion(from: bitmap, rectangle: sourceRectangle),
              let pixelRegion = maskedRegion(rawRegion, shape: selection.shape) else {
            return nil
        }
        let session = PixelMoveSession(
            pixelRegion: pixelRegion,
            initialRectangle: sourceRectangle,
            imageWidth: imageWidth,
            imageHeight: imageHeight
        )
        session.shape = selection.shape
        session.setOffset(byX: offset.x, byY: offset.y)
        guard commitPixelMove(session) else {
            return nil
        }
        return offset
    }

    /// Captures a selection once so pointer movement can redraw it without copying pixels each frame.
    func beginPixelMove(in selection: Selection) -> PixelMoveSession? {
        finishPendingLine()
        guard supportsPixelMovement,
              let rectangle = pixelRectangle(for: selection),
              ensureAlphaChannel(),
              let rawRegion = makePixelRegion(from: bitmap, rectangle: rectangle),
              let pixelRegion = maskedRegion(rawRegion, shape: selection.shape) else {
            return nil
        }

        let session = PixelMoveSession(
            pixelRegion: pixelRegion,
            initialRectangle: rectangle,
            imageWidth: bitmap.pixelsWide,
            imageHeight: bitmap.pixelsHigh
        )
        session.shape = selection.shape
        return session
    }

    /// Returns an independent pixel snapshot of a valid selection without changing the image.
    func copyPixels(in selection: Selection) -> NSBitmapImageRep? {
        finishPendingLine()
        guard floatingPixelMove == nil, floatingPixelPaste == nil,
              let selectionRectangle = pixelRectangle(for: selection) else { return nil }
        guard let region = makePixelRegion(from: bitmap, rectangle: selectionRectangle) else { return nil }
        return maskedRegion(region, shape: selection.shape)
    }

    /// Whether a selection can be copied or cut in the current editor state.
    func canCopyPixels(in selection: Selection?) -> Bool {
        guard floatingPixelMove == nil, floatingPixelPaste == nil,
              let selection else { return false }
        return pixelRectangle(for: selection) != nil
    }

    /// Whether the current selection can be cut, including a moved region that is still floating.
    func canCutPixels(in selection: Selection?) -> Bool {
        guard floatingPixelPaste == nil, let selection else { return false }
        return pixelRectangle(for: selection) != nil
    }

    /// Removes the selected pixels with Undo support without using the clipboard.
    @discardableResult
    func deletePixels(in selection: Selection) -> Bool {
        cutPixels(in: selection) != nil
    }

    /// Removes selected pixels after creating the snapshot that should be written to the clipboard.
    @discardableResult
    func cutPixels(in selection: Selection) -> NSBitmapImageRep? {
        finishPendingLine()
        guard floatingPixelMove == nil, floatingPixelPaste == nil,
              let rectangle = pixelRectangle(for: selection),
              ensureAlphaChannel(),
              let pixels = makePixelRegion(from: bitmap, rectangle: rectangle),
              let clipboardPixels = maskedRegion(
                selection.shape == .rectangle ? pixels : Self.makeBitmapCopy(from: pixels),
                shape: selection.shape
              ) else {
            return nil
        }

        let beforeStateToken = committedStateToken
        let afterStateToken = UUID()
        guard clearSelectionRegion(rectangle, shape: selection.shape) else { return nil }
        pixelMoveHistory.recordCut(
            rectangle: rectangle,
            pixels: pixels,
            beforeStateToken: beforeStateToken,
            afterStateToken: afterStateToken,
            shape: selection.shape
        )
        if case .cut? = pixelMoveHistory.nextUndo { recordDocumentAction(.layerEdit(activeLayer.id, title: "Cut", symbol: "scissors")) }
        committedStateToken = afterStateToken
        publishSelectionRestore(for: rectangle, shape: selection.shape)
        refreshImageWrapper()
        revision += 1
        return clipboardPixels
    }

    /// Captures the complete clipboard image. Optionally grows every layer before centering the paste.
    func beginPixelPaste(_ source: NSBitmapImageRep, expandingCanvas: Bool = false) -> PixelPasteSession? {
        finishPendingLine()
        guard floatingPixelMove == nil, floatingPixelPaste == nil,
              source.pixelsWide > 0, source.pixelsHigh > 0 else { return nil }
        let width = max(bitmap.pixelsWide, source.pixelsWide)
        let height = max(bitmap.pixelsHigh, source.pixelsHigh)
        let grow = expandingCanvas && (width > bitmap.pixelsWide || height > bitmap.pixelsHigh)
        guard !grow || ImageDocument.canCreateBlank(width: width, height: height),
              let region = makeRGBARegion(from: source),
              !grow || expandCanvas(width: width, height: height) else {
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
        guard let raster = pasteRaster(session),
              let visible = visibleMoveRectangle(raster.rectangle),
              ensureAlphaChannel(),
              let previousPixels = makePixelRegion(from: bitmap, rectangle: visible) else {
            return false
        }

        guard let compositedPixels = pastePixels(raster, visible: visible, previousPixels: previousPixels),
              copyPixelRegion(from: compositedPixels, toX: visible.x, y: visible.y) else {
            return false
        }

        let beforeStateToken = committedStateToken
        let afterStateToken = session.stateToken
        let outlineShape: SelectionShape
        if case let .lasso(points) = raster.shape, visible != raster.rectangle {
            outlineShape = .lasso(points.map {
                CGPoint(x: ($0.x * Double(raster.rectangle.width) + Double(raster.rectangle.x - visible.x)) / Double(visible.width),
                        y: ($0.y * Double(raster.rectangle.height) + Double(raster.rectangle.y - visible.y)) / Double(visible.height))
            })
        } else {
            outlineShape = raster.shape
        }
        pixelMoveHistory.recordPaste(
            rectangle: visible,
            shape: outlineShape,
            pastedPixels: compositedPixels,
            previousDestinationPixels: previousPixels,
            beforeStateToken: beforeStateToken,
            afterStateToken: afterStateToken,
            compressionThresholdInBytes: undoMemoryLimitInBytes
        )
        if case .paste? = pixelMoveHistory.nextUndo { recordDocumentAction(.layerEdit(activeLayer.id, title: "Paste", symbol: "doc.on.clipboard")) }
        committedStateToken = afterStateToken
        floatingPixelPaste = nil
        publishSelectionRestore(for: visible, shape: outlineShape)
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

        if floatingPixelMove.isTransformed {
            guard commitPixelMove(floatingPixelMove, resultingStateToken: floatingPixelMove.stateToken) else {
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
        finishLayerOpacityAdjustment()
        finishPendingLine()
        if floatingPixelPaste != nil {
            floatingPixelPaste = nil
            publishSelectionClear()
            revision += 1
            return true
        }
        if let session = floatingPixelMove {
            let sourceRectangle = session.sourceRectangle
            self.floatingPixelMove = nil
            publishSelectionRestore(for: sourceRectangle, shape: session.shape)
            revision += 1
            return true
        }

        guard let action = documentUndo.last else { return false }
        let succeeded: Bool
        switch action {
        case let .layerOpacity(layerID, before, _, beforeToken, _):
            guard let layer = layers.first(where: { $0.id == layerID }) else { return false }
            layer.opacity = before
            layerStackStateToken = beforeToken
            invalidateCompositeCache()
            revision += 1
            succeeded = true
        case let .layerFlip(layerID, horizontally, beforeToken, _):
            guard let layer = layers.first(where: { $0.id == layerID }),
                  Self.flip(layer.bitmap, horizontally: horizontally) else { return false }
            layer.state.committedStateToken = beforeToken
            refreshImageWrapper(for: layer)
            invalidateCompositeCache()
            if layer.id != activeLayer.id { layer.state.revision += 1 }
            revision += 1
            succeeded = true
        case let .canvasFlip(horizontally, beforeTokens, _):
            succeeded = applyCanvasFlip(horizontally: horizontally, stateTokens: beforeTokens)
        case let .layerAddition(layer, _, previousActiveID, beforeStackToken, _):
            guard let index = layers.firstIndex(where: { $0.id == layer.id }),
                  let previousIndex = layers.firstIndex(where: { $0.id == previousActiveID }) else { return false }
            layers.remove(at: index)
            activeLayerIndex = index < previousIndex ? previousIndex - 1 : previousIndex
            layerStackStateToken = beforeStackToken
            prepareSelectionRestoreAfterLayerSwitch()
            publishSelectionClear()
            invalidateCompositeCache()
            rebalanceUndoMemoryLimits()
            revision += 1
            succeeded = true
        case let .layerDeletion(layer, index, previousActiveID, _, beforeStackToken, _):
            guard index >= 0, index <= layers.count,
                  !layers.contains(where: { $0.id == layer.id }) else { return false }
            layers.insert(layer, at: index)
            guard let restoredIndex = layers.firstIndex(where: { $0.id == previousActiveID }) else { return false }
            activeLayerIndex = restoredIndex
            layerStackStateToken = beforeStackToken
            prepareSelectionRestoreAfterLayerSwitch()
            publishSelectionClear()
            invalidateCompositeCache()
            rebalanceUndoMemoryLimits()
            revision += 1
            succeeded = true
        case let .layerEdit(layerID, _, _), let .canvasEdit(layerID, _, _):
            guard selectHistoryLayer(id: layerID) else { return false }
            succeeded = undoCurrentHistoryEntry()
        }
        guard succeeded else { return false }
        documentUndo.removeLast()
        documentRedo.append(action)
        return true
    }

    /// Changes the editing target without committing or recording a new edit.
    private func selectHistoryLayer(id: UUID) -> Bool {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return false }
        if index != activeLayerIndex {
            activeLayerIndex = index
            prepareSelectionRestoreAfterLayerSwitch()
            publishSelectionClear()
        }
        return true
    }

    private func undoCurrentHistoryEntry() -> Bool {
        guard let entry = pixelMoveHistory.nextUndo else { return false }
        switch entry {
        case let .move(move):
            guard copySelectionRegion(from: move.sourcePixels, toX: move.sourceRectangle.x, y: move.sourceRectangle.y, shape: move.shape) else {
                return false
            }
            if let visible = visibleMoveRectangle(move.affectedRectangle) {
                guard let previous = move.previousDestinationPixels,
                      copyPixelRegion(from: previous, toX: visible.x, y: visible.y) else { return false }
            }
            committedStateToken = move.beforeStateToken
            publishSelectionRestore(for: move.sourceRectangle, shape: move.shape)
        case let .crop(crop): return undoDocumentCrop(using: crop)
        case let .expansion(record): return restoreExpansion(record, undo: true)
        case let .resize(record): return restoreResize(record, undo: true)
        case let .cut(cut):
            guard copyPixelRegion(from: cut.pixels, toX: cut.rectangle.x, y: cut.rectangle.y) else { return false }
            committedStateToken = cut.beforeStateToken
            publishSelectionRestore(for: cut.rectangle, shape: cut.shape)
        case let .paste(paste):
            guard let previous = paste.pixelsBeforePaste(),
                  copyPixelRegion(from: previous, toX: paste.rectangle.x, y: paste.rectangle.y) else { return false }
            committedStateToken = paste.beforeStateToken
            publishSelectionRestore(for: paste.rectangle, shape: paste.shape)
        }

        pixelMoveHistory.didUndo()
        refreshImageWrapper()
        revision += 1
        return true
    }

    /// Redoes the latest undone pixel move unless a floating preview is active.
    @discardableResult
    func redoPixelMove() -> Bool {
        finishLayerOpacityAdjustment()
        finishPendingLine()
        guard floatingPixelMove == nil, floatingPixelPaste == nil,
              let action = documentRedo.last else { return false }
        let succeeded: Bool
        switch action {
        case let .layerOpacity(layerID, _, after, _, afterToken):
            guard let layer = layers.first(where: { $0.id == layerID }) else { return false }
            layer.opacity = after
            layerStackStateToken = afterToken
            invalidateCompositeCache()
            revision += 1
            succeeded = true
        case let .layerFlip(layerID, horizontally, _, afterToken):
            guard let layer = layers.first(where: { $0.id == layerID }),
                  Self.flip(layer.bitmap, horizontally: horizontally) else { return false }
            layer.state.committedStateToken = afterToken
            refreshImageWrapper(for: layer)
            invalidateCompositeCache()
            if layer.id != activeLayer.id { layer.state.revision += 1 }
            revision += 1
            succeeded = true
        case let .canvasFlip(horizontally, _, afterTokens):
            succeeded = applyCanvasFlip(horizontally: horizontally, stateTokens: afterTokens)
        case let .layerAddition(layer, index, _, _, afterStackToken):
            guard layers.indices.contains(index - 1),
                  !layers.contains(where: { $0.id == layer.id }) else { return false }
            layers.insert(layer, at: index)
            activeLayerIndex = index
            layerStackStateToken = afterStackToken
            prepareSelectionRestoreAfterLayerSwitch()
            publishSelectionClear()
            invalidateCompositeCache()
            rebalanceUndoMemoryLimits()
            revision += 1
            succeeded = true
        case let .layerDeletion(layer, _, _, afterActiveID, _, afterStackToken):
            guard let index = layers.firstIndex(where: { $0.id == layer.id }),
                  let nextActiveIndex = layers.firstIndex(where: { $0.id == afterActiveID }) else { return false }
            layers.remove(at: index)
            activeLayerIndex = index < nextActiveIndex ? nextActiveIndex - 1 : nextActiveIndex
            layerStackStateToken = afterStackToken
            prepareSelectionRestoreAfterLayerSwitch()
            publishSelectionClear()
            invalidateCompositeCache()
            rebalanceUndoMemoryLimits()
            revision += 1
            succeeded = true
        case let .layerEdit(layerID, _, _), let .canvasEdit(layerID, _, _):
            guard selectHistoryLayer(id: layerID) else { return false }
            succeeded = redoCurrentHistoryEntry()
        }
        guard succeeded else { return false }
        documentRedo.removeLast()
        documentUndo.append(action)
        return true
    }

    private func redoCurrentHistoryEntry() -> Bool {
        guard let entry = pixelMoveHistory.nextRedo else { return false }
        switch entry {
        case let .move(move):
            let destination = move.renderedMove ?? scaledPixels(move.sourcePixels, to: move.destinationRectangle).map {
                RotatedMove(rectangle: move.destinationRectangle, shape: move.shape, pixels: $0)
            }
            guard let destination, clearSelectionRegion(move.sourceRectangle, shape: move.shape),
                  applyMoveRaster(destination) else {
                return false
            }
            committedStateToken = move.afterStateToken
            publishMoveSelection(for: destination.rectangle, shape: destination.shape)
        case let .crop(crop):
            return redoDocumentCrop(using: crop)
        case let .expansion(record):
            return restoreExpansion(record, undo: false)
        case let .resize(record):
            return restoreResize(record, undo: false)
        case let .cut(cut):
            guard clearSelectionRegion(cut.rectangle, shape: cut.shape) else { return false }
            committedStateToken = cut.afterStateToken
            publishSelectionRestore(for: cut.rectangle, shape: cut.shape)
        case let .paste(paste):
            guard let pixels = paste.pixelsAfterPaste(),
                  copyPixelRegion(from: pixels, toX: paste.rectangle.x, y: paste.rectangle.y) else { return false }
            committedStateToken = paste.afterStateToken
            publishSelectionRestore(for: paste.rectangle, shape: paste.shape)
        }

        pixelMoveHistory.didRedo()
        refreshImageWrapper()
        revision += 1
        return true
    }

    private func undoDocumentCrop(using primaryRecord: PixelCropUndoRecord) -> Bool {
        let originalCanvasGeometry = layers.compactMap({ layer -> PixelCanvasGeometry? in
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
        publishSelectionRestore(for: primaryRecord.cropRectangle, shape: primaryRecord.shape)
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
            guard let region = makePixelRegion(from: bitmapForRedo, rectangle: record.cropRectangle),
                  let croppedBitmap = maskedRegion(region, shape: record.shape) else {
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

    /// Changes the canvas dimensions around the center of every layer without scaling pixels.
    /// New space is transparent. When an axis shrinks, the outer pixels are retained for Undo.
    @discardableResult
    func resizeCanvas(width: Int, height: Int) -> Bool {
        let oldWidth = bitmap.pixelsWide
        let oldHeight = bitmap.pixelsHigh
        guard ImageDocument.canCreateBlank(width: width, height: height),
              width != oldWidth || height != oldHeight,
              commitFloatingEditForActiveLayer() else { return false }

        if width >= oldWidth, height >= oldHeight {
            guard expandCanvas(width: width, height: height) else { return false }
            publishSelectionClear()
            return true
        }

        // Split odd differences toward the right and bottom, as with paste expansion.
        let offset = PixelOffset(x: (width - oldWidth) / 2, y: (height - oldHeight) / 2)
        let retained = retainedSourceRectangle(fromWidth: oldWidth, height: oldHeight,
                                               toWidth: width, height: height, offset: offset)
        let id = UUID()
        var prepared: [(EditableLayer, NSBitmapImageRep, CanvasResizeRecord)] = []
        for layer in layers {
            let original = layer.bitmap
            guard let resized = resizedBitmap(from: original, width: width, height: height, offset: offset) else {
                return false
            }
            var removedRegions: [CanvasResizeRemovedRegion] = []
            if original.hasAlpha {
                // Keep only discarded strips. The retained center can be reconstructed from the resized layer.
                let rectangles = [
                    PixelRectangle(x: 0, y: 0, width: oldWidth, height: retained.y),
                    PixelRectangle(x: 0, y: retained.maxY, width: oldWidth, height: oldHeight - retained.maxY),
                    PixelRectangle(x: 0, y: retained.y, width: retained.x, height: retained.height),
                    PixelRectangle(x: retained.maxX, y: retained.y, width: oldWidth - retained.maxX, height: retained.height)
                ]
                for rectangle in rectangles where rectangle.width > 0 && rectangle.height > 0 {
                    guard let pixels = makePixelRegion(from: original, rectangle: rectangle) else { return false }
                    removedRegions.append(CanvasResizeRemovedRegion(rectangle: rectangle, pixels: pixels))
                }
            }
            let record = CanvasResizeRecord(
                id: id, original: PixelCanvasGeometry(bitmap: original), offset: offset,
                width: width, height: height, previousBitmap: original.hasAlpha ? nil : original,
                removedRegions: removedRegions,
                beforeStateToken: layer.state.committedStateToken, afterStateToken: UUID()
            )
            prepared.append((layer, resized, record))
        }
        for (layer, resized, record) in prepared {
            layer.state.pixelMoveHistory.recordResize(record)
            layer.state.bitmap = resized
            layer.state.committedStateToken = record.afterStateToken
            refreshImageWrapper(for: layer)
        }
        recordDocumentAction(.canvasEdit(activeLayer.id, title: "Resize Canvas", symbol: "arrow.up.left.and.arrow.down.right"))
        publishSelectionClear()
        invalidateCompositeCache()
        revision += 1
        return true
    }

    /// Returns the original image area that remains visible after applying the offset.
    private func retainedSourceRectangle(
        fromWidth: Int, height fromHeight: Int, toWidth: Int, height toHeight: Int, offset: PixelOffset
    ) -> PixelRectangle {
        let x = max(0, -offset.x)
        let y = max(0, -offset.y)
        return PixelRectangle(x: x, y: y,
                              width: min(fromWidth - x, toWidth - max(0, offset.x)),
                              height: min(fromHeight - y, toHeight - max(0, offset.y)))
    }

    /// Copies the overlapping rectangle at the given offset, clearing all uncovered pixels.
    private func resizedBitmap(
        from original: NSBitmapImageRep, width: Int, height: Int, offset: PixelOffset
    ) -> NSBitmapImageRep? {
        let sourceX = max(0, -offset.x)
        let sourceY = max(0, -offset.y)
        let destinationX = max(0, offset.x)
        let destinationY = max(0, offset.y)
        let copyWidth = min(original.pixelsWide - sourceX, width - destinationX)
        let copyHeight = min(original.pixelsHigh - sourceY, height - destinationY)
        guard copyWidth > 0, copyHeight > 0,
              let region = makePixelRegion(from: original, rectangle: PixelRectangle(
                x: sourceX, y: sourceY, width: copyWidth, height: copyHeight
              )),
              let resized = paddedBitmap(from: region, width: width, height: height,
                                        originalOffset: PixelOffset(x: destinationX, y: destinationY)) else {
            return nil
        }
        resized.size = CGSize(width: original.size.width * CGFloat(width) / CGFloat(original.pixelsWide),
                              height: original.size.height * CGFloat(height) / CGFloat(original.pixelsHigh))
        return resized
    }

    /// Restores all layers together. Layers created after the resize reconstruct their prior clear area.
    private func restoreResize(_ resize: CanvasResizeRecord, undo: Bool) -> Bool {
        var prepared: [(EditableLayer, CanvasResizeRecord, NSBitmapImageRep)] = []
        for layer in layers {
            let history = layer.state.pixelMoveHistory
            guard case let .resize(record)? = undo ? history.nextUndo : history.nextRedo,
                  record.id == resize.id else { return false }
            let restored: NSBitmapImageRep?
            if undo, let previous = record.previousBitmap {
                restored = Self.makeBitmapCopy(from: previous)
            } else if undo {
                restored = resizedBitmap(from: layer.bitmap, width: record.original.pixelWidth,
                                         height: record.original.pixelHeight,
                                         offset: PixelOffset(x: -record.offset.x, y: -record.offset.y))
            } else {
                restored = resizedBitmap(from: layer.bitmap, width: record.width, height: record.height,
                                         offset: record.offset)
            }
            guard let restored else { return false }
            if undo {
                for region in record.removedRegions {
                    guard Self.copyPixelRegion(from: region.pixels, to: restored,
                                               destinationX: region.rectangle.x, y: region.rectangle.y) else { return false }
                }
                restored.size = record.original.size
            }
            prepared.append((layer, record, restored))
        }
        for (layer, record, restored) in prepared {
            layer.state.bitmap = restored
            if undo {
                layer.state.committedStateToken = record.beforeStateToken
                layer.state.pixelMoveHistory.didUndo()
            } else {
                layer.state.committedStateToken = record.afterStateToken
                layer.state.pixelMoveHistory.didRedo()
            }
            refreshImageWrapper(for: layer)
        }
        publishSelectionClear()
        invalidateCompositeCache()
        revision += 1
        return true
    }

    /// Prepares every layer before changing document pixels, history or selection.
    private func expandCanvas(width: Int, height: Int) -> Bool {
        let id = UUID()
        var prepared: [(EditableLayer, NSBitmapImageRep, CanvasExpansionRecord)] = []
        for layer in layers {
            let original = layer.bitmap
            let originalOffset = PixelOffset(
                x: (width - original.pixelsWide) / 2,
                y: (height - original.pixelsHigh) / 2
            )
            guard let padded = paddedBitmap(
                from: original,
                width: width,
                height: height,
                originalOffset: originalOffset
            ) else { return false }
            let record = CanvasExpansionRecord(
                id: id, original: PixelCanvasGeometry(bitmap: original),
                originalOffset: originalOffset,
                expandedWidth: width, expandedHeight: height,
                originalOpaqueBitmap: original.hasAlpha ? nil : original,
                beforeStateToken: layer.state.committedStateToken, afterStateToken: UUID()
            )
            prepared.append((layer, padded, record))
        }
        for (layer, padded, record) in prepared {
            layer.state.pixelMoveHistory.recordExpansion(record)
            layer.state.bitmap = padded
            layer.state.committedStateToken = record.afterStateToken
            refreshImageWrapper(for: layer)
        }
        recordDocumentAction(.canvasEdit(activeLayer.id, title: "Expand Canvas", symbol: "arrow.up.left.and.arrow.down.right"))
        invalidateCompositeCache()
        revision += 1
        return true
    }

    /// Copies the original at its centered offset and leaves the added canvas area transparent.
    private func paddedBitmap(
        from original: NSBitmapImageRep,
        width: Int,
        height: Int,
        originalOffset: PixelOffset
    ) -> NSBitmapImageRep? {
        guard let source = bitmapWithAlpha(original),
              let padded = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                bitsPerSample: source.bitsPerSample, samplesPerPixel: source.samplesPerPixel,
                hasAlpha: true, isPlanar: source.isPlanar, colorSpaceName: source.colorSpaceName,
                bitmapFormat: source.bitmapFormat, bytesPerRow: 0, bitsPerPixel: source.bitsPerPixel
              ), padded.numberOfPlanes <= 5 else { return nil }
        if !padded.isPlanar {
            guard let data = padded.bitmapData else { return nil }
            let (byteCount, overflow) = padded.bytesPerRow.multipliedReportingOverflow(by: padded.pixelsHigh)
            guard !overflow else { return nil }
            data.update(repeating: 0, count: byteCount)
        } else {
            var planes = [UnsafeMutablePointer<UInt8>?](repeating: nil, count: 5)
            padded.getBitmapDataPlanes(&planes)
            for plane in planes.prefix(padded.numberOfPlanes) {
                guard let plane else { return nil }
                plane.update(repeating: 0, count: padded.bytesPerPlane)
            }
        }
        guard Self.copyPixelRegion(from: source, to: padded,
                                   destinationX: originalOffset.x, y: originalOffset.y) else { return nil }
        padded.size = CGSize(width: original.size.width * CGFloat(width) / CGFloat(original.pixelsWide),
                             height: original.size.height * CGFloat(height) / CGFloat(original.pixelsHigh))
        return padded
    }

    /// Fills uncommon formats through AppKit's color conversion path.
    private func fillBitmap(_ bitmap: NSBitmapImageRep, with color: NSColor) -> Bool {
        guard bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else { return false }
        let converted = color.usingColorSpace(bitmap.colorSpace) ?? color
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                bitmap.setColor(converted, atX: x, y: y)
            }
        }
        return true
    }

    private func expansionRecord(for layer: EditableLayer, undo: Bool) -> CanvasExpansionRecord? {
        let history = layer.state.pixelMoveHistory
        guard case let .expansion(record)? = undo ? history.nextUndo : history.nextRedo else { return nil }
        return record
    }

    /// Applies a canvas history step only when every layer has reached the same expansion.
    private func restoreExpansion(_ expansion: CanvasExpansionRecord, undo: Bool) -> Bool {
        var prepared: [(EditableLayer, NSBitmapImageRep, CanvasExpansionRecord)] = []
        for layer in layers {
            guard let record = expansionRecord(for: layer, undo: undo), record.id == expansion.id else { return false }
            let restored: NSBitmapImageRep?
            if undo {
                if let opaque = record.originalOpaqueBitmap {
                    restored = Self.makeBitmapCopy(from: opaque)
                } else {
                    let bounds = PixelRectangle(x: record.originalOffset.x, y: record.originalOffset.y,
                                                width: record.original.pixelWidth,
                                                height: record.original.pixelHeight)
                    restored = makePixelRegion(from: layer.bitmap, rectangle: bounds)
                }
                restored?.size = record.original.size
            } else {
                restored = paddedBitmap(
                    from: layer.bitmap,
                    width: record.expandedWidth,
                    height: record.expandedHeight,
                    originalOffset: record.originalOffset
                )
            }
            guard let restored else { return false }
            prepared.append((layer, restored, record))
        }
        for (layer, restored, record) in prepared {
            layer.state.bitmap = restored
            if undo {
                layer.state.committedStateToken = record.beforeStateToken
                layer.state.pixelMoveHistory.didUndo()
            } else {
                layer.state.committedStateToken = record.afterStateToken
                layer.state.pixelMoveHistory.didRedo()
            }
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

    /// Commits any floating edit as a separate undo step, then crops every layer to the selected bounds.
    @discardableResult
    func crop(to selection: Selection) -> Bool {
        guard let rectangle = cropPixelRectangle(for: selection) else {
            return false
        }
        guard commitFloatingEditForActiveLayer() else {
            return false
        }

        var croppedLayers: [(EditableLayer, NSBitmapImageRep)] = []
        for layer in layers {
            guard let region = makePixelRegion(from: layer.bitmap, rectangle: rectangle),
                  let croppedBitmap = maskedRegion(region, shape: selection.shape) else {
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
                afterStateToken: afterStateToken,
                shape: selection.shape
            )
            state.bitmap = croppedBitmap
            state.committedStateToken = afterStateToken
            refreshImageWrapper(for: layer)
        }
        recordDocumentAction(.canvasEdit(activeLayer.id, title: "Crop Canvas", symbol: "crop"))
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
        let layerName = document.sourceURL?.deletingPathExtension().lastPathComponent ?? "Background"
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
        layers[0].state.pixelMoveHistory.setMemoryLimit(Int.max)
    }

    /// Lets each layer record its edit before the document timeline evicts older entries.
    private func rebalanceUndoMemoryLimits() {
        for layer in layers {
            layer.state.pixelMoveHistory.setMemoryLimit(Int.max)
        }
        trimDocumentHistoryToBudget()
    }

    /// Marks the exact currently visible image state as saved.
    func markSaved() {
        for layer in layers {
            let state = layer.state
            if let session = state.floatingPixelMove,
               session.isTransformed {
                state.savedStateToken = session.markDestinationSaved()
            } else if let paste = state.floatingPixelPaste {
                state.savedStateToken = paste.markDestinationSaved()
            } else {
                state.savedStateToken = state.committedStateToken
            }
        }
        savedLayerStackStateToken = layerStackStateToken
        revision += 1
    }

    /// Creates an independent bitmap snapshot for export without changing the editing state.
    func bitmapCopyForExport() -> NSBitmapImageRep? {
        if activeLayer.isVisible {
            if let move = floatingPixelMove, move.isTransformed {
                return compositedBitmap(forPixelMovePreview: move)
            }
            if let paste = floatingPixelPaste {
                return compositedBitmap(forPixelPastePreview: paste)
            }
        }
        return compositedBitmap()
    }

    private static func makeBitmapCopy(from sourceBitmap: NSBitmapImageRep) -> NSBitmapImageRep? {
        guard let copy = makeBitmapBufferLike(sourceBitmap),
              Self.copyPixelData(from: sourceBitmap, to: copy) else {
            return nil
        }

        return copy
    }

    /// Allocates a bitmap with the source's dimensions, layout, and color format.
    private static func makeBitmapBufferLike(_ sourceBitmap: NSBitmapImageRep) -> NSBitmapImageRep? {
        guard let bitmap = NSBitmapImageRep(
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
        ) else {
            return nil
        }

        bitmap.size = sourceBitmap.size
        return bitmap
    }

    /// Reflects common 8-bit four-byte pixel buffers with vImage and keeps a pixel-exact fallback.
    private static func flippedBitmapCopy(
        from sourceBitmap: NSBitmapImageRep,
        horizontally: Bool
    ) -> NSBitmapImageRep? {
        guard sourceBitmap.pixelsWide > 0, sourceBitmap.pixelsHigh > 0,
              let destination = makeBitmapBufferLike(sourceBitmap) else {
            return nil
        }

        if !sourceBitmap.isPlanar,
           sourceBitmap.bitsPerSample == 8,
           sourceBitmap.bitsPerPixel == 32,
           (sourceBitmap.samplesPerPixel == 4
                || (sourceBitmap.samplesPerPixel == 3 && !sourceBitmap.hasAlpha)),
           let sourceData = sourceBitmap.bitmapData,
           let destinationData = destination.bitmapData {
            var sourceBuffer = vImage_Buffer(
                data: UnsafeMutableRawPointer(sourceData),
                height: vImagePixelCount(sourceBitmap.pixelsHigh),
                width: vImagePixelCount(sourceBitmap.pixelsWide),
                rowBytes: sourceBitmap.bytesPerRow
            )
            var destinationBuffer = vImage_Buffer(
                data: UnsafeMutableRawPointer(destinationData),
                height: vImagePixelCount(destination.pixelsHigh),
                width: vImagePixelCount(destination.pixelsWide),
                rowBytes: destination.bytesPerRow
            )
            let result = horizontally
                ? vImageHorizontalReflect_ARGB8888(&sourceBuffer, &destinationBuffer, vImage_Flags(kvImageNoFlags))
                : vImageVerticalReflect_ARGB8888(&sourceBuffer, &destinationBuffer, vImage_Flags(kvImageNoFlags))
            return result == kvImageNoError ? destination : nil
        }

        guard let copy = makeBitmapCopy(from: sourceBitmap),
              flip(copy, horizontally: horizontally) else {
            return nil
        }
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
        guard !bitmap.hasAlpha else { return true }
        guard let converted = bitmapWithAlpha(bitmap) else { return false }
        bitmap = converted
        refreshImageWrapper()
        return true
    }

    /// Returns an alpha-capable bitmap without changing its owning layer.
    private func bitmapWithAlpha(_ bitmap: NSBitmapImageRep) -> NSBitmapImageRep? {
        if bitmap.hasAlpha { return bitmap }
        if let fast = makeFastRGBAColorBitmap(from: bitmap) { return fast }

        let sourceSampleCount = bitmap.samplesPerPixel
        let bitsPerSample = bitmap.bitsPerSample
        guard sourceSampleCount > 0, sourceSampleCount < Int.max else { return nil }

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
            return nil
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

        guard copied else { return nil }
        alphaBitmap.size = bitmap.size
        return alphaBitmap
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

    /// Samples the immutable snapshot once for commit, export or redo. Core Graphics
    /// interpolates premultiplied colors so transparent edges retain their hue.
    private func scaledPixels(_ source: NSBitmapImageRep, to rectangle: PixelRectangle) -> NSBitmapImageRep? {
        guard source.pixelsWide != rectangle.width || source.pixelsHigh != rectangle.height else {
            return source
        }
        guard let scaled = PixelResampler(source, to: rectangle)?.render() else { return nil }
        if source.bitmapFormat == scaled.bitmapFormat { return scaled }
        if source.bitmapFormat == [.alphaNonpremultiplied], source.samplesPerPixel == 4 {
            return makeRGBARegion(from: scaled)
        }

        // Preserve channel order and alpha representation for other source formats.
        guard let result = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: rectangle.width, pixelsHigh: rectangle.height,
            bitsPerSample: source.bitsPerSample, samplesPerPixel: source.samplesPerPixel,
            hasAlpha: true, isPlanar: source.isPlanar, colorSpaceName: source.colorSpaceName,
            bitmapFormat: source.bitmapFormat, bytesPerRow: 0, bitsPerPixel: source.bitsPerPixel
        ) else { return nil }
        for y in 0..<rectangle.height {
            for x in 0..<rectangle.width {
                guard let color = scaled.colorAt(x: x, y: y) else { return nil }
                result.setColor(color, atX: x, y: y)
            }
        }
        return result
    }

    private func makeSourceOverRegion(
        _ source: NSBitmapImageRep,
        over destination: NSBitmapImageRep,
        at rectangle: PixelRectangle
    ) -> NSBitmapImageRep? {
        // Composite straight-alpha RGBA directly. Copying premultiplied context
        // samples into this layout would darken translucent edges.
        if destination.bitsPerSample == 8, destination.samplesPerPixel == 4,
           destination.bitmapFormat == [.alphaNonpremultiplied], !destination.isPlanar,
           destination.bitsPerPixel == 32 {
            guard let result = makePixelRegion(from: destination, rectangle: rectangle),
                  Self.composite(source, over: result) else { return nil }
            return result
        }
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

    /// Prepares the destination raster for a paste, including any rotation.
    private func pasteRaster(_ session: PixelPasteSession) -> RotatedMove? {
        let destination = session.destinationRectangle
        guard let pixels = scaledPixels(session.pixelRegion, to: destination) else { return nil }
        if session.rotationRadians == 0 {
            return RotatedMove(rectangle: destination, shape: .rectangle, pixels: pixels)
        }
        return RotatedMove.render(pixels, rectangle: destination, shape: .rectangle, radians: session.rotationRadians)
    }

    /// Composites once at the destination size, retaining the transparent-layer fast path.
    private func pastePixels(
        _ raster: RotatedMove,
        visible: PixelRectangle,
        previousPixels: NSBitmapImageRep? = nil
    ) -> NSBitmapImageRep? {
        let destination = raster.rectangle
        let scaled = raster.pixels
        let pixels: NSBitmapImageRep
        if visible == destination {
            pixels = scaled
        } else {
            let sourceRect = PixelRectangle(x: visible.x - destination.x, y: visible.y - destination.y,
                                            width: visible.width, height: visible.height)
            guard let clipped = makePixelRegion(from: scaled, rectangle: sourceRect) else { return nil }
            pixels = clipped
        }
        if let previousPixels, Self.hasMatchingPackedLayout(pixels, previousPixels),
           Self.isFullyTransparent(previousPixels) {
            return pixels
        }
        return makeSourceOverRegion(pixels, over: bitmap, at: visible)
    }

    /// Clears pixels outside the ellipse in an independently owned rectangular snapshot.
    private func maskedRegion(_ region: NSBitmapImageRep?, shape: SelectionShape) -> NSBitmapImageRep? {
        guard let region else { return nil }
        guard shape != .rectangle else { return region }
        guard let alpha = bitmapWithAlpha(region) else { return nil }
        for row in 0..<alpha.pixelsHigh {
            let spans = shape.pixelSpans(row: row, width: alpha.pixelsWide, height: alpha.pixelsHigh)
            var end = 0
            var gaps: [Range<Int>] = []
            for span in spans {
                if end < span.lowerBound { gaps.append(end..<span.lowerBound) }
                end = max(end, span.upperBound)
            }
            if end < alpha.pixelsWide { gaps.append(end..<alpha.pixelsWide) }
            for outside in gaps {
                let rect = PixelRectangle(x: outside.lowerBound, y: row, width: outside.count, height: 1)
                guard clearPixelRegion(rect, in: alpha) else { return nil }
            }
        }
        return alpha
    }

    /// Clears only the pixels inside a selection's boundary.
    private func clearSelectionRegion(
        _ rectangle: PixelRectangle, shape: SelectionShape, in target: NSBitmapImageRep? = nil
    ) -> Bool {
        guard shape != .rectangle else { return clearPixelRegion(rectangle, in: target) }
        for row in 0..<rectangle.height {
            for span in shape.pixelSpans(row: row, width: rectangle.width, height: rectangle.height) {
                let strip = PixelRectangle(x: rectangle.x + span.lowerBound, y: rectangle.y + row,
                                           width: span.count, height: 1)
                guard clearPixelRegion(strip, in: target) else { return false }
            }
        }
        return true
    }

    /// Copies selected samples, including transparent pixels, without altering the ellipse's corners.
    private func copySelectionRegion(
        from source: NSBitmapImageRep, toX x: Int, y: Int, shape: SelectionShape,
        in target: NSBitmapImageRep? = nil
    ) -> Bool {
        let destination = target ?? bitmap
        guard shape != .rectangle else {
            return Self.copyPixelRegion(from: source, to: destination, destinationX: x, y: y)
        }
        guard x >= 0, y >= 0, source.pixelsWide <= destination.pixelsWide - x,
              source.pixelsHigh <= destination.pixelsHigh - y else { return false }
        let packed = !source.isPlanar && !destination.isPlanar
            && source.bitsPerPixel > 0 && source.bitsPerPixel.isMultiple(of: 8)
            && source.bitsPerPixel == destination.bitsPerPixel
            && source.bitsPerSample == destination.bitsPerSample
            && source.samplesPerPixel == destination.samplesPerPixel
            && source.colorSpaceName == destination.colorSpaceName
            && source.bitmapFormat == destination.bitmapFormat
        if packed, let input = source.bitmapData, let output = destination.bitmapData {
            let bytes = source.bitsPerPixel / 8
            for row in 0..<source.pixelsHigh {
                for span in shape.pixelSpans(row: row, width: source.pixelsWide, height: source.pixelsHigh) {
                    let from = input + row * source.bytesPerRow + span.lowerBound * bytes
                    let to = output + (y + row) * destination.bytesPerRow + (x + span.lowerBound) * bytes
                    to.update(from: from, count: span.count * bytes)
                }
            }
            return true
        }
        guard source.samplesPerPixel == destination.samplesPerPixel, source.samplesPerPixel > 0 else { return false }
        var samples = [Int](repeating: 0, count: source.samplesPerPixel)
        return samples.withUnsafeMutableBufferPointer { buffer in
            guard let pixel = buffer.baseAddress else { return false }
            for row in 0..<source.pixelsHigh {
                for span in shape.pixelSpans(row: row, width: source.pixelsWide, height: source.pixelsHigh) {
                    for column in span {
                        source.getPixel(pixel, atX: column, y: row)
                        destination.setPixel(pixel, atX: x + column, y: y + row)
                    }
                }
            }
            return true
        }
    }

    private func clearPixelRegion(_ rectangle: PixelRectangle, in target: NSBitmapImageRep? = nil) -> Bool {
        let bitmap = target ?? self.bitmap
        if let clearedPackedRows = clearPackedPixelRows(in: rectangle, bitmap: bitmap) {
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
    private func clearPackedPixelRows(in rectangle: PixelRectangle, bitmap: NSBitmapImageRep) -> Bool? {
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

    /// Returns the part of a floating rectangle that overlaps the bitmap.
    private func visibleMoveRectangle(_ rectangle: PixelRectangle) -> PixelRectangle? {
        let x = max(0, rectangle.x), y = max(0, rectangle.y)
        let right = min(bitmap.pixelsWide, rectangle.maxX), bottom = min(bitmap.pixelsHigh, rectangle.maxY)
        guard right > x, bottom > y else { return nil }
        return PixelRectangle(x: x, y: y, width: right - x, height: bottom - y)
    }

    /// Produces the destination raster only when exporting or committing a move.
    private func moveRaster(_ session: PixelMoveSession) -> RotatedMove? {
        guard let pixels = scaledPixels(session.pixelRegion, to: session.destinationRectangle) else { return nil }
        if session.rotationRadians == 0 {
            return RotatedMove(rectangle: session.destinationRectangle, shape: session.shape, pixels: pixels)
        }
        return RotatedMove.render(pixels, rectangle: session.destinationRectangle,
                                  shape: session.shape, radians: session.rotationRadians)
    }

    /// Blends the masked selection over the destination after clearing the source.
    private func applyMoveRaster(_ raster: RotatedMove, in target: NSBitmapImageRep? = nil) -> Bool {
        guard let visible = visibleMoveRectangle(raster.rectangle) else { return true }
        let local = PixelRectangle(x: visible.x - raster.rectangle.x, y: visible.y - raster.rectangle.y,
                                   width: visible.width, height: visible.height)
        let destination = target ?? bitmap
        guard let pixels = makePixelRegion(from: raster.pixels, rectangle: local),
              let composite = makeSourceOverRegion(pixels, over: destination, at: visible) else { return false }
        return Self.copyPixelRegion(from: composite, to: destination, destinationX: visible.x, y: visible.y)
    }

    /// Applies a captured move and records the destination pixels needed to undo it.
    private func commitPixelMove(
        _ session: PixelMoveSession,
        resultingStateToken: UUID? = nil
    ) -> Bool {
        guard session.isTransformed,
              bitmap.hasAlpha else {
            return false
        }

        let source = session.sourceRectangle
        guard let raster = moveRaster(session) else { return false }
        let destination = raster.rectangle
        let visible = visibleMoveRectangle(destination)
        let previousDestinationPixels = visible.flatMap { makePixelRegion(from: bitmap, rectangle: $0) }
        guard visible == nil || previousDestinationPixels != nil else { return false }
        guard clearSelectionRegion(source, shape: session.shape),
              applyMoveRaster(raster) else {
            clearDocumentHistory()
            return false
        }

        let beforeStateToken = committedStateToken
        let afterStateToken = resultingStateToken ?? UUID()
        pixelMoveHistory.record(
            session,
            previousDestinationPixels: previousDestinationPixels,
            renderedMove: session.rotationRadians == 0 ? nil : raster,
            beforeStateToken: beforeStateToken,
            afterStateToken: afterStateToken
        )
        if case .move? = pixelMoveHistory.nextUndo { recordDocumentAction(.layerEdit(activeLayer.id, title: "Move Pixels", symbol: "arrow.up.left.and.arrow.down.right")) }

        if visible != destination {
            publishSelectionClear()
        } else if session.rotationRadians != 0 {
            publishMoveSelection(for: destination, shape: raster.shape)
        }
        committedStateToken = afterStateToken
        refreshImageWrapper()
        revision += 1
        return true
    }

    /// A clipped shape cannot be reused with the smaller visible bounds without distorting it.
    private func publishMoveSelection(for rectangle: PixelRectangle, shape: SelectionShape) {
        guard visibleMoveRectangle(rectangle) == rectangle else {
            publishSelectionClear()
            return
        }
        publishSelectionRestore(for: rectangle, shape: shape)
    }

    private func publishSelectionRestore(for rectangle: PixelRectangle, shape: SelectionShape = .rectangle) {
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
            geometry: geometry,
            shape: shape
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

}

extension EditableImage {
    /// Builds a capped, layer-aware gradient preview without changing document pixels.
    func gradientPreviewImage(from start: CGPoint, to end: CGPoint, kind: GradientKind, mode: GradientMode,
                              primary: PaintColor, secondary: PaintColor, selection: Selection?, reversed: Bool,
                              maximumDimension: Int = 320) -> NSImage? {
        let factor = min(1, Double(maximumDimension) / Double(max(bitmap.pixelsWide, bitmap.pixelsHigh)))
        let width = max(1, Int((Double(bitmap.pixelsWide) * factor).rounded()))
        let height = max(1, Int((Double(bitmap.pixelsHigh) * factor).rounded()))
        let visibleLayerIndices = layers.indices.filter { layers[$0].isVisible }
        if visibleLayerIndices.count == 1, let index = visibleLayerIndices.first,
           let previewLayer = Self.scaledBitmap(layers[index].bitmap, width: width, height: height) {
            if index == activeLayerIndex,
               !applyGradientPreview(to: previewLayer, from: start, to: end, kind: kind, mode: mode,
                                     primary: primary, secondary: secondary, selection: selection,
                                     reversed: reversed, factor: factor) { return nil }
            previewLayer.size = NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
            let image = NSImage(size: previewLayer.size)
            image.addRepresentation(previewLayer)
            return image
        }
        guard let composite = Self.makeTransparentBitmap(width: width, height: height,
                                                         size: NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh),
                                                         colorSpaceName: .deviceRGB) else { return nil }
        for index in visibleLayerIndices {
            guard let scaled = Self.scaledBitmap(layers[index].bitmap, width: width, height: height) else { return nil }
            if index == activeLayerIndex,
               !applyGradientPreview(to: scaled, from: start, to: end, kind: kind, mode: mode,
                                     primary: primary, secondary: secondary, selection: selection,
                                     reversed: reversed, factor: factor) { return nil }
            guard Self.composite(scaled, over: composite, opacity: layers[index].opacity) else { return nil }
        }
        composite.size = NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        let image = NSImage(size: composite.size)
        image.addRepresentation(composite)
        return image
    }

    /// Returns a composite preview with the adjustment applied to the active visible layer only.
    func adjustmentPreviewImage(_ values: ImageAdjustmentValues, maximumDimension: Int = 320) -> NSImage? {
        guard values.isFinite else { return nil }
        return adjustmentPreviewImage(maximumDimension: maximumDimension) {
            ImageAdjustmentProcessor.adjustedBitmap(from: $0, values: values)
        }
    }

    /// Applies a temporary pixel transform to a downsampled active layer for an adjustment preview.
    func adjustmentPreviewImage(maximumDimension: Int = 320,
                                transform: (NSBitmapImageRep) -> NSBitmapImageRep?) -> NSImage? {
        guard maximumDimension > 0 else { return nil }
        let factor = min(1, Double(maximumDimension) / Double(max(bitmap.pixelsWide, bitmap.pixelsHigh)))
        let width = max(1, Int((Double(bitmap.pixelsWide) * factor).rounded()))
        let height = max(1, Int((Double(bitmap.pixelsHigh) * factor).rounded()))
        guard let scaledActiveLayer = Self.scaledBitmap(bitmap, width: width, height: height),
              let adjusted = transform(scaledActiveLayer) else { return nil }
        return adjustmentPreviewImage(activeLayerBitmap: adjusted, maximumDimension: maximumDimension)
    }

    /// Composites a temporary active-layer bitmap into a downsampled full-document preview.
    func adjustmentPreviewImage(activeLayerBitmap previewLayer: NSBitmapImageRep,
                                maximumDimension: Int = 320) -> NSImage? {
        guard maximumDimension > 0, previewLayer.pixelsWide > 0, previewLayer.pixelsHigh > 0 else { return nil }
        let factor = min(1, Double(maximumDimension) / Double(max(bitmap.pixelsWide, bitmap.pixelsHigh)))
        let width = max(1, Int((Double(bitmap.pixelsWide) * factor).rounded()))
        let height = max(1, Int((Double(bitmap.pixelsHigh) * factor).rounded()))
        guard let composite = Self.makeTransparentBitmap(
            width: width,
            height: height,
            size: NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh),
            colorSpaceName: .deviceRGB
        ) else { return nil }

        for (index, layer) in layers.enumerated() where layer.isVisible {
            let source = index == activeLayerIndex ? previewLayer : layer.bitmap
            guard let scaled = Self.scaledBitmap(source, width: width, height: height),
                  Self.composite(scaled, over: composite, opacity: layer.opacity) else { return nil }
        }
        composite.size = NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        let image = NSImage(size: composite.size)
        image.addRepresentation(composite)
        return image
    }

    /// Applies adjustments to the active layer and records one undoable pixel edit.
    @discardableResult
    func applyAdjustments(_ values: ImageAdjustmentValues, title: String) -> Bool {
        finishPendingLine()
        guard !values.isIdentity, floatingPixelMove == nil, floatingPixelPaste == nil,
              values.isFinite,
              let previous = Self.makeBitmapCopy(from: bitmap),
              let adjusted = ImageAdjustmentProcessor.adjustedBitmap(from: bitmap, values: values),
              copyPixelRegion(from: adjusted, toX: 0, y: 0) else { return false }
        let rectangle = PixelRectangle(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        let before = committedStateToken
        let after = UUID()
        pixelMoveHistory.recordPaste(rectangle: rectangle, pastedPixels: adjusted, previousDestinationPixels: previous,
                                     beforeStateToken: before, afterStateToken: after,
                                     compressionThresholdInBytes: undoMemoryLimitInBytes)
        recordDocumentAction(.layerEdit(activeLayer.id, title: title, symbol: "slider.horizontal.3"))
        committedStateToken = after
        refreshImageWrapper()
        revision += 1
        return true
    }

    @discardableResult
    func applyRasterAdjustment(_ bitmap: NSBitmapImageRep, title: String) -> Bool {
        finishPendingLine()
        guard floatingPixelMove == nil, floatingPixelPaste == nil else { return false }
        guard bitmap.pixelsWide == self.bitmap.pixelsWide, bitmap.pixelsHigh == self.bitmap.pixelsHigh,
              let previous = Self.makeBitmapCopy(from: self.bitmap),
              copyPixelRegion(from: bitmap, toX: 0, y: 0) else { return false }
        let rectangle = PixelRectangle(x: 0, y: 0, width: self.bitmap.pixelsWide, height: self.bitmap.pixelsHigh)
        let before = committedStateToken, after = UUID()
        pixelMoveHistory.recordPaste(rectangle: rectangle, pastedPixels: bitmap, previousDestinationPixels: previous,
                                     beforeStateToken: before, afterStateToken: after,
                                     compressionThresholdInBytes: undoMemoryLimitInBytes)
        recordDocumentAction(.layerEdit(activeLayer.id, title: title, symbol: "slider.horizontal.3"))
        committedStateToken = after
        refreshImageWrapper()
        revision += 1
        return true
    }

    @discardableResult
    func applyAutoLevel() -> Bool {
        guard let output = Self.makeBitmapCopy(from: bitmap) else { return false }
        var minimum = [Double](repeating: 1, count: 3), maximum = [Double](repeating: 0, count: 3)
        var found = false
        for y in 0..<bitmap.pixelsHigh { for x in 0..<bitmap.pixelsWide {
            guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.alphaComponent > 0 else { continue }
            found = true
            for (i,v) in [Double(c.redComponent),Double(c.greenComponent),Double(c.blueComponent)].enumerated() {
                minimum[i] = min(minimum[i],v); maximum[i] = max(maximum[i],v)
            }
        }}
        guard found else { return false }
        guard maximum.indices.contains(where: { maximum[$0] > minimum[$0] }) else { return false }
        for y in 0..<bitmap.pixelsHigh { for x in 0..<bitmap.pixelsWide {
            guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.alphaComponent > 0 else { continue }
            let input = [Double(c.redComponent),Double(c.greenComponent),Double(c.blueComponent)]
            let mapped = input.indices.map { maximum[$0] > minimum[$0] ? (input[$0]-minimum[$0])/(maximum[$0]-minimum[$0]) : input[$0] }
            output.setColor(NSColor(deviceRed:mapped[0],green:mapped[1],blue:mapped[2],alpha:c.alphaComponent),atX:x,y:y)
        }}
        return applyRasterAdjustment(output, title: "Auto Level")
    }

    private func applyGradientPreview(to scaled: NSBitmapImageRep, from start: CGPoint, to end: CGPoint,
                                      kind: GradientKind, mode: GradientMode, primary: PaintColor,
                                      secondary: PaintColor, selection: Selection?, reversed: Bool,
                                      factor: Double) -> Bool {
        guard scaled.samplesPerPixel == 4, scaled.bitsPerSample == 8, !scaled.isPlanar,
              scaled.bitmapFormat == [.alphaNonpremultiplied], let bytes = scaled.bitmapData else { return false }
        RasterGradient.draw(from: CGPoint(x: start.x * factor, y: start.y * factor),
                            to: CGPoint(x: end.x * factor, y: end.y * factor), kind: kind, mode: mode,
                            primary: primary, secondary: secondary, width: scaled.pixelsWide,
                            height: scaled.pixelsHigh, bytes: bytes, bytesPerRow: scaled.bytesPerRow,
                            selection: selection, selectionCoordinateScale: 1 / factor, reversed: reversed)
        return true
    }

    /// Applies a gradient to the active layer and records it as one undoable edit.
    @discardableResult
    func applyGradient(from start: CGPoint, to end: CGPoint, kind: GradientKind, mode: GradientMode,
                       primary: PaintColor, secondary: PaintColor, selection: Selection?, reversed: Bool) -> Bool {
        guard start.x.isFinite, start.y.isFinite, end.x.isFinite, end.y.isFinite,
              hypot(end.x - start.x, end.y - start.y) > 0, ensureAlphaChannel() else { return false }
        let rect = PixelRectangle(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        guard let previous = makePixelRegion(from: bitmap, rectangle: rect),
              let output = makePixelRegion(from: bitmap, rectangle: rect) else { return false }
        var changed = false
        if output.bitsPerSample == 8, output.samplesPerPixel == 4, output.bitsPerPixel == 32,
           !output.isPlanar, output.hasAlpha,
           (output.colorSpaceName == .deviceRGB || output.colorSpaceName == .calibratedRGB),
           output.bitmapFormat == [.alphaNonpremultiplied], let outputBytes = output.bitmapData {
            RasterGradient.draw(from: start, to: end, kind: kind, mode: mode, primary: primary, secondary: secondary,
                                width: rect.width, height: rect.height, bytes: outputBytes,
                                bytesPerRow: output.bytesPerRow, selection: selection, reversed: reversed)
            changed = true
        } else {
            // Keep color-managed fallback support for uncommon source encodings.
            var rgba = [UInt8](repeating: 0, count: rect.width * rect.height * 4)
            for y in 0..<rect.height {
                for x in 0..<rect.width {
                    guard let color = previous.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                    let i = (y * rect.width + x) * 4
                    rgba[i] = UInt8((color.redComponent * 255).rounded())
                    rgba[i + 1] = UInt8((color.greenComponent * 255).rounded())
                    rgba[i + 2] = UInt8((color.blueComponent * 255).rounded())
                    rgba[i + 3] = UInt8((color.alphaComponent * 255).rounded())
                }
            }
            RasterGradient.draw(from: start, to: end, kind: kind, mode: mode, primary: primary, secondary: secondary,
                                width: rect.width, height: rect.height, rgba: &rgba, selection: selection, reversed: reversed)
            for y in 0..<rect.height {
                for x in 0..<rect.width {
                    if let selection, !selection.contains(imagePoint: CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) { continue }
                    let i = (y * rect.width + x) * 4
                    let color = NSColor(deviceRed: Double(rgba[i]) / 255, green: Double(rgba[i + 1]) / 255,
                                        blue: Double(rgba[i + 2]) / 255, alpha: Double(rgba[i + 3]) / 255)
                    output.setColor(color, atX: x, y: y)
                    changed = true
                }
            }
        }
        guard changed, copyPixelRegion(from: output, toX: 0, y: 0) else { return false }
        let before = committedStateToken, after = UUID()
        pixelMoveHistory.recordPaste(rectangle: rect, pastedPixels: output, previousDestinationPixels: previous,
                                     beforeStateToken: before, afterStateToken: after,
                                     compressionThresholdInBytes: undoMemoryLimitInBytes)
        if case .paste? = pixelMoveHistory.nextUndo { recordDocumentAction(.layerEdit(activeLayer.id, title: "Gradient", symbol: "paintpalette")) }
        committedStateToken = after
        refreshImageWrapper()
        revision += 1
        return true
    }
}

extension EditableImage {
    /// Erases the active layer with one undoable stroke.
    @discardableResult
    func erase(points: [CGPoint], settings: BrushSettings, selection: Selection?) -> Bool {
        guard floatingPixelMove == nil, floatingPixelPaste == nil, !points.isEmpty,
              settings.size.isFinite, settings.size > 0,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return false }
        let radius = min(settings.size / 2, Double(max(bitmap.pixelsWide, bitmap.pixelsHigh)) * 2)
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return false }
        let left = Int(max(0, min(Double(bitmap.pixelsWide), floor(minX - radius))))
        let top = Int(max(0, min(Double(bitmap.pixelsHigh), floor(minY - radius))))
        let right = Int(max(0, min(Double(bitmap.pixelsWide), ceil(maxX + radius))))
        let bottom = Int(max(0, min(Double(bitmap.pixelsHigh), ceil(maxY + radius))))
        guard right > left, bottom > top, ensureAlphaChannel() else { return false }
        let rect = PixelRectangle(x: left, y: top, width: right - left, height: bottom - top)
        guard let previous = makePixelRegion(from: bitmap, rectangle: rect),
              let output = makePixelRegion(from: bitmap, rectangle: rect) else { return false }
        var mask = [UInt8](repeating: 0, count: rect.width * rect.height * 4)
        let localPoints = points.map { CGPoint(x: $0.x - Double(left), y: $0.y - Double(top)) }
        let localSelection = selection.map { Selection(x: $0.x - Double(left), y: $0.y - Double(top), geometry: $0.geometry, shape: $0.shape) }
        RasterBrush.stroke(points: localPoints, settings: settings, color: PaintColor(red: 1, green: 1, blue: 1),
                           width: rect.width, height: rect.height, rgba: &mask, selection: localSelection)
        var changed = false
        var samples = [Int](repeating: 0, count: output.samplesPerPixel)
        guard output.hasAlpha, !samples.isEmpty else { return false }
        let alphaIndex = output.bitmapFormat.contains(.alphaFirst) ? 0 : samples.count - 1
        for y in 0..<rect.height {
            for x in 0..<rect.width {
                let coverage = Double(mask[(y * rect.width + x) * 4 + 3]) / 255
                guard coverage > 0 else { continue }
                samples.withUnsafeMutableBufferPointer { buffer in
                    guard let pointer = buffer.baseAddress else { return }
                    previous.getPixel(pointer, atX: x, y: y)
                    guard pointer[alphaIndex] > 0 else { return }
                    let remaining = 1 - coverage
                    if !output.bitmapFormat.contains(.alphaNonpremultiplied) {
                        for channel in 0..<buffer.count where channel != alphaIndex {
                            pointer[channel] = Int((Double(pointer[channel]) * remaining).rounded())
                        }
                    }
                    pointer[alphaIndex] = Int((Double(pointer[alphaIndex]) * remaining).rounded())
                    output.setPixel(pointer, atX: x, y: y)
                    changed = true
                }
            }
        }
        guard changed, copyPixelRegion(from: output, toX: left, y: top) else { return false }
        let before = committedStateToken, after = UUID()
        pixelMoveHistory.recordPaste(rectangle: rect, pastedPixels: output, previousDestinationPixels: previous,
                                     beforeStateToken: before, afterStateToken: after)
        if case .paste? = pixelMoveHistory.nextUndo { recordDocumentAction(.layerEdit(activeLayer.id, title: "Erase", symbol: "eraser")) }
        committedStateToken = after
        refreshImageWrapper()
        revision += 1
        return true
    }

    /// Returns the composite below the active layer for an eraser preview.
    func imageBelowEraserPreview(id: UUID) -> NSImage? {
        previewBackground(for: id, throughLayerIndex: activeLayerIndex - 1)
    }

    /// Applies one brush stroke to the active layer and records its bounded pixel history.
    @discardableResult
    func paint(points: [CGPoint], settings: BrushSettings, color: PaintColor, selection: Selection?, pencil: Bool = false,
               line: LineSettings? = nil, shape: ShapeSettings? = nil, secondary: PaintColor = PaintColor(red: 1, green: 1, blue: 1)) -> Bool {
        if color.alpha == 0, line == nil, shape == nil, !pencil {
            return erase(points: points, settings: settings, selection: selection)
        }
        guard floatingPixelMove == nil, floatingPixelPaste == nil, !points.isEmpty,
              settings.size.isFinite, settings.size > 0,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return false }
        let radius = min(shape?.width ?? line.map { $0.width * 5 } ?? (settings.size / 2), Double(max(bitmap.pixelsWide, bitmap.pixelsHigh)) * 2)
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return false }
        let curveBounds = line == nil ? nil : RasterLine.bounds(points: points)
        let left = Int(max(0, min(Double(bitmap.pixelsWide), floor(min(minX, curveBounds?.minX ?? minX) - radius))))
        let top = Int(max(0, min(Double(bitmap.pixelsHigh), floor(min(minY, curveBounds?.minY ?? minY) - radius))))
        let right = Int(max(0, min(Double(bitmap.pixelsWide), ceil(max(maxX, curveBounds?.maxX ?? maxX) + radius))))
        let bottom = Int(max(0, min(Double(bitmap.pixelsHigh), ceil(max(maxY, curveBounds?.maxY ?? maxY) + radius))))
        guard right > left, bottom > top, ensureAlphaChannel() else { return false }
        let rect = PixelRectangle(x: left, y: top, width: right - left, height: bottom - top)
        guard let previous = makePixelRegion(from: bitmap, rectangle: rect),
              let output = makePixelRegion(from: bitmap, rectangle: rect) else { return false }
        var bytes = [UInt8](repeating: 0, count: rect.width * rect.height * 4)
        let localPoints = points.map { CGPoint(x: $0.x - Double(left), y: $0.y - Double(top)) }
        var localSelection = selection
        if let s = selection {
            localSelection = Selection(x: s.x - Double(left), y: s.y - Double(top), geometry: s.geometry, shape: s.shape)
        }
        if let shape, localPoints.count >= 2 {
            RasterShape.stroke(from: localPoints[0], to: localPoints[1], settings: shape, primary: color, secondary: secondary, width: rect.width, height: rect.height, rgba: &bytes, selection: localSelection)
        } else if let line, localPoints.count >= 2 {
            RasterLine.stroke(points: localPoints, settings: line, color: color, width: rect.width,
                height: rect.height, rgba: &bytes, selection: localSelection)
        } else if pencil {
            RasterPencil.stroke(points: localPoints, color: color, width: rect.width,
                                height: rect.height, rgba: &bytes, selection: localSelection)
        } else {
            RasterBrush.stroke(points: localPoints, settings: settings, color: color, width: rect.width,
                               height: rect.height, rgba: &bytes, selection: localSelection)
        }
        var changed = false
        // Keep the original sample format and leave uncovered pixels byte-for-byte intact.
        for y in 0..<rect.height {
            for x in 0..<rect.width {
                let i = (y * rect.width + x) * 4
                let alpha = Double(bytes[i + 3]) / 255
                guard alpha > 0 else { continue }
                guard let old = previous.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                let oldAlpha = Double(old.alphaComponent)
                let resultAlpha = alpha + oldAlpha * (1 - alpha)
                guard resultAlpha > 0 else { continue }
                let remaining = oldAlpha * (1 - alpha)
                let result = NSColor(deviceRed: (Double(bytes[i]) / 255 * alpha + Double(old.redComponent) * remaining) / resultAlpha,
                                     green: (Double(bytes[i+1]) / 255 * alpha + Double(old.greenComponent) * remaining) / resultAlpha,
                                     blue: (Double(bytes[i+2]) / 255 * alpha + Double(old.blueComponent) * remaining) / resultAlpha,
                                     alpha: resultAlpha)
                output.setColor(result, atX: x, y: y)
                changed = true
            }
        }
        guard changed else { return false }
        guard copyPixelRegion(from: output, toX: left, y: top) else { return false }
        let before = committedStateToken, after = UUID()
        pixelMoveHistory.recordPaste(rectangle: rect, pastedPixels: output, previousDestinationPixels: previous,
                                     beforeStateToken: before, afterStateToken: after,
                                     compressionThresholdInBytes: undoMemoryLimitInBytes)
        if case .paste? = pixelMoveHistory.nextUndo {
            let title = shape != nil ? "Shape" : line != nil ? "Line" : pencil ? "Pencil" : "Paintbrush"
            let symbol = shape != nil ? "square.on.circle" : line != nil ? "line.diagonal" : pencil ? "pencil" : "paintbrush"
            recordDocumentAction(.layerEdit(activeLayer.id, title: title, symbol: symbol))
        }
        committedStateToken = after
        refreshImageWrapper()
        revision += 1
        return true
    }

    /// Rasterizes and applies one multiline text object to the active layer.
    /// Text coordinates and font size use top-left-origin image pixels.
    @discardableResult
    func applyText(_ text: String, fontName: String, fontSize: Double, origin: CGPoint,
                   color: PaintColor, selection: Selection?, bold: Bool = false,
                   italic: Bool = false, underline: Bool = false) -> Bool {
        guard !text.isEmpty, fontSize.isFinite, fontSize > 0,
              origin.x.isFinite, origin.y.isFinite,
              floatingPixelMove == nil, floatingPixelPaste == nil else { return false }
        let measured = RasterText.size(text: text, fontName: fontName, fontSize: fontSize, bold: bold, italic: italic)
        let left = Int(max(0, min(Double(bitmap.pixelsWide), floor(origin.x))))
        let top = Int(max(0, min(Double(bitmap.pixelsHigh), floor(origin.y))))
        let right = Int(max(0, min(Double(bitmap.pixelsWide), ceil(origin.x + measured.width))))
        let bottom = Int(max(0, min(Double(bitmap.pixelsHigh), ceil(origin.y + measured.height))))
        guard right > left, bottom > top, ensureAlphaChannel() else { return false }
        let rect = PixelRectangle(x: left, y: top, width: right - left, height: bottom - top)
        guard let previous = makePixelRegion(from: bitmap, rectangle: rect),
              let output = makePixelRegion(from: bitmap, rectangle: rect) else { return false }
        var rgba = [UInt8](repeating: 0, count: rect.width * rect.height * 4)
        let localSelection = selection.map {
            Selection(x: $0.x - Double(left), y: $0.y - Double(top), geometry: $0.geometry, shape: $0.shape)
        }
        RasterText.draw(text: text, fontName: fontName, fontSize: fontSize,
                        origin: CGPoint(x: origin.x - Double(left), y: origin.y - Double(top)),
                        color: color, width: rect.width, height: rect.height,
                        rgba: &rgba, selection: localSelection, bold: bold, italic: italic, underline: underline)

        var changed = false
        for y in 0..<rect.height {
            for x in 0..<rect.width {
                let index = (y * rect.width + x) * 4
                let sourceAlpha = Double(rgba[index + 3]) / 255
                guard sourceAlpha > 0 else { continue }
                guard let old = previous.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                let oldAlpha = Double(old.alphaComponent)
                let resultAlpha = sourceAlpha + oldAlpha * (1 - sourceAlpha)
                guard resultAlpha > 0 else { continue }
                let remaining = oldAlpha * (1 - sourceAlpha)
                let sourceRed = min(1, Double(rgba[index]) / 255 / sourceAlpha)
                let sourceGreen = min(1, Double(rgba[index + 1]) / 255 / sourceAlpha)
                let sourceBlue = min(1, Double(rgba[index + 2]) / 255 / sourceAlpha)
                output.setColor(
                    NSColor(deviceRed: (sourceRed * sourceAlpha + Double(old.redComponent) * remaining) / resultAlpha,
                            green: (sourceGreen * sourceAlpha + Double(old.greenComponent) * remaining) / resultAlpha,
                            blue: (sourceBlue * sourceAlpha + Double(old.blueComponent) * remaining) / resultAlpha,
                            alpha: resultAlpha),
                    atX: x, y: y
                )
                changed = true
            }
        }
        guard changed, copyPixelRegion(from: output, toX: left, y: top) else { return false }
        let before = committedStateToken
        let after = UUID()
        pixelMoveHistory.recordPaste(rectangle: rect, pastedPixels: output, previousDestinationPixels: previous,
                                     beforeStateToken: before, afterStateToken: after,
                                     compressionThresholdInBytes: undoMemoryLimitInBytes)
        if case .paste? = pixelMoveHistory.nextUndo { recordDocumentAction(.layerEdit(activeLayer.id, title: "Text", symbol: "textformat")) }
        committedStateToken = after
        refreshImageWrapper()
        revision += 1
        return true
    }
}

extension EditableImage {
    /// Replaces the four-connected region of the active layer with a color.
    /// Coordinates are top-left image pixels. A selection clips the replacement.
    @discardableResult
    func fill(at point: CGPoint, color: PaintColor, tolerance: UInt8 = 20, selection: Selection? = nil) -> Bool {
        guard floatingPixelMove == nil, floatingPixelPaste == nil,
              point.x.isFinite, point.y.isFinite, point.x >= 0, point.y >= 0,
              point.x < CGFloat(bitmap.pixelsWide), point.y < CGFloat(bitmap.pixelsHigh) else { return false }
        let x = Int(floor(point.x)), y = Int(floor(point.y))
        if let selection, !selection.contains(imagePoint: CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) { return false }
        guard let region = FillBucketRegion.select(bitmap: bitmap, x: x, y: y, tolerance: tolerance)
                ?? MagicWandSelection.select(bitmap: bitmap, x: x, y: y, tolerance: tolerance),
              ensureAlphaChannel() else { return false }
        let rect = PixelRectangle(x: Int(region.x), y: Int(region.y),
                                  width: Int(region.geometry.width), height: Int(region.geometry.height))
        guard let previous = makePixelRegion(from: bitmap, rectangle: rect),
              let output = makePixelRegion(from: bitmap, rectangle: rect),
              let sample = makePixelRegion(from: bitmap, rectangle: PixelRectangle(x: x, y: y, width: 1, height: 1)),
              sample.samplesPerPixel > 0 else { return false }
        guard sample.samplesPerPixel == 4, sample.bitsPerSample == 8,
              sample.colorSpaceName == .deviceRGB || sample.colorSpaceName == .calibratedRGB else { return false }
        func byte(_ value: Double) -> Int { Int((value * 255).rounded()) }
        let alpha = color.alpha
        let multiplier = sample.bitmapFormat.contains(.alphaNonpremultiplied) ? 1 : alpha
        let rgb = [byte(color.red * multiplier), byte(color.green * multiplier), byte(color.blue * multiplier)]
        var replacement = sample.bitmapFormat.contains(.alphaFirst) ? [byte(alpha)] + rgb : rgb + [byte(alpha)]
        let width = rect.width, height = rect.height
        var changed = false
        // Bitmap regions retain the source layout. Write packed samples directly to
        // avoid crossing the AppKit boundary for every pixel in a large fill.
        if !output.isPlanar, output.bitsPerPixel == 32, let data = output.bitmapData {
            let bytes = replacement.map { UInt8($0) }
            let word = bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            let repeated = Array(repeating: word, count: width)
            let integralSelection = selection.map {
                $0.x.rounded() == $0.x && $0.y.rounded() == $0.y &&
                $0.geometry.width.rounded() == $0.geometry.width &&
                $0.geometry.height.rounded() == $0.geometry.height
            } ?? false
            for row in 0..<height {
                let imageY = rect.y + row
                let spans = region.shape.pixelSpans(row: row, width: width, height: height)
                var allowed: [Range<Int>]? = nil
                if let selection, integralSelection {
                    let localY = imageY - Int(selection.y)
                    let selectionWidth = Int(selection.geometry.width)
                    let selectionHeight = Int(selection.geometry.height)
                    allowed = selection.shape.pixelSpans(row: localY, width: selectionWidth, height: selectionHeight).map {
                        ($0.lowerBound + Int(selection.x) - rect.x)..<($0.upperBound + Int(selection.x) - rect.x)
                    }
                }
                let rowData = data.advanced(by: row * output.bytesPerRow)
                for span in spans {
                    let writable: [Range<Int>]
                    if let allowed {
                        writable = allowed.compactMap {
                            let left = max(span.lowerBound, $0.lowerBound)
                            let right = min(span.upperBound, $0.upperBound)
                            return left < right ? left..<right : nil
                        }
                    } else {
                        writable = [span]
                    }
                    for range in writable {
                        if selection == nil || integralSelection {
                            repeated.withUnsafeBytes { reference in
                                guard let expected = reference.baseAddress else { return }
                                let destination = rowData.advanced(by: range.lowerBound * 4)
                                let length = range.count * 4
                                if memcmp(destination, expected, length) != 0 {
                                    memcpy(destination, expected, length)
                                    changed = true
                                }
                            }
                            continue
                        }
                        for column in range {
                            if let selection, !integralSelection, !selection.contains(imagePoint: CGPoint(
                                x: Double(rect.x + column) + 0.5, y: Double(imageY) + 0.5)) { continue }
                            let pixel = rowData.advanced(by: column * 4)
                            if pixel[0] == bytes[0] && pixel[1] == bytes[1] &&
                                pixel[2] == bytes[2] && pixel[3] == bytes[3] { continue }
                            pixel[0] = bytes[0]
                            pixel[1] = bytes[1]
                            pixel[2] = bytes[2]
                            pixel[3] = bytes[3]
                            changed = true
                        }
                    }
                }
            }
        } else {
            var old = replacement
            for row in 0..<height {
                for span in region.shape.pixelSpans(row: row, width: width, height: height) {
                    for column in span {
                        if let selection, !selection.contains(imagePoint: CGPoint(
                            x: Double(rect.x + column) + 0.5, y: Double(rect.y + row) + 0.5)) { continue }
                        old.withUnsafeMutableBufferPointer { buffer in
                            guard let p = buffer.baseAddress else { return }
                            output.getPixel(p, atX: column, y: row)
                            guard !buffer.elementsEqual(replacement) else { return }
                            replacement.withUnsafeMutableBufferPointer { value in
                                if let p = value.baseAddress { output.setPixel(p, atX: column, y: row) }
                            }
                            changed = true
                        }
                    }
                }
            }
        }
        guard changed, copyPixelRegion(from: output, toX: rect.x, y: rect.y) else { return false }
        let before = committedStateToken, after = UUID()
        pixelMoveHistory.recordPaste(rectangle: rect, pastedPixels: output, previousDestinationPixels: previous,
                                     beforeStateToken: before, afterStateToken: after,
                                     compressionThresholdInBytes: undoMemoryLimitInBytes)
        if case .paste? = pixelMoveHistory.nextUndo { recordDocumentAction(.layerEdit(activeLayer.id, title: "Fill", symbol: "drop.fill")) }
        committedStateToken = after
        refreshImageWrapper()
        revision += 1
        return true
    }
}
