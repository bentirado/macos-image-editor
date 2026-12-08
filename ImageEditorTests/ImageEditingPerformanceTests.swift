import AppKit
import XCTest
@testable import ImageEditor

/// Benchmarks representative document, clipboard, layer, and export operations.
final class ImageEditingPerformanceTests: XCTestCase {
    private let imageWidth = 1024
    private let imageHeight = 1024
    private let selectedRegionSize = 256

    /// Measures copying a 256×256 selection and publishing it to an isolated pasteboard.
    func testMeasureCopyAndWriteSelectionToPasteboard() throws {
        let image = try makeEditableImage(width: imageWidth, height: imageHeight)
        let selected = try selection(x: 128, y: 128, width: selectedRegionSize, height: selectedRegionSize)
        fillSelectedRegion(in: image.bitmap, selection: selected)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ImageEditingPerformance-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        measureMetrics([XCTPerformanceMetric.wallClockTime], automaticallyStartMeasuring: false) {
            startMeasuring()
            guard let copied = image.copyPixels(in: selected) else {
                stopMeasuring()
                XCTFail("Expected the selected pixels to be copied")
                return
            }
            let didWrite = ImageClipboard.write(copied, to: pasteboard)
            stopMeasuring()

            XCTAssertTrue(didWrite)
        }
    }

    /// Measures the user-facing cut path: snapshot, clipboard write, then cut with history recording.
    func testMeasureCutAndWriteSelectionToPasteboard() throws {
        let image = try makeEditableImage(width: imageWidth, height: imageHeight)
        let selected = try selection(x: 128, y: 128, width: selectedRegionSize, height: selectedRegionSize)
        fillSelectedRegion(in: image.bitmap, selection: selected)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ImageEditingCutPerformance-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        measureMetrics([XCTPerformanceMetric.wallClockTime], automaticallyStartMeasuring: false) {
            startMeasuring()
            guard let copied = image.copyPixels(in: selected) else {
                stopMeasuring()
                XCTFail("Expected the selected pixels to be copied before cutting")
                return
            }
            let didWrite = ImageClipboard.write(copied, to: pasteboard)
            let cutPixels = didWrite ? image.cutPixels(in: selected) : nil
            stopMeasuring()

            XCTAssertTrue(didWrite)
            XCTAssertNotNil(cutPixels)
            XCTAssertTrue(image.undoPixelMove(), "Restore the fixture outside the measured interval")
        }
    }

    /// Measures allocation of a transparent layer matching a 1024×1024 canvas.
    func testMeasureAddLayerTo1024PixelCanvas() throws {
        measureMetrics([XCTPerformanceMetric.wallClockTime], automaticallyStartMeasuring: false) {
            let image = try? makeEditableImage(width: imageWidth, height: imageHeight)
            guard let image else {
                XCTFail("Expected an editable image fixture")
                return
            }

            startMeasuring()
            let addedLayer = image.addLayer(name: "Performance Overlay")
            stopMeasuring()

            XCTAssertEqual(image.layers.count, 2)
            XCTAssertTrue(addedLayer === image.layers.last)
        }
    }

    /// Measures reordering an existing layer in an eight-layer stack.
    func testMeasureReorderEightLayerStack() throws {
        measureMetrics([XCTPerformanceMetric.wallClockTime], automaticallyStartMeasuring: false) {
            let image = try? makeEditableImage(width: 512, height: 512)
            guard let image else {
                XCTFail("Expected an editable image fixture")
                return
            }
            for index in 2...8 {
                image.addLayer(name: "Layer \(index)")
            }
            let bottomLayer = image.layers[0]

            startMeasuring()
            let didMove = image.moveLayer(id: bottomLayer.id, toIndex: image.layers.count - 1)
            stopMeasuring()

            XCTAssertTrue(didMove)
            XCTAssertTrue(image.layers.last === bottomLayer)
        }
    }

    /// Measures moving and committing a 256×256 pixel region on a 1024×1024 opaque image.
    func testMeasureCommittedPixelMoveOn1024PixelImage() throws {
        let image = try makeOpaquePatternImage(width: imageWidth, height: imageHeight)
        let selected = try selection(x: 128, y: 128, width: selectedRegionSize, height: selectedRegionSize)

        measureMetrics([XCTPerformanceMetric.wallClockTime], automaticallyStartMeasuring: false) {
            startMeasuring()
            let offset = image.movePixels(in: selected, byX: 128, byY: 0)
            stopMeasuring()

            XCTAssertEqual(offset, PixelOffset(x: 128, y: 0))
            XCTAssertTrue(image.undoPixelMove(), "Restore the fixture outside the measured interval")
        }
    }

