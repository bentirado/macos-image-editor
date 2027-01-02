import AppKit

/// Color adjustments for the active raster layer. Hue uses turns, lightness is a normalized offset,
/// and saturation is a multiplier with neutral value one.
struct ImageAdjustmentValues: Equatable {
    var brightness: Double = 0
    var contrast: Double = 0
    var hue: Double = 0
    var saturation: Double = 1
    var lightness: Double = 0
    var blackPoint: Double = 0
    var whitePoint: Double = 1
    var gamma: Double = 1

    var isFinite: Bool {
        brightness.isFinite && contrast.isFinite && hue.isFinite && saturation.isFinite && lightness.isFinite
            && blackPoint.isFinite && whitePoint.isFinite && gamma.isFinite
    }

    var isIdentity: Bool {
        brightness == 0 && contrast == 0 && hue == 0 && saturation == 1 && lightness == 0
            && blackPoint == 0 && whitePoint == 1 && gamma == 1
    }
}

/// Applies color adjustments to a copy of an image while preserving pixel alpha.
enum ImageAdjustmentProcessor {
    static func adjustedBitmap(from source: NSBitmapImageRep, values: ImageAdjustmentValues) -> NSBitmapImageRep? {
        guard values.isFinite, source.pixelsWide > 0, source.pixelsHigh > 0,
              (-0.5...0.5).contains(values.hue), (0...2).contains(values.saturation),
              (-1...1).contains(values.lightness),
              (0...1).contains(values.blackPoint), (0...1).contains(values.whitePoint),
              values.whitePoint > values.blackPoint, (0.1...10).contains(values.gamma),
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
                if values.hue != 0 || values.saturation != 1 || values.lightness != 0 {
                    (red, green, blue) = adjustedHSL(red: red, green: green, blue: blue,
                                                     hue: values.hue, saturation: values.saturation,
                                                     lightness: values.lightness)
                }
                output.setColor(NSColor(deviceRed: red, green: green, blue: blue, alpha: alpha), atX: x, y: y)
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

    private static func adjustedHSL(red: Double, green: Double, blue: Double,
                                    hue hueOffset: Double, saturation saturationScale: Double,
                                    lightness lightnessOffset: Double) -> (Double, Double, Double) {
        let maximum = max(red, green, blue)
        let minimum = min(red, green, blue)
        let difference = maximum - minimum
        var hue = 0.0
        let lightness = (maximum + minimum) / 2
        var saturation = 0.0

        if difference > 0 {
            saturation = difference / (1 - abs(2 * lightness - 1))
            if maximum == red {
                hue = (green - blue) / difference
                if green < blue { hue += 6 }
            } else if maximum == green {
                hue = (blue - red) / difference + 2
            } else {
                hue = (red - green) / difference + 4
            }
            hue /= 6
        }

        hue = (hue + hueOffset).truncatingRemainder(dividingBy: 1)
        if hue < 0 { hue += 1 }
        saturation = min(1, max(0, saturation * saturationScale))
        let adjustedLightness = min(1, max(0, lightness + lightnessOffset))
        let chroma = (1 - abs(2 * adjustedLightness - 1)) * saturation
        let hueSector = hue * 6
        let secondary = chroma * (1 - abs(hueSector.truncatingRemainder(dividingBy: 2) - 1))
        let match = adjustedLightness - chroma / 2
        let base: (Double, Double, Double)
        switch Int(hueSector) {
        case 0: base = (chroma, secondary, 0)
        case 1: base = (secondary, chroma, 0)
        case 2: base = (0, chroma, secondary)
        case 3: base = (0, secondary, chroma)
        case 4: base = (secondary, 0, chroma)
        default: base = (chroma, 0, secondary)
        }
        return (base.0 + match, base.1 + match, base.2 + match)
    }
}

/// Identifies one color channel in the Posterize adjustment.
enum PosterizeChannel: CaseIterable, Hashable { case red, green, blue }

/// Per-channel quantization levels for the Posterize adjustment.
struct PosterizeValues {
    var redLevels = 16
    var greenLevels = 16
    var blueLevels = 16
    var isLinked = true

