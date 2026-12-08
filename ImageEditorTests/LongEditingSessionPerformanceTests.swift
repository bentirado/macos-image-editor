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

    /// Measures the full-image copy, clipboard, new-layer, and floating-paste path.
    func testMeasureFullImageCopyPasteToNewLayer() throws {
        let fixture = try makeBenchmarkFixture()
        defer {
            if let temporaryDirectory = fixture.temporaryDirectory {
                try? FileManager.default.removeItem(at: temporaryDirectory)
            }
        }

        let imageWidth = Int(fixture.document.pixelSize.width)
        let imageHeight = Int(fixture.document.pixelSize.height)
        let imageCopies = try (0..<5).map { _ in
            try XCTUnwrap(EditableImage(document: fixture.document))
        }
        let pasteboards = try (0..<imageCopies.count).map { _ in
            NSPasteboard(name: NSPasteboard.Name("FullImageClipboardPerformance-\(UUID().uuidString)"))
        }
        defer { pasteboards.forEach { $0.releaseGlobally() } }
        let wholeImageGeometry = try XCTUnwrap(
            SelectionGeometry(width: Double(imageWidth), height: Double(imageHeight))
        )
        let wholeImageSelection = Selection(x: 0, y: 0, geometry: wholeImageGeometry)
        var sampleReports: [String] = []
        for sampleIndex in imageCopies.indices {
            let editableImage = imageCopies[sampleIndex]
            let pasteboard = pasteboards[sampleIndex]

            let copyStart = ProcessInfo.processInfo.systemUptime
            let copiedPixels = editableImage.copyPixels(in: wholeImageSelection)
            let extractionSeconds = ProcessInfo.processInfo.systemUptime - copyStart
            guard let copiedPixels else {
                XCTFail("Expected the full image selection to be copied")
                return
            }

            let clipboardWriteStart = ProcessInfo.processInfo.systemUptime
            let didWriteToClipboard = ImageClipboard.write(copiedPixels, to: pasteboard)
            let clipboardWriteSeconds = ProcessInfo.processInfo.systemUptime - clipboardWriteStart
            guard didWriteToClipboard else {
                XCTFail("Expected the copied full image to be written to the clipboard")
                return
            }

            let layerAddStart = ProcessInfo.processInfo.systemUptime
            let newLayer = editableImage.addLayer(name: "Full Image Paste")
            let layerAddSeconds = ProcessInfo.processInfo.systemUptime - layerAddStart
            XCTAssertTrue(editableImage.activeLayerID == newLayer.id)

            let clipboardReadStart = ProcessInfo.processInfo.systemUptime
            let clipboardPixels = ImageClipboard.read(from: pasteboard)
            let clipboardReadSeconds = ProcessInfo.processInfo.systemUptime - clipboardReadStart
            guard let clipboardPixels else {
                XCTFail("Expected the full image clipboard contents to be decoded")
                return
            }

            let beginPasteStart = ProcessInfo.processInfo.systemUptime
            let pasteSession = editableImage.beginPixelPaste(clipboardPixels)
            let beginPasteSeconds = ProcessInfo.processInfo.systemUptime - beginPasteStart
            guard let pasteSession else {
                XCTFail("Expected the decoded full image to begin a paste on the new layer")
                return
            }
            editableImage.setFloatingPixelPaste(pasteSession)

            XCTAssertEqual(pasteSession.pixelRegion.pixelsWide, imageWidth)
            XCTAssertEqual(pasteSession.pixelRegion.pixelsHigh, imageHeight)
            XCTAssertTrue(editableImage.floatingPixelPaste === pasteSession)
            sampleReports.append(
                "Full-image clipboard sample \(sampleIndex + 1): " +
                "extract=\(extractionSeconds)s, clipboardWrite=\(clipboardWriteSeconds)s, " +
                "addLayer=\(layerAddSeconds)s, clipboardRead=\(clipboardReadSeconds)s, " +
                "beginPixelPaste=\(beginPasteSeconds)s"
            )
        }

        let report = sampleReports.joined(separator: "\n")
        let attachment = XCTAttachment(string: report)
        attachment.name = "Full-image clipboard timing samples"
        attachment.lifetime = .keepAlways
        XCTContext.runActivity(named: "Full-image clipboard stage timings") { activity in
            activity.add(attachment)
        }
        print(report)
    }

    /// Measures full-canvas selection extraction separately and checks representative copied pixels.
    func testMeasureFullImageCopyExtraction() throws {
        let fixture = try makeBenchmarkFixture()
        defer {
            if let temporaryDirectory = fixture.temporaryDirectory {
                try? FileManager.default.removeItem(at: temporaryDirectory)
            }
        }

        let editableImage = try XCTUnwrap(EditableImage(document: fixture.document))
        let sourceBitmap = editableImage.bitmap
        let imageWidth = sourceBitmap.pixelsWide
        let imageHeight = sourceBitmap.pixelsHigh
        let wholeImageGeometry = try XCTUnwrap(
            SelectionGeometry(width: Double(imageWidth), height: Double(imageHeight))
        )
        let wholeImageSelection = Selection(x: 0, y: 0, geometry: wholeImageGeometry)
        let samplePoints = [
            (0, 0),
            (imageWidth - 1, 0),
            (0, imageHeight - 1),
            (imageWidth - 1, imageHeight - 1),
            (imageWidth / 2, imageHeight / 2)
        ]
        let sourceSamples = try samplePoints.map { x, y in
            try rgbaComponents(sourceBitmap, x: x, y: y)
        }
        let originalRevision = editableImage.revision
        var extractionTimings: [String] = []

        for sampleIndex in 0..<5 {
            let start = ProcessInfo.processInfo.systemUptime
            let copiedPixels = try XCTUnwrap(editableImage.copyPixels(in: wholeImageSelection))
            let extractionSeconds = ProcessInfo.processInfo.systemUptime - start

            XCTAssertEqual(copiedPixels.pixelsWide, imageWidth)
            XCTAssertEqual(copiedPixels.pixelsHigh, imageHeight)
            for (pointIndex, point) in samplePoints.enumerated() {
                let copiedSample = try rgbaComponents(copiedPixels, x: point.0, y: point.1)
                for componentIndex in 0..<4 {
                    XCTAssertEqual(
                        copiedSample[componentIndex],
                        sourceSamples[pointIndex][componentIndex],
                        accuracy: 0.01,
                        "Copied sample at (\(point.0), \(point.1)) must match the source"
                    )
                }
            }
            XCTAssertEqual(editableImage.revision, originalRevision)
            extractionTimings.append("copy sample \(sampleIndex + 1): \(extractionSeconds)s")
        }

        let report = extractionTimings.joined(separator: "\n")
        let attachment = XCTAttachment(string: report)
        attachment.name = "Full-image copy extraction timings"
        attachment.lifetime = .keepAlways
        XCTContext.runActivity(named: "Full-image copy extraction timing samples") { activity in
            activity.add(attachment)
        }
        print(report)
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

    private func rgbaComponents(_ bitmap: NSBitmapImageRep, x: Int, y: Int) throws -> [CGFloat] {
        let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
        return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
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