    /// Measures cropping a 1024×1024 opaque image to a 512×512 region, including history recording.
    func testMeasureCrop1024PixelImageTo512PixelRegion() throws {
        let image = try makeOpaquePatternImage(width: imageWidth, height: imageHeight)
        let crop = try selection(x: 256, y: 256, width: 512, height: 512)

        measureMetrics([XCTPerformanceMetric.wallClockTime], automaticallyStartMeasuring: false) {
            startMeasuring()
            let didCrop = image.crop(to: crop)
            stopMeasuring()

            XCTAssertTrue(didCrop)
            XCTAssertEqual(image.pixelSize, CGSize(width: 512, height: 512))
            XCTAssertTrue(image.undoPixelMove(), "Restore the fixture outside the measured interval")
        }
    }

    /// Measures PNG encoding of a 1024×1024 editable image, including export compositing.
    func testMeasurePNGExportOf1024PixelImage() throws {
        let image = try makeOpaquePatternImage(width: imageWidth, height: imageHeight)

        measureMetrics([XCTPerformanceMetric.wallClockTime], automaticallyStartMeasuring: false) {
            startMeasuring()
            let pngData = ImageExporter.pngData(from: image)
            stopMeasuring()

            XCTAssertNotNil(pngData)
        }
    }

    /// Measures opening a previously written 1024×1024 PNG and creating its editable document.
    func testMeasureOpenPNGAndCreateEditableImage() throws {
        let sourceImage = try makeOpaquePatternImage(width: imageWidth, height: imageHeight)
        let pngData = try XCTUnwrap(ImageExporter.pngData(from: sourceImage))
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageEditingPerformance-\(UUID().uuidString).png")
        try pngData.write(to: imageURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: imageURL) }

        measureMetrics([XCTPerformanceMetric.wallClockTime], automaticallyStartMeasuring: false) {
            startMeasuring()
            let document = try? ImageLoader.load(from: imageURL)
            let editableImage = document.flatMap { EditableImage(document: $0) }
            stopMeasuring()

            XCTAssertNotNil(editableImage)
            XCTAssertEqual(editableImage?.pixelSize, CGSize(width: imageWidth, height: imageHeight))
        }
    }

    private func makeEditableImage(width: Int, height: Int) throws -> EditableImage {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        let image = NSImage(size: NSSize(width: width, height: height))
        bitmap.size = image.size
        image.addRepresentation(bitmap)
        return try XCTUnwrap(EditableImage(document: ImageDocument(
            image: image,
            sourceURL: URL(fileURLWithPath: "/tmp/performance-fixture.png")
        )))
    }

    private func makeOpaquePatternImage(width: Int, height: Int) throws -> EditableImage {
        let rowBytes = width * 4
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: rowBytes,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let pixelBytes = context.data?.assumingMemoryBound(to: UInt8.self) else {
            throw BenchmarkFixtureError.couldNotCreateBitmap
        }

        for y in 0..<height {
            for x in 0..<width {
                let offset = y * rowBytes + x * 4
                pixelBytes[offset] = UInt8((x * 17 + y * 3) & 0xFF)
                pixelBytes[offset + 1] = UInt8((x * 5 + y * 19) & 0xFF)
                pixelBytes[offset + 2] = UInt8((x * 11 + y * 7) & 0xFF)
                pixelBytes[offset + 3] = 255
            }
        }

        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        let image = NSImage(size: NSSize(width: width, height: height))
        bitmap.size = image.size
        image.addRepresentation(bitmap)
        return try XCTUnwrap(EditableImage(document: ImageDocument(
            image: image,
            sourceURL: URL(fileURLWithPath: "/tmp/performance-pattern.png")
        )))
    }

    private func selection(x: Int, y: Int, width: Int, height: Int) throws -> Selection {
        Selection(
            x: Double(x),
            y: Double(y),
            geometry: try XCTUnwrap(SelectionGeometry(width: Double(width), height: Double(height)))
        )
    }

    private func fillSelectedRegion(in bitmap: NSBitmapImageRep, selection: Selection) {
        let red = NSColor(calibratedRed: 0.9, green: 0.15, blue: 0.1, alpha: 1)
        let startX = Int(selection.x)
        let startY = Int(selection.y)
        let endX = startX + Int(selection.geometry.width)
        let endY = startY + Int(selection.geometry.height)
        for y in startY..<endY {
            for x in startX..<endX {
                bitmap.setColor(red, atX: x, y: y)
            }
        }
    }

    private enum BenchmarkFixtureError: Error {
        case couldNotCreateBitmap
    }
}
