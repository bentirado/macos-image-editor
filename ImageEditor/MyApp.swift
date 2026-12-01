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
        }
    }
}

private struct EditableImageFocusedValueKey: FocusedValueKey {
    typealias Value = EditableImage
}

extension FocusedValues {
    var pixelMoveEditableImage: EditableImage? {
        get { self[EditableImageFocusedValueKey.self] }
        set { self[EditableImageFocusedValueKey.self] = newValue }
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
