import SwiftUI
import AppKit

/// The active canvas operation.
enum CanvasTool: Hashable {
    case selection
    case movePixels
}

struct ImageCanvas: NSViewRepresentable {
    
    let document: ImageDocument?
    let editableImage: EditableImage?
    let tool: CanvasTool
    let viewport: CanvasViewport
    let onSelectionChange: (Selection?) -> Void

    /// Returns dimensions for the image currently displayed, including edits such as crop.
    static func displayPixelSize(document: ImageDocument?, editableImage: EditableImage?) -> CGSize? {
        editableImage?.pixelSize ?? document?.pixelSize
    }
    
    func makeNSView(context: Context) -> ImageCanvasView {
        return ImageCanvasView()
    }
    
    func updateNSView(_ nsView: ImageCanvasView, context: Context) {
        nsView.image = document?.image
        nsView.imagePixelSize = Self.displayPixelSize(document: document, editableImage: editableImage)
        nsView.editableImage = editableImage
        nsView.viewport = viewport
        nsView.onSelectionChange = onSelectionChange
        nsView.applySelectionRestoreIfNeeded()
        nsView.tool = tool
    }
    
}
