import AppKit

/// Encodes the editable image and its current floating move preview as PNG.
enum ImageExporter {

    /// Returns PNG data for the current visible edit state without mutating the editor.
    static func pngData(from editableImage: EditableImage) -> Data? {
        guard let exportBitmap = editableImage.bitmapCopyForExport() else {
            return nil
        }

        guard editableImage.applyFloatingPixelPaste(to: exportBitmap) else {
            return nil
        }

        return exportBitmap.representation(using: .png, properties: [:])
    }

}
