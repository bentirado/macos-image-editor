import SwiftUI

/// Controls for the current line's width, pattern, and end decorations.
struct LineToolbar: View {
    @Binding var settings: LineSettings

    var body: some View {
        HStack(spacing: 10) {
            Stepper("Curve points: \(settings.curvePointCount)", value: $settings.curvePointCount, in: 0...8)
                .fixedSize()
            Stepper("Width: \(Int(settings.width)) px", value: $settings.width, in: 1...100, step: 1)
                .fixedSize()
            Picker("Style", selection: $settings.style) {
                ForEach(LineStyle.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }.fixedSize()
            Picker("Start", selection: $settings.startCap) {
                ForEach(LineCap.allCases, id: \.self) { Text($0.title).tag($0) }
            }.fixedSize()
            Picker("End", selection: $settings.endCap) {
                ForEach(LineCap.allCases, id: \.self) { Text($0.title).tag($0) }
            }.fixedSize()
        }
        .help("Drag curve handles to shape the line. Press Return to apply or Escape to cancel.")
    }
}