    /// Returns the configured level count for a color channel.
    func levels(for channel: PosterizeChannel) -> Int {
        switch channel { case .red: redLevels; case .green: greenLevels; case .blue: blueLevels }
    }

    /// Sets one channel's level count, synchronizing all channels when Linked is enabled.
    mutating func setLevels(_ requested: Int, for channel: PosterizeChannel) {
        let level = min(32, max(2, requested))
        if isLinked { redLevels = level; greenLevels = level; blueLevels = level; return }
        switch channel { case .red: redLevels = level; case .green: greenLevels = level; case .blue: blueLevels = level }
    }
}

/// Identifies a channel included in a Levels operation.
enum LevelsChannel: Hashable, CaseIterable { case red, green, blue }

/// Input and output ranges, gamma, and enabled channels for Levels.
struct LevelsAdjustmentValues {
    var inputBlack = 0.0
    var inputWhite = 1.0
    var gamma = 1.0
    var outputBlack = 0.0
    var outputWhite = 1.0
    var channels: Set<LevelsChannel> = [.red, .green, .blue]

    var isIdentity: Bool { inputBlack == 0 && inputWhite == 1 && gamma == 1 && outputBlack == 0 && outputWhite == 1 }
}

extension ImageAdjustmentProcessor {
    /// Applies independent Posterize quantization counts while preserving each pixel's alpha.
    static func posterize(_ source: NSBitmapImageRep, values: PosterizeValues) -> NSBitmapImageRep? {
        guard PosterizeChannel.allCases.allSatisfy({ (2...32).contains(values.levels(for: $0)) }) else { return nil }
        return map(source) { r, g, b in
            func quantize(_ value: Double, _ levels: Int) -> Double {
                let steps = Double(levels - 1); return (value * steps).rounded() / steps
            }
            return (quantize(r, values.levels(for: .red)),
                    quantize(g, values.levels(for: .green)),
                    quantize(b, values.levels(for: .blue)))
        }
    }

    /// Applies Levels input and output bounds to the selected RGB channels.
    static func adjustedBitmap(from source: NSBitmapImageRep, levels: LevelsAdjustmentValues) -> NSBitmapImageRep? {
        guard levels.inputBlack >= 0, levels.inputWhite <= 1, levels.inputBlack < levels.inputWhite,
              (0.1...10).contains(levels.gamma), levels.outputBlack >= 0,
              levels.outputBlack < levels.outputWhite, levels.outputWhite <= 1 else { return nil }
        return map(source) { r, g, b in
            func adjust(_ input: Double, _ channel: LevelsChannel) -> Double {
                guard levels.channels.contains(channel) else { return input }
                let normalized = min(1, max(0, (input - levels.inputBlack) / (levels.inputWhite - levels.inputBlack)))
                return levels.outputBlack + pow(normalized, 1 / levels.gamma) * (levels.outputWhite - levels.outputBlack)
            }
            return (adjust(r, .red), adjust(g, .green), adjust(b, .blue))
        }
    }

    /// Derives shared input bounds from opaque pixels in the selected channels.
    static func autoLevels(for source: NSBitmapImageRep, preserving values: LevelsAdjustmentValues) -> LevelsAdjustmentValues? {
        guard source.pixelsWide > 0, source.pixelsHigh > 0 else { return nil }
        var result = values
        var inputBlack = 1.0
        var inputWhite = 0.0
        var hasOpaquePixel = false
        for y in 0..<source.pixelsHigh {
            for x in 0..<source.pixelsWide {
                guard let color = source.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      color.alphaComponent > 0 else { continue }
                let components = [Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent)]
                for (index, channel) in LevelsChannel.allCases.enumerated() where values.channels.contains(channel) {
                    inputBlack = min(inputBlack, components[index])
                    inputWhite = max(inputWhite, components[index])
                    hasOpaquePixel = true
                }
            }
        }
        guard hasOpaquePixel else { return nil }
        result.inputBlack = inputBlack
        result.inputWhite = inputWhite
        if result.inputBlack >= result.inputWhite { return nil }
        return result
    }
}

