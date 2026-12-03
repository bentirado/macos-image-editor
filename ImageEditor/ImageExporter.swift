import AppKit

/// Encodes the editable image and its current floating move preview as PNG.
enum ImageExporter {

    /// Returns PNG data for the current visible edit state without mutating the editor.
    static func pngData(from editableImage: EditableImage) -> Data? {
        guard let exportBitmap = editableImage.bitmapCopyForExport() else {
            return nil
        }

        if let floatingMove = editableImage.floatingPixelMove,
           !apply(floatingMove, to: exportBitmap) {
            return nil
        }
        guard editableImage.applyFloatingPixelPaste(to: exportBitmap) else {
            return nil
        }

        return exportBitmap.representation(using: .png, properties: [:])
    }

    private static func apply(_ move: PixelMoveSession, to bitmap: NSBitmapImageRep) -> Bool {
        let source = move.sourceRectangle
        let destination = move.destinationRectangle
        let samplesPerPixel = bitmap.samplesPerPixel
        guard bitmap.hasAlpha,
              samplesPerPixel > 0,
              move.pixelRegion.samplesPerPixel == samplesPerPixel,
              destination.x >= 0,
              destination.y >= 0,
              destination.maxX <= bitmap.pixelsWide,
              destination.maxY <= bitmap.pixelsHigh else {
            return false
        }

        var samples = [Int](repeating: 0, count: samplesPerPixel)
        return samples.withUnsafeMutableBufferPointer { buffer in
            guard let pixel = buffer.baseAddress else {
                return false
            }

            // Clear the original area first, then write the saved region at its
            // destination. The separate snapshot makes overlapping moves safe.
            for row in 0..<source.height {
                for column in 0..<source.width {
                    bitmap.setPixel(pixel, atX: source.x + column, y: source.y + row)
                }
            }

            for row in 0..<source.height {
                for column in 0..<source.width {
                    move.pixelRegion.getPixel(pixel, atX: column, y: row)
                    bitmap.setPixel(pixel, atX: destination.x + column, y: destination.y + row)
                }
            }
            return true
        }
    }
}
