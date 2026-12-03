import AppKit

/// Reads and writes raster images through the macOS general pasteboard.
enum ImageClipboard {
    private static let losslessPixelType = NSPasteboard.PasteboardType("com.openai.image-editor.lossless-pixels")

    /// Encodes pixels as PNG before replacing the current clipboard contents.
    static func write(_ bitmap: NSBitmapImageRep) -> Bool {
        write(bitmap, to: .general)
    }

    /// Writes PNG pixels to the supplied pasteboard, allowing isolated clipboard workflows.
    static func write(_ bitmap: NSBitmapImageRep, to pasteboard: NSPasteboard) -> Bool {
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            return false
        }

        pasteboard.clearContents()
        guard pasteboard.setData(data, forType: .png) else {
            return false
        }
        if let losslessPixels = losslessData(from: bitmap) {
            _ = pasteboard.setData(losslessPixels, forType: losslessPixelType)
        }
        return true
    }

    /// Decodes a raster image from supported image representations on the pasteboard.
    static func read() -> NSBitmapImageRep? {
        read(from: .general)
    }

    /// Reads raster data from a supplied pasteboard, preserving test isolation.
    static func read(from pasteboard: NSPasteboard) -> NSBitmapImageRep? {
        if let losslessPixels = pasteboard.data(forType: losslessPixelType),
           let bitmap = bitmap(fromLosslessData: losslessPixels) {
            return bitmap
        }

        let preferredTypes: [NSPasteboard.PasteboardType] = [.png, .tiff]
        for type in preferredTypes {
            guard let data = pasteboard.data(forType: type),
                  let bitmap = NSBitmapImageRep(data: data),
                  bitmap.pixelsWide > 0,
                  bitmap.pixelsHigh > 0 else {
                continue
            }
            return bitmap
        }

        for type in pasteboard.types ?? [] {
            guard type != .png, type != .tiff else { continue }
            guard let data = pasteboard.data(forType: type),
                  let bitmap = NSBitmapImageRep(data: data),
                  bitmap.pixelsWide > 0,
                  bitmap.pixelsHigh > 0 else {
                continue
            }
            return bitmap
        }

        guard let image = NSImage(pasteboard: pasteboard),
              let data = image.tiffRepresentation else {
            return nil
        }
        return NSBitmapImageRep(data: data)
    }

    private static func losslessData(from bitmap: NSBitmapImageRep) -> Data? {
        guard bitmap.colorSpaceName == .deviceRGB,
              !bitmap.isPlanar,
              bitmap.bitsPerSample == 8 || bitmap.bitsPerSample == 16,
              bitmap.samplesPerPixel > 0,
              bitmap.samplesPerPixel <= 4 else {
            return nil
        }
        let (pixelCount, pixelOverflow) = bitmap.pixelsWide.multipliedReportingOverflow(by: bitmap.pixelsHigh)
        let (sampleCount, sampleOverflow) = pixelCount.multipliedReportingOverflow(by: bitmap.samplesPerPixel)
        let bytesPerSample = bitmap.bitsPerSample / 8
        let (byteCount, byteOverflow) = sampleCount.multipliedReportingOverflow(by: bytesPerSample)
        guard !pixelOverflow, !sampleOverflow, !byteOverflow,
              byteCount <= 32 * 1024 * 1024,
              bitmap.pixelsWide <= Int(UInt32.max), bitmap.pixelsHigh <= Int(UInt32.max) else {
            return nil
        }

        var data = Data([0x49, 0x4D, 0x47, 0x50, 1]) // IMGP, version 1
        data.reserveCapacity(21 + byteCount)
        append(UInt32(bitmap.pixelsWide), to: &data)
        append(UInt32(bitmap.pixelsHigh), to: &data)
        append(UInt16(bitmap.bitsPerSample), to: &data)
        data.append(UInt8(bitmap.samplesPerPixel))
        data.append(bitmap.hasAlpha ? 1 : 0)
        append(UInt32(bitmap.bitmapFormat.rawValue), to: &data)

        var samples = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                samples.withUnsafeMutableBufferPointer { buffer in
                    guard let baseAddress = buffer.baseAddress else { return }
                    bitmap.getPixel(baseAddress, atX: x, y: y)
                }
                for sample in samples {
                    if bytesPerSample == 1 {
                        data.append(UInt8(clamping: sample))
                    } else {
                        append(UInt16(clamping: sample), to: &data)
                    }
                }
            }
        }
        guard data.count == 21 + byteCount else {
            return nil
        }
        return data
    }

    private static func bitmap(fromLosslessData data: Data) -> NSBitmapImageRep? {
        let headerSize = 21
        guard data.count >= headerSize,
              Array(data.prefix(5)) == [0x49, 0x4D, 0x47, 0x50, 1] else {
            return nil
        }
        var cursor = 5
        guard let widthValue: UInt32 = read(from: data, cursor: &cursor),
              let heightValue: UInt32 = read(from: data, cursor: &cursor),
              let bitsValue: UInt16 = read(from: data, cursor: &cursor),
              let samplesPerPixel: UInt8 = read(from: data, cursor: &cursor),
              let hasAlpha: UInt8 = read(from: data, cursor: &cursor),
              let formatValue: UInt32 = read(from: data, cursor: &cursor) else {
            return nil
        }
        let width = Int(widthValue)
        let height = Int(heightValue)
        let bitsPerSample = Int(bitsValue)
        let sampleCount = Int(samplesPerPixel)
        guard width > 0, height > 0,
              bitsPerSample == 8 || bitsPerSample == 16,
              (1...4).contains(sampleCount) else {
            return nil
        }
        let (pixelCount, pixelOverflow) = width.multipliedReportingOverflow(by: height)
        let (totalSamples, sampleOverflow) = pixelCount.multipliedReportingOverflow(by: sampleCount)
        let bytesPerSample = bitsPerSample / 8
        let (expectedByteCount, byteOverflow) = totalSamples.multipliedReportingOverflow(by: bytesPerSample)
        guard !pixelOverflow, !sampleOverflow, !byteOverflow,
              data.count - cursor == expectedByteCount,
              let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: bitsPerSample,
                samplesPerPixel: sampleCount,
                hasAlpha: hasAlpha != 0,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bitmapFormat: NSBitmapImageRep.Format(rawValue: UInt(formatValue)),
                bytesPerRow: 0,
                bitsPerPixel: 0
              ) else {
            return nil
        }

        var pixel = [Int](repeating: 0, count: sampleCount)
        for y in 0..<height {
            for x in 0..<width {
                for index in 0..<sampleCount {
                    if bytesPerSample == 1 {
                        guard let sample: UInt8 = read(from: data, cursor: &cursor) else { return nil }
                        pixel[index] = Int(sample)
                    } else {
                        guard let sample: UInt16 = read(from: data, cursor: &cursor) else { return nil }
                        pixel[index] = Int(sample)
                    }
                }
                pixel.withUnsafeMutableBufferPointer { buffer in
                    guard let baseAddress = buffer.baseAddress else { return }
                    bitmap.setPixel(baseAddress, atX: x, y: y)
                }
            }
        }
        bitmap.size = NSSize(width: width, height: height)
        return bitmap
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var littleEndianValue = value.littleEndian
        withUnsafeBytes(of: &littleEndianValue) { data.append(contentsOf: $0) }
    }

    private static func read<T: FixedWidthInteger>(from data: Data, cursor: inout Int) -> T? {
        let byteCount = MemoryLayout<T>.size
        guard cursor >= 0, cursor <= data.count, byteCount <= data.count - cursor else {
            return nil
        }
        var value: T = 0
        for offset in 0..<byteCount {
            value |= T(data[cursor + offset]) << (offset * 8)
        }
        cursor += byteCount
        return value
    }
}