enum CurveTransferMap: String, CaseIterable { case rgb = "RGB", luminosity = "Luminosity" }
struct CurvePoint: Identifiable, Equatable {
    let id = UUID()
    var x: Double
    var y: Double

    static func == (lhs: CurvePoint, rhs: CurvePoint) -> Bool {
        lhs.x == rhs.x && lhs.y == rhs.y
    }
}
struct CurveAdjustmentValues: Equatable {
    var transferMap: CurveTransferMap = .luminosity
    var points: [CurvePoint] = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]
    var isValid: Bool {
        points.count >= 2 && points.first == CurvePoint(x: 0, y: 0) && points.last == CurvePoint(x: 1, y: 1)
            && points.allSatisfy { $0.x.isFinite && $0.y.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y) }
            && zip(points, points.dropFirst()).allSatisfy { $0.x < $1.x }
    }
    var isIdentity: Bool { points.allSatisfy { abs($0.x - $0.y) < 1e-9 } }
}

extension ImageAdjustmentProcessor {
    static func blackAndWhite(_ source: NSBitmapImageRep) -> NSBitmapImageRep? {
        map(source) { r, g, b in let y = 0.2126*r + 0.7152*g + 0.0722*b; return (y,y,y) }
    }
    static func invertColors(_ source: NSBitmapImageRep) -> NSBitmapImageRep? { map(source) { (1-$0,1-$1,1-$2) } }
    static func sepia(_ source: NSBitmapImageRep) -> NSBitmapImageRep? {
        map(source) { r,g,b in (min(1,0.393*r+0.769*g+0.189*b), min(1,0.349*r+0.686*g+0.168*b), min(1,0.272*r+0.534*g+0.131*b)) }
    }
    static func posterize(_ source: NSBitmapImageRep, levels: Int) -> NSBitmapImageRep? {
        guard (2...32).contains(levels) else { return nil }; let n = Double(levels-1)
        return map(source) { r,g,b in ((r*n).rounded()/n,(g*n).rounded()/n,(b*n).rounded()/n) }
    }
    static func applyCurve(_ source: NSBitmapImageRep, values: CurveAdjustmentValues) -> NSBitmapImageRep? {
        guard values.isValid else { return nil }
        func evaluate(_ value: Double) -> Double {
            for pair in zip(values.points, values.points.dropFirst()) where value <= pair.1.x {
                let t = (value-pair.0.x)/(pair.1.x-pair.0.x); return pair.0.y + t*(pair.1.y-pair.0.y)
            }; return 1
        }
        return map(source) { r,g,b in
            if values.transferMap == .rgb { return (evaluate(r),evaluate(g),evaluate(b)) }
            let y = 0.2126*r + 0.7152*g + 0.0722*b, mapped = evaluate(y)
            guard y > 1e-8 else { return (mapped,mapped,mapped) }
            let scale = mapped/y; return (min(1,r*scale),min(1,g*scale),min(1,b*scale))
        }
    }
    private static func map(_ source: NSBitmapImageRep, _ transform: (Double,Double,Double)->(Double,Double,Double)) -> NSBitmapImageRep? {
        guard source.pixelsWide > 0, source.pixelsHigh > 0,
              let output = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:source.pixelsWide,pixelsHigh:source.pixelsHigh,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0) else { return nil }
        for y in 0..<source.pixelsHigh { for x in 0..<source.pixelsWide {
            guard let c=source.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB) else { return nil }
            let (r,g,b)=transform(c.redComponent,c.greenComponent,c.blueComponent)
            output.setColor(NSColor(deviceRed:min(1,max(0,r)),green:min(1,max(0,g)),blue:min(1,max(0,b)),alpha:c.alphaComponent),atX:x,y:y)
        }}; return output
    }
}
