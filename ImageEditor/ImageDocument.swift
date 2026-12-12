import AppKit

/// An image opened from disk or created as an untitled canvas.
struct ImageDocument {
    let image: NSImage
    let sourceURL: URL?

    static let defaultWidth = 800
    static let defaultHeight = 600

    /// Limits the initial RGBA bitmap to 256 MiB and allows 8K canvases.
    static let maximumBlankPixels = 64 * 1024 * 1024

    /// Checks the allocation budget without multiplying untrusted dimensions.
    static func canCreateBlank(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= maximumBlankPixels / height
    }

    /// Creates an opaque white, editable RGBA bitmap at one pixel per image point.
    static func blank(width: Int = defaultWidth, height: Int = defaultHeight) -> ImageDocument? {
        guard canCreateBlank(width: width, height: height),
              let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bitmapFormat: [.alphaNonpremultiplied],
                bytesPerRow: width * 4, bitsPerPixel: 32
              ), let data = bitmap.bitmapData else {
            return nil
        }
        data.update(repeating: 255, count: bitmap.bytesPerRow * height)
        bitmap.size = CGSize(width: width, height: height)
        let image = NSImage(size: bitmap.size)
        image.addRepresentation(bitmap)
        return ImageDocument(image: image, sourceURL: nil)
    }

    /// Returns the largest bitmap representation by pixel area.
    var bitmapRepresentation: NSBitmapImageRep? {
        let bitmapRepresentations = image.representations.compactMap { $0 as? NSBitmapImageRep }
            .filter { $0.pixelsWide > 0 && $0.pixelsHigh > 0 }

        return bitmapRepresentations.max(by: {
            Double($0.pixelsWide) * Double($0.pixelsHigh)
                < Double($1.pixelsWide) * Double($1.pixelsHigh)
        })
    }

    /// Returns pixel dimensions for bitmap images, falling back to logical size
    /// for images without a bitmap representation.
    var pixelSize: CGSize {
        guard let bitmapRepresentation else {
            return image.size
        }

        return CGSize(width: bitmapRepresentation.pixelsWide, height: bitmapRepresentation.pixelsHigh)
    }
}
