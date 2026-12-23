import AppKit

/// Selects a four-connected region of similar pixels in top-left image coordinates.
enum MagicWandSelection {
    /// Selects pixels within the per-channel tolerance of the clicked RGBA sample.
    /// Fully transparent samples match regardless of their hidden color.
    static func select(rgba: [UInt8], width: Int, height: Int, x: Int, y: Int,
                       tolerance: UInt8 = 20) -> Selection? {
        guard width > 0, height > 0, x >= 0, y >= 0, x < width, y < height,
              width <= Int.max / height, width * height <= Int.max / 4,
              rgba.count == width * height * 4 else { return nil }
        let count = width * height
        let seed = y * width + x
        let offset = seed * 4
        let limit = Int(tolerance)
        func matches(_ index: Int) -> Bool {
            let i = index * 4
            if rgba[i + 3] == 0 && rgba[offset + 3] == 0 { return true }
            for channel in 0..<4 where abs(Int(rgba[i + channel]) - Int(rgba[offset + channel])) > limit {
                return false
            }
            return true
        }

        // Fill horizontal runs to keep the work list small for large uniform regions.
        var visited = [UInt8](repeating: 0, count: count)
        var pending = [seed]
        while let index = pending.popLast() {
            if visited[index] != 0 || !matches(index) { continue }
            let row = index / width
            let start = row * width
            let end = start + width
            var left = index
            while left > start && visited[left - 1] == 0 && matches(left - 1) { left -= 1 }
            var right = index + 1
            while right < end && visited[right] == 0 && matches(right) { right += 1 }
            for i in left..<right { visited[i] = 1 }
            for adjacent in [row - 1, row + 1] where adjacent >= 0 && adjacent < height {
                let base = adjacent * width
                var inRun = false
                for column in (left - start)..<(right - start) {
                    let neighbor = base + column
                    let eligible = visited[neighbor] == 0 && matches(neighbor)
                    if eligible && !inRun { pending.append(neighbor) }
                    inRun = eligible
                }
            }
        }
        var minX = width, maxX = -1, minY = height, maxY = -1
        for row in 0..<height {
            for column in 0..<width where visited[row * width + column] != 0 {
                minX = min(minX, column)
                maxX = max(maxX, column)
                minY = min(minY, row)
                maxY = max(maxY, row)
            }
        }
        guard maxX >= minX, maxY >= minY,
              let geometry = SelectionGeometry(width: Double(maxX - minX + 1), height: Double(maxY - minY + 1)) else { return nil }
        let rows: [[Range<Int>]] = (minY...maxY).map { row in
            var spans: [Range<Int>] = []
            var column = minX
            while column <= maxX {
                if visited[row * width + column] == 0 { column += 1; continue }
                let start = column
                while column <= maxX && visited[row * width + column] != 0 { column += 1 }
                spans.append((start - minX)..<(column - minX))
            }
            return spans
        }
        return Selection(x: Double(minX), y: Double(minY), geometry: geometry,
                         shape: .mask(width: maxX - minX + 1, rows: rows))
    }

    /// Converts the active layer to straight RGBA samples for color comparison.
    static func select(bitmap: NSBitmapImageRep, x: Int, y: Int, tolerance: UInt8 = 20) -> Selection? {
        let width = bitmap.pixelsWide, height = bitmap.pixelsHigh
        guard width > 0, height > 0, x >= 0, y >= 0, x < width, y < height,
              width <= Int.max / height, width * height <= Int.max / 4,
              let image = bitmap.cgImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: width * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var rgba = Array(UnsafeBufferPointer(start: bytes, count: width * height * 4))
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let alpha = Int(rgba[i + 3])
            if alpha > 0 && alpha < 255 {
                for channel in 0..<3 {
                    rgba[i + channel] = UInt8(min(255, (Int(rgba[i + channel]) * 255 + alpha / 2) / alpha))
                }
            }
        }
        return select(rgba: rgba, width: width, height: height, x: x, y: y, tolerance: tolerance)
    }
}
