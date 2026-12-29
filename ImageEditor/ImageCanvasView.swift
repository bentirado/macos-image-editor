import AppKit
import os.signpost

private let canvasPerformanceLog = OSLog(subsystem: "ImageEditor", category: "Canvas")

/// Reuses one small tiled image to show transparency without drawing each checker cell per frame.
private enum TransparencyCheckerboard {
    static let color = NSColor(patternImage: makePattern())

    private static func makePattern() -> NSImage {
        let tileSize: CGFloat = 16
        let cellSize = tileSize / 2
        let image = NSImage(size: NSSize(width: tileSize, height: tileSize))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: image.size).fill()
        NSColor(calibratedWhite: 0.9, alpha: 1).setFill()
        NSRect(x: cellSize, y: 0, width: cellSize, height: cellSize).fill()
        NSRect(x: 0, y: cellSize, width: cellSize, height: cellSize).fill()
        image.unlockFocus()
        return image
    }
}

/// Multiline text editor embedded at its canvas insertion point.
private final class CanvasTextEditor: NSTextView {
    var onCancel: (() -> Void)?
    private var editableTextBounds = CGRect(x: 0, y: 0, width: 100, height: 36)
    private var caretTimer: Timer?
    private var caretIsVisible = true

    override var isFlipped: Bool { true }

    override func becomeFirstResponder() -> Bool {
        let becameFirstResponder = super.becomeFirstResponder()
        if becameFirstResponder {
            caretIsVisible = true
            caretTimer?.invalidate()
            caretTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.caretIsVisible.toggle()
                self.needsDisplay = true
            }
            needsDisplay = true
        }
        return becameFirstResponder
    }

    override func resignFirstResponder() -> Bool {
        caretTimer?.invalidate()
        caretTimer = nil
        caretIsVisible = false
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard caretIsVisible, window?.firstResponder === self else { return }
        let screenRect = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
        guard screenRect.width >= 0, screenRect.height > 0,
              screenRect.origin.x.isFinite, screenRect.origin.y.isFinite,
              let window else { return }
        let windowRect = window.convertFromScreen(screenRect)
        let caretRect = convert(windowRect, from: nil)
        NSColor.white.setFill()
        caretRect.insetBy(dx: -1, dy: 0).fill()
        insertionPointColor.setFill()
        NSRect(x: caretRect.minX, y: caretRect.minY, width: max(1.5, caretRect.width), height: caretRect.height).fill()
    }

    func updateEditableTextBounds(_ size: CGSize) {
        editableTextBounds = CGRect(x: 0, y: 0, width: max(80, size.width + 12), height: max(36, size.height + 8))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        guard editableTextBounds.contains(localPoint) else { return nil }
        return super.hitTest(point)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
            return
        }
        super.keyDown(with: event)
    }
}

/// Persistent edge thumb with a scroll-bar accessibility role and direct pointer dragging.
private final class CanvasPanScroller: NSView {
    let isVertical: Bool
    var onPositionChange: ((Double) -> Void)?

    private(set) var position = 0.5
    private var thumbProportion = 0.5
    private var dragOffset: CGFloat?
    private let thumbThickness: CGFloat = 6
    private let minimumThumbLength: CGFloat = 24

