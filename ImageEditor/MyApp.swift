import SwiftUI

@main struct MyApp: App {
    @NSApplicationDelegateAdaptor(UnsavedChangesApplicationDelegate.self)
    private var appDelegate

    init() {
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
    }

    var body: some Scene {
        WindowGroup(id: "editor", for: UUID.self) { request in
            ContentView(newCanvasRequest: request)
        }
        .defaultLaunchBehavior(.presented)
        .commands {
            NewCanvasCommands()
            PixelMoveCommands()
            CanvasToolCommands()
            ColorsViewCommands()
            ImageCommands()
            AdjustmentsCommands()
            LayersCommands()
            ClipboardCommands()
            SaveCommands()
        }
    }
}

/// Asks the focused editor to present its canvas dimensions sheet.
private struct NewCanvasActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ResizeCanvasActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct ImageAdjustmentActionKey: FocusedValueKey {
    typealias Value = (String) -> Void
}

private struct LayerPropertiesActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct EditableImageFocusedValueKey: FocusedValueKey {
    typealias Value = EditableImage
}

private struct CanvasToolBindingFocusedValueKey: FocusedValueKey {
    typealias Value = Binding<CanvasTool>
}

private struct SaveActionFocusedValueKey: FocusedValueKey {
    typealias Value = () -> OpenImageReplacementPolicy.SaveOutcome
}

private struct SaveAsActionFocusedValueKey: FocusedValueKey {
    typealias Value = () -> OpenImageReplacementPolicy.SaveOutcome
}

private struct ClipboardEditingActionsFocusedValueKey: FocusedValueKey {
    typealias Value = ClipboardEditingActions
}

struct ClipboardEditingActions {
    let copy: () -> Bool
    let cut: () -> Bool
    let delete: () -> Bool
    let paste: () -> Void
    let selectAll: () -> Void
    let canCopy: Bool
    let canCut: Bool
    let canSelectAll: Bool
}

extension FocusedValues {
    var newCanvasAction: (() -> Void)? {
        get { self[NewCanvasActionKey.self] }
        set { self[NewCanvasActionKey.self] = newValue }
    }

    var resizeCanvasAction: (() -> Void)? {
        get { self[ResizeCanvasActionKey.self] }
        set { self[ResizeCanvasActionKey.self] = newValue }
    }

    var imageAdjustmentAction: ((String) -> Void)? {
        get { self[ImageAdjustmentActionKey.self] }
        set { self[ImageAdjustmentActionKey.self] = newValue }
    }

    var layerPropertiesAction: (() -> Void)? {
        get { self[LayerPropertiesActionKey.self] }
        set { self[LayerPropertiesActionKey.self] = newValue }
    }

    var pixelMoveEditableImage: EditableImage? {
        get { self[EditableImageFocusedValueKey.self] }
        set { self[EditableImageFocusedValueKey.self] = newValue }
    }

    var canvasToolBinding: Binding<CanvasTool>? {
        get { self[CanvasToolBindingFocusedValueKey.self] }
        set { self[CanvasToolBindingFocusedValueKey.self] = newValue }
    }

    var saveAction: (() -> OpenImageReplacementPolicy.SaveOutcome)? {
        get { self[SaveActionFocusedValueKey.self] }
        set { self[SaveActionFocusedValueKey.self] = newValue }
    }

    var saveAsAction: (() -> OpenImageReplacementPolicy.SaveOutcome)? {
        get { self[SaveAsActionFocusedValueKey.self] }
        set { self[SaveAsActionFocusedValueKey.self] = newValue }
    }

    var clipboardEditingActions: ClipboardEditingActions? {
        get { self[ClipboardEditingActionsFocusedValueKey.self] }
        set { self[ClipboardEditingActionsFocusedValueKey.self] = newValue }
    }
}

/// Routes New to the active document and keeps a separate command for opening another window.
private struct NewCanvasCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.newCanvasAction) private var newCanvas

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New…") {
                if let newCanvas {
                    newCanvas()
                } else {
                    openWindow(id: "editor", value: UUID())
                }
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("New Window") { openWindow(id: "editor") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
    }
}

/// Adds native Edit menu commands for raster clipboard operations.
private struct ClipboardCommands: Commands {
    @FocusedValue(\.clipboardEditingActions) private var actions
    @FocusedValue(\.pixelMoveEditableImage) private var editableImage

