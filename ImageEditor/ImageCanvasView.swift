import AppKit
import os.signpost

private let canvasPerformanceLog = OSLog(subsystem: "ImageEditor", category: "Canvas")

/// Draws the editable image and routes pointer input to selection or pixel movement.
final class ImageCanvasView: NSView {
    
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
            needsDisplay = true
        }
    }

    var editableImage: EditableImage? {
        didSet {
            if oldValue !== editableImage {
                clearSelection()
                dragOperation = nil
                lastAppliedSelectionRestoreVersion = editableImage?.selectionRestoreVersion ?? 0
            }
            needsDisplay = true
        }
    }
    var onSelectionChange: ((Selection?) -> Void)?
    var tool: CanvasTool = .selection
    
    private let selectionManager = SelectionManager()
    private enum DragOperation {
        case create(startPoint: CGPoint)
        case move(startPoint: CGPoint, selectionOrigin: CGPoint)
        case resize(corner: SelectionCorner, startPoint: CGPoint, originalSelection: Selection)
        case movePixels(
            startPoint: CGPoint,
            selection: Selection,
            session: PixelMoveSession,
            startingOffset: PixelOffset
        )
        case movePaste(startPoint: CGPoint, session: PixelPasteSession, startingOffset: PixelOffset)
        case pan(startPoint: CGPoint, startingOffset: CGPoint)
    }

    private let resizeHandleSize: CGFloat = 8
    private var dragOperation: DragOperation?
    private var spacebarIsDown = false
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

    private var pixelMovePreview: PixelMoveSession? {
        if case let .movePixels(_, _, session, _) = dragOperation {
            return session
        }
        return floatingPixelMove
    }

    private var pixelPastePreview: PixelPasteSession? {
        if case let .movePaste(_, session, _) = dragOperation {
            return session
        }
        return editableImage?.floatingPixelPaste
    }

    private var displayGeometry: ImageDisplayGeometry? {
        guard image != nil else {
            return nil
        }
        return viewport?.geometry
    }

    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        updateViewportDimensions()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, editableImage?.floatingPixelPaste != nil {
            editableImage?.cancelFloatingPixelPaste()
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
        selectionManager.restoreSelection(editableImage.selectionAfterHistoryAction)
        notifySelectionValueChanged()
        needsDisplay = true
    }
    
    override func draw(_ dirtyRect: NSRect) {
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
                session.offset == PixelOffset(x: 0, y: 0) ? nil : session
            }
            : nil
        let imageToDraw: NSImage?
        if let pixelMovePreview {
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
            
            imageToDraw.draw(
                in: imageRect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
        }

        if let pixelMovePreview, let geometry = displayGeometry {
            drawPixelMovePreview(pixelMovePreview, using: geometry)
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
            pixelPastePreview.image.draw(
                in: canvasRect(for: pixelPastePreview.destinationRectangle, using: geometry),
                from: .zero,
                operation: .sourceOver,
                fraction: 1
            )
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

        let path = NSBezierPath(rect: rect)

        NSColor.controlAccentColor.setStroke()
        path.lineWidth = 2
        path.stroke()

        for corner in SelectionCorner.allCases {
            let handleRect = resizeHandleRect(for: selection, at: corner, using: geometry)
            NSColor.controlBackgroundColor.setFill()
            NSBezierPath(rect: handleRect).fill()
            NSColor.controlAccentColor.setStroke()
            NSBezierPath(rect: handleRect).stroke()
        }
    }
    
    override func mouseDown(with event: NSEvent) {
        dragOperation = nil
        window?.makeFirstResponder(self)
        let canvasPoint = convert(event.locationInWindow, from: nil)
        if spacebarIsDown, let viewport {
            dragOperation = .pan(startPoint: canvasPoint, startingOffset: viewport.panOffset)
            return
        }

        guard let geometry = displayGeometry else {
            dragOperation = nil
            return
        }

        guard let imagePoint = geometry.imagePoint(fromCanvasPoint: canvasPoint) else {
            dragOperation = nil
            return
        }

        if tool == .movePixels {
            if let session = editableImage?.floatingPixelPaste {
                let rectangle = session.destinationRectangle
                guard imagePoint.x >= CGFloat(rectangle.x), imagePoint.x <= CGFloat(rectangle.maxX),
                      imagePoint.y >= CGFloat(rectangle.y), imagePoint.y <= CGFloat(rectangle.maxY) else {
                    return
                }
                dragOperation = .movePaste(
                    startPoint: imagePoint,
                    session: session,
                    startingOffset: session.offset
                )
                return
            }

            guard let selection = selectionManager.selection,
                  selection.contains(imagePoint: imagePoint) else {
                return
            }

            guard let session = floatingPixelMove ?? editableImage?.beginPixelMove(in: selection) else {
                return
            }
            dragOperation = .movePixels(
                startPoint: imagePoint,
                selection: selection,
                session: session,
                startingOffset: session.offset
            )
            return
        }

        if editableImage?.floatingPixelPaste != nil {
            guard editableImage?.commitFloatingPixelPaste() == true else {
                return
            }
            clearSelection()
            dragOperation = .create(startPoint: imagePoint)
            needsDisplay = true
            return
        }

        if floatingPixelMove != nil {
            guard editableImage?.commitFloatingPixelMove() == true else {
                return
            }
            clearSelection()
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
    
    override func mouseDragged(with event: NSEvent) {
        let signpostID = OSSignpostID(log: canvasPerformanceLog)
        os_signpost(.begin, log: canvasPerformanceLog, name: "Drag Event", signpostID: signpostID)
        defer {
            os_signpost(.end, log: canvasPerformanceLog, name: "Drag Event", signpostID: signpostID)
        }

        let canvasPoint = convert(event.locationInWindow, from: nil)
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

        guard let imagePoint = geometry.clampedImagePoint(fromCanvasPoint: canvasPoint) else {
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
        if case let .pan(startPoint, startingOffset) = dragOperation {
            viewport?.setPanOffset(
                CGPoint(
                    x: startingOffset.x + canvasPoint.x - startPoint.x,
                    y: startingOffset.y + canvasPoint.y - startPoint.y
                )
            )
            dragOperation = nil
            needsDisplay = true
            return
        }

        guard let geometry = displayGeometry else {
            dragOperation = nil
            return
        }

        let isPixelMove: Bool
        if case .movePixels = dragOperation {
            isPixelMove = true
        } else if case .movePaste = dragOperation {
            isPixelMove = true
        } else {
            isPixelMove = false
        }

        if let imagePoint = geometry.clampedImagePoint(fromCanvasPoint: canvasPoint) {
            updateSelection(
                to: imagePoint,
                using: geometry,
                maintainAspectRatio: event.modifierFlags.contains(.shift)
            )
        }

        if case let .movePixels(_, _, session, _) = dragOperation {
            editableImage?.setFloatingPixelMove(
                session.offset == PixelOffset(x: 0, y: 0) ? nil : session
            )
            needsDisplay = true
        } else if case let .movePaste(_, session, _) = dragOperation {
            editableImage?.setFloatingPixelPaste(session)
            needsDisplay = true
        }

        dragOperation = nil
        if !isPixelMove {
            needsDisplay = true
        }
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
        case let .create(startPoint):
            let x = min(startPoint.x, currentPoint.x)
            let y = min(startPoint.y, currentPoint.y)
            let width = abs(currentPoint.x - startPoint.x)
            let height = abs(currentPoint.y - startPoint.y)

            guard width > 0, height > 0 else {
                return
            }

            selectionManager.createSelection(
                x: Double(x),
                y: Double(y),
                width: Double(width),
                height: Double(height)
            )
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
        case let .movePixels(startPoint, originalSelection, session, startingOffset):
            let deltaX = Int((currentPoint.x - startPoint.x).rounded())
            let deltaY = Int((currentPoint.y - startPoint.y).rounded())
            let offset = session.setOffset(
                byX: startingOffset.x + deltaX,
                byY: startingOffset.y + deltaY
            )
            selectionManager.moveSelection(
                toX: originalSelection.x + Double(offset.x - startingOffset.x),
                y: originalSelection.y + Double(offset.y - startingOffset.y),
                clampedToImageWidth: geometry.imageWidth,
                height: geometry.imageHeight
            )
        case let .movePaste(startPoint, session, startingOffset):
            let deltaX = Int((currentPoint.x - startPoint.x).rounded())
            let deltaY = Int((currentPoint.y - startPoint.y).rounded())
            _ = session.setOffset(
                byX: startingOffset.x + deltaX,
                byY: startingOffset.y + deltaY
            )
            let rectangle = session.destinationRectangle
            selectionManager.createSelection(
                x: Double(rectangle.x),
                y: Double(rectangle.y),
                width: Double(rectangle.width),
                height: Double(rectangle.height)
            )
        case .pan:
            return
        }

        notifySelectionValueChanged()
        needsDisplay = true
    }

    private func drawPixelMovePreview(_ session: PixelMoveSession, using geometry: ImageDisplayGeometry) {
        guard session.offset != PixelOffset(x: 0, y: 0) else {
            return
        }

        session.image.draw(
            in: canvasRect(for: session.destinationRectangle, using: geometry),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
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
