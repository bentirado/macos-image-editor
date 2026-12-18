import Foundation

/// The boundary used to select pixels within the selection bounds.
enum SelectionShape: Equatable {
    case rectangle
    case ellipse

    /// Returns the inclusive pixel-center span of an ellipse on one local row.
    func pixelSpan(row: Int, width: Int, height: Int) -> Range<Int> {
        guard width > 0, height > 0, row >= 0, row < height else { return 0..<0 }
        guard self == .ellipse else { return 0..<width }
        let dy = (Double(row) + 0.5 - Double(height) / 2) / (Double(height) / 2)
        let radius = Double(width) / 2 * sqrt(max(0, 1 - dy * dy))
        let left = max(0, Int(ceil(Double(width) / 2 - radius - 0.5)))
        let right = min(width, Int(floor(Double(width) / 2 + radius - 0.5)) + 1)
        return left..<max(left, right)
    }
}

/// The four corner handles that can resize a selection boundary.
enum SelectionCorner: CaseIterable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
}

/// A selection boundary whose position and dimensions are in image space.
/// The origin is at the image's top-left corner.
struct Selection {
    
    let x: Double
    let y: Double
    let geometry: SelectionGeometry
    var shape: SelectionShape = .rectangle

    /// Returns whether an image-space point lies inside or on this boundary.
    func contains(imagePoint point: CGPoint) -> Bool {
        let pointX = Double(point.x)
        let pointY = Double(point.y)

        guard pointX >= x
            && pointX <= x + geometry.width
            && pointY >= y
            && pointY <= y + geometry.height else { return false }
        guard shape == .ellipse else { return true }
        let dx = (pointX - x - geometry.width / 2) / (geometry.width / 2)
        let dy = (pointY - y - geometry.height / 2) / (geometry.height / 2)
        return dx * dx + dy * dy <= 1
    }

    /// Returns the image-space position of a resize corner.
    func point(at corner: SelectionCorner) -> CGPoint {
        switch corner {
        case .topLeft:
            CGPoint(x: x, y: y)
        case .topRight:
            CGPoint(x: x + geometry.width, y: y)
        case .bottomLeft:
            CGPoint(x: x, y: y + geometry.height)
        case .bottomRight:
            CGPoint(x: x + geometry.width, y: y + geometry.height)
        }
    }

    /// Resizes this boundary from a corner while keeping the opposite corner fixed.
    func resized(
        from corner: SelectionCorner,
        to point: CGPoint,
        maintainAspectRatio: Bool
    ) -> Selection? {
        let anchor: CGPoint
        let adjustsLeftEdge: Bool
        let adjustsTopEdge: Bool

        switch corner {
        case .topLeft:
            anchor = self.point(at: .bottomRight)
            adjustsLeftEdge = true
            adjustsTopEdge = true
        case .topRight:
            anchor = self.point(at: .bottomLeft)
            adjustsLeftEdge = false
            adjustsTopEdge = true
        case .bottomLeft:
            anchor = self.point(at: .topRight)
            adjustsLeftEdge = true
            adjustsTopEdge = false
        case .bottomRight:
            anchor = self.point(at: .topLeft)
            adjustsLeftEdge = false
            adjustsTopEdge = false
        }

        let pointX = Double(point.x)
        let pointY = Double(point.y)
        let anchorX = Double(anchor.x)
        let anchorY = Double(anchor.y)

        guard (adjustsLeftEdge ? pointX < anchorX : pointX > anchorX),
              (adjustsTopEdge ? pointY < anchorY : pointY > anchorY),
              let resizedGeometry = geometry.resized(
                toWidth: abs(pointX - anchorX),
                height: abs(pointY - anchorY),
                maintainAspectRatio: maintainAspectRatio
              ) else {
            return nil
        }

        let resizedX = adjustsLeftEdge ? anchorX - resizedGeometry.width : anchorX
        let resizedY = adjustsTopEdge ? anchorY - resizedGeometry.height : anchorY

        return Selection(x: resizedX, y: resizedY, geometry: resizedGeometry, shape: shape)
    }
}
