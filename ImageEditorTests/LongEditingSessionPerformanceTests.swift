import AppKit
import XCTest
@testable import ImageEditor

/// Measures cumulative edit cost and memory on a representative project image.
final class LongEditingSessionPerformanceTests: XCTestCase {
    private let selectedRegionSize = 256
    private let cyclesPerSample = 10
    private let benchmarkImageSize = 1340
    private let benchmarkImageHeight = 1808

    /// Measures five consecutive ten-cycle editing batches on the same document.
    /// Uses the local Halloween PNG when available and a generated patterned PNG otherwise.
    func testMeasureRepeatedEditingSessionOnRepresentativePNG() throws {
        let fixture = try makeBenchmarkFixture()
        defer {
            if let temporaryDirectory = fixture.temporaryDirectory {
                try? FileManager.default.removeItem(at: temporaryDirectory)
            }
        }

        let editableImage = try XCTUnwrap(EditableImage(document: fixture.document))
        let imageWidth = Int(editableImage.pixelSize.width)
        let imageHeight = Int(editableImage.pixelSize.height)
        var nextSelectionX = (imageWidth - selectedRegionSize) / 2
        let centerY = (imageHeight - selectedRegionSize) / 2

        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()]) {
            let result = runEditingSession(
                cycles: cyclesPerSample,
                startingSelectionX: nextSelectionX,
                centerY: centerY,
                on: editableImage
            )
            XCTAssertTrue(result.succeeded)
            nextSelectionX = result.nextSelectionX
            XCTAssertLessThanOrEqual(
                result.maximumRetainedUndoBytes,
                PixelMoveUndoHistory.defaultMemoryLimitInBytes,
                "Repeated edits must respect the per-document undo-history budget"
            )
        }
    }

    /// The benchmark remains runnable on clean checkouts that do not include the local photo.
    func testBenchmarkUsesGeneratedPNGWhenLocalPhotoIsMissing() throws {
        let missingPhotoURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-benchmark-photo-\(UUID().uuidString).png")
        let fixture = try makeBenchmarkFixture(localPhotoURL: missingPhotoURL)
        let temporaryDirectory = try XCTUnwrap(fixture.temporaryDirectory)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        XCTAssertEqual(fixture.document.pixelSize, CGSize(width: benchmarkImageSize, height: benchmarkImageHeight))
        let bitmap = try XCTUnwrap(fixture.document.bitmapRepresentation)
        let sample = try XCTUnwrap(bitmap.colorAt(x: benchmarkImageSize / 2, y: benchmarkImageHeight / 2))
            .usingColorSpace(.deviceRGB)
        XCTAssertGreaterThan(try XCTUnwrap(sample).alphaComponent, 0.99)
    }

    private func runEditingSession(
        cycles: Int,
        startingSelectionX: Int,
        centerY: Int,
        on editableImage: EditableImage
    ) -> (succeeded: Bool, nextSelectionX: Int, maximumRetainedUndoBytes: Int) {
        guard let baseLayer = editableImage.layers.first,
              let imageWidth = Int(exactly: editableImage.pixelSize.width),
              let imageHeight = Int(exactly: editableImage.pixelSize.height),
              imageWidth >= selectedRegionSize,
              imageHeight >= selectedRegionSize else {
            return (false, startingSelectionX, 0)
        }

        var selectionX = startingSelectionX
        var maximumRetainedUndoBytes = 0

        for cycle in 0..<cycles {
            var cycleSucceeded = true
            autoreleasepool {
                guard let selectionGeometry = SelectionGeometry(
                    width: Double(selectedRegionSize),
                    height: Double(selectedRegionSize)
                ) else {
                    cycleSucceeded = false
                    return
                }
                let selection = Selection(
                    x: Double(selectionX),
                    y: Double(centerY),
                    geometry: selectionGeometry
                )

                guard let copiedPixels = editableImage.copyPixels(in: selection),
                      editableImage.cutPixels(in: selection) != nil,
                      let pasteSession = editableImage.beginPixelPaste(copiedPixels) else {
                    cycleSucceeded = false
                    return
                }
                _ = pasteSession.setOffset(
                    byX: selectionX - pasteSession.initialRectangle.x,
                    byY: centerY - pasteSession.initialRectangle.y
                )
                editableImage.setFloatingPixelPaste(pasteSession)
                guard editableImage.commitFloatingPixelPaste(),
                      editableImage.movePixels(in: selection, byX: 1, byY: 0) != nil else {
                    cycleSucceeded = false
                    return
                }

                // Periodically allocate and discard a full-size layer to exercise repeated layer churn.
                if cycle % 5 == 4 {
                    let temporaryLayer = editableImage.addLayer(name: "Session Churn \(selectionX)")
                    guard temporaryLayer !== baseLayer,
                          editableImage.compositedBitmap() != nil,
                          editableImage.deleteLayer(id: temporaryLayer.id) else {
                        cycleSucceeded = false
                        return
                    }
                }

                // Cropping the full canvas preserves dimensions while exercising crop history and bitmap replacement.
                if cycle == cycles - 1 {
                    guard let fullCanvasGeometry = SelectionGeometry(
                        width: Double(imageWidth),
                        height: Double(imageHeight)
                    ) else {
                        cycleSucceeded = false
                        return
                    }
                    let fullCanvasSelection = Selection(
                        x: 0,
                        y: 0,
                        geometry: fullCanvasGeometry
                    )
                    guard editableImage.crop(to: fullCanvasSelection) else {
                        cycleSucceeded = false
                        return
                    }
                }

                guard editableImage.compositedBitmap() != nil else {
                    cycleSucceeded = false
                    return
                }
                maximumRetainedUndoBytes = max(
                    maximumRetainedUndoBytes,
                    editableImage.retainedUndoMemoryInBytes
                )
                cycleSucceeded = editableImage.retainedUndoMemoryInBytes
                    <= PixelMoveUndoHistory.defaultMemoryLimitInBytes
            }

            guard cycleSucceeded else {
                return (false, selectionX, maximumRetainedUndoBytes)
            }
            selectionX += 1
        }

        return (true, selectionX, maximumRetainedUndoBytes)
    }

    private struct BenchmarkFixture {
        let document: ImageDocument
        let temporaryDirectory: URL?
    }

    private func makeBenchmarkFixture(localPhotoURL: URL? = nil) throws -> BenchmarkFixture {
        let imageURL = localPhotoURL ?? repositoryRootURL().appendingPathComponent("halloween.png")
        if FileManager.default.fileExists(atPath: imageURL.path) {
            return BenchmarkFixture(
                document: try ImageLoader.load(from: imageURL),
                temporaryDirectory: nil
            )
        }

        return try makePatternedPNGFixture()
    }

    private func makePatternedPNGFixture() throws -> BenchmarkFixture {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LongEditingSessionPerformance-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)

        let bytesPerRow = benchmarkImageSize * 4
        guard let context = CGContext(
            data: nil,
            width: benchmarkImageSize,
            height: benchmarkImageHeight,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else {
            throw BenchmarkFixtureError.couldNotCreateBitmap
        }

        for y in 0..<benchmarkImageHeight {
            for x in 0..<benchmarkImageSize {
                let offset = y * bytesPerRow + x * 4
                bytes[offset] = UInt8((x * 17 + y * 3) & 0xFF)
                bytes[offset + 1] = UInt8((x * 5 + y * 19) & 0xFF)
                bytes[offset + 2] = UInt8((x * 11 + y * 7) & 0xFF)
                bytes[offset + 3] = 255
            }
        }

        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        let pngData = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let imageURL = temporaryDirectory.appendingPathComponent("patterned-benchmark.png")
        try pngData.write(to: imageURL, options: .atomic)
        return BenchmarkFixture(
            document: try ImageLoader.load(from: imageURL),
            temporaryDirectory: temporaryDirectory
        )
    }

    private func repositoryRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private enum BenchmarkFixtureError: Error {
        case couldNotCreateBitmap
    }
}
