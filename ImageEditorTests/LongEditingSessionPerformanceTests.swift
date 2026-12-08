import AppKit
import XCTest
@testable import ImageEditor

/// Measures cumulative edit cost and memory on a representative project image.
final class LongEditingSessionPerformanceTests: XCTestCase {
    private let selectedRegionSize = 256
    private let cyclesPerSample = 10

    /// Measures five consecutive ten-cycle editing batches on the same document.
    func testMeasureRepeatedEditingSessionOnHalloweenPNG() throws {
        let document = try ImageLoader.load(from: halloweenImageURL())
        let editableImage = try XCTUnwrap(EditableImage(document: document))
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

    private func halloweenImageURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("halloween.png")
    }
}
