import AppKit

/// Writes editable bitmap data to common image file formats.
enum ImageExporter {
    enum ExportError: Error, LocalizedError {
        case couldNotEncodePNG

        var errorDescription: String? {
            switch self {
            case .couldNotEncodePNG:
                return "The edited image could not be encoded as PNG."
            }
        }
    }

    /// Encodes a bitmap as PNG data.
    static func pngData(from bitmap: NSBitmapImageRep) throws -> Data {
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw ExportError.couldNotEncodePNG
        }
        return data
    }

    /// Encodes a bitmap as PNG and writes it atomically to the destination URL.
    static func writePNG(_ bitmap: NSBitmapImageRep, to url: URL) throws {
        let data = try pngData(from: bitmap)
        try data.write(to: url, options: .atomic)
    }
}