    var body: some Commands {
        // Leave the standard text commands in place while the dimensions sheet is active.
        if let actions {
            CommandGroup(replacing: .pasteboard) {
                Button("Cut") { _ = actions.cut() }
                    .keyboardShortcut("x", modifiers: .command)
                    .disabled(!actions.canCut)

                Button("Copy") { _ = actions.copy() }
                    .keyboardShortcut("c", modifiers: .command)
                    .disabled(!actions.canCopy)

                Button("Paste", action: actions.paste)
                    .keyboardShortcut("v", modifiers: .command)
                    .disabled(editableImage == nil)

                Button("Delete") { _ = actions.delete() }
                    .keyboardShortcut(.delete, modifiers: [])
                    .disabled(!actions.canCut)

                Button("Select All", action: actions.selectAll)
                    .keyboardShortcut("a", modifiers: .command)
                    .disabled(!actions.canSelectAll)
            }
        }
    }
}

/// Adds the standard undo and redo menu actions for pixel moves.
private struct PixelMoveCommands: Commands {
    @FocusedValue(\.pixelMoveEditableImage) private var editableImage

    var body: some Commands {
        if let editableImage {
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") {
                    _ = editableImage.undoPixelMove()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!editableImage.canUndoPixelMove)

                Button("Redo") {
                    _ = editableImage.redoPixelMove()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!editableImage.canRedoPixelMove)
            }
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
                cycleSelectionTool()
            }
            .keyboardShortcut("s", modifiers: [])
            .disabled(canvasTool == nil)

            Button("Ellipse Select") {
                canvasTool?.wrappedValue = .ellipseSelection
            }
            .disabled(canvasTool == nil)

            Button("Lasso Select") {
                canvasTool?.wrappedValue = .lassoSelection
            }
            .disabled(canvasTool == nil)

            Button("Paintbrush") {
                canvasTool?.wrappedValue = .paintbrush
            }
            .keyboardShortcut("b", modifiers: [])
            .disabled(canvasTool == nil)

            Button("Pencil") {
                canvasTool?.wrappedValue = .pencil
            }
            .keyboardShortcut("p", modifiers: [])
            .disabled(canvasTool == nil)

            Button("Shape") { canvasTool?.wrappedValue = .shape }
                .keyboardShortcut("o", modifiers: [])
                .disabled(canvasTool == nil)

            Button("Line") {
                canvasTool?.wrappedValue = .line
            }
            .keyboardShortcut("l", modifiers: [])
            .disabled(canvasTool == nil)

            Button("Text") {
                canvasTool?.wrappedValue = .text
            }
            .keyboardShortcut("t", modifiers: [])
            .disabled(canvasTool == nil)

            Button("Eraser") {
                canvasTool?.wrappedValue = .eraser
            }
            .keyboardShortcut("e", modifiers: [])
            .disabled(canvasTool == nil)

            Button("Fill Bucket") {
                canvasTool?.wrappedValue = .fillBucket
            }
            .keyboardShortcut("f", modifiers: [])
            .disabled(canvasTool == nil)

            Button("Magic Wand") {
                canvasTool?.wrappedValue = .magicWand
            }
            .disabled(canvasTool == nil)

            Button("Color Picker") { canvasTool?.wrappedValue = .colorPicker }
                .keyboardShortcut("i", modifiers: [])
                .disabled(canvasTool == nil)
            Button("Color Picker (K)") { canvasTool?.wrappedValue = .colorPicker }
                .keyboardShortcut("k", modifiers: [])
                .disabled(canvasTool == nil)

            Button("Move Pixels") {
                canvasTool?.wrappedValue = .movePixels
            }
            .keyboardShortcut("m", modifiers: [])
            .disabled(canvasTool == nil || editableImage?.supportsPixelMovement != true)

            Button("Pan") { canvasTool?.wrappedValue = .pan }
                .keyboardShortcut("h", modifiers: [])
                .disabled(canvasTool == nil)

            Button("Gradient") { canvasTool?.wrappedValue = .gradient }
                .keyboardShortcut("g", modifiers: [])
                .disabled(canvasTool == nil)
        }
    }

    private func cycleSelectionTool() {
        guard let canvasTool else { return }
        let selectionTools: [CanvasTool] = [.selection, .ellipseSelection, .lassoSelection, .magicWand]
        guard let index = selectionTools.firstIndex(of: canvasTool.wrappedValue) else {
            canvasTool.wrappedValue = .selection
            return
        }
        canvasTool.wrappedValue = selectionTools[(index + 1) % selectionTools.count]
    }
}

