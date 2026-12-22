import AppKit

/// A straight-alpha sRGB color with components in the range 0...1.
struct PaintColor: Equatable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    private static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0
    }

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
        self.alpha = Self.clamp(alpha)
    }

    /// Hue is measured in turns, with saturation and value in 0...1.
    var hsv: (hue: Double, saturation: Double, value: Double) {
        let high = max(red, green, blue), low = min(red, green, blue)
        let delta = high - low
        guard delta > 0 else { return (0, 0, high) }
        let sector: Double
        if high == red { sector = (green - blue) / delta }
        else if high == green { sector = (blue - red) / delta + 2 }
        else { sector = (red - green) / delta + 4 }
        return ((sector / 6 + 1).truncatingRemainder(dividingBy: 1), delta / high, high)
    }

    init(hue: Double, saturation: Double, value: Double, alpha: Double = 1) {
        let h = (hue.isFinite ? hue : 0).truncatingRemainder(dividingBy: 1)
        let s = Self.clamp(saturation), v = Self.clamp(value)
        let sector = (h < 0 ? h + 1 : h) * 6
        let c = v * s, x = c * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1)), m = v - c
        let rgb: (Double, Double, Double)
        switch Int(sector) {
        case 0: rgb = (c, x, 0)
        case 1: rgb = (x, c, 0)
        case 2: rgb = (0, c, x)
        case 3: rgb = (0, x, c)
        case 4: rgb = (x, 0, c)
        default: rgb = (c, 0, x)
        }
        self.init(red: rgb.0 + m, green: rgb.1 + m, blue: rgb.2 + m, alpha: alpha)
    }

    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }

    /// Selects a wheel color at the current brightness, lifting black so the choice is visible.
    func selectingWheelColor(hue: Double, saturation: Double) -> PaintColor {
        let brightness = hsv.value
        return PaintColor(hue: hue, saturation: saturation, value: brightness == 0 ? 1 : brightness, alpha: alpha)
    }
}

/// Brush diameter in image pixels and normalized opacity and hardness.
struct BrushSettings {
    var size: Double
    var opacity: Double
    var hardness: Double
}
