import Foundation

/// Draws single pixel lines in top-left image coordinates without antialiasing.
enum RasterPencil {
    /// Interpolates between the pixels under consecutive pointer samples.
    static func stroke(points: [CGPoint], color: PaintColor, width: Int, height: Int,
                       rgba: inout [UInt8], selection: Selection? = nil) {
        guard width > 0, height > 0, width <= Int.max / height,
              width * height <= Int.max / 4, rgba.count == width * height * 4 else { return }
        let channels = [color.red, color.green, color.blue, color.alpha].map { UInt8(($0 * 255).rounded()) }
        func mark(_ x: Int, _ y: Int) {
            guard x >= 0, y >= 0, x < width, y < height else { return }
            if let selection, !selection.contains(imagePoint: CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) { return }
            let offset = (y * width + x) * 4
            for channel in 0..<4 { rgba[offset + channel] = channels[channel] }
        }
        var previous: (Int, Int)?
        for point in points {
            // Bound conversions before turning pointer coordinates into integers.
            guard point.x.isFinite, point.y.isFinite, abs(point.x) < 1_000_000_000,
                  abs(point.y) < 1_000_000_000 else { previous = nil; continue }
            let x = Int(floor(point.x)), y = Int(floor(point.y))
            if let (startX, startY) = previous {
                let dx = x - startX, dy = y - startY
                if abs(dx) >= abs(dy), dx != 0 {
                    let left = max(0, min(startX, x)), right = min(width - 1, max(startX, x))
                    if left <= right {
                        for column in left...right {
                            let t = Double(column - startX) / Double(dx)
                            mark(column, Int(floor(Double(startY) + t * Double(dy) + 0.5)))
                        }
                    }
                } else if dy != 0 {
                    let top = max(0, min(startY, y)), bottom = min(height - 1, max(startY, y))
                    if top <= bottom {
                        for row in top...bottom {
                            let t = Double(row - startY) / Double(dy)
                            mark(Int(floor(Double(startX) + t * Double(dx) + 0.5)), row)
                        }
                    }
                } else { mark(x, y) }
            } else { mark(x, y) }
            previous = (x, y)
        }
    }
}

/// Rasterizes a stroke in top-left image coordinates into straight RGBA bytes.
enum RasterBrush {
    /// Removes alpha with the same coverage as a brush stroke.
    static func erase(points: [CGPoint], settings: BrushSettings, width: Int, height: Int,
                      rgba: inout [UInt8], selection: Selection? = nil) {
        guard width > 0, height > 0, width <= Int.max / height,
              width * height <= Int.max / 4, rgba.count == width * height * 4 else { return }
        var mask = [UInt8](repeating: 0, count: rgba.count)
        stroke(points: points, settings: settings, color: PaintColor(red: 1, green: 1, blue: 1),
               width: width, height: height, rgba: &mask, selection: selection)
        for i in stride(from: 3, to: rgba.count, by: 4) {
            rgba[i] = UInt8((Double(rgba[i]) * (1 - Double(mask[i]) / 255)).rounded())
        }
    }

    /// Interpolates pointer samples and applies each pixel's maximum coverage once per stroke.
    static func stroke(points: [CGPoint], settings: BrushSettings, color: PaintColor,
                       width: Int, height: Int, rgba: inout [UInt8], selection: Selection? = nil) {
        guard width > 0, height > 0, width <= Int.max / height,
              width * height <= Int.max / 4, rgba.count == width * height * 4,
              settings.size.isFinite, settings.size > 0, settings.opacity.isFinite,
              settings.hardness.isFinite else { return }
        let radius = min(settings.size / 2, Double(max(width, height)) * 2)
        let hardness = min(1, max(0, settings.hardness))
        let opacity = min(1, max(0, settings.opacity)) * color.alpha
        guard opacity > 0 else { return }
        var coverage: [Int: Double] = [:]
        func dab(_ point: CGPoint) {
            guard point.x.isFinite, point.y.isFinite,
                  point.x >= -radius, point.y >= -radius,
                  point.x < Double(width) + radius, point.y < Double(height) + radius else { return }
            let x0 = max(0, Int(floor(point.x - radius)))
            let x1 = min(width - 1, Int(ceil(point.x + radius)))
            let y0 = max(0, Int(floor(point.y - radius)))
            let y1 = min(height - 1, Int(ceil(point.y + radius)))
            guard x0 <= x1, y0 <= y1 else { return }
            for y in y0...y1 {
                for x in x0...x1 {
                    let p = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
                    if let selection, !selection.contains(imagePoint: p) { continue }
                    let distance = hypot(p.x - point.x, p.y - point.y) / radius
                    guard distance <= 1 else { continue }
                    let amount = hardness >= 1 || distance <= hardness ? 1 : (1 - distance) / (1 - hardness)
                    let index = y * width + x
                    coverage[index] = max(coverage[index] ?? 0, amount)
                }
            }
        }
        var previous: CGPoint?
        for point in points {
            guard point.x.isFinite, point.y.isFinite else { previous = nil; continue }
            if let start = previous {
                let distance = hypot(point.x - start.x, point.y - start.y)
                // Reject pathological coordinates before converting to an integer.
                guard distance.isFinite, distance < 10_000_000 else { previous = point; continue }
                let steps = max(1, Int(ceil(distance / max(0.25, radius / 2))))
                for step in 1...steps {
                    let t = Double(step) / Double(steps)
                    dab(CGPoint(x: start.x + (point.x - start.x) * t, y: start.y + (point.y - start.y) * t))
                }
            } else { dab(point) }
            previous = point
        }
        for (index, amount) in coverage {
            let i = index * 4
            let a = amount * opacity, oldAlpha = Double(rgba[i + 3]) / 255
            let outAlpha = a + oldAlpha * (1 - a)
            guard outAlpha > 0 else { continue }
            for (channel, component) in [color.red, color.green, color.blue].enumerated() {
                let value = (component * a + Double(rgba[i + channel]) / 255 * oldAlpha * (1 - a)) / outAlpha
                rgba[i + channel] = UInt8(min(255, max(0, Int((value * 255).rounded()))))
            }
            rgba[i + 3] = UInt8(min(255, max(0, Int((outAlpha * 255).rounded()))))
        }
    }
}
