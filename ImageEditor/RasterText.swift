import AppKit
import CoreText

/// Rasterizes text into RGBA pixels using top-left image coordinates.
enum RasterText {
    /// Measures unwrapped multiline text in image pixels.
    static func size(text: String, fontName: String, fontSize: Double) -> CGSize {
        guard fontSize.isFinite, fontSize > 0 else { return .zero }
        let font = NSFont(name: fontName, size: CGFloat(fontSize)) ?? NSFont.systemFont(ofSize: CGFloat(fontSize))
        let lineHeight = font.ascender - font.descender + font.leading
        let lines = text.components(separatedBy: "\n")
        let width = lines.map { value -> CGFloat in
            let attributed = NSAttributedString(string: value, attributes: [.font: font])
            let line = CTLineCreateWithAttributedString(attributed)
            return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        }.max() ?? 0
        return CGSize(width: max(1, ceil(width)), height: max(1, ceil(lineHeight * CGFloat(max(1, lines.count)))))
    }

    /// Draws text in image pixels, clipping to image bounds and an optional selection.
    static func draw(text: String, fontName: String, fontSize: Double, origin: CGPoint,
                     color: PaintColor, width: Int, height: Int, rgba: inout [UInt8], selection: Selection?) {
        guard width > 0, height > 0, fontSize.isFinite, fontSize > 0,
              width <= Int.max / max(height, 1), rgba.count >= width * height * 4 else { return }
        let font = NSFont(name: fontName, size: CGFloat(fontSize)) ?? NSFont.systemFont(ofSize: CGFloat(fontSize))
        let lineHeight = font.ascender - font.descender + font.leading
        rgba.withUnsafeMutableBytes { rawBuffer in
            guard let data = rawBuffer.baseAddress,
                  let context = CGContext(data: data, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return }
            context.saveGState()
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            for (index, lineText) in text.components(separatedBy: "\n").enumerated() where !lineText.isEmpty {
                let attributed = NSAttributedString(string: lineText, attributes: [.font: font, .foregroundColor: color.nsColor])
                let line = CTLineCreateWithAttributedString(attributed)
                let baseline = origin.y + font.ascender + CGFloat(index) * lineHeight
                context.saveGState()
                context.translateBy(x: origin.x, y: baseline)
                // The outer transform maps image top-left coordinates into the bitmap.
                // Flip each line back so CoreText glyphs remain upright.
                context.scaleBy(x: 1, y: -1)
                context.textPosition = .zero
                CTLineDraw(line, context)
                context.restoreGState()
            }
            context.restoreGState()
        }
        if let selection {
            for y in 0..<height {
                for x in 0..<width where !selection.contains(imagePoint: CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) {
                    let i = (y * width + x) * 4
                    rgba[i] = 0; rgba[i + 1] = 0; rgba[i + 2] = 0; rgba[i + 3] = 0
                }
            }
        }
    }
}
