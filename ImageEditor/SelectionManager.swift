import Foundation

final class SelectionManager {
    
    private(set) var selection: Selection?
    
    func createSelection(
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        shape: SelectionShape = .rectangle
    ) {
        guard let geometry = SelectionGeometry(width: width, height: height) else {
            return
        }
        
        selection = Selection(x: x, y: y, geometry: geometry, shape: shape)
    }
    
    func moveSelection(toX x: Double, y: Double) {
        guard let currentSelection = selection else {
            return
        }
        
        selection = Selection(x: x, y: y, geometry: currentSelection.geometry, shape: currentSelection.shape)
    }

    /// Moves the selection while keeping its full boundary inside the image.
    func moveSelection(
        toX x: Double,
        y: Double,
        clampedToImageWidth imageWidth: Double,
        height imageHeight: Double
    ) {
        guard let currentSelection = selection,
              x.isFinite,
              y.isFinite,
              imageWidth.isFinite,
              imageHeight.isFinite,
              imageWidth > 0,
              imageHeight > 0,
              currentSelection.geometry.width <= imageWidth,
              currentSelection.geometry.height <= imageHeight else {
            return
        }

        let clampedX = min(max(x, 0), imageWidth - currentSelection.geometry.width)
        let clampedY = min(max(y, 0), imageHeight - currentSelection.geometry.height)
        selection = Selection(x: clampedX, y: clampedY, geometry: currentSelection.geometry, shape: currentSelection.shape)
    }
    
    func clearSelection() {
        selection = nil
    }

    /// Replaces the current outline with the pixel bounds restored by history.
    func restoreSelection(_ selection: Selection?) {
        self.selection = selection
    }
    
    func resizeSelection(
        toWidth newWidth: Double,
        maintainAspectRatio: Bool
    ) {
        guard let currentSelection = selection,
              let resizedGeometry = currentSelection.geometry.resized(toWidth: newWidth, maintainAspectRatio: maintainAspectRatio) else {
            return
        }
        
        selection = Selection(x: currentSelection.x, y: currentSelection.y, geometry: resizedGeometry, shape: currentSelection.shape)
    }

    /// Updates the selection dimensions while preserving its image-space origin.
    func resizeSelection(toWidth newWidth: Double, height newHeight: Double) {
        guard let currentSelection = selection,
              let resizedGeometry = currentSelection.geometry.resized(
                toWidth: newWidth,
                height: newHeight,
                maintainAspectRatio: false
              ) else {
            return
        }

        selection = Selection(
            x: currentSelection.x,
            y: currentSelection.y,
            geometry: resizedGeometry,
            shape: currentSelection.shape
        )
    }

    /// Resizes from a corner relative to the selection at the start of the drag.
    func resizeSelection(
        from corner: SelectionCorner,
        startingFrom originalSelection: Selection,
        to point: CGPoint,
        maintainAspectRatio: Bool
    ) {
        guard selection != nil,
              let resizedSelection = originalSelection.resized(
                from: corner,
                to: point,
                maintainAspectRatio: maintainAspectRatio
              ) else {
            return
        }

        selection = resizedSelection
    }
}

