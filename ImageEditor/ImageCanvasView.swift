import AppKit

/// Draws the editable image and selection boundary and routes pointer input to
/// the active boundary or pixel-movement tool.
final class ImageCanvasView: NSView {
    
    var image: NSImage? {
        didSet {
            needsDisplay = true
        }
    }

    var imagePixelSize: CGSize? {
        didSet {
            needsDisplay = true
        }
    }

    var editableImage: EditableImage? {
        didSet {
            if oldValue !== editableImage {
                undoManager?.removeAllActions()
                pixelMoveUndoHistory.removeAll()
                selectionManager.clearSelection()
                dragOperation = nil
                floatingPixelMove = nil
            }
            needsDisplay = true
        }
    }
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
    }

    private let resizeHandleSize: CGFloat = 8
    private let pixelMoveUndoHistory = PixelMoveUndoHistory(
        memoryLimitInBytes: PixelMoveUndoHistory.defaultMemoryLimitInBytes
    )
    private var dragOperation: DragOperation?
    private var floatingPixelMove: PixelMoveSession?

    private var displayGeometry: ImageDisplayGeometry? {
        guard image != nil, let imagePixelSize else {
            return nil
        }

        return ImageDisplayGeometry(
            canvasWidth: bounds.width,
            canvasHeight: bounds.height,
            imageWidth: imagePixelSize.width,
            imageHeight: imagePixelSize.height
        )
    }
    
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        
        NSColor.controlBackgroundColor.setFill()
        dirtyRect.fill()
        
        if let imageToDraw = editableImage?.nsImage ?? image,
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

        if let geometry = displayGeometry {
            if case let .movePixels(_, _, session, _) = dragOperation {
                drawPixelMovePreview(session, using: geometry)
            } else if let floatingPixelMove {
                drawPixelMovePreview(floatingPixelMove, using: geometry)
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

        let rect = canvasRect(for: selection, using: geometry)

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
        guard let geometry = displayGeometry else {
            dragOperation = nil
            return
        }

        let canvasPoint = convert(event.locationInWindow, from: nil)
        guard let imagePoint = geometry.imagePoint(fromCanvasPoint: canvasPoint) else {
            dragOperation = nil
            return
        }

        if tool == .movePixels {
            guard let selection = selectionManager.selection,
                  selection.contains(imagePoint: imagePoint) else {
                dragOperation = nil
                return
            }

            let session: PixelMoveSession
            if let floatingPixelMove {
                session = floatingPixelMove
            } else if let newSession = editableImage?.beginPixelMove(in: selection) {
                session = newSession
            } else {
                dragOperation = nil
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

        if let floatingPixelMove {
            guard editableImage?.compositePixelMove(floatingPixelMove) == true else {
                return
            }
            pixelMoveUndoHistory.enforceMemoryLimit()
            updateUndoManagerLimit()
            self.floatingPixelMove = nil
            needsDisplay = true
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
                dragOperation = .create(startPoint: imagePoint)
            }
        } else {
            dragOperation = .create(startPoint: imagePoint)
        }
    }
    
    override func mouseDragged(with event: NSEvent) {
        guard let geometry = displayGeometry else {
            return
        }

        let canvasPoint = convert(event.locationInWindow, from: nil)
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
        guard let geometry = displayGeometry else {
            dragOperation = nil
            return
        }

        let isPixelMove: Bool
        if case .movePixels = dragOperation {
            isPixelMove = true
        } else {
            isPixelMove = false
        }

        let canvasPoint = convert(event.locationInWindow, from: nil)
        if let imagePoint = geometry.clampedImagePoint(fromCanvasPoint: canvasPoint) {
            updateSelection(
                to: imagePoint,
                using: geometry,
                maintainAspectRatio: event.modifierFlags.contains(.shift)
            )
        }

        if case let .movePixels(_, _, session, _) = dragOperation {
            floatingPixelMove = session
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
            let previousSelection = selectionManager.selection ?? originalSelection
            let previousDestination = session.destinationRectangle
            let deltaX = Int((currentPoint.x - startPoint.x).rounded())
            let deltaY = Int((currentPoint.y - startPoint.y).rounded())
            var offset = session.setOffset(
                byX: startingOffset.x + deltaX,
                byY: startingOffset.y + deltaY
            )
            let shouldRegisterUndo = !session.sourceHasBeenRemoved

            guard editableImage?.removePixelMoveSource(session) == true else {
                offset = session.setOffset(byX: startingOffset.x, byY: startingOffset.y)
                selectionManager.moveSelection(
                    toX: originalSelection.x,
                    y: originalSelection.y,
                    clampedToImageWidth: geometry.imageWidth,
                    height: geometry.imageHeight
                )
                needsDisplay = true
                return
            }
            if shouldRegisterUndo, let undoManager {
                registerUndo(for: session, originalSelection: originalSelection, with: undoManager)
            }

            let selectionDeltaX = offset.x - startingOffset.x
            let selectionDeltaY = offset.y - startingOffset.y
            selectionManager.moveSelection(
                toX: originalSelection.x + Double(selectionDeltaX),
                y: originalSelection.y + Double(selectionDeltaY),
                clampedToImageWidth: geometry.imageWidth,
                height: geometry.imageHeight
            )

            let currentSelection = selectionManager.selection ?? originalSelection
            var dirtyRect = NSRect.null
            for rect in [
                canvasRect(for: session.sourceRectangle, using: geometry),
                canvasRect(for: previousDestination, using: geometry),
                canvasRect(for: session.destinationRectangle, using: geometry),
                canvasRect(for: previousSelection, using: geometry),
                canvasRect(for: currentSelection, using: geometry)
            ] {
                dirtyRect = dirtyRect.union(rect)
            }
            setNeedsDisplay(dirtyRect.insetBy(dx: -resizeHandleSize, dy: -resizeHandleSize).intersection(bounds))
            return
        }

        needsDisplay = true
    }

    private func drawPixelMovePreview(_ session: PixelMoveSession, using geometry: ImageDisplayGeometry) {
        session.nsImage.draw(
            in: canvasRect(for: session.destinationRectangle, using: geometry),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
    }

    private func registerUndo(
        for session: PixelMoveSession,
        originalSelection: Selection,
        with undoManager: UndoManager
    ) {
        pixelMoveUndoHistory.record(session)
        updateUndoManagerLimit(using: undoManager)
        registerUndoAction(for: session, originalSelection: originalSelection, with: undoManager)
    }

    private func registerUndoAction(
        for session: PixelMoveSession,
        originalSelection: Selection,
        with undoManager: UndoManager
    ) {
        undoManager.registerUndo(withTarget: self) { target in
            guard let editableImage = target.editableImage,
                  editableImage.undoPixelMove(session) else {
                return
            }

            target.pixelMoveUndoHistory.didUndo()
            let selectionForRedo = target.selectionManager.selection
            target.floatingPixelMove = nil
            target.selectionManager.restoreSelection(originalSelection)
            target.dragOperation = nil
            target.needsDisplay = true
            target.registerRedo(
                for: session,
                selection: selectionForRedo,
                originalSelection: originalSelection,
                with: undoManager
            )
        }
        undoManager.setActionName("Move Pixels")
        updateUndoManagerLimit(using: undoManager)
    }

    private func registerRedo(
        for session: PixelMoveSession,
        selection: Selection?,
        originalSelection: Selection,
        with undoManager: UndoManager
    ) {
        undoManager.registerUndo(withTarget: self) { target in
            guard let editableImage = target.editableImage,
                  editableImage.redoPixelMove(session) else {
                return
            }

            target.pixelMoveUndoHistory.didRedo()
            target.floatingPixelMove = session.hasBeenCommitted ? nil : session
            target.selectionManager.restoreSelection(selection)
            target.dragOperation = nil
            target.needsDisplay = true
            target.registerUndoAction(
                for: session,
                originalSelection: originalSelection,
                with: undoManager
            )
        }
        undoManager.setActionName("Move Pixels")
        updateUndoManagerLimit(using: undoManager)
    }

    private func updateUndoManagerLimit(using manager: UndoManager? = nil) {
        guard let manager = manager ?? undoManager else {
            return
        }
        manager.levelsOfUndo = max(1, pixelMoveUndoHistory.sessions.count)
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

    private func canvasRect(for selection: Selection, using geometry: ImageDisplayGeometry) -> NSRect {
        let topLeft = geometry.canvasPoint(
            fromImagePoint: CGPoint(x: selection.x, y: selection.y)
        )
        let bottomRight = geometry.canvasPoint(
            fromImagePoint: CGPoint(
                x: selection.x + selection.geometry.width,
                y: selection.y + selection.geometry.height
            )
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
