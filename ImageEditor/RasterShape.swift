import AppKit

enum ShapeKind: String, CaseIterable {
    case rectangle, ellipse, triangle
}

enum ShapeMode: String, CaseIterable {
    case outline, filled, outlineAndFill
}

struct ShapeSettings: Equatable {
    var kind: ShapeKind = .rectangle
    var mode: ShapeMode = .outline
    var width: Double = 3

    /// Returns the image-space bounds, optionally constrained to equal sides.
    func bounds(from start: CGPoint, to end: CGPoint, constrained: Bool = false) -> CGRect {
        var target = end
        if constrained {
            let side = min(abs(end.x - start.x), abs(end.y - start.y))
            target = CGPoint(x: start.x + (end.x < start.x ? -side : side),
                             y: start.y + (end.y < start.y ? -side : side))
        }
        return CGRect(x: min(start.x, target.x), y: min(start.y, target.y),
                      width: abs(target.x - start.x), height: abs(target.y - start.y))
    }
}

/// Rasterizes shapes in top-left image coordinates.
enum RasterShape {
    static func stroke(from start: CGPoint, to end: CGPoint, settings: ShapeSettings,
                       primary: PaintColor, secondary: PaintColor, width: Int, height: Int,
                       rgba: inout [UInt8], selection: Selection? = nil) {
        guard width > 0, height > 0, width <= Int.max / height, width * height <= Int.max / 4,
              rgba.count == width * height * 4, settings.width.isFinite, settings.width > 0,
              [start.x, start.y, end.x, end.y].allSatisfy({ $0.isFinite }) else { return }
        let rect = settings.bounds(from: start, to: end)
        guard rect.width > 0, rect.height > 0 else { return }
        let path = CGMutablePath()
        switch settings.kind {
        case .rectangle: path.addRect(rect)
        case .ellipse: path.addEllipse(in: rect)
        case .triangle:
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        func mask(fill: Bool) -> [UInt8]? {
            var result = [UInt8](repeating: 0, count: width * height)
            let ok = result.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.translateBy(x: 0, y: CGFloat(height))
                context.scaleBy(x: 1, y: -1)
                context.setFillColor(gray: 1, alpha: 1)
                context.setStrokeColor(gray: 1, alpha: 1)
                context.setLineWidth(min(settings.width, Double(max(width, height)) * 2))
                context.setLineJoin(.round)
                context.addPath(path)
                if fill { context.fillPath() } else { context.strokePath() }
                return true
            }
            return ok ? result : nil
        }
        let fill = settings.mode != .outline ? mask(fill: true) : nil
        let outline = settings.mode != .filled ? mask(fill: false) : nil
        for i in 0..<(width * height) {
            if let selection, !selection.contains(imagePoint: CGPoint(x: Double(i % width) + 0.5, y: Double(i / width) + 0.5)) { continue }
            let a = Double(fill?[i] ?? 0) / 255 * (settings.mode == .outlineAndFill ? secondary.alpha : primary.alpha)
            let b = Double(outline?[i] ?? 0) / 255 * primary.alpha
            let alpha = b + a * (1 - b)
            guard alpha > 0 else { continue }
            let base = settings.mode == .outlineAndFill ? secondary : primary
            let j = i * 4
            rgba[j] = UInt8(min(255, max(0, ((primary.red * b + base.red * a * (1-b)) / alpha * 255).rounded())))
            rgba[j+1] = UInt8(min(255, max(0, ((primary.green * b + base.green * a * (1-b)) / alpha * 255).rounded())))
            rgba[j+2] = UInt8(min(255, max(0, ((primary.blue * b + base.blue * a * (1-b)) / alpha * 255).rounded())))
            rgba[j+3] = UInt8(min(255, (alpha * 255).rounded()))
        }
    }
}
