import AppKit
import XCTest
@testable import ImageEditor

/// Measures capped gradient previews and full-resolution gradient application without timing fixture setup.
final class GradientPerformanceTests: XCTestCase {
    private let width = 2048
    private let height = 1536
    private let primary = PaintColor(red: 0.9, green: 0.1, blue: 0.2)
    private let secondary = PaintColor(red: 0.1, green: 0.2, blue: 0.9)

    func testBenchmarkGradientPreview() throws {
        let image = try makeEditable()
        var samples: [Double] = []
        for _ in 0..<3 {
            let start = ProcessInfo.processInfo.systemUptime
            let preview = image.gradientPreviewImage(from: CGPoint(x: 0, y: height / 2),
                                                     to: CGPoint(x: width - 1, y: height / 2),
                                                     kind: .linear, mode: .color,
                                                     primary: primary, secondary: secondary,
                                                     selection: nil, reversed: false)
            samples.append(ProcessInfo.processInfo.systemUptime - start)
            XCTAssertNotNil(preview)
        }
        report("Gradient preview", samples)
    }

    func testBenchmarkFullResolutionGradientApply() throws {
        let image = try makeEditable()
        var samples: [Double] = []
        for _ in 0..<3 {
            let start = ProcessInfo.processInfo.systemUptime
            let applied = image.applyGradient(from: CGPoint(x: 0, y: height / 2),
                                              to: CGPoint(x: width - 1, y: height / 2),
                                              kind: .linear, mode: .color,
                                              primary: primary, secondary: secondary,
                                              selection: nil, reversed: false)
            samples.append(ProcessInfo.processInfo.systemUptime - start)
            XCTAssertTrue(applied)
            XCTAssertTrue(image.undoPixelMove())
        }
        report("Gradient apply", samples)
    }

    private func makeEditable() throws -> EditableImage {
        let document = try XCTUnwrap(ImageDocument.blank(width: width, height: height))
        return try XCTUnwrap(EditableImage(document: document))
    }

    private func report(_ label: String, _ samples: [Double]) {
        let sorted = samples.sorted()
        print("\(label) \(width)×\(height) median seconds: \(sorted[1]); samples: \(sorted)")
    }
}