    init(isVertical: Bool, identifier: String) {
        self.isVertical = isVertical
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityEnabled(true)
        setAccessibilityRole(.scrollBar)
        setAccessibilityLabel(isVertical ? "Vertical canvas position" : "Horizontal canvas position")
        setAccessibilityIdentifier(identifier)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var isFlipped: Bool { false }

    override func accessibilityValue() -> Any? {
        NSNumber(value: position)
    }

    func configure(position: Double, thumbProportion: CGFloat) {
        let updatedPosition = min(1, max(0, position))
        let valueChanged = self.position != updatedPosition
        self.position = updatedPosition
        self.thumbProportion = min(1, max(0.12, thumbProportion))
        needsDisplay = true
        if valueChanged {
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let thumb = thumbRect
        guard !thumb.isEmpty else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        NSColor(calibratedWhite: isDark ? 0.42 : 0.24, alpha: 1).setFill()
        NSBezierPath(roundedRect: thumb, xRadius: thumbThickness / 2, yRadius: thumbThickness / 2).fill()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let thumb = thumbRect
        let pointerPosition = axisPosition(for: point)
        let thumbStart = axisStart(of: thumb)
        dragOffset = thumb.contains(point) ? pointerPosition - thumbStart : thumbLength / 2
        updatePosition(for: point)
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragOffset != nil else { return }
        updatePosition(for: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        if dragOffset != nil {
            updatePosition(for: convert(event.locationInWindow, from: nil))
        }
        dragOffset = nil
    }

    private var axisLength: CGFloat {
        isVertical ? bounds.height : bounds.width
    }

    private var thumbLength: CGFloat {
        min(axisLength, max(minimumThumbLength, axisLength * thumbProportion))
    }

    private var thumbRect: NSRect {
        let travel = max(0, axisLength - thumbLength)
        let start = CGFloat(position) * travel
        return isVertical
            ? NSRect(x: bounds.midX - thumbThickness / 2, y: bounds.maxY - start - thumbLength,
                     width: thumbThickness, height: thumbLength)
            : NSRect(x: start, y: bounds.midY - thumbThickness / 2,
                     width: thumbLength, height: thumbThickness)
    }

    private func axisPosition(for point: CGPoint) -> CGFloat {
        isVertical ? bounds.maxY - point.y : point.x
    }

    private func axisStart(of rect: NSRect) -> CGFloat {
        isVertical ? bounds.maxY - rect.maxY : rect.minX
    }

    private func updatePosition(for point: CGPoint) {
        guard axisLength > thumbLength else { return }
        let proposedStart = axisPosition(for: point) - (dragOffset ?? thumbLength / 2)
        let updatedPosition = min(1, max(0, Double(proposedStart / (axisLength - thumbLength))))
        guard position != updatedPosition else { return }
        position = updatedPosition
        needsDisplay = true
        NSAccessibility.post(element: self, notification: .valueChanged)
        onPositionChange?(updatedPosition)
    }
}

/// Draws the editable image and routes pointer input to selection or floating pixel transforms.
final class ImageCanvasView: NSView, NSTextViewDelegate {
    private lazy var horizontalPanScroller: CanvasPanScroller = makePanScroller(vertical: false, identifier: "horizontal-pan-scroller")
    private lazy var verticalPanScroller: CanvasPanScroller = makePanScroller(vertical: true, identifier: "vertical-pan-scroller")
    
    var image: NSImage? {
        didSet {
            needsDisplay = true
        }
    }

    var imagePixelSize: CGSize? {
        didSet {
            updateViewportDimensions()
            needsDisplay = true
        }
    }

    var viewport: CanvasViewport? {
        didSet {
            updateViewportDimensions()
            updatePanScrollers()
            needsDisplay = true
        }
    }

    var editableImage: EditableImage? {
        didSet {
            if oldValue !== editableImage {
                oldValue?.commitPendingLine = nil
                oldValue?.commitPendingShape = nil
                oldValue?.commitPendingText = nil
                oldValue?.hasPendingText = false
                textEditor?.removeFromSuperview()
                textEditor = nil
                textOrigin = nil
                textSelection = nil
                shapeStart = nil
                shapeEnd = nil
                shapeColor = nil
                linePoints = []
                lineDrag = nil
                lineColor = nil
                brushPreview = nil
                editableImage?.commitPendingShape = { [weak self] in self?.finishShape(commit: true) }
                editableImage?.commitPendingLine = { [weak self] in self?.finishLine(commit: true) }
                editableImage?.commitPendingText = { [weak self] in self?.finishText(commit: true) }
                clearSelection()
                dragOperation = nil
                creationPreview = nil
                lassoPoints.removeAll(keepingCapacity: true)
                lastAppliedSelectionRestoreVersion = editableImage?.selectionRestoreVersion ?? 0
            }
            needsDisplay = true
        }
    }
    var brushSettings = BrushSettings(size: 12, opacity: 1, hardness: 1)
    var shapeSettings = ShapeSettings() {
        didSet {
            if oldValue != shapeSettings, shapeStart != nil {
                activeShapeSettings = shapeSettings
                updateShapePreview()
            }
        }
    }
    private var shapeReady = false
    private var shapeHandle: ShapeResizeHandle?
    private var shapeResizeBounds: CGRect?
    private var shapeStart: CGPoint?
    private var shapeEnd: CGPoint?
    private var shapeColor: PaintColor?
    private var shapeSecondary = PaintColor(red: 1, green: 1, blue: 1)
    private var shapeSelection: Selection?
    private var activeShapeSettings = ShapeSettings()
    var lineSettings = LineSettings() {
        didSet {
            if oldValue.curvePointCount != lineSettings.curvePointCount, linePoints.count >= 2 {
                let count = min(8, max(0, lineSettings.curvePointCount))
                let previous = linePoints
                linePoints = (0..<(count + 2)).map { index in
                    RasterLine.point(on: previous, at: Double(index) / Double(count + 1))
                }
                lineDrag = nil
                lineCreating = false
            }
            if oldValue != lineSettings, !linePoints.isEmpty { updateLinePreview() }
        }
    }
    var textSettings = TextSettings() {
        didSet { updateTextEditorStyle() }
    }
    var gradientSettings = GradientSettings()
    private var gradientStart: CGPoint?
    private var gradientEnd: CGPoint?
    private var gradientSelection: Selection?
    private var gradientReversed = false
    private var gradientPreview: NSImage?
    private var lastGradientPreviewUpdate = 0.0
    private var linePoints: [CGPoint] = []
    private var lineDrag: Int?
    private var lineCreating = false
    private var lineColor: PaintColor?
    private var lineSelection: Selection?
    var primaryColor = PaintColor(red: 0, green: 0, blue: 0) {
        didSet { updateTextEditorStyle() }
    }
    var secondaryColor = PaintColor(red: 1, green: 1, blue: 1)
    private var brushPoints: [CGPoint] = []
    private var brushPreview: BrushStrokePreview?
    private var brushPreviewID = UUID()
    private var strokeIsEraser = false
    private var strokeIsPencil = false
    private var strokeColor: PaintColor?
    private var strokeSettings: BrushSettings?
    private var strokeSelection: Selection?
    private var textEditor: CanvasTextEditor?
    private var textOrigin: CGPoint?
    private var textSelection: Selection?
    var onSelectionChange: ((Selection?) -> Void)?
    var onColorPick: ((PaintColor, Bool) -> Void)?
    var tool: CanvasTool = .selection {
        didSet {
            window?.invalidateCursorRects(for: self)
            if oldValue != tool, case .pan? = dragOperation {
                dragOperation = nil
                restorePanCursor()
            }
            if oldValue == .line, tool != .line { finishLine(commit: true) }
            if oldValue == .shape, tool != .shape { finishShape(commit: true) }
            if oldValue == .text, tool != .text { finishText(commit: true) }
            if oldValue != tool, case .create? = dragOperation {
                dragOperation = nil
                creationPreview = nil
                lassoPoints.removeAll(keepingCapacity: true)
                clearSelection()
                needsDisplay = true
            }
        }
    }
    
    private let selectionManager = SelectionManager()
    private enum DragOperation {
        case create(startPoint: CGPoint)
        case move(startPoint: CGPoint, selectionOrigin: CGPoint)
        case resize(corner: SelectionCorner, startPoint: CGPoint, originalSelection: Selection)
        case rotate(startAngle: Double, initialRotation: Double, center: CGPoint, session: FloatingPixelSession)
        case transformPixels(
            startPoint: CGPoint,
            original: PixelRectangle,
            outline: Selection,
            corner: SelectionCorner?,
            session: FloatingPixelSession
        )
        case pan(startPoint: CGPoint, startingOffset: CGPoint)
    }

    private let resizeHandleSize: CGFloat = 8
    private var dragOperation: DragOperation?
    private var lassoPoints: [CGPoint] = []
    /// Unclipped outline shown only while creating a selection.
    private var creationPreview: Selection?
    private var spacebarIsDown = false
    private var lastMouseCanvasPoint: CGPoint?
    private var lastAppliedSelectionRestoreVersion = 0
    private var floatingPixelMove: PixelMoveSession? {
        editableImage?.floatingPixelMove
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureAccessibility()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureAccessibility()
    }

    private func configureAccessibility() {
        setAccessibilityElement(true)
        setAccessibilityEnabled(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Image canvas")
        setAccessibilityIdentifier("image-canvas")
    }

    override func accessibilityValue() -> Any? {
        guard let selection = selectionManager.selection else {
            return "No selection"
        }
        return "x=\(Int(selection.x.rounded())),y=\(Int(selection.y.rounded())),width=\(Int(selection.geometry.width.rounded())),height=\(Int(selection.geometry.height.rounded()))"
    }

    /// Notifies accessibility clients after any selection outline state change.
    private func notifySelectionValueChanged() {
        NSAccessibility.post(element: self, notification: .valueChanged)
        let selection = selectionManager.selection
        let onSelectionChange = onSelectionChange
        DispatchQueue.main.async {
            onSelectionChange?(selection)
        }
    }

    private func clearSelection() {
        selectionManager.clearSelection()
        notifySelectionValueChanged()
    }

    /// Clears the visible outline after committing a floating edit, whose commit
    /// publishes a selection snapshot for undo/redo restoration.
    private func clearSelectionAfterCommittingFloatingEdit() {
        clearSelection()
        lastAppliedSelectionRestoreVersion = editableImage?.selectionRestoreVersion
            ?? lastAppliedSelectionRestoreVersion
    }

    /// Replaces the outline with the full image after any floating edit has been settled.
    func selectEntireImage() {
        guard tool != .movePixels, let editableImage else { return }
        editableImage.commitPendingLine?()

        // Committing publishes an outline for history. The new selection supersedes it.
        lastAppliedSelectionRestoreVersion = editableImage.selectionRestoreVersion
        dragOperation = nil
        creationPreview = nil
        lassoPoints.removeAll(keepingCapacity: true)
        selectionManager.createSelection(
            x: 0, y: 0,
            width: Double(editableImage.bitmap.pixelsWide),
            height: Double(editableImage.bitmap.pixelsHigh)
        )
        notifySelectionValueChanged()
        needsDisplay = true
    }

    private var draggedPixels: FloatingPixelSession? {
        if case let .rotate(_, _, _, session)? = dragOperation { return session }
        guard case let .transformPixels(_, _, _, _, session) = dragOperation else { return nil }
        return session
    }

    private var pixelMovePreview: PixelMoveSession? {
        draggedPixels as? PixelMoveSession ?? floatingPixelMove
    }

    private var pixelPastePreview: PixelPasteSession? {
        draggedPixels as? PixelPasteSession ?? editableImage?.floatingPixelPaste
    }

    private var displayGeometry: ImageDisplayGeometry? {
        guard image != nil else {
            return nil
        }
        return viewport?.geometry
    }

    override var acceptsFirstResponder: Bool { true }

    private func makePanScroller(vertical: Bool, identifier: String) -> CanvasPanScroller {
        let scroller = CanvasPanScroller(isVertical: vertical, identifier: identifier)
        scroller.onPositionChange = { [weak self] value in
            self?.panScrollerChanged(isVertical: vertical, position: value)
        }
        addSubview(scroller)
        return scroller
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if case .pan? = dragOperation {
            addCursorRect(bounds, cursor: .closedHand)
            return
        }
        guard tool == .pan, let geometry = displayGeometry else { return }
        let displayedImageRect = NSRect(x: geometry.x, y: geometry.y, width: geometry.width, height: geometry.height)
        let visibleImageRect = displayedImageRect.intersection(bounds)
        if !visibleImageRect.isNull, !visibleImageRect.isEmpty {
            addCursorRect(visibleImageRect, cursor: .openHand)
        }
    }

    override func layout() {
        super.layout()
        updateViewportDimensions()
        updatePanScrollers()
    }

    private func updatePanScrollers() {
        guard let viewport else { return }
        let displayedWidth = viewport.imageWidth * viewport.zoomScale
        let displayedHeight = viewport.imageHeight * viewport.zoomScale
        let horizontalOverflow = displayedWidth > bounds.width + 0.5
        let verticalOverflow = displayedHeight > bounds.height + 0.5
        // Keep a generous transparent hit region around the 6pt drawn thumb.
        let hitRegionThickness: CGFloat = 14
        horizontalPanScroller.isHidden = !horizontalOverflow
        verticalPanScroller.isHidden = !verticalOverflow
        horizontalPanScroller.frame = NSRect(x: 0, y: 0, width: bounds.width - (verticalOverflow ? hitRegionThickness : 0), height: hitRegionThickness)
        verticalPanScroller.frame = NSRect(x: bounds.width - hitRegionThickness, y: 0, width: hitRegionThickness, height: bounds.height - (horizontalOverflow ? hitRegionThickness : 0))
        if horizontalOverflow {
            horizontalPanScroller.configure(
                position: min(1, max(0, 0.5 + Double(viewport.panOffset.x) / max(1, (displayedWidth - bounds.width) / 2) / 2)),
                thumbProportion: visibleScrollerProportion(
                viewportExtent: bounds.width,
                contentExtent: displayedWidth
                )
            )
        }
        if verticalOverflow {
            verticalPanScroller.configure(
                position: min(1, max(0, 0.5 - Double(viewport.panOffset.y) / max(1, (displayedHeight - bounds.height) / 2) / 2)),
                thumbProportion: visibleScrollerProportion(
                viewportExtent: bounds.height,
                contentExtent: displayedHeight
                )
            )
        }
    }

    private func visibleScrollerProportion(viewportExtent: CGFloat, contentExtent: CGFloat) -> CGFloat {
        // At slight overflow, the exact viewport ratio leaves an almost full-track
        // thumb that is difficult to distinguish and drag. Keep it visually compact.
        min(0.7, max(0.12, viewportExtent / contentExtent))
    }

    private func panScrollerChanged(isVertical: Bool, position: Double) {
        guard let viewport else { return }
        let displayedWidth = viewport.imageWidth * viewport.zoomScale
        let displayedHeight = viewport.imageHeight * viewport.zoomScale
        let x = isVertical ? Double(viewport.panOffset.x) : (position - 0.5) * max(0, displayedWidth - bounds.width)
        let y = isVertical ? (0.5 - position) * max(0, displayedHeight - bounds.height) : Double(viewport.panOffset.y)
        viewport.setPanOffset(CGPoint(x: x, y: y))
        updatePanScrollers()
        needsDisplay = true
    }

    private func beginPan(at point: CGPoint, startingOffset: CGPoint) {
        dragOperation = .pan(startPoint: point, startingOffset: startingOffset)
        NSCursor.closedHand.set()
    }

    private func restorePanCursor() {
        window?.invalidateCursorRects(for: self)
        guard let point = lastMouseCanvasPoint,
              tool == .pan,
              let geometry = displayGeometry else {
            NSCursor.arrow.set()
            return
        }
        let displayedImageRect = NSRect(x: geometry.x, y: geometry.y, width: geometry.width, height: geometry.height)
        if displayedImageRect.intersection(bounds).contains(point) {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, case .pan? = dragOperation {
            dragOperation = nil
            restorePanCursor()
            return
        }
        if shapeStart != nil {
            if event.keyCode == 53 { finishShape(commit: false); return }
            if event.keyCode == 36 || event.keyCode == 76 { finishShape(commit: true); return }
        }
        if !linePoints.isEmpty {
            if event.keyCode == 53 { finishLine(commit: false); return }
            if event.keyCode == 36 || event.keyCode == 76 { finishLine(commit: true); return }
        }
        if event.keyCode == 53, case .create? = dragOperation {
            dragOperation = nil
            creationPreview = nil
            lassoPoints.removeAll(keepingCapacity: true)
            clearSelection()
            needsDisplay = true
            return
        }
        if (event.keyCode == 51 || event.keyCode == 117),
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
           let selection = selectionManager.selection, let editableImage {
            if editableImage.floatingPixelMove != nil,
               !editableImage.commitFloatingPixelMove() {
                return
            }
            _ = editableImage.deletePixels(in: selection)
            needsDisplay = true
            return
        }
        if event.keyCode == 53, editableImage?.floatingPixelPaste != nil {
            editableImage?.cancelFloatingPixelPaste()
            clearSelection()
            needsDisplay = true
            return
        }
        if event.keyCode == 53, editableImage?.floatingPixelMove != nil {
            guard editableImage?.commitFloatingPixelMove() == true else { return }
            clearSelectionAfterCommittingFloatingEdit()
            needsDisplay = true
            return
        }
        if event.keyCode == 53, selectionManager.selection != nil {
            clearSelection()
            needsDisplay = true
            return
        }
        if event.keyCode == 49 {
            spacebarIsDown = true
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            spacebarIsDown = false
            return
        }
        super.keyUp(with: event)
    }

    private func updateViewportDimensions() {
        guard let viewport, let imagePixelSize,
              bounds.width > 0, bounds.height > 0,
              imagePixelSize.width > 0, imagePixelSize.height > 0 else {
            return
        }
        viewport.updateCanvasSize(width: bounds.width, height: bounds.height)
        viewport.updateImageSize(width: imagePixelSize.width, height: imagePixelSize.height)
    }

    /// Applies a pending undo/redo outline restore once for the current editable image.
    func applySelectionRestoreIfNeeded() {
        guard let editableImage,
              editableImage.selectionRestoreVersion != lastAppliedSelectionRestoreVersion else {
            return
        }

        lastAppliedSelectionRestoreVersion = editableImage.selectionRestoreVersion
        dragOperation = nil
        creationPreview = nil
        lassoPoints.removeAll(keepingCapacity: true)
        selectionManager.restoreSelection(editableImage.selectionAfterHistoryAction)
        notifySelectionValueChanged()
        needsDisplay = true
    }
    
    override func draw(_ dirtyRect: NSRect) {
        updatePanScrollers()
        let signpostID = OSSignpostID(log: canvasPerformanceLog)
        os_signpost(.begin, log: canvasPerformanceLog, name: "Canvas Draw", signpostID: signpostID)
        defer {
            os_signpost(.end, log: canvasPerformanceLog, name: "Canvas Draw", signpostID: signpostID)
        }

        super.draw(dirtyRect)
        
        NSColor.controlBackgroundColor.setFill()
        dirtyRect.fill()
        
        let activeLayerIsVisible = editableImage?.activeLayerIsVisible ?? true
        let pixelMovePreview = activeLayerIsVisible
            ? self.pixelMovePreview.flatMap { session in
                session.isTransformed ? session : nil
            }
            : nil
        let imageToDraw: NSImage?
        if gradientStart != nil, let gradientPreview {
            imageToDraw = gradientPreview
        } else if brushPreview != nil, strokeIsEraser, activeLayerIsVisible, let base = editableImage?.imageBelowEraserPreview(id: brushPreviewID) {
            imageToDraw = base
        } else if brushPreview != nil, activeLayerIsVisible, let base = editableImage?.imageThroughBrushLayer(id: brushPreviewID) {
            imageToDraw = base
        } else if let pixelMovePreview {
            imageToDraw = editableImage?.nsImage(forPixelMovePreview: pixelMovePreview)
                ?? editableImage?.nsImage
                ?? image
        } else if activeLayerIsVisible, let pixelPastePreview {
            imageToDraw = editableImage?.nsImage(forPixelPastePreview: pixelPastePreview)
                ?? editableImage?.nsImage
                ?? image
        } else {
            imageToDraw = editableImage?.nsImage ?? image
        }

        if let imageToDraw,
           let geometry = displayGeometry {
            
            let imageRect = NSRect(
                x: geometry.x,
                y: geometry.y,
                width: geometry.width,
                height: geometry.height
            )

            TransparencyCheckerboard.color.setFill()
            imageRect.fill()
            
            imageToDraw.draw(
                in: imageRect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
        }

        if let pixelMovePreview, let geometry = displayGeometry {
            drawActiveLayer(behind: pixelMovePreview, using: geometry)
            drawFloatingPixels(pixelMovePreview, using: geometry)
            if let upperLayersImage = editableImage?.nsImage(abovePixelMovePreview: pixelMovePreview) {
                upperLayersImage.draw(
                    in: NSRect(
                        x: geometry.x,
                        y: geometry.y,
                        width: geometry.width,
                        height: geometry.height
                    ),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1
                )
            }
        }
        if activeLayerIsVisible, let pixelPastePreview, let geometry = displayGeometry {
            drawFloatingPixels(pixelPastePreview, using: geometry)
            if let upperLayersImage = editableImage?.nsImage(abovePixelPastePreview: pixelPastePreview) {
                upperLayersImage.draw(
                    in: NSRect(
                        x: geometry.x,
                        y: geometry.y,
                        width: geometry.width,
                        height: geometry.height
                    ),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1
                )
            }
        }
        
        if activeLayerIsVisible, let geometry = displayGeometry, let preview = brushPreview {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: NSRect(x: geometry.x, y: geometry.y, width: geometry.width, height: geometry.height)).addClip()
            let context = NSGraphicsContext.current?.cgContext
            if strokeIsEraser {
                context?.beginTransparencyLayer(auxiliaryInfo: nil)
                editableImage?.activeLayerImage.draw(in: NSRect(x: geometry.x, y: geometry.y, width: geometry.width, height: geometry.height),
                    from: .zero, operation: .sourceOver, fraction: 1)
            }
            preview.draw { tile, rect in
                tile.draw(in: canvasRect(for: rect, using: geometry), from: .zero, operation: strokeIsEraser ? .destinationOut : .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            if strokeIsEraser { context?.endTransparencyLayer() }
            editableImage?.imageAboveBrushPreview(id: brushPreviewID)?.draw(
                in: NSRect(x: geometry.x, y: geometry.y, width: geometry.width, height: geometry.height),
                from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
        }
        drawLiveTextPreview()
        if let geometry = displayGeometry, linePoints.count >= 2 {
            for point in linePoints {
                let position = geometry.canvasPoint(fromImagePoint: point)
                let handle = NSBezierPath(ovalIn: NSRect(x: position.x - 4, y: position.y - 4, width: 8, height: 8))
                NSColor.white.setFill()
                handle.fill()
                NSColor.systemBlue.setStroke()
                handle.lineWidth = 1.5
                handle.stroke()
            }
        }
        if shapeReady, let geometry = displayGeometry, let bounds = shapeBounds {
            for handle in ShapeResizeHandle.allCases {
                let p = geometry.canvasPoint(fromImagePoint: handle.point(in: bounds))
                let box = NSBezierPath(rect: NSRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
                NSColor.white.setFill()
                box.fill()
                NSColor.systemBlue.setStroke()
                box.lineWidth = 1.5
                box.stroke()
            }
        }
        if !lassoPoints.isEmpty, let geometry = displayGeometry {
            NSGraphicsContext.saveGraphicsState()
            let path = NSBezierPath()
            for (index, point) in lassoPoints.enumerated() {
                let canvasPoint = geometry.canvasPoint(fromImagePoint: point)
                if index == 0 { path.move(to: canvasPoint) } else { path.line(to: canvasPoint) }
            }
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 2
            path.stroke()
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        if let preview = creationPreview, let geometry = displayGeometry {
            let rect = NSRect(x: geometry.x + preview.x * geometry.scale,
                              y: geometry.y + geometry.height - (preview.y + preview.geometry.height) * geometry.scale,
                              width: preview.geometry.width * geometry.scale,
                              height: preview.geometry.height * geometry.scale)
            let path = selectionPath(shape: preview.shape, in: rect)
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 2
            path.stroke()
            return
        }
        guard let selection = selectionManager.selection else {
            if image == nil {
                let message = "Open an image to get started"

                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 16),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]

                let size = message.size(withAttributes: attributes)

                let point = NSPoint(
                    x: (bounds.width - size.width) / 2,
                    y: (bounds.height - size.height) / 2
                )

                message.draw(at: point, withAttributes: attributes)
            }

            return
        }

        guard let geometry = displayGeometry else {
            return
        }

        let topLeft = geometry.canvasPoint(fromImagePoint: CGPoint(x: selection.x, y: selection.y))
        let bottomRight = geometry.canvasPoint(
            fromImagePoint: CGPoint(
                x: selection.x + selection.geometry.width,
                y: selection.y + selection.geometry.height
            )
        )
        let rect = NSRect(
            x: topLeft.x,
            y: bottomRight.y,
            width: bottomRight.x - topLeft.x,
            height: topLeft.y - bottomRight.y
        )

        let angle = (pixelMovePreview as FloatingPixelSession? ?? pixelPastePreview)?.rotationRadians ?? 0
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let path = selectionPath(shape: selection.shape, in: rect)
        if angle != 0 { path.transform(using: canvasRotation(angle: -angle, center: center)) }

        NSColor.controlAccentColor.setStroke()
        path.lineWidth = 2
        path.stroke()

        for corner in SelectionCorner.allCases {
            var handleRect = resizeHandleRect(for: selection, at: corner, using: geometry)
            if angle != 0 {
                let point = rotatedCanvasPoint(CGPoint(x: handleRect.midX, y: handleRect.midY), angle: -angle, center: center)
                handleRect.origin = CGPoint(x: point.x - handleRect.width / 2, y: point.y - handleRect.height / 2)
            }
            NSColor.controlBackgroundColor.setFill()
            NSBezierPath(rect: handleRect).fill()
            NSColor.controlAccentColor.setStroke()
            NSBezierPath(rect: handleRect).stroke()
        }
        if tool == .movePixels {
            let handle = rotationHandle(in: rect, angle: angle)
            let local = rotatedCanvasPoint(handle, angle: angle, center: center)
            let stemLocal = CGPoint(x: min(max(local.x, rect.minX), rect.maxX),
                                    y: min(max(local.y, rect.minY), rect.maxY))
            let stem = rotatedCanvasPoint(stemLocal, angle: -angle, center: center)
            let line = NSBezierPath()
            line.move(to: stem)
            line.line(to: handle)
            line.stroke()
            let circle = NSBezierPath(ovalIn: CGRect(x: handle.x - 5, y: handle.y - 5, width: 10, height: 10))
            NSColor.controlBackgroundColor.setFill()
            circle.fill()
            NSColor.controlAccentColor.setStroke()
            circle.stroke()
        }
    }

    /// Draws the typed draft directly on the canvas using the same rasterizer as commit.
    private func drawLiveTextPreview() {
        guard let editor = textEditor, !editor.string.isEmpty,
              let origin = textOrigin,
              let editableImage, let geometry = displayGeometry else { return }
        let text = editor.string
        let measured = RasterText.size(text: text, fontName: textSettings.fontName, fontSize: textSettings.fontSize,
                                       bold: textSettings.isBold, italic: textSettings.isItalic)
        let left = Int(max(0, min(Double(editableImage.bitmap.pixelsWide), floor(origin.x))))
        let top = Int(max(0, min(Double(editableImage.bitmap.pixelsHigh), floor(origin.y))))
        let right = Int(max(0, min(Double(editableImage.bitmap.pixelsWide), ceil(origin.x + measured.width))))
        let bottom = Int(max(0, min(Double(editableImage.bitmap.pixelsHigh), ceil(origin.y + measured.height))))
        guard right > left, bottom > top else { return }
        let width = right - left
        let height = bottom - top
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let localSelection = textSelection.map {
            Selection(x: $0.x - Double(left), y: $0.y - Double(top),
                      geometry: $0.geometry, shape: $0.shape)
        }
        RasterText.draw(text: text, fontName: textSettings.fontName, fontSize: textSettings.fontSize,
                        origin: CGPoint(x: origin.x - Double(left), y: origin.y - Double(top)),
                        color: primaryColor, width: width, height: height, rgba: &rgba, selection: localSelection,
                        bold: textSettings.isBold, italic: textSettings.isItalic, underline: textSettings.isUnderlined)
        let data = Data(rgba) as CFData
        guard let provider = CGDataProvider(data: data),
              let cgImage = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue |
                                                             CGBitmapInfo.byteOrder32Big.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: true,
                                    intent: .defaultIntent) else { return }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
        let topLeft = geometry.canvasPoint(fromImagePoint: CGPoint(x: left, y: top))
        image.draw(in: NSRect(x: topLeft.x, y: topLeft.y - CGFloat(height) * geometry.scale,
                              width: CGFloat(width) * geometry.scale, height: CGFloat(height) * geometry.scale),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func rotatedCanvasPoint(_ point: CGPoint, angle: Double, center: CGPoint) -> CGPoint {
        let dx = point.x - center.x, dy = point.y - center.y
        return CGPoint(x: center.x + cos(angle) * dx - sin(angle) * dy,
                       y: center.y + sin(angle) * dx + cos(angle) * dy)
    }

    private func canvasRotation(angle: Double, center: CGPoint) -> AffineTransform {
        var transform = AffineTransform()
        transform.translate(x: center.x, y: center.y)
        transform.rotate(byRadians: angle)
        transform.translate(x: -center.x, y: -center.y)
        return transform
    }

    private func rotationHandle(in rect: CGRect, angle: Double) -> CGPoint {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let candidates = [
            CGPoint(x: rect.midX, y: rect.maxY + 24),
            CGPoint(x: rect.maxX + 24, y: rect.midY),
            CGPoint(x: rect.midX, y: rect.minY - 24),
            CGPoint(x: rect.minX - 24, y: rect.midY),
            CGPoint(x: rect.midX, y: rect.maxY - min(16, rect.height / 2))
        ]
        let visible = bounds.insetBy(dx: 8, dy: 8)
        return candidates.map { rotatedCanvasPoint($0, angle: -angle, center: center) }
            .first(where: { visible.contains($0) }) ?? center
    }
    
    private var shapeBounds: CGRect? {
        guard let start = shapeStart, let end = shapeEnd else { return nil }
        return CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                      width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    private func shapeHandleAt(_ point: CGPoint) -> ShapeResizeHandle? {
        guard shapeReady, let bounds = shapeBounds, let geometry = displayGeometry else { return nil }
        return ShapeResizeHandle.allCases.min {
            let a = geometry.canvasPoint(fromImagePoint: $0.point(in: bounds))
            let b = geometry.canvasPoint(fromImagePoint: $1.point(in: bounds))
            return hypot(a.x - point.x, a.y - point.y) < hypot(b.x - point.x, b.y - point.y)
        }.flatMap { handle in
            let p = geometry.canvasPoint(fromImagePoint: handle.point(in: bounds))
            return hypot(p.x - point.x, p.y - point.y) <= 10 ? handle : nil
        }
    }

    /// Starts a shape after settling any floating pixel edit.
    private func beginShape(at point: CGPoint, secondary: Bool) {
        guard let geometry = displayGeometry, let image = editableImage,
              let start = geometry.unboundedImagePoint(fromCanvasPoint: point) else { return }
        if shapeReady {
            if let handle = shapeHandleAt(point), let bounds = shapeBounds {
                shapeHandle = handle
                shapeResizeBounds = bounds
                return
            }
            finishShape(commit: true)
        }
        if image.floatingPixelMove != nil, !image.commitFloatingPixelMove() { return }
        if image.floatingPixelPaste != nil, !image.commitFloatingPixelPaste() { return }
        image.hasPendingShape = true
        shapeStart = start
        shapeEnd = start
        shapeColor = secondary ? secondaryColor : primaryColor
        shapeSecondary = secondary ? primaryColor : secondaryColor
        shapeSelection = selectionManager.selection
        activeShapeSettings = shapeSettings
    }

    private func dragShape(to point: CGPoint, constrained: Bool) {
        guard let start = shapeStart,
              let end = displayGeometry?.unboundedImagePoint(fromCanvasPoint: point) else { return }
        if let handle = shapeHandle, let bounds = shapeResizeBounds {
            let resized = ShapeResizeGeometry.resized(bounds: bounds, handle: handle, to: end, constrained: constrained)
            shapeStart = resized.origin
            shapeEnd = CGPoint(x: resized.maxX, y: resized.maxY)
            updateShapePreview()
            return
        }
        var target = end
        if constrained {
            let side = min(abs(end.x - start.x), abs(end.y - start.y))
            target = CGPoint(x: start.x + (end.x < start.x ? -side : side),
                             y: start.y + (end.y < start.y ? -side : side))
        }
        shapeEnd = target
        updateShapePreview()
    }

    private func updateShapePreview() {
        guard let start = shapeStart, let target = shapeEnd, let color = shapeColor, let image = editableImage else { return }
        brushPreviewID = UUID()
        brushPreview = BrushStrokePreview(width: image.bitmap.pixelsWide, height: image.bitmap.pixelsHigh,
            settings: BrushSettings(size: activeShapeSettings.width, opacity: 1, hardness: 1),
            color: color, selection: shapeSelection, shape: activeShapeSettings, secondary: shapeSecondary)
        brushPreview?.append([start, target])
        needsDisplay = true
    }

    private func endShapeDrag() {
        shapeHandle = nil
        shapeResizeBounds = nil
        if let bounds = shapeBounds, bounds.width > 0, bounds.height > 0 {
            shapeReady = true
            needsDisplay = true
        } else {
            finishShape(commit: false)
        }
    }

    private func finishShape(commit: Bool) {
        editableImage?.hasPendingShape = false
        if commit, let start = shapeStart, let end = shapeEnd, let color = shapeColor {
            _ = editableImage?.paint(points: [start, end],
                settings: BrushSettings(size: activeShapeSettings.width, opacity: 1, hardness: 1),
                color: color, selection: shapeSelection, shape: activeShapeSettings, secondary: shapeSecondary)
        }
        shapeReady = false
        shapeHandle = nil
        shapeResizeBounds = nil
        shapeStart = nil
        shapeEnd = nil
        shapeColor = nil
        shapeSelection = nil
        brushPreview = nil
        needsDisplay = true
    }

    private func updateLinePreview() {
        guard let image = editableImage, linePoints.count >= 2, let color = lineColor else { return }
        let settings = BrushSettings(size: lineSettings.width, opacity: 1, hardness: 1)
        brushPreviewID = UUID()
        brushPreview = BrushStrokePreview(width: image.bitmap.pixelsWide, height: image.bitmap.pixelsHigh,
            settings: settings, color: color, selection: lineSelection, line: lineSettings)
        brushPreview?.append(linePoints)
        needsDisplay = true
    }

    /// Commits the editable line as one layer edit, or discards its preview.
    func finishLine(commit: Bool) {
        editableImage?.hasPendingLine = false
        if commit, linePoints.count >= 2, let color = lineColor {
            let settings = BrushSettings(size: lineSettings.width, opacity: 1, hardness: 1)
            _ = editableImage?.paint(points: linePoints, settings: settings, color: color,
                                     selection: lineSelection, line: lineSettings)
        }
        linePoints = []
        lineDrag = nil
        lineCreating = false
        lineColor = nil
        lineSelection = nil
        brushPreview = nil
        needsDisplay = true
    }

    private func beginLine(at canvasPoint: CGPoint, secondary: Bool = false) {
        guard let geometry = displayGeometry, let image = editableImage,
              let point = geometry.unboundedImagePoint(fromCanvasPoint: canvasPoint) else { return }
        if !linePoints.isEmpty {
            let handles = linePoints.map { geometry.canvasPoint(fromImagePoint: $0) }
            if let index = handles.indices.min(by: {
                hypot(handles[$0].x - canvasPoint.x, handles[$0].y - canvasPoint.y) < hypot(handles[$1].x - canvasPoint.x, handles[$1].y - canvasPoint.y)
            }), hypot(handles[index].x - canvasPoint.x, handles[index].y - canvasPoint.y) <= 10 {
                lineDrag = index
                return
            }
            finishLine(commit: true)
        }
        if image.floatingPixelMove != nil, !image.commitFloatingPixelMove() { return }
        if image.floatingPixelPaste != nil, !image.commitFloatingPixelPaste() { return }
        let count = min(8, max(0, lineSettings.curvePointCount))
        linePoints = Array(repeating: point, count: count + 2)
        image.hasPendingLine = true
        lineColor = secondary ? secondaryColor : primaryColor
        lineSelection = selectionManager.selection
        lineDrag = linePoints.count - 1
        lineCreating = true
        updateLinePreview()
    }

    private func dragLine(to canvasPoint: CGPoint) {
        guard let index = lineDrag, linePoints.count >= 2,
              let point = displayGeometry?.unboundedImagePoint(fromCanvasPoint: canvasPoint) else { return }
        if lineCreating {
            let start = linePoints[0]
            let last = linePoints.count - 1
            for i in 1...last {
                let t = Double(i) / Double(last)
                linePoints[i] = CGPoint(x: start.x + (point.x - start.x) * t, y: start.y + (point.y - start.y) * t)
            }
        } else {
            guard linePoints.indices.contains(index) else { return }
            linePoints[index] = point
        }
        updateLinePreview()
    }

    /// Brush input uses unbounded image coordinates so strokes can enter and leave the canvas.
    private func beginBrush(at point: CGPoint, secondary: Bool) {
        guard let geometry = displayGeometry, let editableImage else { return }
        if editableImage.floatingPixelMove != nil, !editableImage.commitFloatingPixelMove() { return }
        if editableImage.floatingPixelPaste != nil, !editableImage.commitFloatingPixelPaste() { return }
        guard let p = geometry.unboundedImagePoint(fromCanvasPoint: point) else { return }
        strokeIsEraser = tool == .eraser || (tool == .paintbrush && (secondary ? secondaryColor : primaryColor).alpha == 0)
        strokeIsPencil = tool == .pencil
        let color = strokeIsEraser ? PaintColor(red: 1, green: 1, blue: 1) : (secondary ? secondaryColor : primaryColor)
        let settings = strokeIsPencil ? BrushSettings(size: 1, opacity: 1, hardness: 1) : brushSettings
        strokeColor = color
        strokeSettings = settings
        strokeSelection = selectionManager.selection
        brushPoints = [p]
        brushPreviewID = UUID()
        brushPreview = BrushStrokePreview(width: editableImage.bitmap.pixelsWide, height: editableImage.bitmap.pixelsHigh,
                                          settings: settings, color: color,
                                          selection: strokeSelection, pencil: strokeIsPencil)
        brushPreview?.append([p])
        needsDisplay = true
    }

    private func appendBrush(at point: CGPoint) {
        guard let p = displayGeometry?.unboundedImagePoint(fromCanvasPoint: point) else { return }
        if let last = brushPoints.last, last != p {
            brushPoints.append(p)
            brushPreview?.append([last, p])
        }
        needsDisplay = true
    }

    private func finishBrush() {
        if let color = strokeColor, let settings = strokeSettings {
            if strokeIsEraser {
                _ = editableImage?.erase(points: brushPoints, settings: settings, selection: strokeSelection)
            } else {
                _ = editableImage?.paint(points: brushPoints, settings: settings, color: color,
                                         selection: strokeSelection, pencil: strokeIsPencil)
            }
        }
        brushPoints.removeAll(keepingCapacity: true)
        brushPreview = nil
        strokeColor = nil
        strokeIsEraser = false
        strokeIsPencil = false
        strokeSettings = nil
        strokeSelection = nil
        needsDisplay = true
    }

    private func beginText(at imagePoint: CGPoint) {
        guard let editableImage, let geometry = displayGeometry else { return }
        if textEditor != nil { finishText(commit: true) }

        let editor = CanvasTextEditor(frame: .zero)
        editor.setAccessibilityIdentifier("canvas-text-editor")
        editor.setAccessibilityLabel("Canvas text editor")
        editor.isEditable = true
        editor.isSelectable = true
        editor.isRichText = false
        editor.drawsBackground = false
        editor.backgroundColor = .clear
        editor.textContainerInset = .zero
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.minSize = .zero
        editor.maxSize = NSSize(width: max(1, bounds.width * 2), height: .greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: max(1, bounds.width), height: .greatestFiniteMagnitude)
        editor.delegate = self
        editor.onCancel = { [weak self] in self?.finishText(commit: false) }
        textOrigin = imagePoint
        textSelection = selectionManager.selection
        textEditor = editor
        editableImage.hasPendingText = true
        editableImage.commitPendingText = { [weak self] in self?.finishText(commit: true) }
        addSubview(editor)
        positionTextEditor(using: geometry)
        updateTextEditorStyle()
        if window?.makeFirstResponder(editor) == true {
            editor.setSelectedRange(NSRange(location: 0, length: 0))
            editor.updateInsertionPointStateAndRestartTimer(true)
            editor.needsDisplay = true
        }
    }

    private func updateTextEditorStyle() {
        guard let editor = textEditor else { return }
        let fontSize = CGFloat(textSettings.fontSize * (displayGeometry?.scale ?? 1))
        let font = RasterText.font(family: textSettings.fontName, size: max(1, fontSize), bold: textSettings.isBold, italic: textSettings.isItalic)
        editor.font = font
        editor.textColor = .clear
        editor.insertionPointColor = primaryColor.nsColor
        var typing: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.clear]
        if textSettings.isUnderlined { typing[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        editor.typingAttributes = typing
        if let storage = editor.textStorage, storage.length > 0 {
            storage.addAttributes(typing,
                                  range: NSRange(location: 0, length: storage.length))
            if !textSettings.isUnderlined {
                storage.removeAttribute(.underlineStyle, range: NSRange(location: 0, length: storage.length))
            }
        }
        updateTextEditorHitRegion(using: displayGeometry)
        needsDisplay = true
    }

    private func positionTextEditor(using geometry: ImageDisplayGeometry) {
        guard let editor = textEditor, let textOrigin else { return }
        let anchor = geometry.canvasPoint(fromImagePoint: textOrigin)
        let width = max(1, bounds.maxX - anchor.x)
        let height = max(1, bounds.height)
        editor.frame = NSRect(x: anchor.x, y: anchor.y - height, width: width, height: height)
        editor.textContainer?.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        updateTextEditorHitRegion(using: geometry)
    }

    private func updateTextEditorHitRegion(using geometry: ImageDisplayGeometry?) {
        guard let editor = textEditor, let geometry else { return }
        let measured = RasterText.size(text: editor.string, fontName: textSettings.fontName,
                                       fontSize: textSettings.fontSize, bold: textSettings.isBold, italic: textSettings.isItalic)
        editor.updateEditableTextBounds(CGSize(width: measured.width * geometry.scale,
                                               height: measured.height * geometry.scale))
    }

    func textDidChange(_ notification: Notification) {
        updateTextEditorHitRegion(using: displayGeometry)
        needsDisplay = true
    }

    private func finishText(commit: Bool) {
        guard let editor = textEditor else {
            editableImage?.hasPendingText = false
            editableImage?.commitPendingText = nil
            return
        }
        let text = editor.string
        let origin = textOrigin
        let selection = textSelection
        textEditor = nil
        textOrigin = nil
        textSelection = nil
        editor.delegate = nil
        editor.onCancel = nil
        editor.removeFromSuperview()
        editableImage?.hasPendingText = false
        editableImage?.commitPendingText = nil
        if commit, let origin {
            _ = editableImage?.applyText(text, fontName: textSettings.fontName,
                                         fontSize: textSettings.fontSize, origin: origin,
                                         color: primaryColor, selection: selection, bold: textSettings.isBold,
                                         italic: textSettings.isItalic, underline: textSettings.isUnderlined)
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    /// Applies a fill after committing any floating edit.
    private func applyFill(at canvasPoint: CGPoint, color: PaintColor) {
        guard let point = displayGeometry?.imagePoint(fromCanvasPoint: canvasPoint), let editableImage else { return }
        if editableImage.floatingPixelPaste != nil {
            guard editableImage.commitFloatingPixelPaste() else { return }
        }
        if editableImage.floatingPixelMove != nil {
            guard editableImage.commitFloatingPixelMove() else { return }
        }
        _ = editableImage.fill(at: point, color: color, selection: selectionManager.selection)
        needsDisplay = true
    }

    override func rightMouseDown(with event: NSEvent) {
        if tool == .gradient {
            guard let point = displayGeometry?.imagePoint(fromCanvasPoint: convert(event.locationInWindow, from: nil)) else { return }
            gradientStart = point
            gradientEnd = point
            gradientSelection = selectionManager.selection
            gradientReversed = true
            gradientPreview = nil
            return
        }
        if tool == .colorPicker {
            sampleColor(at: convert(event.locationInWindow, from: nil), secondary: true)
            return
        }
        if tool == .shape {
            window?.makeFirstResponder(self)
            beginShape(at: convert(event.locationInWindow, from: nil), secondary: true)
            return
        }
        if tool == .line {
            window?.makeFirstResponder(self)
            beginLine(at: convert(event.locationInWindow, from: nil), secondary: true)
            return
        }
        if tool == .fillBucket {
            window?.makeFirstResponder(self)
            applyFill(at: convert(event.locationInWindow, from: nil), color: secondaryColor)
            return
        }
        guard tool == .paintbrush || tool == .pencil else { super.rightMouseDown(with: event); return }
        window?.makeFirstResponder(self)
        beginBrush(at: convert(event.locationInWindow, from: nil), secondary: true)
    }

    override func rightMouseDragged(with event: NSEvent) {
        if tool == .gradient, gradientStart != nil,
           let point = displayGeometry?.clampedImagePoint(fromCanvasPoint: convert(event.locationInWindow, from: nil)) {
            gradientEnd = point
            updateGradientPreview()
            needsDisplay = true
            return
        }
        if tool == .shape { dragShape(to: convert(event.locationInWindow, from: nil), constrained: event.modifierFlags.contains(.shift)); return }
        if tool == .line { dragLine(to: convert(event.locationInWindow, from: nil)); return }
        guard tool == .paintbrush || tool == .pencil else { super.rightMouseDragged(with: event); return }
        appendBrush(at: convert(event.locationInWindow, from: nil))
    }

    override func rightMouseUp(with event: NSEvent) {
        if tool == .gradient { finishGradient(at: convert(event.locationInWindow, from: nil)); return }
        if tool == .shape { dragShape(to: convert(event.locationInWindow, from: nil), constrained: event.modifierFlags.contains(.shift)); endShapeDrag(); return }
        if tool == .line { dragLine(to: convert(event.locationInWindow, from: nil)); lineDrag = nil; lineCreating = false; return }
        guard tool == .paintbrush || tool == .pencil else { super.rightMouseUp(with: event); return }
        appendBrush(at: convert(event.locationInWindow, from: nil))
        finishBrush()
    }

    override func mouseDown(with event: NSEvent) {
        if textEditor != nil {
            finishText(commit: true)
            return
        }
        dragOperation = nil
        creationPreview = nil
        lassoPoints.removeAll(keepingCapacity: true)
        window?.makeFirstResponder(self)
        let canvasPoint = convert(event.locationInWindow, from: nil)
        lastMouseCanvasPoint = canvasPoint
        if tool == .colorPicker {
            sampleColor(at: canvasPoint, secondary: false)
            return
        }
        if spacebarIsDown, let viewport {
            beginPan(at: canvasPoint, startingOffset: viewport.panOffset)
            return
        }
        if tool == .pan, let viewport {
            beginPan(at: canvasPoint, startingOffset: viewport.panOffset)
            return
        }

        guard let geometry = displayGeometry else {
            dragOperation = nil
            creationPreview = nil
            lassoPoints.removeAll(keepingCapacity: true)
            return
        }

        if tool == .text {
            guard let imagePoint = geometry.imagePoint(fromCanvasPoint: canvasPoint) else { return }
            beginText(at: imagePoint)
            return
        }

        if tool == .gradient {
            guard let imagePoint = geometry.imagePoint(fromCanvasPoint: canvasPoint) else { return }
            gradientStart = imagePoint
            gradientEnd = imagePoint
            gradientSelection = selectionManager.selection
            gradientReversed = false
            gradientPreview = nil
            return
        }

        if tool == .paintbrush || tool == .eraser || tool == .pencil {
            beginBrush(at: canvasPoint, secondary: false)
            return
        }

        if tool == .shape { beginShape(at: canvasPoint, secondary: false); return }
        if tool == .line { beginLine(at: canvasPoint); return }

        if tool == .fillBucket {
            applyFill(at: canvasPoint, color: primaryColor)
            return
        }

        if tool == .magicWand {
            guard let point = geometry.imagePoint(fromCanvasPoint: canvasPoint), let editableImage else { return }
            if editableImage.floatingPixelPaste != nil {
                guard editableImage.commitFloatingPixelPaste() else { return }
            }
            if editableImage.floatingPixelMove != nil {
                guard editableImage.commitFloatingPixelMove() else { return }
            }
            selectionManager.restoreSelection(MagicWandSelection.select(
                bitmap: editableImage.bitmap, x: Int(floor(point.x)), y: Int(floor(point.y))
            ))
            lastAppliedSelectionRestoreVersion = editableImage.selectionRestoreVersion
            notifySelectionValueChanged()
            needsDisplay = true
            return
        }

        if tool == .movePixels {
            guard let selection = selectionManager.selection else { return }
            let angle = (floatingPixelMove as FloatingPixelSession? ?? editableImage?.floatingPixelPaste)?.rotationRadians ?? 0
            let a = geometry.canvasPoint(fromImagePoint: CGPoint(x: selection.x, y: selection.y))
            let b = geometry.canvasPoint(fromImagePoint: CGPoint(x: selection.x + selection.geometry.width,
                                                                  y: selection.y + selection.geometry.height))
            let rect = CGRect(x: a.x, y: b.y, width: b.x - a.x, height: a.y - b.y)
            if hypot(canvasPoint.x - rotationHandle(in: rect, angle: angle).x,
                     canvasPoint.y - rotationHandle(in: rect, angle: angle).y) <= 10 {
                guard let session = (floatingPixelMove as FloatingPixelSession? ?? editableImage?.floatingPixelPaste)
                        ?? editableImage?.beginPixelMove(in: selection),
                      let point = geometry.unboundedImagePoint(fromCanvasPoint: canvasPoint) else { return }
                let center = CGPoint(x: Double(session.destinationRectangle.x) + Double(session.destinationRectangle.width) / 2,
                                     y: Double(session.destinationRectangle.y) + Double(session.destinationRectangle.height) / 2)
                dragOperation = .rotate(startAngle: atan2(point.y - center.y, point.x - center.x),
                                        initialRotation: session.rotationRadians, center: center, session: session)
                return
            }
            let unrotatedPoint = rotatedCanvasPoint(canvasPoint, angle: angle, center: CGPoint(x: rect.midX, y: rect.midY))
            // Hit-test in canvas points first, including handle halves in the letterbox.
            let corner = resizeCorner(at: unrotatedPoint, for: selection, using: geometry)
            let start: CGPoint?
            if floatingPixelMove != nil || (editableImage?.floatingPixelPaste?.rotationRadians ?? 0) != 0 {
                start = geometry.unboundedImagePoint(fromCanvasPoint: canvasPoint)
            } else if corner == nil {
                start = geometry.imagePoint(fromCanvasPoint: unrotatedPoint)
            } else if let paste = editableImage?.floatingPixelPaste, paste.visibleRectangle != paste.destinationRectangle {
                start = geometry.unboundedImagePoint(fromCanvasPoint: canvasPoint)
            } else {
                start = geometry.clampedImagePoint(fromCanvasPoint: canvasPoint)
            }
            guard let imagePoint = start,
                  let hitPoint = geometry.unboundedImagePoint(fromCanvasPoint: unrotatedPoint),
                  corner != nil || selection.contains(imagePoint: hitPoint) else { return }

            let session: FloatingPixelSession?
            if let paste = editableImage?.floatingPixelPaste {
                session = paste
            } else {
                session = floatingPixelMove ?? editableImage?.beginPixelMove(in: selection)
            }
            guard let session else { return }
            dragOperation = .transformPixels(
                startPoint: imagePoint, original: session.destinationRectangle, outline: selection,
                corner: corner, session: session
            )
            return
        }

        let imagePoint: CGPoint?
        if let pointInImage = geometry.imagePoint(fromCanvasPoint: canvasPoint) {
            imagePoint = pointInImage
        } else if editableImage?.floatingPixelPaste != nil || floatingPixelMove != nil {
            // A margin click should settle a floating edit even when it covers the whole image.
            imagePoint = geometry.unboundedImagePoint(fromCanvasPoint: canvasPoint)
        } else if let selection = selectionManager.selection,
                  resizeCorner(at: canvasPoint, for: selection, using: geometry) != nil {
            // Handle halves can extend into the margin. Start at the image edge so
            // the clamped drag coordinates produce a consistent resize delta.
            imagePoint = geometry.clampedImagePoint(fromCanvasPoint: canvasPoint)
        } else {
            if selectionManager.selection != nil {
                clearSelection()
                needsDisplay = true
            }
            imagePoint = geometry.unboundedImagePoint(fromCanvasPoint: canvasPoint)
        }
        guard let imagePoint else { return }

        if editableImage?.floatingPixelPaste != nil {
            guard editableImage?.commitFloatingPixelPaste() == true else {
                return
            }
            clearSelectionAfterCommittingFloatingEdit()
            dragOperation = .create(startPoint: imagePoint)
            needsDisplay = true
            return
        }

        if floatingPixelMove != nil {
            guard editableImage?.commitFloatingPixelMove() == true else {
                return
            }
            clearSelectionAfterCommittingFloatingEdit()
            dragOperation = .create(startPoint: imagePoint)
            needsDisplay = true
            return
        }

        if let selection = selectionManager.selection {
            if let corner = resizeCorner(at: canvasPoint, for: selection, using: geometry) {
                dragOperation = .resize(corner: corner, startPoint: imagePoint, originalSelection: selection)
            } else if selection.contains(imagePoint: imagePoint) {
                dragOperation = .move(
                    startPoint: imagePoint,
                    selectionOrigin: CGPoint(x: selection.x, y: selection.y)
                )
            } else {
                clearSelection()
                needsDisplay = true
                dragOperation = .create(startPoint: imagePoint)
            }
        } else {
            dragOperation = .create(startPoint: imagePoint)
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2, let viewport else { super.otherMouseDown(with: event); return }
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        lastMouseCanvasPoint = point
        beginPan(at: point, startingOffset: viewport.panOffset)
    }

    override func otherMouseDragged(with event: NSEvent) {
        guard event.buttonNumber == 2, case let .pan(start, offset) = dragOperation else {
            super.otherMouseDragged(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        lastMouseCanvasPoint = point
        viewport?.setPanOffset(CGPoint(x: offset.x + point.x - start.x, y: offset.y + point.y - start.y))
        needsDisplay = true
    }

    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2, case .pan? = dragOperation {
            lastMouseCanvasPoint = convert(event.locationInWindow, from: nil)
            dragOperation = nil
            restorePanCursor()
            return
        }
        super.otherMouseUp(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas {
            viewport?.pan(by: CanvasViewport.panDelta(
                forScrollingDeltaX: event.scrollingDeltaX,
                scrollingDeltaY: event.scrollingDeltaY
            ))
        } else if event.scrollingDeltaY != 0 {
            let point = convert(event.locationInWindow, from: nil)
            viewport?.zoom(byFactor: pow(1.1, Double(event.scrollingDeltaY)), around: point)
        } else {
            super.scrollWheel(with: event)
            return
        }
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        let factor = 1 + Double(event.magnification)
        let point = convert(event.locationInWindow, from: nil)
        viewport?.zoom(byFactor: factor, around: point)
        needsDisplay = true
    }

    private func finishGradient(at canvasPoint: CGPoint) {
        guard let start = gradientStart,
              let end = displayGeometry?.clampedImagePoint(fromCanvasPoint: canvasPoint),
              let editableImage else {
            gradientStart = nil; gradientEnd = nil; gradientSelection = nil
            return
        }
        _ = editableImage.applyGradient(from: start, to: end, kind: gradientSettings.kind, mode: gradientSettings.mode,
                                        primary: primaryColor, secondary: secondaryColor,
                                        selection: gradientSelection, reversed: gradientReversed)
        gradientStart = nil
        gradientEnd = nil
        gradientSelection = nil
        gradientReversed = false
        gradientPreview = nil
        needsDisplay = true
    }

    private func updateGradientPreview() {
        guard let start = gradientStart, let end = gradientEnd, let editableImage else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastGradientPreviewUpdate >= 1.0 / 30.0 else { return }
        lastGradientPreviewUpdate = now
        gradientPreview = editableImage.gradientPreviewImage(from: start, to: end, kind: gradientSettings.kind,
                                                             mode: gradientSettings.mode, primary: primaryColor,
                                                             secondary: secondaryColor, selection: gradientSelection,
                                                             reversed: gradientReversed)
    }

    /// Samples the visible layer composite at an in-image point without editing pixels.
    private func sampleColor(at canvasPoint: CGPoint, secondary: Bool) {
        guard let imagePoint = displayGeometry?.imagePoint(fromCanvasPoint: canvasPoint),
              let bitmap = editableImage?.compositedBitmap() else { return }
        let x = Int(floor(imagePoint.x)), y = Int(floor(imagePoint.y))
        guard x >= 0, y >= 0, x < bitmap.pixelsWide, y < bitmap.pixelsHigh,
              let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return }
        onColorPick?(PaintColor(red: color.redComponent, green: color.greenComponent,
                                blue: color.blueComponent, alpha: color.alphaComponent), secondary)
    }
    
    override func mouseDragged(with event: NSEvent) {
        let signpostID = OSSignpostID(log: canvasPerformanceLog)
        os_signpost(.begin, log: canvasPerformanceLog, name: "Drag Event", signpostID: signpostID)
        defer {
            os_signpost(.end, log: canvasPerformanceLog, name: "Drag Event", signpostID: signpostID)
        }

        let canvasPoint = convert(event.locationInWindow, from: nil)
        lastMouseCanvasPoint = canvasPoint
        if tool == .gradient, gradientStart != nil,
           let point = displayGeometry?.clampedImagePoint(fromCanvasPoint: canvasPoint) {
            gradientEnd = point
            updateGradientPreview()
            needsDisplay = true
            return
        }
        if shapeStart != nil, !shapeReady || shapeHandle != nil { dragShape(to: canvasPoint, constrained: event.modifierFlags.contains(.shift)); return }
        if lineDrag != nil { dragLine(to: canvasPoint); return }
        if strokeColor != nil { appendBrush(at: canvasPoint); return }
        if case let .pan(startPoint, startingOffset) = dragOperation {
            viewport?.setPanOffset(
                CGPoint(
                    x: startingOffset.x + canvasPoint.x - startPoint.x,
                    y: startingOffset.y + canvasPoint.y - startPoint.y
                )
            )
            needsDisplay = true
            return
        }

        guard let geometry = displayGeometry else {
            return
        }

        guard let imagePoint = dragImagePoint(canvasPoint, using: geometry) else {
            return
        }

        updateSelection(
            to: imagePoint,
            using: geometry,
            maintainAspectRatio: event.modifierFlags.contains(.shift)
        )
    }
    
    override func mouseUp(with event: NSEvent) {
        let canvasPoint = convert(event.locationInWindow, from: nil)
        lastMouseCanvasPoint = canvasPoint
        if tool == .gradient, gradientStart != nil { finishGradient(at: canvasPoint); return }
        if shapeStart != nil { dragShape(to: canvasPoint, constrained: event.modifierFlags.contains(.shift)); endShapeDrag(); return }
        if lineDrag != nil { dragLine(to: canvasPoint); lineDrag = nil; lineCreating = false; return }
        if strokeColor != nil { appendBrush(at: canvasPoint); finishBrush(); return }
        if case let .pan(startPoint, startingOffset) = dragOperation {
            viewport?.setPanOffset(
                CGPoint(
                    x: startingOffset.x + canvasPoint.x - startPoint.x,
                    y: startingOffset.y + canvasPoint.y - startPoint.y
                )
            )
            dragOperation = nil
            restorePanCursor()
            needsDisplay = true
            return
        }

        guard let geometry = displayGeometry else {
            dragOperation = nil
            return
        }

        if let imagePoint = dragImagePoint(canvasPoint, using: geometry) {
            updateSelection(
                to: imagePoint,
                using: geometry,
                maintainAspectRatio: event.modifierFlags.contains(.shift)
            )
        }

        if tool == .lassoSelection, case .create? = dragOperation {
            finishLasso()
        }
        creationPreview = nil

        draggedPixels?.prepareSettledPreview { [weak self] in
            self?.needsDisplay = true
        }
        if let move = draggedPixels as? PixelMoveSession {
            editableImage?.setFloatingPixelMove(move.isTransformed ? move : nil)
        } else if let paste = draggedPixels as? PixelPasteSession {
            editableImage?.setFloatingPixelPaste(paste)
        }
        dragOperation = nil
        needsDisplay = true
    }

    /// Oversized paste handles can start outside the image. Preserve their full pointer delta.
    private func dragImagePoint(_ point: CGPoint, using geometry: ImageDisplayGeometry) -> CGPoint? {
        if case .create? = dragOperation {
            return geometry.unboundedImagePoint(fromCanvasPoint: point)
        }
        if case .rotate? = dragOperation { return geometry.unboundedImagePoint(fromCanvasPoint: point) }
        if case let .transformPixels(_, _, _, _, session) = dragOperation, session is PixelMoveSession {
            return geometry.unboundedImagePoint(fromCanvasPoint: point)
        }
        if case let .transformPixels(_, original, _, _, session) = dragOperation, session is PixelPasteSession,
           session.rotationRadians != 0 || original.x < 0 || original.y < 0 || Double(original.maxX) > geometry.imageWidth || Double(original.maxY) > geometry.imageHeight {
            return geometry.unboundedImagePoint(fromCanvasPoint: point)
        }
        return geometry.clampedImagePoint(fromCanvasPoint: point)
    }

    private func updateSelection(
        to currentPoint: CGPoint,
        using geometry: ImageDisplayGeometry,
        maintainAspectRatio: Bool
    ) {
        guard let dragOperation else {
            return
        }

        switch dragOperation {
        case let .rotate(startAngle, initialRotation, center, session):
            let current = atan2(currentPoint.y - center.y, currentPoint.x - center.x)
            session.setRotation(radians: initialRotation + current - startAngle)
        case let .create(startPoint):
            if tool == .lassoSelection {
                if lassoPoints.isEmpty { lassoPoints.append(startPoint) }
                if let last = lassoPoints.last, hypot(last.x - currentPoint.x, last.y - currentPoint.y) >= 0.5 {
                    lassoPoints.append(currentPoint)
                }
                needsDisplay = true
                return
            }
            var endpoint = currentPoint
            if tool == .ellipseSelection && maintainAspectRatio {
                let dx = currentPoint.x - startPoint.x
                let dy = currentPoint.y - startPoint.y
                let diameter = min(abs(dx), abs(dy))
                endpoint = CGPoint(x: startPoint.x + (dx < 0 ? -diameter : diameter),
                                   y: startPoint.y + (dy < 0 ? -diameter : diameter))
            }
            let x = min(startPoint.x, endpoint.x)
            let y = min(startPoint.y, endpoint.y)
            let width = abs(endpoint.x - startPoint.x)
            let height = abs(endpoint.y - startPoint.y)

            guard let bounds = SelectionGeometry(width: Double(width), height: Double(height)) else {
                creationPreview = nil
                clearSelection()
                needsDisplay = true
                return
            }

            let selection = Selection(
                x: Double(x),
                y: Double(y),
                geometry: bounds,
                shape: tool == .ellipseSelection ? .ellipse : .rectangle
            )
            creationPreview = selection
            selectionManager.restoreSelection(selection.clipped(toImageWidth: geometry.imageWidth, height: geometry.imageHeight))
        case let .move(startPoint, selectionOrigin):
            selectionManager.moveSelection(
                toX: Double(selectionOrigin.x + currentPoint.x - startPoint.x),
                y: Double(selectionOrigin.y + currentPoint.y - startPoint.y),
                clampedToImageWidth: geometry.imageWidth,
                height: geometry.imageHeight
            )
        case let .resize(corner, startPoint, originalSelection):
            let originalCorner = originalSelection.point(at: corner)
            let resizedCorner = CGPoint(
                x: originalCorner.x + currentPoint.x - startPoint.x,
                y: originalCorner.y + currentPoint.y - startPoint.y
            )
            selectionManager.resizeSelection(
                from: corner,
                startingFrom: originalSelection,
                to: resizedCorner,
                maintainAspectRatio: maintainAspectRatio
            )
        case let .transformPixels(startPoint, original, outline, corner, session):
            let delta = PixelOffset(
                x: Int((currentPoint.x - startPoint.x).rounded()),
                y: Int((currentPoint.y - startPoint.y).rounded())
            )
            if let corner {
                if session.rotationRadians != 0 {
                    let angle = session.rotationRadians
                    let local = PixelOffset(x: Int((cos(angle) * Double(delta.x) + sin(angle) * Double(delta.y)).rounded()),
                                            y: Int((-sin(angle) * Double(delta.x) + cos(angle) * Double(delta.y)).rounded()))
                    session.resize(from: original, corner: corner, delta: local, maintainAspectRatio: maintainAspectRatio)
                    let resized = session.destinationRectangle
                    let left = corner == .topLeft || corner == .bottomLeft
                    let top = corner == .topLeft || corner == .topRight
                    // Keep the opposite rotated corner fixed in image space.
                    func anchor(_ rect: PixelRectangle) -> CGPoint {
                        let cx = Double(rect.x) + Double(rect.width) / 2
                        let cy = Double(rect.y) + Double(rect.height) / 2
                        let dx = (left ? 1.0 : -1.0) * Double(rect.width) / 2
                        let dy = (top ? 1.0 : -1.0) * Double(rect.height) / 2
                        return CGPoint(x: cx + cos(angle) * dx - sin(angle) * dy,
                                       y: cy + sin(angle) * dx + cos(angle) * dy)
                    }
                    let before = anchor(original), after = anchor(resized)
                    session.setOffset(byX: resized.x - session.initialRectangle.x + Int((before.x - after.x).rounded()),
                                      byY: resized.y - session.initialRectangle.y + Int((before.y - after.y).rounded()))
                } else {
                    session.resize(from: original, corner: corner, delta: delta, maintainAspectRatio: maintainAspectRatio)
                }
            } else {
                session.setOffset(
                    byX: original.x - session.initialRectangle.x + delta.x,
                    byY: original.y - session.initialRectangle.y + delta.y
                )
            }
            let rectangle = session.destinationRectangle
            if corner == nil && !(session is PixelPasteSession) {
                selectionManager.moveSelection(
                    toX: outline.x + Double(rectangle.x - original.x),
                    y: outline.y + Double(rectangle.y - original.y)
                )
            } else {
                selectionManager.createSelection(
                    x: Double(rectangle.x), y: Double(rectangle.y),
                    width: Double(rectangle.width), height: Double(rectangle.height),
                    shape: session is PixelPasteSession ? .rectangle : outline.shape
                )
            }
        case .pan:
            return
        }

        notifySelectionValueChanged()
        needsDisplay = true
    }

    /// Closes the freehand outline and stores points relative to its image-space bounds.
    private func finishLasso() {
        defer { lassoPoints.removeAll(keepingCapacity: true) }
        guard lassoPoints.count >= 3,
              let minX = lassoPoints.map(\.x).min(), let maxX = lassoPoints.map(\.x).max(),
              let minY = lassoPoints.map(\.y).min(), let maxY = lassoPoints.map(\.y).max(),
              maxX > minX, maxY > minY else { return }
        // Align bounds to the pixel rectangle used by editing operations.
        let left = floor(minX), top = floor(minY)
        let width = ceil(maxX) - left, height = ceil(maxY) - top
        let points = lassoPoints.map {
            CGPoint(x: ($0.x - left) / width, y: ($0.y - top) / height)
        }
        guard let bounds = SelectionGeometry(width: Double(width), height: Double(height)), let geometry = displayGeometry else { return }
        let selection = Selection(x: Double(left), y: Double(top), geometry: bounds, shape: .lasso(points))
        selectionManager.restoreSelection(selection.clipped(toImageWidth: geometry.imageWidth, height: geometry.imageHeight))
        notifySelectionValueChanged()
    }

    /// Maps normalized selection points into the flipped canvas rectangle.
    private func selectionPath(shape: SelectionShape, in rect: NSRect) -> NSBezierPath {
        switch shape {
        case let .mask(width, rows):
            let path = NSBezierPath()
            guard width > 0, !rows.isEmpty else { return path }
            let dx = rect.width / CGFloat(width), dy = rect.height / CGFloat(rows.count)
            func line(_ x1: Int, _ y1: Int, _ x2: Int, _ y2: Int) {
                path.move(to: CGPoint(x: rect.minX + CGFloat(x1) * dx, y: rect.maxY - CGFloat(y1) * dy))
                path.line(to: CGPoint(x: rect.minX + CGFloat(x2) * dx, y: rect.maxY - CGFloat(y2) * dy))
            }
            func exposed(_ spans: [Range<Int>], against neighbors: [Range<Int>], at y: Int) {
                for span in spans {
                    var start = span.lowerBound
                    for neighbor in neighbors where neighbor.upperBound > start && neighbor.lowerBound < span.upperBound {
                        if start < neighbor.lowerBound { line(start, y, min(neighbor.lowerBound, span.upperBound), y) }
                        start = max(start, neighbor.upperBound)
                    }
                    if start < span.upperBound { line(start, y, span.upperBound, y) }
                }
            }
            for row in rows.indices {
                for span in rows[row] {
                    line(span.lowerBound, row, span.lowerBound, row + 1)
                    line(span.upperBound, row, span.upperBound, row + 1)
                }
                exposed(rows[row], against: row > 0 ? rows[row - 1] : [], at: row)
                exposed(rows[row], against: row + 1 < rows.count ? rows[row + 1] : [], at: row + 1)
            }
            return path
        case .rectangle: return NSBezierPath(rect: rect)
        case .ellipse: return NSBezierPath(ovalIn: rect)
        case let .clippedEllipse(bounds):
            let ellipse = NSRect(x: rect.minX + bounds.minX * rect.width,
                                 y: rect.maxY - bounds.maxY * rect.height,
                                 width: bounds.width * rect.width, height: bounds.height * rect.height)
            let path = CGPath(ellipseIn: ellipse, transform: nil)
                .intersection(CGPath(rect: rect, transform: nil))
            return NSBezierPath(cgPath: path)
        case let .lasso(points):
            let path = NSBezierPath()
            for (index, point) in points.enumerated() {
                let mapped = CGPoint(x: rect.minX + point.x * rect.width, y: rect.maxY - point.y * rect.height)
                if index == 0 { path.move(to: mapped) } else { path.line(to: mapped) }
            }
            path.close()
            path.windingRule = .evenOdd
            if points.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }) { return path }
            let clipped = path.cgPath.intersection(CGPath(rect: rect, transform: nil), using: .evenOdd)
            return NSBezierPath(cgPath: clipped)
        }
    }

    /// Clips each cutout independently so overlaps remain empty. Transparent
    /// pixels reveal the lower layers, matching the committed replacement.
    private func drawActiveLayer(behind move: PixelMoveSession, using geometry: ImageDisplayGeometry) {
        let imageRect = NSRect(x: geometry.x, y: geometry.y, width: geometry.width, height: geometry.height)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        func exclude(_ rectangle: PixelRectangle, angle: Double = 0) {
            let path = NSBezierPath(rect: imageRect)
            let rect = canvasRect(for: rectangle, using: geometry)
            let cutout: NSBezierPath
            if let maskPath = move.shape.maskClipPath(in: rect) {
                cutout = NSBezierPath(cgPath: maskPath)
            } else {
                cutout = selectionPath(shape: move.shape, in: rect)
            }
            if angle != 0 {
                cutout.transform(using: canvasRotation(angle: -angle, center: CGPoint(x: rect.midX, y: rect.midY)))
            }
            path.append(cutout)
            path.windingRule = .evenOdd
            path.addClip()
        }

        exclude(move.sourceRectangle)
        // Floating pixels blend over the destination, including transparent samples.
        editableImage?.activeLayerOpacityPreviewImage.draw(
            in: imageRect,
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
    }

    /// Draws the original while resizing, then displays the destination samples at canvas zoom.
    private func drawFloatingPixels(_ session: FloatingPixelSession, using geometry: ImageDisplayGeometry) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: NSRect(x: geometry.x, y: geometry.y, width: geometry.width, height: geometry.height)).addClip()
        if session.isResized, session.resizedPreview == nil { NSGraphicsContext.current?.imageInterpolation = .high }
        let pixels = session.resizedPreview ?? session.image
        if session.rotationRadians != 0 {
            let rect = canvasRect(for: session.destinationRectangle, using: geometry)
            let context = NSGraphicsContext.current?.cgContext
            context?.translateBy(x: rect.midX, y: rect.midY)
            context?.rotate(by: -session.rotationRadians)
            context?.translateBy(x: -rect.midX, y: -rect.midY)
        }
        pixels.draw(
            in: canvasRect(for: session.destinationRectangle, using: geometry),
            from: .zero,
            operation: .sourceOver,
            fraction: editableImage?.activeLayerOpacity ?? 1
        )
    }

    private func canvasRect(for rectangle: PixelRectangle, using geometry: ImageDisplayGeometry) -> NSRect {
        let topLeft = geometry.canvasPoint(
            fromImagePoint: CGPoint(x: rectangle.x, y: rectangle.y)
        )
        let bottomRight = geometry.canvasPoint(
            fromImagePoint: CGPoint(x: rectangle.maxX, y: rectangle.maxY)
        )

        return NSRect(
            x: topLeft.x,
            y: bottomRight.y,
            width: bottomRight.x - topLeft.x,
            height: topLeft.y - bottomRight.y
        )
    }

    private func resizeHandleRect(
        for selection: Selection,
        at corner: SelectionCorner,
        using geometry: ImageDisplayGeometry
    ) -> NSRect {
        let handleCenter = geometry.canvasPoint(fromImagePoint: selection.point(at: corner))

        return NSRect(
            x: handleCenter.x - resizeHandleSize / 2,
            y: handleCenter.y - resizeHandleSize / 2,
            width: resizeHandleSize,
            height: resizeHandleSize
        )
    }

    private func resizeCorner(
        at canvasPoint: CGPoint,
        for selection: Selection,
        using geometry: ImageDisplayGeometry
    ) -> SelectionCorner? {
        // Overlapping handles must leave a move target in the middle of a tiny cutout.
        // Keep the full exterior of each handle available, including in the letterbox.
        if tool == .movePixels {
            let topLeft = geometry.canvasPoint(fromImagePoint: selection.point(at: .topLeft))
            let bottomRight = geometry.canvasPoint(fromImagePoint: selection.point(at: .bottomRight))
            let bounds = NSRect(x: topLeft.x, y: bottomRight.y,
                                width: bottomRight.x - topLeft.x, height: topLeft.y - bottomRight.y)
            if bounds.insetBy(dx: bounds.width / 4, dy: bounds.height / 4).contains(canvasPoint) {
                return nil
            }
        }
        var nearestCorner: (corner: SelectionCorner, distance: CGFloat)?

        for corner in SelectionCorner.allCases {
            let handleRect = resizeHandleRect(for: selection, at: corner, using: geometry)
            guard handleRect.contains(canvasPoint) else {
                continue
            }

            let deltaX = canvasPoint.x - handleRect.midX
            let deltaY = canvasPoint.y - handleRect.midY
            let distance = deltaX * deltaX + deltaY * deltaY

            if let currentNearest = nearestCorner {
                if distance < currentNearest.distance {
                    nearestCorner = (corner, distance)
                }
            } else {
                nearestCorner = (corner, distance)
            }
        }

        return nearestCorner?.corner
    }
}
