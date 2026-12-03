import SwiftUI
import AppKit

struct ContentView: View {
    
    @State private var documentController = ImageDocumentController()
    @State private var openedDocument: ImageDocument?
    @State private var editableImage: EditableImage?
    @State private var canvasTool: CanvasTool = .selection
    @State private var saveError: String?
    @State private var canvasViewport = CanvasViewport(
        canvasWidth: 1,
        canvasHeight: 1,
        imageWidth: 1,
        imageHeight: 1
    )

    var body: some View {
        let _ = editableImage?.revision
        VStack(spacing: 0) {

            HStack {
                Text("Image Editor")
                    .font(.headline)

                Spacer()

                Picker("Tool", selection: $canvasTool) {
                    Text("Select").tag(CanvasTool.selection)
                    Text("Move Pixels")
                        .tag(CanvasTool.movePixels)
                        .disabled(editableImage?.supportsPixelMovement != true)
                }
                .pickerStyle(.segmented)
                .frame(width: 190)

                Button("−") {
                    canvasViewport.zoomOut(around: canvasViewport.canvasCenter)
                }
                .accessibilityLabel("Zoom Out")
                .disabled(openedDocument == nil)

                Text("\(Int((canvasViewport.zoomScale * 100).rounded()))%")
                    .monospacedDigit()
                    .frame(minWidth: 44)
                    .accessibilityLabel("Zoom level")

                Button("+") {
                    canvasViewport.zoomIn(around: canvasViewport.canvasCenter)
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

                Button("Save As PNG") {
                    _ = saveEditableImageAsPNG()
                }
                .disabled(editableImage == nil)

                Button("Open Image") {
                    openImage()
                }
            }
            .padding()
            .background(Color(NSColor.windowBackgroundColor))
            .zIndex(1)

            if let document = openedDocument {
                Text("Opened: \(document.sourceURL.lastPathComponent)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 8)
            }
            Divider()
                .zIndex(1)

            ImageCanvas(
                document: openedDocument,
                editableImage: editableImage,
                tool: canvasTool,
                viewport: canvasViewport
            )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .zIndex(0)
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
        .focusedSceneValue(\.pixelMoveEditableImage, editableImage)
        .focusedSceneValue(\.canvasToolBinding, $canvasTool)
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

    private func saveEditableImageAsPNG() -> OpenImageReplacementPolicy.SaveOutcome {
        guard let editableImage else {
            return .failed
        }

        let baseName = openedDocument?.sourceURL.deletingPathExtension().lastPathComponent ?? "Untitled"
        guard let url = ImageFilePicker.choosePNGSaveURL(defaultName: "\(baseName).png") else {
            return .cancelled
        }

        guard let data = ImageExporter.pngData(from: editableImage) else {
            saveError = "The current image state could not be encoded as PNG."
            return .failed
        }

        do {
            try data.write(to: url, options: .atomic)
            editableImage.markSaved()
            return .succeeded
        } catch {
            saveError = error.localizedDescription
            return .failed
        }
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
            saveOutcome = saveEditableImageAsPNG()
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

        let saveOutcome = choice == .save ? saveEditableImageAsPNG() : nil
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
