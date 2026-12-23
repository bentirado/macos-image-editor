import AppKit

/// Finds the four-connected region for a fill using packed bitmap samples.
enum FillBucketRegion {
    /// Returns nil for unsupported layouts so callers can use the general selection path.
    static func select(bitmap: NSBitmapImageRep, x: Int, y: Int, tolerance: UInt8) -> Selection? {
        let width = bitmap.pixelsWide, height = bitmap.pixelsHigh
        guard width > 0, height > 0, width <= Int.max / height,
              width * height <= Int.max / 4, x >= 0, y >= 0, x < width, y < height,
              !bitmap.isPlanar, bitmap.bitsPerSample == 8, bitmap.bitsPerPixel == 32,
              bitmap.samplesPerPixel == 4, bitmap.hasAlpha,
              bitmap.colorSpaceName == .deviceRGB || bitmap.colorSpaceName == .calibratedRGB,
              !bitmap.bitmapFormat.contains(.floatingPointSamples),
              let data = bitmap.bitmapData else { return nil }
        let stride = bitmap.bytesPerRow
        let alphaFirst = bitmap.bitmapFormat.contains(.alphaFirst)
        let straight = bitmap.bitmapFormat.contains(.alphaNonpremultiplied)
        let alphaIndex = alphaFirst ? 0 : 3
        let seed = data.advanced(by: y * stride + x * 4)
        let seedWord = UnsafeRawPointer(seed).loadUnaligned(as: UInt32.self)
        // Exact uniform images are connected in their entirety. Compare complete
        // rows in bulk before allocating the flood-fill work buffers.
        let uniformRow = Array(repeating: seedWord, count: width)
        let uniform = uniformRow.withUnsafeBytes { reference -> Bool in
            guard let expected = reference.baseAddress else { return false }
            for row in 0..<height {
                if memcmp(data.advanced(by: row * stride), expected, width * 4) != 0 { return false }
            }
            return true
        }
        if uniform, let geometry = SelectionGeometry(width: Double(width), height: Double(height)) {
            return Selection(x: 0, y: 0, geometry: geometry, shape: .rectangle)
        }
        let seedAlpha = Int(seed[alphaIndex])
        func component(_ p: UnsafePointer<UInt8>, _ channel: Int, _ alpha: Int) -> Int {
            let value = Int(p[alphaFirst ? channel + 1 : channel])
            if alpha == 0 { return 0 }
            if straight || alpha == 255 { return value }
            return min(255, (value * 255 + alpha / 2) / alpha)
        }
        let seedRGB = (0..<3).map { component(UnsafePointer(seed), $0, seedAlpha) }
        let limit = Int(tolerance)
        func matches(_ column: Int, _ row: Int) -> Bool {
            let p = data.advanced(by: row * stride + column * 4)
            if UnsafeRawPointer(p).loadUnaligned(as: UInt32.self) == seedWord { return true }
            let alpha = Int(p[alphaIndex])
            if alpha == 0 && seedAlpha == 0 { return true }
            if abs(alpha - seedAlpha) > limit { return false }
            for channel in 0..<3 {
                if abs(component(UnsafePointer(p), channel, alpha) - seedRGB[channel]) > limit { return false }
            }
            return true
        }
        // Mark each discovered horizontal run immediately, keeping the work list
        // proportional to the number of runs and avoiding a second image scan.
        var visited = [UInt8](repeating: 0, count: width * height)
        var rows = Array(repeating: [Range<Int>](), count: height)
        struct Run { let row: Int; let left: Int; let right: Int }
        var pending: [Run] = []
        var minX = width, maxX = 0, minY = height, maxY = 0
        func discover(_ column: Int, _ row: Int) -> Int {
            let base = row * width
            var left = column
            while left > 0 && visited[base + left - 1] == 0 && matches(left - 1, row) { left -= 1 }
            var right = column + 1
            while right < width && visited[base + right] == 0 && matches(right, row) { right += 1 }
            visited.withUnsafeMutableBytes { buffer in
                if let address = buffer.baseAddress { memset(address.advanced(by: base + left), 1, right - left) }
            }
            rows[row].append(left..<right)
            pending.append(Run(row: row, left: left, right: right))
            minX = min(minX, left); maxX = max(maxX, right)
            minY = min(minY, row); maxY = max(maxY, row + 1)
            return right
        }
        _ = discover(x, y)
        while let run = pending.popLast() {
            for row in [run.row - 1, run.row + 1] where row >= 0 && row < height {
                var column = run.left
                let base = row * width
                while column < run.right {
                    if visited[base + column] == 0 && matches(column, row) {
                        column = discover(column, row)
                    } else {
                        column += 1
                    }
                }
            }
        }
        guard let geometry = SelectionGeometry(width: Double(maxX - minX), height: Double(maxY - minY)) else { return nil }
        let localRows = (minY..<maxY).map { row in
            rows[row].sorted { $0.lowerBound < $1.lowerBound }.map { ($0.lowerBound - minX)..<($0.upperBound - minX) }
        }
        return Selection(x: Double(minX), y: Double(minY), geometry: geometry,
                         shape: .mask(width: maxX - minX, rows: localRows))
    }
}
