import AppKit

/// Keeps a stroke's maximum coverage in small image-space tiles as new segments arrive.
final class BrushStrokePreview {
    private struct TileKey: Hashable { let x: Int; let y: Int }
    private static let tileSize = 128
    private var tiles: [TileKey: NSBitmapImageRep] = [:]
    private let width: Int
    private let height: Int
    private let settings: BrushSettings
    private let color: PaintColor
    private let selection: Selection?
    private let pencil: Bool
    private let shape: ShapeSettings?
    private let secondary: PaintColor
    private let line: LineSettings?

    init(width: Int, height: Int, settings: BrushSettings, color: PaintColor, selection: Selection?, pencil: Bool = false, line: LineSettings? = nil, shape: ShapeSettings? = nil, secondary: PaintColor = PaintColor(red: 1, green: 1, blue: 1)) {
        self.width = width
        self.height = height
        self.settings = settings
        self.color = color
        self.selection = selection
        self.pencil = pencil
        self.line = line
        self.shape = shape
        self.secondary = secondary
    }

    /// Adds one segment, retaining earlier coverage so overlapping samples do not darken it.
    func append(_ points: [CGPoint]) {
        guard width > 0, height > 0, settings.size.isFinite, settings.size > 0,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
              let x0 = points.map(\.x).min(), let x1 = points.map(\.x).max(),
              let y0 = points.map(\.y).min(), let y1 = points.map(\.y).max() else { return }
        let radius = min(shape?.width ?? line.map { $0.width * 5 } ?? (settings.size / 2), Double(max(width, height)) * 2)
        let curveBounds = line == nil ? nil : RasterLine.bounds(points: points)
        let left = Int(max(0, min(Double(width), floor(min(x0, curveBounds?.minX ?? x0) - radius))))
        let right = Int(max(0, min(Double(width), ceil(max(x1, curveBounds?.maxX ?? x1) + radius))))
        let top = Int(max(0, min(Double(height), floor(min(y0, curveBounds?.minY ?? y0) - radius))))
        let bottom = Int(max(0, min(Double(height), ceil(max(y1, curveBounds?.maxY ?? y1) + radius))))
        guard left < right, top < bottom else { return }
        // Limit line previews to tiles near the curve, including its end decorations.
        var lineCoverage: CGPath?
        if let line, points.count >= 2 {
            let path = RasterLine.path(points: points)
            lineCoverage = path.copy(strokingWithWidth: line.width * 10, lineCap: .round, lineJoin: .round, miterLimit: 1)
        }
        let size = Self.tileSize
        for ty in (top / size)...((bottom - 1) / size) {
            for tx in (left / size)...((right - 1) / size) {
                let x = tx * size, y = ty * size
                let w = min(size, width - x), h = min(size, height - y)
                if let lineCoverage {
                    let tileRect = CGRect(x: x, y: y, width: w, height: h)
                    if lineCoverage.intersection(CGPath(rect: tileRect, transform: nil)).isEmpty { continue }
                }
                var bytes = [UInt8](repeating: 0, count: w * h * 4)
                let local = points.map { CGPoint(x: $0.x - Double(x), y: $0.y - Double(y)) }
                let localSelection = selection.map { Selection(x: $0.x - Double(x), y: $0.y - Double(y), geometry: $0.geometry, shape: $0.shape) }
                if let shape, local.count >= 2 {
                    RasterShape.stroke(from: local[0], to: local[1], settings: shape, primary: color, secondary: secondary, width: w, height: h, rgba: &bytes, selection: localSelection)
                } else if let line, local.count >= 2 {
                    RasterLine.stroke(points: local, settings: line, color: color, width: w, height: h,
                        rgba: &bytes, selection: localSelection)
                } else if pencil {
                    RasterPencil.stroke(points: local, color: color, width: w, height: h,
                                        rgba: &bytes, selection: localSelection)
                } else {
                    RasterBrush.stroke(points: local, settings: settings, color: color, width: w, height: h,
                                       rgba: &bytes, selection: localSelection)
                }
                guard bytes.contains(where: { $0 != 0 }) else { continue }
                let key = TileKey(x: tx, y: ty)
                if tiles[key] == nil {
                    guard let tile = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                        colorSpaceName: .deviceRGB, bitmapFormat: [.alphaNonpremultiplied],
                        bytesPerRow: w * 4, bitsPerPixel: 32), let data = tile.bitmapData else { continue }
                    data.initialize(repeating: 0, count: w * h * 4)
                    tiles[key] = tile
                }
                guard let data = tiles[key]?.bitmapData else { continue }
                for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i + 3] > data[i + 3] {
                    for channel in 0..<4 { data[i + channel] = bytes[i + channel] }
                }
            }
        }
    }

    /// Draws the cached tiles in image coordinates.
    func draw(using drawTile: (NSBitmapImageRep, PixelRectangle) -> Void) {
        for (key, tile) in tiles {
            drawTile(tile, PixelRectangle(x: key.x * Self.tileSize, y: key.y * Self.tileSize,
                                          width: tile.pixelsWide, height: tile.pixelsHigh))
        }
    }
}
