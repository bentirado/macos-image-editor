import AppKit

/// Stroke patterns for the line tool.
enum LineStyle: String, CaseIterable {
    case solid, dashed, dotted
}

/// Arrow decorations drawn at either end of a line.
enum LineCap: String, CaseIterable {
    case none, filledArrow, openArrow

    var title: String {
        switch self {
        case .none: "None"
        case .filledArrow: "Filled Arrow"
        case .openArrow: "Open Arrow"
        }
    }
}

/// Width and curve point count are measured in image pixels and points respectively.
struct LineSettings: Equatable {
    var width: Double = 3
    var style: LineStyle = .solid
    var startCap: LineCap = .none
    var endCap: LineCap = .none
    var curvePointCount: Int = 1
}

/// Rasterizes an interpolating line in top-left image coordinates into straight RGBA.
enum RasterLine {
    /// Includes the extrema between handles as well as the handles themselves.
    static func bounds(points: [CGPoint]) -> CGRect? {
        guard let first = points.first, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        var bounds = CGRect(origin: first, size: .zero)
        for point in points.dropFirst() {
            bounds = bounds.union(CGRect(origin: point, size: .zero))
        }
        let curve = path(points: points).boundingBoxOfPath
        if !curve.isNull && !curve.isInfinite { bounds = bounds.union(curve) }
        return bounds
    }
    /// Samples the same interpolating cubic used by the path when handles are added or removed.
    static func point(on points: [CGPoint], at fraction: Double) -> CGPoint {
        guard let first = points.first else { return .zero }
        guard points.count > 1 else { return first }
        let position = min(1, max(0, fraction)) * Double(points.count - 1)
        let i = min(points.count - 2, Int(position))
        let t = position - Double(i), u = 1 - t
        let a = points[max(0, i - 1)], b = points[i]
        let c = points[i + 1], d = points[min(points.count - 1, i + 2)]
        let c1 = CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6)
        let c2 = CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6)
        return CGPoint(x: u*u*u*b.x + 3*u*u*t*c1.x + 3*u*t*t*c2.x + t*t*t*c.x,
                       y: u*u*u*b.y + 3*u*u*t*c1.y + 3*u*t*t*c2.y + t*t*t*c.y)
    }
    /// Builds a smooth path through each supplied point using cubic segments.
    static func path(points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 1 else { return path }
        if points.count == 2 { path.addLine(to: points[1]); return path }
        for i in 0..<(points.count - 1) {
            let a = points[max(0, i - 1)], b = points[i]
            let c = points[i + 1], d = points[min(points.count - 1, i + 2)]
            let c1 = CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6)
            let c2 = CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6)
            path.addCurve(to: c, control1: c1, control2: c2)
        }
        return path
    }

    /// Renders the ordered endpoints and intermediate handles with independent arrows.
    static func stroke(points: [CGPoint], settings: LineSettings, color: PaintColor,
                       width: Int, height: Int, rgba: inout [UInt8], selection: Selection? = nil) {
        guard width > 0, height > 0, width <= Int.max / height, width * height <= Int.max / 4,
              rgba.count == width * height * 4, settings.width.isFinite, settings.width > 0,
              points.count >= 2, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return }
        let lineWidth = min(settings.width, Double(max(width, height)) * 2)
        var mask = [UInt8](repeating: 0, count: width * height)
        let rendered = mask.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            context.setStrokeColor(gray: 1, alpha: 1)
            context.setFillColor(gray: 1, alpha: 1)
            context.setLineWidth(lineWidth)
            context.setLineCap(settings.style == .dotted ? .round : .butt)
            switch settings.style {
            case .solid: break
            case .dashed: context.setLineDash(phase: 0, lengths: [lineWidth * 4, lineWidth * 3])
            case .dotted: context.setLineDash(phase: 0, lengths: [0, lineWidth * 2.5])
            }
            // Keep the shaft out of arrow interiors, including on curved paths.
            context.saveGState()
            let radius = lineWidth * 1.5
            func arrowTransform(at point: CGPoint, awayFrom other: CGPoint) -> CGAffineTransform {
                CGAffineTransform(translationX: point.x, y: point.y)
                    .rotated(by: atan2(point.y - other.y, point.x - other.x))
            }
            func arrowShape() -> CGPath {
                let shape = CGMutablePath()
                shape.move(to: CGPoint(x: radius, y: 0))
                shape.addLine(to: CGPoint(x: -radius * 2, y: -radius))
                shape.addLine(to: CGPoint(x: -radius * 2, y: radius))
                shape.closeSubpath()
                return shape
            }
            let shape = arrowShape()
            func excludeArrow(at point: CGPoint, awayFrom other: CGPoint) {
                let cutout = CGMutablePath()
                cutout.addRect(CGRect(x: 0, y: 0, width: width, height: height))
                cutout.addPath(shape, transform: arrowTransform(at: point, awayFrom: other))
                context.addPath(cutout)
                context.clip(using: .evenOdd)
            }
            if settings.startCap == .openArrow, points[0] != points[1] {
                excludeArrow(at: points[0], awayFrom: points[1])
            }
            if settings.endCap == .openArrow, points[points.count - 1] != points[points.count - 2] {
                excludeArrow(at: points[points.count - 1], awayFrom: points[points.count - 2])
            }
            context.addPath(path(points: points))
            context.strokePath()
            context.restoreGState()
            context.setLineDash(phase: 0, lengths: [])
            func cap(_ kind: LineCap, at point: CGPoint, awayFrom other: CGPoint) {
                guard kind != .none, point != other else { return }
                context.saveGState()
                context.translateBy(x: point.x, y: point.y)
                context.rotate(by: atan2(point.y - other.y, point.x - other.x))
                context.addPath(shape)
                if kind == .filledArrow {
                    // Match the outer edge of the stroked open arrow.
                    context.drawPath(using: .fillStroke)
                } else {
                    context.strokePath()
                }
                context.restoreGState()
            }
            cap(settings.startCap, at: points[0], awayFrom: points[1])
            cap(settings.endCap, at: points[points.count - 1], awayFrom: points[points.count - 2])
            return true
        }
        guard rendered else { return }
        // Quartz clipping can leave a few coverage levels inside the cutout.
        if settings.startCap == .openArrow || settings.endCap == .openArrow {
            for index in mask.indices where mask[index] <= 8 { mask[index] = 0 }
        }
        let rgb = [color.red, color.green, color.blue].map { UInt8(($0 * 255).rounded()) }
        for index in 0..<(width * height) where mask[index] > 0 {
            if let selection, !selection.contains(imagePoint: CGPoint(x: Double(index % width) + 0.5, y: Double(index / width) + 0.5)) { continue }
            let offset = index * 4
            rgba[offset] = rgb[0]; rgba[offset + 1] = rgb[1]; rgba[offset + 2] = rgb[2]
            rgba[offset + 3] = UInt8((Double(mask[index]) * color.alpha).rounded())
        }
    }

    /// Supports callers specifying a single quadratic control point.
    static func stroke(start: CGPoint, end: CGPoint, control: CGPoint?, settings: LineSettings,
                       color: PaintColor, width: Int, height: Int, rgba: inout [UInt8], selection: Selection? = nil) {
        let points: [CGPoint]
        if let control {
            let middle = CGPoint(x: (start.x + 2 * control.x + end.x) / 4,
                                 y: (start.y + 2 * control.y + end.y) / 4)
            points = [start, middle, end]
        } else { points = [start, end] }
        stroke(points: points, settings: settings, color: color, width: width, height: height,
               rgba: &rgba, selection: selection)
    }
}
