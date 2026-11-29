import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    
    @State private var documentController = ImageDocumentController()
    @State private var openedDocument: ImageDocument?
    @State private var editableImage: EditableImage?
    @State private var canvasTool: CanvasTool = .selection
    @State private var saveAlertTitle = ""
    @State private var saveAlertMessage: String?
    @State private var isExportingPNG = false
    @State private var pngFileDocument = PNGFileDocument(data: Data())
    @State private var exportFilename = ""

    var body: some View {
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

                Button("Save As…", action: saveAsPNG)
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
                tool: canvasTool
            )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .zIndex(0)
        }
        .frame(minWidth: 900, minHeight: 600)
        .alert(
            saveAlertTitle,
            isPresented: Binding(
                get: { saveAlertMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        saveAlertMessage = nil
                    }
                }
            )
        ) {
            Button("OK", role: .cancel) {
                saveAlertMessage = nil
            }
        } message: {
            Text(saveAlertMessage ?? "")
        }
        .fileExporter(
            isPresented: $isExportingPNG,
            document: pngFileDocument,
            contentType: .png,
            defaultFilename: exportFilename
        ) { result in
            switch result {
            case let .success(url):
                saveAlertTitle = "Image Saved"
                saveAlertMessage = "Saved as \(url.lastPathComponent)."
            case let .failure(error):
                saveAlertTitle = "Couldn’t Save Image"
                saveAlertMessage = error.localizedDescription
            }
        }
    }

    private func saveAsPNG() {
        guard let openedDocument,
              let editableImage else {
            return
        }

        let defaultName = openedDocument.sourceURL
            .deletingPathExtension()
            .lastPathComponent + ".png"
        do {
            guard let exportBitmap = editableImage.makeExportBitmap() else {
                throw ImageExporter.ExportError.couldNotEncodePNG
            }
            pngFileDocument = PNGFileDocument(data: try ImageExporter.pngData(from: exportBitmap))
            exportFilename = (defaultName as NSString).deletingPathExtension
            isExportingPNG = true
        } catch {
            saveAlertTitle = "Couldn’t Save Image"
            saveAlertMessage = error.localizedDescription
        }
    }
}
