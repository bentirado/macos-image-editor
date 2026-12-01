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
                    saveEditableImageAsPNG()
                }
                .disabled(editableImage == nil)

                Button("Open Image") {
                    guard let url = ImageFilePicker.chooseImageURL() else {
                        return
                    }
                    
                    do {
                        try documentController.open(from: url)
                        openedDocument = documentController.document
                        if let openedDocument {
                            editableImage = EditableImage(document: openedDocument)
                        } else {
                            editableImage = nil
                        }
                        canvasTool = .selection
                        if let openedDocument {
                            canvasViewport.updateImageSize(
                                width: openedDocument.pixelSize.width,
                                height: openedDocument.pixelSize.height
                            )
                            canvasViewport.fitToWindow()
                        }
                    } catch {
                        print("Failed to open image: \(error)")
                    }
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
    }

    private func saveEditableImageAsPNG() {
        guard let editableImage else {
            return
        }

        let baseName = openedDocument?.sourceURL.deletingPathExtension().lastPathComponent ?? "Untitled"
        guard let url = ImageFilePicker.choosePNGSaveURL(defaultName: "\(baseName).png") else {
            return
        }

        guard let data = ImageExporter.pngData(from: editableImage) else {
            saveError = "The current image state could not be encoded as PNG."
            return
        }

        do {
            try data.write(to: url, options: .atomic)
        } catch {
            saveError = error.localizedDescription
        }
    }
}
