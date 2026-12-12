import SwiftUI

/// Collects pixel dimensions before the editor asks about replacing unsaved work.
struct NewCanvasSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var width = String(ImageDocument.defaultWidth)
    @State private var height = String(ImageDocument.defaultHeight)
    let create: (Int, Int) -> Void

    private var dimensions: (width: Int, height: Int)? {
        guard let width = Int(width), let height = Int(height),
              ImageDocument.canCreateBlank(width: width, height: height) else { return nil }
        return (width, height)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Canvas").font(.headline)
            Form {
                TextField("Width (pixels)", text: $width)
                    .accessibilityIdentifier("new-canvas-width")
                TextField("Height (pixels)", text: $height)
                    .accessibilityIdentifier("new-canvas-height")
            }
            if dimensions == nil {
                Text("Enter positive whole numbers. Width × height must be at most \(ImageDocument.maximumBlankPixels.formatted()) pixels.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create") {
                    guard let dimensions else { return }
                    create(dimensions.width, dimensions.height)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(dimensions == nil)
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}