/// Presents canvas operations for the focused image window.
private struct ImageCommands: Commands {
    @FocusedValue(\.resizeCanvasAction) private var resizeCanvas
    @FocusedValue(\.imageAdjustmentAction) private var adjustImage
    @FocusedValue(\.pixelMoveEditableImage) private var editableImage

    var body: some Commands {
        CommandMenu("Image") {
            Button("Flip Horizontal") {
                _ = editableImage?.flipCanvas(horizontally: true)
            }
            .disabled(editableImage == nil)

            Button("Flip Vertical") {
                _ = editableImage?.flipCanvas(horizontally: false)
            }
            .disabled(editableImage == nil)

            Divider()

            Button("Resize Canvas…") { resizeCanvas?() }
                .disabled(resizeCanvas == nil)
        }
    }
}

private struct AdjustmentsCommands: Commands {
    @FocusedValue(\.imageAdjustmentAction) private var adjustImage
    @FocusedValue(\.pixelMoveEditableImage) private var editableImage

    var body: some Commands {
        CommandMenu("Adjustments") {
            Button("Auto Level") { _ = editableImage?.applyAutoLevel() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(editableImage == nil)
            Button("Black and White") {
                applyImmediateAdjustment(title: "Black and White", transform: ImageAdjustmentProcessor.blackAndWhite)
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            .disabled(editableImage == nil)
            Button("Brightness/Contrast…") { adjustImage?("Brightness/Contrast") }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(adjustImage == nil)
            Button("Curves…") { adjustImage?("Curves") }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(adjustImage == nil)
            Button("Hue/Saturation…") { adjustImage?("Hue/Saturation") }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(adjustImage == nil)
            Button("Invert Colors") {
                applyImmediateAdjustment(title: "Invert Colors", transform: ImageAdjustmentProcessor.invertColors)
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .disabled(editableImage == nil)
            Button("Levels…") { adjustImage?("Levels") }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(adjustImage == nil)
            Button("Posterize…") { adjustImage?("Posterize") }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(adjustImage == nil)
            Button("Sepia") {
                applyImmediateAdjustment(title: "Sepia", transform: ImageAdjustmentProcessor.sepia)
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(editableImage == nil)
        }
    }

    private func applyImmediateAdjustment(
        title: String,
        transform: (NSBitmapImageRep) -> NSBitmapImageRep?
    ) {
        guard let editableImage, let output = transform(editableImage.bitmap) else { return }
        _ = editableImage.applyRasterAdjustment(output, title: title)
    }
}

/// Provides operations for the currently selected layer.
private struct LayersCommands: Commands {
    @FocusedValue(\.pixelMoveEditableImage) private var editableImage
    @FocusedValue(\.layerPropertiesAction) private var showLayerProperties

    var body: some Commands {
        CommandMenu("Layers") {
            Button("Flip Horizontal") {
                guard let editableImage else { return }
                _ = editableImage.flipLayer(id: editableImage.activeLayerID, horizontally: true)
            }
            .disabled(editableImage == nil)

            Button("Flip Vertical") {
                guard let editableImage else { return }
                _ = editableImage.flipLayer(id: editableImage.activeLayerID, horizontally: false)
            }
            .disabled(editableImage == nil)

            Divider()

            Button("Layer Properties…") { showLayerProperties?() }
                .disabled(editableImage == nil || showLayerProperties == nil)
        }
    }
}

/// Adds Save and Save As commands for the focused image window.
private struct SaveCommands: Commands {
    @FocusedValue(\.saveAction) private var saveAction
    @FocusedValue(\.saveAsAction) private var saveAsAction
    @FocusedValue(\.pixelMoveEditableImage) private var editableImage

    var body: some Commands {
        CommandGroup(replacing: .saveItem) {
            Button("Save") {
                _ = saveAction?()
            }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(saveAction == nil || editableImage == nil)

            Button("Save As…") {
                _ = saveAsAction?()
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(saveAsAction == nil || editableImage == nil)
        }
    }
}


private struct ColorsVisibilityKey: FocusedValueKey {
    typealias Value = Binding<Bool>
}

extension FocusedValues {
    var colorsVisibility: Binding<Bool>? {
        get { self[ColorsVisibilityKey.self] }
        set { self[ColorsVisibilityKey.self] = newValue }
    }
}

/// Adds the floating Colors panel to the standard View menu.
private struct ColorsViewCommands: Commands {
    @FocusedValue(\.colorsVisibility) private var visibility

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button("Colors") {
                if let visibility { visibility.wrappedValue.toggle() }
            }
            .disabled(visibility == nil)
        }
    }
}
