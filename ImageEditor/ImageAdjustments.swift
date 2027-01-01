import AppKit

/// Color adjustments for the active raster layer. Brightness and hue use turns/range -1...1;
/// contrast and saturation use neutral zero and one values respectively.
struct ImageAdjustmentValues: Equatable {
    var brightness: Double = 0
    var contrast: Double = 0
    var hue: Double = 0
    var saturation: Double = 1
    var blackPoint: Double = 0
    var whitePoint: Double = 1
    var gamma: Double = 1
    var shadowRed = 0.0
    var shadowGreen = 0.0
    var shadowBlue = 0.0
    var midtoneRed = 0.0
    var midtoneGreen = 0.0
    var midtoneBlue = 0.0
    var highlightRed = 0.0
    var highlightGreen = 0.0
    var highlightBlue = 0.0

    var isFinite: Bool {
        brightness.isFinite && contrast.isFinite && hue.isFinite && saturation.isFinite
            && blackPoint.isFinite && whitePoint.isFinite && gamma.isFinite
            && [shadowRed, shadowGreen, shadowBlue, midtoneRed, midtoneGreen, midtoneBlue,
                highlightRed, highlightGreen, highlightBlue].allSatisfy(\.isFinite)
    }

    var isIdentity: Bool {
        brightness == 0 && contrast == 0 && hue == 0 && saturation == 1
            && blackPoint == 0 && whitePoint == 1 && gamma == 1
            && [shadowRed, shadowGreen, shadowBlue, midtoneRed, midtoneGreen, midtoneBlue,
                highlightRed, highlightGreen, highlightBlue].allSatisfy { $0 == 0 }
    }
}

/// Applies color adjustments to a copy of an image while preserving pixel alpha.
enum ImageAdjustmentProcessor {
    static func adjustedBitmap(from source: NSBitmapImageRep, values: ImageAdjustmentValues) -> NSBitmapImageRep? {
        guard values.isFinite, source.pixelsWide > 0, source.pixelsHigh > 0,
              (0...1).contains(values.blackPoint), (0...1).contains(values.whitePoint),
              values.whitePoint > values.blackPoint, (0.1...10).contains(values.gamma),
              [values.shadowRed, values.shadowGreen, values.shadowBlue, values.midtoneRed,
               values.midtoneGreen, values.midtoneBlue, values.highlightRed,
               values.highlightGreen, values.highlightBlue].allSatisfy({ (-1...1).contains($0) }),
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
                red = pow(min(1, max(0, (red - values.blackPoint) / (values.whitePoint - values.blackPoint))), 1 / values.gamma)
                green = pow(min(1, max(0, (green - values.blackPoint) / (values.whitePoint - values.blackPoint))), 1 / values.gamma)
                blue = pow(min(1, max(0, (blue - values.blackPoint) / (values.whitePoint - values.blackPoint))), 1 / values.gamma)
                let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
                let shadows = pow(1 - luminance, 2)
                let midtones = 2 * luminance * (1 - luminance)
                let highlights = pow(luminance, 2)
                red = min(1, max(0, red + shadows * values.shadowRed + midtones * values.midtoneRed + highlights * values.highlightRed))
                green = min(1, max(0, green + shadows * values.shadowGreen + midtones * values.midtoneGreen + highlights * values.highlightGreen))
                blue = min(1, max(0, blue + shadows * values.shadowBlue + midtones * values.midtoneBlue + highlights * values.highlightBlue))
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
