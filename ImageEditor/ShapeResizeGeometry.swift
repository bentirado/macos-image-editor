import AppKit

/// Shape handles in top-left image coordinates.
enum ShapeResizeHandle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    func point(in r: CGRect) -> CGPoint {
        switch self {
        case .topLeft: CGPoint(x: r.minX, y: r.minY)
        case .top: CGPoint(x: r.midX, y: r.minY)
        case .topRight: CGPoint(x: r.maxX, y: r.minY)
        case .right: CGPoint(x: r.maxX, y: r.midY)
        case .bottomRight: CGPoint(x: r.maxX, y: r.maxY)
        case .bottom: CGPoint(x: r.midX, y: r.maxY)
        case .bottomLeft: CGPoint(x: r.minX, y: r.maxY)
        case .left: CGPoint(x: r.minX, y: r.midY)
        }
    }
}

/// Resizes around the opposite edge or corner in image space.
enum ShapeResizeGeometry {
    static func resized(bounds: CGRect, handle: ShapeResizeHandle, to point: CGPoint, constrained: Bool) -> CGRect {
        guard point.x.isFinite, point.y.isFinite, !bounds.isNull, !bounds.isInfinite else { return bounds }
        let left = [.topLeft, .left, .bottomLeft].contains(handle)
        let right = [.topRight, .right, .bottomRight].contains(handle)
        let top = [.topLeft, .top, .topRight].contains(handle)
        let bottom = [.bottomLeft, .bottom, .bottomRight].contains(handle)
        var x0 = left ? point.x : bounds.minX
        var x1 = right ? point.x : bounds.maxX
        var y0 = top ? point.y : bounds.minY
        var y1 = bottom ? point.y : bounds.maxY
        if constrained, (left || right), (top || bottom), bounds.width > 0, bounds.height > 0 {
            let anchorX = left ? bounds.maxX : bounds.minX
            let anchorY = top ? bounds.maxY : bounds.minY
            let dx = point.x - anchorX, dy = point.y - anchorY
            let scale = max(abs(dx) / bounds.width, abs(dy) / bounds.height)
            let x = anchorX + (dx < 0 ? -1 : 1) * bounds.width * scale
            let y = anchorY + (dy < 0 ? -1 : 1) * bounds.height * scale
            if left { x0 = x } else { x1 = x }
            if top { y0 = y } else { y1 = y }
        }
        return CGRect(x: min(x0,x1), y: min(y0,y1), width: abs(x1-x0), height: abs(y1-y0))
    }
}
