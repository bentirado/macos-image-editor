import SwiftUI

@main struct MyApp: App {
    @NSApplicationDelegateAdaptor(UnsavedChangesApplicationDelegate.self)
    private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .commands {
            PixelMoveCommands()
            CanvasToolCommands()
        }
    }
}

private struct EditableImageFocusedValueKey: FocusedValueKey {
    typealias Value = EditableImage
}

private struct CanvasToolBindingFocusedValueKey: FocusedValueKey {
    typealias Value = Binding<CanvasTool>
}

extension FocusedValues {
    var pixelMoveEditableImage: EditableImage? {
        get { self[EditableImageFocusedValueKey.self] }
        set { self[EditableImageFocusedValueKey.self] = newValue }
    }

    var canvasToolBinding: Binding<CanvasTool>? {
        get { self[CanvasToolBindingFocusedValueKey.self] }
        set { self[CanvasToolBindingFocusedValueKey.self] = newValue }
    }
}

/// Adds the standard undo and redo menu actions for pixel moves.
private struct PixelMoveCommands: Commands {
    @FocusedValue(\.pixelMoveEditableImage) private var editableImage

    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") {
                _ = editableImage?.undoPixelMove()
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(editableImage?.canUndoPixelMove != true)

            Button("Redo") {
                _ = editableImage?.redoPixelMove()
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(editableImage?.canRedoPixelMove != true)
        }
    }
}

/// Adds the standard keyboard shortcuts for selecting canvas tools.
private struct CanvasToolCommands: Commands {
    @FocusedValue(\.canvasToolBinding) private var canvasTool
    @FocusedValue(\.pixelMoveEditableImage) private var editableImage

    var body: some Commands {
        CommandMenu("Tools") {
            Button("Select") {
                canvasTool?.wrappedValue = .selection
            }
            .keyboardShortcut("s", modifiers: [])
            .disabled(canvasTool == nil)

            Button("Move Pixels") {
                canvasTool?.wrappedValue = .movePixels
            }
            .keyboardShortcut("m", modifiers: [])
            .disabled(canvasTool == nil || editableImage?.supportsPixelMovement != true)
        }
    }
}
