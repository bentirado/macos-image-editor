import AppKit
import XCTest

/// Verifies that fully transparent image pixels are visibly represented by a checkerboard.
@MainActor
final class TransparencyRenderingUITests: XCTestCase {

    /// A transparent PNG should reveal alternating light and gray checkerboard tiles in the canvas.
    func testTransparentImageDisplaysCheckerboardBehindPixels() throws {
        let imageURL = try makeTransparentPNG()
        defer { try? FileManager.default.removeItem(at: imageURL.deletingLastPathComponent()) }

        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = imageURL.path
        app.launch()
        app.activate()
        defer { app.terminate() }

        let canvas = app.descendants(matching: .any)["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), app.debugDescription)
        let snapshot = canvas.screenshot()
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: snapshot.pngRepresentation))

        var lightTileSamples = 0
        var grayTileSamples = 0
        let minX = bitmap.pixelsWide / 5
        let maxX = bitmap.pixelsWide * 4 / 5
        let minY = bitmap.pixelsHigh / 5
        let maxY = bitmap.pixelsHigh * 4 / 5
        for y in stride(from: minY, to: maxY, by: 4) {
            for x in stride(from: minX, to: maxX, by: 4) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let red = color.redComponent
                let green = color.greenComponent
                let blue = color.blueComponent
                guard abs(red - green) < 0.08, abs(green - blue) < 0.08 else { continue }
                if red > 0.94 {
                    lightTileSamples += 1
                } else if (0.72...0.92).contains(red) {
                    grayTileSamples += 1
                }
            }
        }

        XCTAssertGreaterThan(lightTileSamples, 8, "Expected visible light checkerboard tiles")
        XCTAssertGreaterThan(grayTileSamples, 8, "Expected visible gray checkerboard tiles")
    }

    private func makeTransparentPNG() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TransparencyRendering-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let url = directory.appendingPathComponent("transparent.png")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 128,
            pixelsHigh: 128,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bitmapFormat: [.alphaNonpremultiplied],
            bytesPerRow: 128 * 4,
            bitsPerPixel: 32
        ))
        bitmap.size = NSSize(width: 128, height: 128)
        let bytes = try XCTUnwrap(bitmap.bitmapData)
        bytes.update(repeating: 0, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: url)
        return url
    }
}
