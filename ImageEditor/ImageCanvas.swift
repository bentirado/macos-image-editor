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
    
    func makeNSView(context: Context) -> ImageCanvasView {
        return ImageCanvasView()
    }
    
    func updateNSView(_ nsView: ImageCanvasView, context: Context) {
        nsView.image = document?.image
        nsView.imagePixelSize = document?.pixelSize
        nsView.editableImage = editableImage
        nsView.viewport = viewport
        nsView.applySelectionRestoreIfNeeded()
        nsView.tool = tool
    }
    
}
