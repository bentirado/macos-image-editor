import SwiftUI
import AppKit

/// The active canvas operation.
enum CanvasTool: Hashable {
    case selection
    case ellipseSelection
    case lassoSelection
    case paintbrush
    case pencil
    case line
    case shape
    case eraser
    case fillBucket
    case magicWand
    case colorPicker
    case movePixels
    case pan
    case text
    case gradient
}

/// Font settings applied to new text placed on the canvas.
struct TextSettings: Equatable {
    var fontName = "Helvetica"
    var fontSize = 24.0
    var isBold = false
    var isItalic = false
    var isUnderlined = false
}

struct GradientSettings: Equatable {
    var kind: GradientKind = .linear
    var mode: GradientMode = .color
}

struct ImageCanvas: NSViewRepresentable {
    
    let document: ImageDocument?
    let editableImage: EditableImage?
    let tool: CanvasTool
    let brushSettings: BrushSettings
    let shapeSettings: ShapeSettings
    let lineSettings: LineSettings
    let textSettings: TextSettings
    let gradientSettings: GradientSettings
    let primaryColor: PaintColor
    let secondaryColor: PaintColor
    let viewport: CanvasViewport
    let selectAllRequest: Int
    let onSelectionChange: (Selection?) -> Void
    let onColorPick: (PaintColor, Bool) -> Void

    /// Tracks menu requests independently for each canvas view.
    final class Coordinator {
        var lastSelectAllRequest: Int

        init(selectAllRequest: Int) {
            lastSelectAllRequest = selectAllRequest
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(selectAllRequest: selectAllRequest)
    }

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
        nsView.onColorPick = onColorPick
        nsView.applySelectionRestoreIfNeeded()
        nsView.brushSettings = brushSettings
        nsView.shapeSettings = shapeSettings
        nsView.lineSettings = lineSettings
        nsView.textSettings = textSettings
        nsView.gradientSettings = gradientSettings
        nsView.primaryColor = primaryColor
        nsView.secondaryColor = secondaryColor
        nsView.tool = tool
        if context.coordinator.lastSelectAllRequest != selectAllRequest {
            context.coordinator.lastSelectAllRequest = selectAllRequest
            nsView.selectEntireImage()
        }
    }
    
}
