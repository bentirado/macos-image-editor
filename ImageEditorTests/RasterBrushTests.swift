import XCTest
import AppKit
@testable import ImageEditor

/// Tests raster brush coverage and blending in top-left image coordinates.
final class RasterBrushTests: XCTestCase {
    func testPaintingHighDepthBitmapPreservesUntouchedSamplesAndUndo() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 3, bitsPerSample: 16,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bitmapFormat: [.alphaNonpremultiplied], bytesPerRow: 0, bitsPerPixel: 0
        ))
        for y in 0..<3 {
            for x in 0..<3 {
                var samples = [12345 + x + y, 23456 + x + y, 34567 + x + y, 65535]
                samples.withUnsafeMutableBufferPointer { bitmap.setPixel($0.baseAddress!, atX: x, y: y) }
            }
        }
        bitmap.size = NSSize(width: 3, height: 3)
        let image = NSImage(size: bitmap.size)
        image.addRepresentation(bitmap)
        let editable = try XCTUnwrap(EditableImage(document: ImageDocument(
            image: image, sourceURL: URL(fileURLWithPath: "/tmp/brush-16bit.png")
        )))
        XCTAssertEqual(editable.bitmap.bitsPerSample, 16)
        func samples(at x: Int, _ y: Int) -> [Int] {
            var values = [Int](repeating: 0, count: 4)
            values.withUnsafeMutableBufferPointer { editable.bitmap.getPixel($0.baseAddress!, atX: x, y: y) }
            return values
        }
        let before = (0..<9).map { samples(at: $0 % 3, $0 / 3) }
        XCTAssertTrue(editable.paint(points: [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 2.5, y: 2.5)],
            settings: BrushSettings(size: 1, opacity: 1, hardness: 1), color: red, selection: nil))
        for index in 0..<9 where index % 3 != index / 3 {
            XCTAssertEqual(samples(at: index % 3, index / 3), before[index])
        }
        XCTAssertNotEqual(samples(at: 1, 1), before[4])
        XCTAssertTrue(editable.undoPixelMove())
        for index in 0..<9 { XCTAssertEqual(samples(at: index % 3, index / 3), before[index]) }
    }

    func testTransparentPaintbrushStrokeClearsPixelsAndUndoRestoresThem() throws {
        let image = NSImage(size: NSSize(width: 5, height: 3))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 5, pixelsHigh: 3,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bitmapFormat: [.alphaNonpremultiplied], bytesPerRow: 0, bitsPerPixel: 0))
        for y in 0..<3 {
            for x in 0..<5 {
                var samples = [255, 0, 0, 255]
                samples.withUnsafeMutableBufferPointer { bitmap.setPixel($0.baseAddress!, atX: x, y: y) }
            }
        }
        bitmap.size = image.size
        image.addRepresentation(bitmap)
        XCTAssertGreaterThan(bitmap.colorAt(x: 2, y: 1)?.alphaComponent ?? 0, 0.99)
        XCTAssertGreaterThan(bitmap.colorAt(x: 0, y: 0)?.alphaComponent ?? 0, 0.99)
        let editable = try XCTUnwrap(EditableImage(document: ImageDocument(
            image: image, sourceURL: URL(fileURLWithPath: "/tmp/transparent-brush.png"))))
        XCTAssertGreaterThan(editable.bitmap.colorAt(x: 2, y: 1)?.alphaComponent ?? 0, 0.99)
        XCTAssertTrue(editable.paint(points: [CGPoint(x: 2.5, y: 1.5)],
            settings: BrushSettings(size: 1, opacity: 1, hardness: 1),
            color: PaintColor(red: 1, green: 1, blue: 1, alpha: 0), selection: nil))
        XCTAssertEqual(editable.bitmap.colorAt(x: 2, y: 1)?.alphaComponent ?? 1, 0, accuracy: 0.01)
        XCTAssertGreaterThan(editable.bitmap.colorAt(x: 0, y: 0)?.alphaComponent ?? 0, 0.99)
        XCTAssertTrue(editable.undoPixelMove())
        XCTAssertGreaterThan(editable.bitmap.colorAt(x: 2, y: 1)?.alphaComponent ?? 0, 0.99)
    }

    private let red = PaintColor(red: 1, green: 0, blue: 0, alpha: 1)

    private func pixel(_ bytes: [UInt8], x: Int, y: Int, width: Int) -> [UInt8] {
        let offset = (y * width + x) * 4
        return Array(bytes[offset..<(offset + 4)])
    }

    func testStrokeInterpolatesBetweenPointerSamples() {
        var bytes = [UInt8](repeating: 0, count: 7 * 4)
        RasterBrush.stroke(points: [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 6.5, y: 0.5)],
                           settings: BrushSettings(size: 1, opacity: 1, hardness: 1),
                           color: red, width: 7, height: 1, rgba: &bytes)
        for x in 0..<7 {
            XCTAssertEqual(pixel(bytes, x: x, y: 0, width: 7), [255, 0, 0, 255])
        }
    }

    func testOpacityBlendsSourceOverAndRepeatedSamplesDoNotDarkenStroke() {
        var bytes: [UInt8] = [0, 0, 255, 255]
        let point = CGPoint(x: 0.5, y: 0.5)
        RasterBrush.stroke(points: [point, point, point],
                           settings: BrushSettings(size: 1, opacity: 0.5, hardness: 1),
                           color: red, width: 1, height: 1, rgba: &bytes)
        XCTAssertEqual(Int(bytes[0]), 128, accuracy: 1)
        XCTAssertEqual(bytes[1], 0)
        XCTAssertEqual(Int(bytes[2]), 127, accuracy: 1)
        XCTAssertEqual(bytes[3], 255)
    }

    func testSoftBrushFadesTowardEdge() {
        var bytes = [UInt8](repeating: 0, count: 5 * 4)
        RasterBrush.stroke(points: [CGPoint(x: 2.5, y: 0.5)],
                           settings: BrushSettings(size: 5, opacity: 1, hardness: 0),
                           color: red, width: 5, height: 1, rgba: &bytes)
        XCTAssertGreaterThan(pixel(bytes, x: 2, y: 0, width: 5)[3], pixel(bytes, x: 1, y: 0, width: 5)[3])
        XCTAssertGreaterThan(pixel(bytes, x: 1, y: 0, width: 5)[3], pixel(bytes, x: 0, y: 0, width: 5)[3])
    }

    func testStrokeRespectsSelectionAndCanvasBounds() throws {
        let geometry = try XCTUnwrap(SelectionGeometry(width: 1, height: 1))
        let selection = Selection(x: 1, y: 1, geometry: geometry)
        var bytes = [UInt8](repeating: 0, count: 3 * 3 * 4)
        RasterBrush.stroke(points: [CGPoint(x: -1, y: 1.5), CGPoint(x: 4, y: 1.5)],
                           settings: BrushSettings(size: 3, opacity: 1, hardness: 1),
                           color: red, width: 3, height: 3, rgba: &bytes, selection: selection)
        for y in 0..<3 {
            for x in 0..<3 {
                XCTAssertEqual(pixel(bytes, x: x, y: y, width: 3)[3], x == 1 && y == 1 ? 255 : 0)
            }
        }
    }

    func testInvalidBufferAndEmptyStrokeLeavePixelsUnchanged() {
        var bytes: [UInt8] = [12, 34, 56, 255]
        RasterBrush.stroke(points: [CGPoint(x: 0.5, y: 0.5)],
                           settings: BrushSettings(size: 2, opacity: 1, hardness: 1),
                           color: red, width: 2, height: 2, rgba: &bytes)
        RasterBrush.stroke(points: [], settings: BrushSettings(size: 2, opacity: 1, hardness: 1),
                           color: red, width: 1, height: 1, rgba: &bytes)
        XCTAssertEqual(bytes, [12, 34, 56, 255])
    }
}
