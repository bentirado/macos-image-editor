import AppKit
import XCTest
@testable import ImageEditor

/// Benchmarks cumulative editing, clipboard operations, and memory on a representative project image.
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

    /// Measures large-selection copy, cut, active-layer switching, and the first composite refresh.
    func testMeasureLargeCutAndLayerSwitch() throws {
        let fixture = try makeOpaqueBenchmarkFixture()
        defer {
            if let temporaryDirectory = fixture.temporaryDirectory {
                try? FileManager.default.removeItem(at: temporaryDirectory)
            }
        }

        let editableImage = try XCTUnwrap(EditableImage(document: fixture.document))
        let baseLayer = try XCTUnwrap(editableImage.layers.first)
        XCTAssertFalse(baseLayer.bitmap.hasAlpha, "The first cut should exercise opaque-image alpha promotion")
        let overlayLayer = editableImage.addLayer(name: "Cut Benchmark Overlay")
        XCTAssertTrue(editableImage.setActiveLayer(id: baseLayer.id))

        let imageWidth = editableImage.bitmap.pixelsWide
        let imageHeight = editableImage.bitmap.pixelsHigh
        let selectionInset = 16
        let selection = Selection(
            x: Double(selectionInset),
            y: Double(selectionInset),
            geometry: try XCTUnwrap(SelectionGeometry(
                width: Double(imageWidth - selectionInset * 2),
                height: Double(imageHeight - selectionInset * 2)
            ))
        )
        let representativePoints = [
            (selectionInset, selectionInset),
            (imageWidth / 2, imageHeight / 2),
            (0, 0)
        ]
        let sourceSamples = try representativePoints.map { x, y in
            try rgbaComponents(editableImage.bitmap, x: x, y: y)
        }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("LargeCutLayerSwitch-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        let copyStart = ProcessInfo.processInfo.systemUptime
        let clipboardPixels = try XCTUnwrap(editableImage.copyPixels(in: selection))
        let copySeconds = ProcessInfo.processInfo.systemUptime - copyStart

        let clipboardWriteStart = ProcessInfo.processInfo.systemUptime
        let didWriteClipboard = ImageClipboard.write(clipboardPixels, to: pasteboard)
        let clipboardWriteSeconds = ProcessInfo.processInfo.systemUptime - clipboardWriteStart
        XCTAssertTrue(didWriteClipboard)

        let cutStart = ProcessInfo.processInfo.systemUptime
        let cutPixels = try XCTUnwrap(editableImage.cutPixels(in: selection))
        let cutSeconds = ProcessInfo.processInfo.systemUptime - cutStart

        XCTAssertEqual(cutPixels.pixelsWide, Int(selection.geometry.width))
        XCTAssertEqual(cutPixels.pixelsHigh, Int(selection.geometry.height))
        for (pointIndex, point) in representativePoints.prefix(2).enumerated() {
            let cutSample = try rgbaComponents(cutPixels, x: point.0 - selectionInset, y: point.1 - selectionInset)
            for componentIndex in 0..<4 {
                XCTAssertEqual(
                    cutSample[componentIndex],
                    sourceSamples[pointIndex][componentIndex],
                    accuracy: 0.01,
                    "Cut snapshot must preserve source pixels and alpha"
                )
            }
            XCTAssertEqual(
                try rgbaComponents(editableImage.bitmap, x: point.0, y: point.1)[3],
                0,
                accuracy: 0.01,
                "Cut pixels must become transparent on the source layer"
            )
        }

        let layerSwitchStart = ProcessInfo.processInfo.systemUptime
        let didSwitchLayer = editableImage.setActiveLayer(id: overlayLayer.id)
        let layerSwitchSeconds = ProcessInfo.processInfo.systemUptime - layerSwitchStart
        XCTAssertTrue(didSwitchLayer)
        XCTAssertEqual(editableImage.activeLayerID, overlayLayer.id)

        let compositeRefreshStart = ProcessInfo.processInfo.systemUptime
        let compositeImage = editableImage.nsImage
        let compositeRefreshSeconds = ProcessInfo.processInfo.systemUptime - compositeRefreshStart
        let compositeBitmap = try XCTUnwrap(
            compositeImage.representations.compactMap { $0 as? NSBitmapImageRep }.first
        )
        XCTAssertEqual(try rgbaComponents(compositeBitmap, x: imageWidth / 2, y: imageHeight / 2)[3], 0, accuracy: 0.01)
        XCTAssertEqual(
            try rgbaComponents(compositeBitmap, x: 0, y: 0),
            sourceSamples[2],
            "Layer switching must preserve the composite outside the cut region"
        )

        XCTAssertTrue(editableImage.setActiveLayer(id: baseLayer.id))
        XCTAssertTrue(editableImage.undoPixelMove(), "The cut should remain undoable after switching layers")
        for (pointIndex, point) in representativePoints.prefix(2).enumerated() {
            let restoredSample = try rgbaComponents(editableImage.bitmap, x: point.0, y: point.1)
            for componentIndex in 0..<4 {
                XCTAssertEqual(
                    restoredSample[componentIndex],
                    sourceSamples[pointIndex][componentIndex],
                    accuracy: 0.01,
                    "Undo after switching layers must restore the cut pixels"
                )
            }
        }

        let subsequentCutStart = ProcessInfo.processInfo.systemUptime
        let subsequentCutPixels = try XCTUnwrap(editableImage.cutPixels(in: selection))
        let subsequentCutSeconds = ProcessInfo.processInfo.systemUptime - subsequentCutStart
        XCTAssertEqual(subsequentCutPixels.pixelsWide, cutPixels.pixelsWide)
        XCTAssertEqual(subsequentCutPixels.pixelsHigh, cutPixels.pixelsHigh)
        XCTAssertEqual(
            try rgbaComponents(editableImage.bitmap, x: imageWidth / 2, y: imageHeight / 2)[3],
            0,
            accuracy: 0.01,
            "A subsequent cut after undo should still clear the selected pixels"
        )
        XCTAssertTrue(editableImage.undoPixelMove(), "The subsequent cut should remain undoable")

        let report = [
            "copy extraction=\(copySeconds)s",
            "clipboard write=\(clipboardWriteSeconds)s",
            "first cut with opaque-image alpha promotion=\(cutSeconds)s",
            "subsequent cut after undo=\(subsequentCutSeconds)s",
            "layer switch=\(layerSwitchSeconds)s",
            "first composite refresh=\(compositeRefreshSeconds)s"
        ].joined(separator: "\n")
        let attachment = XCTAttachment(string: report)
        attachment.name = "Large cut and layer switch timings"
        attachment.lifetime = .keepAlways
        XCTContext.runActivity(named: "Large cut and layer switch stage timings") { activity in
            activity.add(attachment)
        }
        print(report)
    }

    /// Measures committing a full-canvas floating paste directly and while switching layers.
    func testMeasureLargeFloatingPasteCommitOnLayerSwitch() throws {
        let fixture = try makeOpaqueBenchmarkFixture()
        defer {
            if let temporaryDirectory = fixture.temporaryDirectory {
                try? FileManager.default.removeItem(at: temporaryDirectory)
            }
        }

        let sourceImage = try XCTUnwrap(EditableImage(document: fixture.document))
        let imageWidth = sourceImage.bitmap.pixelsWide
        let imageHeight = sourceImage.bitmap.pixelsHigh
        let fullCanvas = Selection(
            x: 0,
            y: 0,
            geometry: try XCTUnwrap(SelectionGeometry(
                width: Double(imageWidth),
                height: Double(imageHeight)
            ))
        )
        let sourcePixels = try XCTUnwrap(sourceImage.copyPixels(in: fullCanvas))
        let expectedPixel = try rgbaComponents(sourcePixels, x: imageWidth / 2, y: imageHeight / 2)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("LargeFloatingPasteSwitch-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(ImageClipboard.write(sourcePixels, to: pasteboard))
        let decodedPaste = try XCTUnwrap(ImageClipboard.read(from: pasteboard))
        XCTAssertEqual(decodedPaste.pixelsWide, imageWidth)
        XCTAssertEqual(decodedPaste.pixelsHigh, imageHeight)

        let directCommitImage = try XCTUnwrap(EditableImage(document: fixture.document))
        let directBaseLayer = try XCTUnwrap(directCommitImage.layers.first)
        let directPasteLayer = directCommitImage.addLayer(name: "Direct Paste Commit")
        let directFloatingSession = try XCTUnwrap(directCommitImage.beginPixelPaste(decodedPaste))
        directCommitImage.setFloatingPixelPaste(directFloatingSession)

        let directCommitStart = ProcessInfo.processInfo.systemUptime
        let didDirectCommit = directCommitImage.commitFloatingPixelPaste()
        let directCommitSeconds = ProcessInfo.processInfo.systemUptime - directCommitStart
        XCTAssertTrue(didDirectCommit)
        XCTAssertNil(directCommitImage.floatingPixelPaste)
        assertRGBAComponents(
            expectedPixel,
            actual: try rgbaComponents(directPasteLayer.bitmap, x: imageWidth / 2, y: imageHeight / 2),
            message: "A committed floating paste should preserve copied pixels"
        )
        XCTAssertTrue(directCommitImage.undoPixelMove())
        XCTAssertEqual(
            try rgbaComponents(directPasteLayer.bitmap, x: imageWidth / 2, y: imageHeight / 2)[3],
            0,
            accuracy: 0.01,
            "Undo should restore the transparent destination below the pasted pixels"
        )
        XCTAssertGreaterThan(
            try rgbaComponents(directBaseLayer.bitmap, x: imageWidth / 2, y: imageHeight / 2)[3],
            0.99,
            "Pasting to another layer must not change the source layer"
        )

        let switchImage = try XCTUnwrap(EditableImage(document: fixture.document))
        let sourceLayer = try XCTUnwrap(switchImage.layers.first)
        let pasteLayer = switchImage.addLayer(name: "Floating Paste")
        let targetLayer = switchImage.addLayer(name: "Switch Target")
        XCTAssertTrue(switchImage.setActiveLayer(id: pasteLayer.id))
        let floatingSession = try XCTUnwrap(switchImage.beginPixelPaste(decodedPaste))
        switchImage.setFloatingPixelPaste(floatingSession)
        XCTAssertTrue(switchImage.floatingPixelPaste === floatingSession)

        let switchCommitStart = ProcessInfo.processInfo.systemUptime
        let didSwitchFromFloatingPaste = switchImage.setActiveLayer(id: targetLayer.id)
        let switchCommitSeconds = ProcessInfo.processInfo.systemUptime - switchCommitStart
        XCTAssertTrue(didSwitchFromFloatingPaste)
        XCTAssertEqual(switchImage.activeLayerID, targetLayer.id)
        XCTAssertNil(switchImage.floatingPixelPaste)
        assertRGBAComponents(
            expectedPixel,
            actual: try rgbaComponents(pasteLayer.bitmap, x: imageWidth / 2, y: imageHeight / 2),
            message: "Switching layers should commit the floating paste to its original layer"
        )

        let plainSwitchStart = ProcessInfo.processInfo.systemUptime
        let didPlainSwitch = switchImage.setActiveLayer(id: sourceLayer.id)
        let plainSwitchSeconds = ProcessInfo.processInfo.systemUptime - plainSwitchStart
        XCTAssertTrue(didPlainSwitch)
        XCTAssertEqual(switchImage.activeLayerID, sourceLayer.id)

        XCTAssertTrue(switchImage.setActiveLayer(id: pasteLayer.id))
        XCTAssertTrue(switchImage.undoPixelMove(), "The paste committed during layer switching should remain undoable")
        XCTAssertEqual(
            try rgbaComponents(pasteLayer.bitmap, x: imageWidth / 2, y: imageHeight / 2)[3],
            0,
            accuracy: 0.01,
            "Undo after switching layers should restore the destination"
        )

        let report = [
            "direct commitFloatingPixelPaste=\(directCommitSeconds)s",
            "setActiveLayer with floating paste=\(switchCommitSeconds)s",
            "plain setActiveLayer=\(plainSwitchSeconds)s"
        ].joined(separator: "\n")
        let attachment = XCTAttachment(string: report)
        attachment.name = "Large floating paste commit and layer switch timings"
        attachment.lifetime = .keepAlways
        XCTContext.runActivity(named: "Large floating paste layer switch stage timings") { activity in
            activity.add(attachment)
        }
        print(report)
    }

    /// Measures repeated active-layer changes after populating each layer's undo history.
    func testMeasureRepeatedLayerSwitchesWithPopulatedUndoHistory() throws {
        let editableImage = try makeLayerSwitchBenchmarkImage(width: 512, height: 512)
        let layerCount = 8
        var layers = [try XCTUnwrap(editableImage.layers.first)]
        for layerIndex in 1..<layerCount {
            layers.append(editableImage.addLayer(name: "Switch Benchmark \(layerIndex + 1)"))
        }

        let editSize = 32
        let editGeometry = try XCTUnwrap(
            SelectionGeometry(width: Double(editSize), height: Double(editSize))
        )
        for layer in layers {
            XCTAssertTrue(editableImage.setActiveLayer(id: layer.id))
            for editIndex in 0..<64 {
                let x = (editIndex * 37) % (512 - editSize)
                let y = (editIndex * 53) % (512 - editSize)
                let selection = Selection(x: Double(x), y: Double(y), geometry: editGeometry)
                XCTAssertNotNil(editableImage.cutPixels(in: selection))
            }
        }

        let retainedHistoryBytesBeforeSwitching = editableImage.retainedUndoMemoryInBytes
        for layer in layers {
            XCTAssertTrue(editableImage.setActiveLayer(id: layer.id))
            XCTAssertTrue(editableImage.canUndoPixelMove, "Each layer should retain its cut history")
        }
        let renderedComposite = editableImage.nsImage

        let switchCount = 512
        var currentLayerIndex = layers.count - 1
        let switchingStart = ProcessInfo.processInfo.systemUptime
        for _ in 0..<switchCount {
            let nextLayerIndex = (currentLayerIndex + 1) % layers.count
            let nextLayer = layers[nextLayerIndex]
            XCTAssertTrue(editableImage.setActiveLayer(id: nextLayer.id))
            XCTAssertEqual(editableImage.activeLayerID, nextLayer.id)
            currentLayerIndex = nextLayerIndex
        }
        let switchingSeconds = ProcessInfo.processInfo.systemUptime - switchingStart

        XCTAssertEqual(editableImage.retainedUndoMemoryInBytes, retainedHistoryBytesBeforeSwitching)
        XCTAssertTrue(editableImage.nsImage === renderedComposite)
        for layer in layers {
            XCTAssertTrue(editableImage.setActiveLayer(id: layer.id))
            XCTAssertTrue(editableImage.canUndoPixelMove, "Layer switching must preserve undo history")
        }

        let report = "\(switchCount) layer switches with populated history: \(switchingSeconds)s " +
            "(\(switchingSeconds / Double(switchCount))s per switch)"
        let attachment = XCTAttachment(string: report)
        attachment.name = "Repeated layer-switch timing"
        attachment.lifetime = .keepAlways
        XCTContext.runActivity(named: "Repeated layer-switch timing") { activity in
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

    private func assertRGBAComponents(
        _ expected: [CGFloat],
        actual: [CGFloat],
        message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.count, expected.count, message, file: file, line: line)
        for index in 0..<min(expected.count, actual.count) {
            XCTAssertEqual(expected[index], actual[index], accuracy: 0.01, message, file: file, line: line)
        }
    }

    private func makeLayerSwitchBenchmarkImage(width: Int, height: Int) throws -> EditableImage {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bitmapFormat: [.alphaNonpremultiplied],
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        let imageSize = NSSize(width: width, height: height)
        bitmap.size = imageSize
        let image = NSImage(size: imageSize)
        image.addRepresentation(bitmap)
        let document = ImageDocument(
            image: image,
            sourceURL: URL(fileURLWithPath: "/tmp/repeated-layer-switch-benchmark.png")
        )
        return try XCTUnwrap(EditableImage(document: document))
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

    private func makeOpaqueBenchmarkFixture() throws -> BenchmarkFixture {
        let localPhotoURL = repositoryRootURL().appendingPathComponent("halloween.png")
        if FileManager.default.fileExists(atPath: localPhotoURL.path) {
            let document = try ImageLoader.load(from: localPhotoURL)
            if let bitmap = document.bitmapRepresentation, !bitmap.hasAlpha {
                return BenchmarkFixture(document: document, temporaryDirectory: nil)
            }
        }
        return try makeOpaquePatternedPNGFixture()
    }

    private func makeOpaquePatternedPNGFixture() throws -> BenchmarkFixture {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LongEditingSessionOpaquePerformance-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        let bytesPerRow = benchmarkImageSize * 3
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: benchmarkImageSize,
            pixelsHigh: benchmarkImageHeight,
            bitsPerSample: 8,
            samplesPerPixel: 3,
            hasAlpha: false,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: bytesPerRow,
            bitsPerPixel: 24
        ))
        guard let bytes = bitmap.bitmapData else {
            throw BenchmarkFixtureError.couldNotCreateBitmap
        }

        for y in 0..<benchmarkImageHeight {
            for x in 0..<benchmarkImageSize {
                let offset = y * bitmap.bytesPerRow + x * 3
                bytes[offset] = UInt8((x * 17 + y * 3) & 0xFF)
                bytes[offset + 1] = UInt8((x * 5 + y * 19) & 0xFF)
                bytes[offset + 2] = UInt8((x * 11 + y * 7) & 0xFF)
            }
        }

        let pngData = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let imageURL = temporaryDirectory.appendingPathComponent("opaque-patterned-benchmark.png")
        try pngData.write(to: imageURL, options: .atomic)
        return BenchmarkFixture(
            document: try ImageLoader.load(from: imageURL),
            temporaryDirectory: temporaryDirectory
        )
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
