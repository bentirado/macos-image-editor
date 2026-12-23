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

    init(width: Int, height: Int, settings: BrushSettings, color: PaintColor, selection: Selection?, pencil: Bool = false) {
        self.width = width
        self.height = height
        self.settings = settings
        self.color = color
        self.selection = selection
        self.pencil = pencil
    }

    /// Adds one segment, retaining earlier coverage so overlapping samples do not darken it.
    func append(_ points: [CGPoint]) {
        guard width > 0, height > 0, settings.size.isFinite, settings.size > 0,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
              let x0 = points.map(\.x).min(), let x1 = points.map(\.x).max(),
              let y0 = points.map(\.y).min(), let y1 = points.map(\.y).max() else { return }
        let radius = min(settings.size / 2, Double(max(width, height)) * 2)
        let left = Int(max(0, min(Double(width), floor(x0 - radius))))
        let right = Int(max(0, min(Double(width), ceil(x1 + radius))))
        let top = Int(max(0, min(Double(height), floor(y0 - radius))))
        let bottom = Int(max(0, min(Double(height), ceil(y1 + radius))))
        guard left < right, top < bottom else { return }
        let size = Self.tileSize
        for ty in (top / size)...((bottom - 1) / size) {
            for tx in (left / size)...((right - 1) / size) {
                let x = tx * size, y = ty * size
                let w = min(size, width - x), h = min(size, height - y)
                var bytes = [UInt8](repeating: 0, count: w * h * 4)
                let local = points.map { CGPoint(x: $0.x - Double(x), y: $0.y - Double(y)) }
                let localSelection = selection.map { Selection(x: $0.x - Double(x), y: $0.y - Double(y), geometry: $0.geometry, shape: $0.shape) }
                if pencil {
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
