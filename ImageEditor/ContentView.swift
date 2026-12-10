import SwiftUI
import AppKit

struct ContentView: View {
    
    @State private var documentController = ImageDocumentController()
    @State private var openedDocument: ImageDocument?
    @State private var editableImage: EditableImage?
    @State private var rememberedSaveDestination: URL?
    @State private var canvasTool: CanvasTool = .selection
    @State private var canvasSelection: Selection?
    @State private var saveError: String?
    @State private var layerToRename: UUID?
    @State private var layerNameDraft = ""
    @State private var canvasViewport = CanvasViewport(
        canvasWidth: 1,
        canvasHeight: 1,
        imageWidth: 1,
        imageHeight: 1
    )

    var body: some View {
        let _ = editableImage?.revision
        VStack(spacing: 0) {

            HStack(spacing: 12) {
                HStack(spacing: 12) {
                    Button {
                        openImage()
                    } label: {
                        Label("Open Image", systemImage: "folder")
                    }
                    .accessibilityLabel("Open Image")

                    Button {
                        _ = savePNG(isSaveAs: true)
                    } label: {
                        Label("Save As PNG", systemImage: "square.and.arrow.down")
                    }
                    .accessibilityLabel("Save As PNG")
                    .disabled(editableImage == nil)

                }
                .buttonStyle(.borderless)

                if let document = openedDocument {
                    Divider().frame(height: 18)
                    Text(document.sourceURL.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 12)

                HStack(spacing: 4) {
                    Button {
                        canvasViewport.zoomOut(around: canvasViewport.canvasCenter)
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                            .frame(width: 26, height: 24)
                    }
                    .accessibilityLabel("Zoom Out")
                    .disabled(openedDocument == nil)

                    Text("\(Int((canvasViewport.zoomScale * 100).rounded()))%")
                        .monospacedDigit()
                        .frame(minWidth: 42)
                        .accessibilityLabel("Zoom level")

                    Button {
                        canvasViewport.zoomIn(around: canvasViewport.canvasCenter)
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                            .frame(width: 26, height: 24)
                    }
                    .accessibilityLabel("Zoom In")
                    .disabled(openedDocument == nil)

                    Button("100%") {
                        canvasViewport.set100Percent(around: canvasViewport.canvasCenter)
                    }
                    .disabled(openedDocument == nil)

                    Button("Fit") {
                        canvasViewport.fitToWindow()
                    }
                    .disabled(openedDocument == nil)
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(nsColor: .windowBackgroundColor))
            Divider()
                .zIndex(1)

            HStack(spacing: 0) {
                toolPalette
                Divider()
                ImageCanvas(
                    document: openedDocument,
                    editableImage: editableImage,
                    tool: canvasTool,
                    viewport: canvasViewport,
                    onSelectionChange: { canvasSelection = $0 }
                )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .zIndex(0)

                Divider()
                layersPanel
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 900, minHeight: 600)
        .alert(
            "Unable to Save PNG",
            isPresented: Binding(
                get: { saveError != nil },
                set: { isPresented in
                    if !isPresented {
                        saveError = nil
                    }
                }
            )
        ) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(saveError ?? "The image could not be saved.")
        }
        .alert(
            "Rename Layer",
            isPresented: Binding(
                get: { layerToRename != nil },
                set: { isPresented in
                    if !isPresented { layerToRename = nil }
                }
            )
        ) {
            TextField("Layer Name", text: $layerNameDraft)
            Button("Cancel", role: .cancel) { layerToRename = nil }
            Button("Rename") {
                if let layerToRename {
                    _ = editableImage?.renameLayer(id: layerToRename, to: layerNameDraft)
                }
                layerToRename = nil
            }
        } message: {
            Text("Enter a name for this layer.")
        }
        .focusedSceneValue(\.pixelMoveEditableImage, editableImage)
        .focusedSceneValue(\.canvasToolBinding, $canvasTool)
        .focusedSceneValue(\.saveAction, { savePNG() })
        .focusedSceneValue(\.saveAsAction, { savePNG(isSaveAs: true) })
        .focusedSceneValue(
            \.clipboardEditingActions,
            ClipboardEditingActions(
                copy: { copySelectionToClipboard() },
                cut: { cutSelectionToClipboard() },
                canCopy: editableImage?.canCopyPixels(in: canvasSelection) == true,
                canCut: editableImage?.canCopyPixels(in: canvasSelection) == true
            )
        )
        .task {
#if DEBUG
            loadUITestFixtureIfRequested()
#endif
        }
        .background {
            UnsavedChangesExitGuard(
                hasUnsavedChanges: { editableImage?.hasUnsavedChanges == true },
                requestWindowClose: { requestExit(.windowClose) },
                requestApplicationQuit: { requestExit(.applicationQuit) }
            )
            .frame(width: 0, height: 0)
        }
    }

    /// Keeps canvas modes together and separates the immediate crop action from them.
    private var toolPalette: some View {
        VStack(spacing: 5) {
            Text("Tools")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)

            toolButton("Select", symbol: "rectangle.dashed", tool: .selection)
                .help("Rectangle Select (S)")
            toolButton("Move Pixels", symbol: "arrow.up.and.down.and.arrow.left.and.right", tool: .movePixels)
                .disabled(editableImage?.supportsPixelMovement != true)
                .help("Move Selected Pixels (M)")

            Divider().padding(.vertical, 3)

            Button {
                guard let editableImage, let canvasSelection else { return }
                _ = editableImage.crop(to: canvasSelection)
            } label: {
                paletteIcon("crop")
            }
            .accessibilityLabel("Crop to Selection")
            .help("Crop to Selection")
            .disabled(editableImage?.canCrop(to: canvasSelection) != true)
        }
        .buttonStyle(.plain)
        .padding(8)
        .frame(width: 58)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    /// Uses the same selection binding as menu shortcuts and paste.
    private func toolButton(_ title: String, symbol: String, tool: CanvasTool) -> some View {
        let selected = canvasTool == tool
        return Button {
            canvasTool = tool
        } label: {
            paletteIcon(symbol)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.accentColor.opacity(0.18))
                            .strokeBorder(Color.accentColor, lineWidth: 1)
                    }
                }
        }
        .accessibilityLabel(title)
        .accessibilityValue(selected ? "Selected" : "Not selected")
    }

    /// Gives every palette action the same icon size and click target.
    private func paletteIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .medium))
            .frame(width: 38, height: 34)
            .contentShape(Rectangle())
    }

    private var layersPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Layers")
                    .font(.headline)
                Spacer()
                Button {
                    guard let editableImage else { return }
                    _ = editableImage.addLayer(name: "Layer \(editableImage.layers.count + 1)")
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Layer")
                .disabled(editableImage == nil)

                Button {
                    guard let editableImage else { return }
                    _ = editableImage.deleteLayer(id: editableImage.activeLayerID)
                } label: {
                    Image(systemName: "minus")
                }
                .accessibilityLabel("Delete Active Layer")
                .disabled(editableImage.map { $0.layers.count <= 1 } ?? true)
            }

            if let editableImage {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(Array(editableImage.layers.enumerated()).reversed(), id: \.element.id) { item in
                            layerRow(
                                item.element,
                                stackIndex: item.offset,
                                in: editableImage
                            )
                        }
                    }
                }
            } else {
                Text("Open an image to add layers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: 220)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.55))
    }

    private func layerRow(_ layer: EditableLayer, stackIndex: Int, in editableImage: EditableImage) -> some View {
        HStack(spacing: 5) {
            Button {
                _ = editableImage.setLayerVisibility(id: layer.id, isVisible: !layer.isVisible)
            } label: {
                Image(systemName: layer.isVisible ? "eye" : "eye.slash")
                    .frame(width: 18)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(layer.isVisible ? "Hide \(layer.name)" : "Show \(layer.name)")

            Button {
                _ = editableImage.setActiveLayer(id: layer.id)
            } label: {
                Text(layer.name)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Select \(layer.name)")
            .accessibilityIdentifier("layer-select-\(layer.id.uuidString)")
            .contextMenu {
                Button("Rename") {
                    layerNameDraft = layer.name
                    layerToRename = layer.id
                }
            }

            Button {
                _ = editableImage.moveLayer(id: layer.id, toIndex: stackIndex + 1)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Move \(layer.name) Up")
            .disabled(stackIndex >= editableImage.layers.count - 1)

            Button {
                _ = editableImage.moveLayer(id: layer.id, toIndex: stackIndex - 1)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Move \(layer.name) Down")
            .disabled(stackIndex <= 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(editableImage.activeLayerID == layer.id
                    ? Color.accentColor.opacity(0.16)
                    : Color.clear)
        }
        .contentShape(Rectangle())
    }

    private func savePNG(isSaveAs: Bool = false) -> OpenImageReplacementPolicy.SaveOutcome {
        guard let editableImage else {
            return .failed
        }

        let action = SaveDestinationPolicy.action(
            isSaveAs: isSaveAs,
            rememberedDestination: rememberedSaveDestination
        )
        let destination: URL
        switch action {
        case .presentSaveAs:
            let baseName = openedDocument?.sourceURL.deletingPathExtension().lastPathComponent ?? "Untitled"
            guard let selectedURL = ImageFilePicker.choosePNGSaveURL(defaultName: "\(baseName).png") else {
                return .cancelled
            }
            destination = selectedURL
        case let .writeTo(rememberedURL):
            destination = rememberedURL
        }

        guard let data = ImageExporter.pngData(from: editableImage) else {
            saveError = "The current image state could not be encoded as PNG."
            return .failed
        }

        do {
            try data.write(to: destination, options: .atomic)
            rememberedSaveDestination = SaveDestinationPolicy.destinationAfterWrite(
                to: destination,
                outcome: .succeeded,
                previousDestination: rememberedSaveDestination
            )
            editableImage.markSaved()
            return .succeeded
        } catch {
            rememberedSaveDestination = SaveDestinationPolicy.destinationAfterWrite(
                to: destination,
                outcome: .failed,
                previousDestination: rememberedSaveDestination
            )
            saveError = error.localizedDescription
            return .failed
        }
    }

    private func copySelectionToClipboard() -> Bool {
        guard let editableImage,
              let canvasSelection,
              let snapshot = editableImage.copyPixels(in: canvasSelection) else {
            return false
        }
        return ImageClipboard.write(snapshot)
    }

    private func cutSelectionToClipboard() -> Bool {
        guard let editableImage,
              let canvasSelection,
              let snapshot = editableImage.copyPixels(in: canvasSelection),
              ImageClipboard.write(snapshot) else {
            return false
        }
        return editableImage.cutPixels(in: canvasSelection) != nil
    }

    private func openImage() {
        // Select the candidate first so canceling the picker never prompts or mutates state.
        guard let url = ImageFilePicker.chooseImageURL(),
              mayReplaceCurrentDocument() else {
            return
        }

        do {
            let document = try ImageLoader.load(from: url)
            guard let newEditableImage = EditableImage(document: document) else {
                print("Failed to create an editable copy of the selected image")
                return
            }

            // Replace the document only after loading and editable-copy creation succeed.
            install(document: document, editableImage: newEditableImage)
        } catch {
            print("Failed to open image: \(error)")
        }
    }

    private func install(document: ImageDocument, editableImage: EditableImage) {
        documentController.open(document)
        openedDocument = document
        self.editableImage = editableImage
        canvasSelection = nil
        rememberedSaveDestination = SaveDestinationPolicy.destinationAfterOpeningNewImage()
        canvasTool = .selection
        canvasViewport.updateImageSize(
            width: document.pixelSize.width,
            height: document.pixelSize.height
        )
        canvasViewport.fitToWindow()
    }

#if DEBUG
    /// Loads a deterministic image fixture supplied by UI automation in Debug builds.
    private func loadUITestFixtureIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"],
              !path.isEmpty else {
            return
        }

        do {
            let document = try ImageLoader.load(from: URL(fileURLWithPath: path))
            guard let newEditableImage = EditableImage(document: document) else {
                print("UI test fixture could not be made editable")
                return
            }
            install(document: document, editableImage: newEditableImage)
        } catch {
            print("Failed to load UI test fixture: \(error)")
        }
    }
#endif

    private func mayReplaceCurrentDocument() -> Bool {
        let hasUnsavedChanges = editableImage?.hasUnsavedChanges == true
        guard hasUnsavedChanges else {
            return OpenImageReplacementPolicy.shouldReplace(
                hasUnsavedChanges: false,
                choice: nil
            )
        }

        let alert = NSAlert()
        alert.messageText = "Save changes before opening another image?"
        alert.informativeText = "Your edits to this image have not been saved."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")

        let choice: OpenImageReplacementPolicy.Choice
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            choice = .save
        case .alertSecondButtonReturn:
            choice = .discard
        default:
            choice = .cancel
        }

        let saveOutcome: OpenImageReplacementPolicy.SaveOutcome?
        if choice == .save {
            saveOutcome = savePNG()
        } else {
            saveOutcome = nil
        }

        return OpenImageReplacementPolicy.shouldReplace(
            hasUnsavedChanges: true,
            choice: choice,
            saveOutcome: saveOutcome
        )
    }

    private enum ExitRequest {
        case windowClose
        case applicationQuit
    }

    private func requestExit(_ exitRequest: ExitRequest) -> Bool {
        let hasUnsavedChanges = editableImage?.hasUnsavedChanges == true
        guard hasUnsavedChanges else {
            switch exitRequest {
            case .windowClose:
                return UnsavedChangesExitPolicy.shouldCloseWindow(
                    hasUnsavedChanges: false,
                    choice: nil
                )
            case .applicationQuit:
                return UnsavedChangesExitPolicy.shouldQuitApplication(
                    hasUnsavedChanges: false,
                    choice: nil
                )
            }
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        switch exitRequest {
        case .windowClose:
            alert.messageText = "Save changes before closing this window?"
        case .applicationQuit:
            alert.messageText = "Save changes before quitting ImageEditor?"
        }
        alert.informativeText = "Your edits to this image have not been saved."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")

        let choice: OpenImageReplacementPolicy.Choice
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            choice = .save
        case .alertSecondButtonReturn:
            choice = .discard
        default:
            choice = .cancel
        }

        let saveOutcome = choice == .save ? savePNG() : nil
        switch exitRequest {
        case .windowClose:
            return UnsavedChangesExitPolicy.shouldCloseWindow(
                hasUnsavedChanges: true,
                choice: choice,
                saveOutcome: saveOutcome
            )
        case .applicationQuit:
            return UnsavedChangesExitPolicy.shouldQuitApplication(
                hasUnsavedChanges: true,
                choice: choice,
                saveOutcome: saveOutcome
            )
        }
    }
}
