import AppKit
import XCTest
@testable import ImageEditor

/// Measures complete fill operations, including region detection and undo recording.
final class FillBucketPerformanceTests: XCTestCase {
    func testBenchmarkUniformCanvasFill() throws {
        try benchmarkFill(width: 2048, height: 1536, barrier: false)
    }

    func testBenchmarkBoundedRegionFill() throws {
        try benchmarkFill(width: 2048, height: 1536, barrier: true)
    }

    func testBenchmarkLargeUniformCanvasFill() throws {
        try benchmarkFill(width: 4000, height: 3000, barrier: false)
    }

    /// Reports three samples with fixture creation and undo outside the measured interval.
    private func benchmarkFill(width: Int, height: Int, barrier: Bool) throws {
        var samples: [Double] = []
        for _ in 0..<3 {
            let document = try XCTUnwrap(ImageDocument.blank(width: width, height: height))
            let image = try XCTUnwrap(EditableImage(document: document))
            let layer = try XCTUnwrap(image.layers.first)
            if barrier {
                let black = NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 1)
                for row in 0..<height { layer.bitmap.setColor(black, atX: width / 2, y: row) }
            }
            let start = ProcessInfo.processInfo.systemUptime
            let filled = image.fill(at: CGPoint(x: width / 4, y: height / 2), color: PaintColor(red: 0, green: 0, blue: 1))
            samples.append(ProcessInfo.processInfo.systemUptime - start)
            XCTAssertTrue(filled)
            XCTAssertEqual(try XCTUnwrap(layer.bitmap.colorAt(x: 0, y: 0)).redComponent, 0, accuracy: 0.01)
            if barrier {
                XCTAssertEqual(try XCTUnwrap(layer.bitmap.colorAt(x: width - 1, y: 0)).redComponent, 1, accuracy: 0.01)
            }
        }
        let sorted = samples.sorted()
        print("Fill Bucket \(width)×\(height) barrier=\(barrier) median seconds: \(sorted[1]); samples: \(sorted)")
    }
}
