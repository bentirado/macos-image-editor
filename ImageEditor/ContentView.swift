import SwiftUI
import AppKit

struct ContentView: View {
    
    @State private var documentController = ImageDocumentController()
    @State private var openedDocument: ImageDocument?
    @State private var editableImage: EditableImage?
    @State private var canvasTool: CanvasTool = .selection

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
    }
}
