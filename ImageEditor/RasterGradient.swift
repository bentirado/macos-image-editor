import AppKit

enum GradientKind: String, CaseIterable, Identifiable {
    case linear = "Linear"
    case linearReflected = "Linear Reflected"
    case diamond = "Diamond"
    case radial = "Radial"
    case conical = "Conical"
    case spiralClockwise = "Spiral Clockwise"
    case spiralAnticlockwise = "Spiral Anticlockwise"

    var id: Self { self }
}

enum GradientMode: String, CaseIterable, Identifiable {
    case color = "Color"
    case transparency = "Transparency"

    var id: Self { self }
}

enum RasterGradient {
    static func draw(from start: CGPoint, to end: CGPoint, kind: GradientKind, mode: GradientMode,
                     primary: PaintColor, secondary: PaintColor, width: Int, height: Int,
                     rgba: inout [UInt8], selection: Selection?, reversed: Bool = false) {
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return }
        rgba.withUnsafeMutableBufferPointer { buffer in
            guard let bytes = buffer.baseAddress else { return }
            draw(from: start, to: end, kind: kind, mode: mode, primary: primary, secondary: secondary,
                 width: width, height: height, bytes: bytes, bytesPerRow: width * 4,
                 selection: selection, reversed: reversed)
        }
    }

    /// Draws directly into a packed RGBA byte buffer, avoiding a full-size Swift-array copy
    /// when the destination is already a bitmap with a compatible byte layout.
    static func draw(from start: CGPoint, to end: CGPoint, kind: GradientKind, mode: GradientMode,
                     primary: PaintColor, secondary: PaintColor, width: Int, height: Int,
                     bytes: UnsafeMutablePointer<UInt8>, bytesPerRow: Int,
                     selection: Selection?, selectionCoordinateScale: Double = 1,
                     reversed: Bool = false) {
        guard width > 0, height > 0, bytesPerRow >= width * 4,
              selectionCoordinateScale.isFinite, selectionCoordinateScale > 0 else { return }
        let dx = end.x - start.x, dy = end.y - start.y
        let lengthSquared = max(dx * dx + dy * dy, 1e-12)
        let length = sqrt(lengthSquared)
        let p = reversed ? secondary : primary
        let s = reversed ? primary : secondary
        if kind == .linear || kind == .linearReflected {
            let stepX = dx / lengthSquared
            let redDelta = s.red - p.red
            let greenDelta = s.green - p.green
            let blueDelta = s.blue - p.blue
            let alphaDelta = s.alpha - p.alpha
            for y in 0..<height {
                let rowProjection = ((-start.x) * dx + (Double(y) - start.y) * dy) / lengthSquared
                for x in 0..<width {
                    if let selection,
                       !selection.contains(imagePoint: CGPoint(x: (Double(x) + 0.5) * selectionCoordinateScale,
                                                               y: (Double(y) + 0.5) * selectionCoordinateScale)) { continue }
                    let projection = rowProjection + Double(x) * stepX
                    let t = kind == .linearReflected ? min(1, max(0, abs(projection))) : min(1, max(0, projection))
                    let pixel = bytes.advanced(by: y * bytesPerRow + x * 4)
                    if mode == .color {
                        pixel[0] = byte(p.red + redDelta * t)
                        pixel[1] = byte(p.green + greenDelta * t)
                        pixel[2] = byte(p.blue + blueDelta * t)
                        pixel[3] = byte(p.alpha + alphaDelta * t)
                    } else {
                        pixel[3] = byte(p.alpha + ((1 - s.alpha) - p.alpha) * t)
                    }
                }
            }
            return
        }
        for y in 0..<height {
            for x in 0..<width {
                if let selection,
                   !selection.contains(imagePoint: CGPoint(x: (Double(x) + 0.5) * selectionCoordinateScale,
                                                           y: (Double(y) + 0.5) * selectionCoordinateScale)) { continue }
                let px = Double(x) - start.x, py = Double(y) - start.y
                let projection = (px * dx + py * dy) / lengthSquared
                let t: Double
                switch kind {
                case .linear: t = min(1, max(0, projection))
                case .linearReflected: t = min(1, max(0, abs(projection)))
                case .diamond: t = min(1, max(0, (abs(px) + abs(py)) / length))
                case .radial: t = min(1, max(0, hypot(px, py) / length))
                case .conical:
                    let angle = atan2(py, px) - atan2(dy, dx)
                    t = (angle / (2 * .pi)).truncatingRemainder(dividingBy: 1) + (angle < 0 ? 1 : 0)
                case .spiralClockwise, .spiralAnticlockwise:
                    let angle = atan2(py, px) - atan2(dy, dx)
                    let normalizedAngle = (angle / (2 * .pi)).truncatingRemainder(dividingBy: 1) + (angle < 0 ? 1 : 0)
                    let spiral = min(1, max(0, hypot(px, py) / length))
                    t = kind == .spiralClockwise ? (normalizedAngle + spiral).truncatingRemainder(dividingBy: 1)
                        : (normalizedAngle - spiral + 1).truncatingRemainder(dividingBy: 1)
                }
                let pixel = bytes.advanced(by: y * bytesPerRow + x * 4)
                let f = min(1, max(0, t))
                switch mode {
                case .color:
                    pixel[0] = byte(p.red + (s.red - p.red) * f)
                    pixel[1] = byte(p.green + (s.green - p.green) * f)
                    pixel[2] = byte(p.blue + (s.blue - p.blue) * f)
                    pixel[3] = byte(p.alpha + (s.alpha - p.alpha) * f)
                case .transparency:
                    pixel[3] = byte(p.alpha + ((1 - s.alpha) - p.alpha) * f)
                }
            }
        }
    }

    private static func byte(_ value: Double) -> UInt8 { UInt8(min(255, max(0, value * 255)).rounded()) }
}
