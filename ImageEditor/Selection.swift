import Foundation
import CoreGraphics

/// The boundary used to select pixels within the selection bounds.
enum SelectionShape: Equatable {
    case rectangle
    case ellipse
    /// An ellipse whose original bounds extend beyond the selection bounds, in normalized coordinates.
    case clippedEllipse(CGRect)
    /// A closed polygon with points normalized to the selection's bounds.
    case lasso([CGPoint])
    /// Pixel-center membership in local top-left rows, scaled with the boundary.
    case mask(width: Int, rows: [[Range<Int>]])

    /// Returns a filled canvas-space cutout for a mask, preserving its holes.
    /// The canvas rectangle uses AppKit's upward Y axis.
    func maskClipPath(in rect: CGRect) -> CGPath? {
        guard case let .mask(width, rows) = self, width > 0, !rows.isEmpty,
              rect.width > 0, rect.height > 0 else { return nil }
        let path = CGMutablePath()
        let dx = rect.width / CGFloat(width)
        let dy = rect.height / CGFloat(rows.count)
        for (row, spans) in rows.enumerated() {
            for span in spans {
                let left = max(0, span.lowerBound)
                let right = min(width, span.upperBound)
                guard left < right else { continue }
                path.addRect(CGRect(x: rect.minX + CGFloat(left) * dx,
                                    y: rect.maxY - CGFloat(row + 1) * dy,
                                    width: CGFloat(right - left) * dx, height: dy))
            }
        }
        return path
    }

    /// Returns the selected pixel-center spans on a local row.
    func pixelSpans(row: Int, width: Int, height: Int) -> [Range<Int>] {
        guard width > 0, height > 0, row >= 0, row < height else { return [] }
        if case let .mask(originalWidth, rows) = self {
            guard originalWidth > 0, !rows.isEmpty else { return [] }
            let sourceRow = min(rows.count - 1, Int((Double(row) + 0.5) * Double(rows.count) / Double(height)))
            return rows[sourceRow].compactMap { span in
                let left = max(0, min(width, Int(ceil(Double(span.lowerBound) * Double(width) / Double(originalWidth) - 0.5))))
                let right = max(left, min(width, Int(ceil(Double(span.upperBound) * Double(width) / Double(originalWidth) - 0.5))))
                return left < right ? left..<right : nil
            }
        }
        if case let .clippedEllipse(rect) = self {
            let y = (Double(row) + 0.5) / Double(height)
            guard rect.width > 0, rect.height > 0 else { return [] }
            let dy = (y - rect.midY) / (rect.height / 2)
            guard abs(dy) <= 1 else { return [] }
            let radius = rect.width / 2 * sqrt(max(0, 1 - dy * dy))
            let left = max(0, min(width, Int(ceil((rect.midX - radius) * Double(width) - 0.5))))
            let right = max(left, min(width, Int(floor((rect.midX + radius) * Double(width) - 0.5)) + 1))
            return left < right ? [left..<right] : []
        }
        guard case let .lasso(points) = self else {
            let span = pixelSpan(row: row, width: width, height: height)
            return span.isEmpty ? [] : [span]
        }
        let y = (Double(row) + 0.5) / Double(height)
        guard points.count >= 3 else { return [] }
        var crossings: [Double] = []
        var previous = points[points.count - 1]
        for point in points {
            if (Double(previous.y) > y) != (Double(point.y) > y) {
                let x = Double(previous.x) + (y - Double(previous.y)) *
                    (Double(point.x) - Double(previous.x)) / (Double(point.y) - Double(previous.y))
                if x.isFinite { crossings.append(x) }
            }
            previous = point
        }
        crossings.sort()
        var spans: [Range<Int>] = []
        for index in stride(from: 0, to: crossings.count - crossings.count % 2, by: 2) {
            let left = max(0, min(width, Int(ceil(max(0, min(1, crossings[index])) * Double(width) - 0.5))))
            let right = max(left, min(width, Int(ceil(max(0, min(1, crossings[index + 1])) * Double(width) - 0.5))))
            if left < right { spans.append(left..<right) }
        }
        return spans
    }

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

