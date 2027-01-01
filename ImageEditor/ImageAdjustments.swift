import AppKit

/// Color adjustments for the active raster layer. Brightness and hue use turns/range -1...1;
/// contrast and saturation use neutral zero and one values respectively.
struct ImageAdjustmentValues: Equatable {
    var brightness: Double = 0
    var contrast: Double = 0
    var hue: Double = 0
    var saturation: Double = 1

    var isFinite: Bool {
        brightness.isFinite && contrast.isFinite && hue.isFinite && saturation.isFinite
    }

    var isIdentity: Bool { brightness == 0 && contrast == 0 && hue == 0 && saturation == 1 }
}

/// Applies color adjustments to a copy of an image while preserving pixel alpha.
enum ImageAdjustmentProcessor {
    static func adjustedBitmap(from source: NSBitmapImageRep, values: ImageAdjustmentValues) -> NSBitmapImageRep? {
        guard values.isFinite, source.pixelsWide > 0, source.pixelsHigh > 0,
              let output = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: source.pixelsWide,
                  pixelsHigh: source.pixelsHigh, bitsPerSample: 8, samplesPerPixel: 4,
                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                  bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        if values.isIdentity { return bytePreservingCopy(of: source) }
        for y in 0..<source.pixelsHigh {
            for x in 0..<source.pixelsWide {
                guard let original = source.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return nil }
                let alpha = Double(original.alphaComponent)
                var red = Double(original.redComponent)
                var green = Double(original.greenComponent)
                var blue = Double(original.blueComponent)
                red = min(1, max(0, (red - 0.5) * (1 + values.contrast) + 0.5 + values.brightness))
                green = min(1, max(0, (green - 0.5) * (1 + values.contrast) + 0.5 + values.brightness))
                blue = min(1, max(0, (blue - 0.5) * (1 + values.contrast) + 0.5 + values.brightness))
                var color = NSColor(deviceRed: red, green: green, blue: blue, alpha: alpha)
                if values.hue != 0 || values.saturation != 1 {
                    let hsb = color.usingColorSpace(.deviceRGB) ?? .black
                    var hue = hsb.hueComponent + values.hue
                    hue -= floor(hue)
                    color = NSColor(deviceHue: hue,
                                    saturation: min(1, max(0, hsb.saturationComponent * values.saturation)),
                                    brightness: hsb.brightnessComponent, alpha: alpha)
                }
                output.setColor(color, atX: x, y: y)
            }
        }
        return output
    }

    private static func bytePreservingCopy(of source: NSBitmapImageRep) -> NSBitmapImageRep? {
        guard let copy = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: source.pixelsWide,
            pixelsHigh: source.pixelsHigh, bitsPerSample: source.bitsPerSample,
            samplesPerPixel: source.samplesPerPixel, hasAlpha: source.hasAlpha,
            isPlanar: source.isPlanar, colorSpaceName: source.colorSpaceName,
            bitmapFormat: source.bitmapFormat, bytesPerRow: source.bytesPerRow,
            bitsPerPixel: source.bitsPerPixel),
              let input = source.bitmapData, let output = copy.bitmapData else { return nil }
        copy.size = source.size
        let rowBytes = min(source.bytesPerRow, copy.bytesPerRow)
        for y in 0..<source.pixelsHigh {
            memcpy(output.advanced(by: y * copy.bytesPerRow), input.advanced(by: y * source.bytesPerRow), rowBytes)
        }
        return copy
    }
}
