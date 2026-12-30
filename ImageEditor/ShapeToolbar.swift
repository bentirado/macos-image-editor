import SwiftUI

/// Shape geometry and paint options for the active canvas tool.
struct ShapeToolbar: View {
    @Binding var settings: ShapeSettings

    var body: some View {
        HStack(spacing: 10) {
            Picker("Shape", selection: $settings.kind) {
                ForEach(ShapeKind.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            Picker("Style", selection: $settings.mode) {
                Text("Outline").tag(ShapeMode.outline)
                Text("Filled").tag(ShapeMode.filled)
                Text("Outline + Fill").tag(ShapeMode.outlineAndFill)
            }
            .pickerStyle(.segmented)
            Stepper("Width: \(Int(settings.width)) px", value: $settings.width, in: 1...100, step: 1)
        }.fixedSize()
    }
}