    /// Intersects the selection with the image, preserving the original shape's membership.
    func clipped(toImageWidth width: Double, height: Double) -> Selection? {
        guard width.isFinite, height.isFinite, width > 0, height > 0,
              x.isFinite, y.isFinite else { return nil }
        let left = max(0, x), top = max(0, y)
        let right = min(width, x + geometry.width), bottom = min(height, y + geometry.height)
        guard let bounds = SelectionGeometry(width: right - left, height: bottom - top) else { return nil }
        if left == x, top == y, right == x + geometry.width, bottom == y + geometry.height { return self }
        func remap(_ point: CGPoint) -> CGPoint {
            CGPoint(x: (x + point.x * geometry.width - left) / bounds.width,
                    y: (y + point.y * geometry.height - top) / bounds.height)
        }
        let clippedShape: SelectionShape
        switch shape {
        case .rectangle: clippedShape = .rectangle
        case .ellipse:
            let origin = remap(.zero)
            clippedShape = .clippedEllipse(CGRect(x: origin.x, y: origin.y, width: geometry.width / bounds.width, height: geometry.height / bounds.height))
        case let .clippedEllipse(rect):
            let origin = remap(rect.origin)
            clippedShape = .clippedEllipse(CGRect(x: origin.x, y: origin.y, width: rect.width * geometry.width / bounds.width, height: rect.height * geometry.height / bounds.height))
        case let .lasso(points): clippedShape = .lasso(points.map(remap))
        case .mask:
            let originalWidth = Int(geometry.width.rounded()), originalHeight = Int(geometry.height.rounded())
            let clippedWidth = Int((right - left).rounded()), clippedHeight = Int((bottom - top).rounded())
            guard originalWidth > 0, originalHeight > 0, clippedWidth > 0, clippedHeight > 0 else { return nil }
            let offsetX = Int((left - x).rounded()), offsetY = Int((top - y).rounded())
            let rows = (0..<clippedHeight).map { row -> [Range<Int>] in
                shape.pixelSpans(row: row + offsetY, width: originalWidth, height: originalHeight).compactMap { span in
                    let a = max(0, span.lowerBound - offsetX), b = min(clippedWidth, span.upperBound - offsetX)
                    return a < b ? a..<b : nil
                }
            }
            guard rows.contains(where: { !$0.isEmpty }) else { return nil }
            clippedShape = .mask(width: clippedWidth, rows: rows)
        }
        if case let .clippedEllipse(rect) = clippedShape {
            let dx = max(0, max(-rect.midX, rect.midX - 1)) / (rect.width / 2)
            let dy = max(0, max(-rect.midY, rect.midY - 1)) / (rect.height / 2)
            guard dx * dx + dy * dy < 1 else { return nil }
        }
        if case let .lasso(points) = clippedShape {
            guard let first = points.first, points.count >= 3 else { return nil }
            let path = CGMutablePath()
            path.move(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
            path.closeSubpath()
            guard !path.intersection(CGPath(rect: CGRect(x: 0, y: 0, width: 1, height: 1), transform: nil), using: .evenOdd).isEmpty else { return nil }
        }
        return Selection(x: left, y: top, geometry: bounds, shape: clippedShape)
    }

    /// Returns whether an image-space point lies inside or on this boundary.
    func contains(imagePoint point: CGPoint) -> Bool {
        let pointX = Double(point.x)
        let pointY = Double(point.y)

        guard pointX >= x
            && pointX <= x + geometry.width
            && pointY >= y
            && pointY <= y + geometry.height else { return false }
        if case let .clippedEllipse(rect) = shape {
            guard rect.width > 0, rect.height > 0 else { return false }
            let dx = ((pointX - x) / geometry.width - rect.midX) / (rect.width / 2)
            let dy = ((pointY - y) / geometry.height - rect.midY) / (rect.height / 2)
            return dx * dx + dy * dy <= 1
        }
        if case let .lasso(points) = shape {
            let p = CGPoint(x: (pointX - x) / geometry.width, y: (pointY - y) / geometry.height)
            guard points.count >= 3 else { return false }
            var inside = false
            var previous = points[points.count - 1]
            for current in points {
                if (current.y > p.y) != (previous.y > p.y),
                   p.x < (previous.x - current.x) * (p.y - current.y) / (previous.y - current.y) + current.x {
                    inside.toggle()
                }
                previous = current
            }
            return inside
        }
        if case .mask = shape {
            let width = Int(geometry.width.rounded()), height = Int(geometry.height.rounded())
            guard width > 0, height > 0 else { return false }
            let column = Int(floor(pointX - x)), row = Int(floor(pointY - y))
            return shape.pixelSpans(row: row, width: width, height: height).contains { $0.contains(column) }
        }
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
