import AppKit
import XCTest

/// Covers the native copy/paste command flow from selection through floating paste placement.
@MainActor
final class ClipboardPasteRegressionUITests: XCTestCase {

    /// Verifies ⌘C then ⌘V creates a centered preview that can be cropped immediately.
    func testCopyAndPasteCentersPreviewAndAllowsImmediateCrop() throws {
        let fixture = try makeFixture()
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launch()
        app.activate()
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: fixture.directory)
        }

        let window = app.windows.firstMatch
        if !window.waitForExistence(timeout: 2) {
            app.menuBars.menuBarItems["File"].click()
            app.menuItems["New Window"].click()
        }
        XCTAssertTrue(window.waitForExistence(timeout: 5), app.debugDescription)

        let canvas = app.descendants(matching: .any)["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), app.debugDescription)
        let selectButton = app.buttons["Select"]
        let moveButton = app.buttons["Move Pixels"]
        XCTAssertTrue(selectButton.waitForExistence(timeout: 5))
        XCTAssertTrue(moveButton.waitForExistence(timeout: 5))
        app.buttons["Fit"].click()

        dragImagePoint(20, 40, to: 50, 70, in: canvas, window: window)
        let sourceSelection = try selectionBounds(on: canvas)
        XCTAssertEqual(sourceSelection.x, 20)
        XCTAssertEqual(sourceSelection.y, 40)
        XCTAssertGreaterThan(sourceSelection.width, 0)
        XCTAssertGreaterThan(sourceSelection.height, 0)
        let sourceRedPixelCount = redDominantPixelCount(
            in: window.screenshot(),
            canvasFrame: canvas.frame,
            windowFrame: window.frame
        )
        XCTAssertGreaterThan(sourceRedPixelCount, 0, "The selected source region should be visibly red before copying")

        canvas.typeKey("c", modifierFlags: .command)
        canvas.typeKey("v", modifierFlags: .command)

        // Compare with the actual source bounds so the assertion remains stable if Fit zoom changes.
        let expectedX = (256 - sourceSelection.width) / 2
        let expectedY = (256 - sourceSelection.height) / 2
        assertSelection(
            "x=\(expectedX),y=\(expectedY),width=\(sourceSelection.width),height=\(sourceSelection.height)",
            on: canvas
        )
        let screenshotAttachment = XCTAttachment(screenshot: window.screenshot())
        screenshotAttachment.name = "Window after command paste"
        screenshotAttachment.lifetime = .keepAlways
        add(screenshotAttachment)
        let redPixelCountAfterPaste = redDominantPixelCount(
            in: window.screenshot(),
            canvasFrame: canvas.frame,
            windowFrame: window.frame
        )
        XCTAssertGreaterThan(
            redPixelCountAfterPaste,
            sourceRedPixelCount + 100,
            "The pasted preview should add a visible red patch; before=\(sourceRedPixelCount), after=\(redPixelCountAfterPaste)"
        )
        XCTAssertEqual(
            moveButton.value as? String,
            "Selected",
            "Paste should switch the active tool to Move Pixels"
        )
        XCTAssertEqual(selectButton.value as? String, "Not selected")

        let crop = app.buttons["Crop to Selection"]
        XCTAssertTrue(crop.isEnabled)
        crop.click()
        assertSelection("No selection", on: canvas)

        // Drag from the canvas center into the margin. The selection stops at the new image edges.
        selectButton.click()
        dragImagePoint(128, 128, to: 192, 192, in: canvas, window: window)
        let bounds = try selectionBounds(on: canvas)
        XCTAssertEqual(bounds.x + bounds.width, sourceSelection.width)
        XCTAssertEqual(bounds.y + bounds.height, sourceSelection.height)
    }

    private struct Fixture {
        let directory: URL
        let url: URL
    }

    private func makeFixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipboardPasteRegression-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 256,
            pixelsHigh: 256,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        bitmap.size = NSSize(width: 256, height: 256)
        let clear = NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 0)
        for y in 0..<256 {
            for x in 0..<256 {
                bitmap.setColor(clear, atX: x, y: y)
            }
        }
        for y in 40..<70 {
            for x in 20..<50 {
                bitmap.setColor(NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1), atX: x, y: y)
            }
        }

        let url = directory.appendingPathComponent("clipboard-paste-fixture.png")
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: url, options: .atomic)
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: url)))
        let fixturePixel = try XCTUnwrap(decoded.colorAt(x: 25, y: 45)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(fixturePixel.redComponent, 0.9, "Fixture PNG should decode to an opaque red pixel")
        XCTAssertLessThan(fixturePixel.greenComponent, 0.2)
        XCTAssertLessThan(fixturePixel.blueComponent, 0.2)
        XCTAssertGreaterThan(fixturePixel.alphaComponent, 0.9)

        let fixtureImage = NSImage(size: bitmap.size)
        fixtureImage.addRepresentation(bitmap)
        XCTAssertEqual(fixtureImage.size, NSSize(width: 256, height: 256))
        return Fixture(directory: directory, url: url)
    }

    private func assertSelection(
        _ expectedValue: String,
        on canvas: XCUIElement,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let valueMatches = NSPredicate(format: "value == %@", expectedValue)
        expectation(for: valueMatches, evaluatedWith: canvas)
        waitForExpectations(timeout: 3)
        XCTAssertEqual(canvas.value as? String, expectedValue, file: file, line: line)
    }

    private func selectionBounds(on canvas: XCUIElement) throws -> (x: Int, y: Int, width: Int, height: Int) {
        let selected = NSPredicate(format: "value != %@", "No selection")
        expectation(for: selected, evaluatedWith: canvas)
        waitForExpectations(timeout: 5)

        let value = try XCTUnwrap(canvas.value as? String)
        let components = value.split(separator: ",")
        XCTAssertEqual(components.count, 4, "Unexpected canvas accessibility value: \(value)")
        func integer(_ index: Int, key: String) throws -> Int {
            let component = components[index]
            XCTAssertTrue(component.hasPrefix("\(key)="))
            return try XCTUnwrap(Int(component.dropFirst(key.count + 1)))
        }
        return (
            try integer(0, key: "x"),
            try integer(1, key: "y"),
            try integer(2, key: "width"),
            try integer(3, key: "height")
        )
    }

    /// Counts red-dominant pixels after cropping a window screenshot to the actual canvas frame.
    private func redDominantPixelCount(
        in screenshot: XCUIScreenshot,
        canvasFrame: CGRect,
        windowFrame: CGRect
    ) -> Int {
        let image = screenshot.image
        var proposedRect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            XCTFail("Could not read screenshot pixels")
            return 0
        }
        let pixelsPerPointX = CGFloat(cgImage.width) / windowFrame.width
        let pixelsPerPointY = CGFloat(cgImage.height) / windowFrame.height
        let canvasRectInWindow = CGRect(
            x: canvasFrame.minX - windowFrame.minX,
            y: canvasFrame.minY - windowFrame.minY,
            width: canvasFrame.width,
            height: canvasFrame.height
        )
        let cropRect = CGRect(
            x: canvasRectInWindow.minX * pixelsPerPointX,
            y: canvasRectInWindow.minY * pixelsPerPointY,
            width: canvasRectInWindow.width * pixelsPerPointX,
            height: canvasRectInWindow.height * pixelsPerPointY
        ).integral.intersection(CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        guard !cropRect.isNull,
              cropRect.width > 0,
              cropRect.height > 0,
              let canvasImage = cgImage.cropping(to: cropRect) else {
            XCTFail("Canvas crop must lie within the screenshot; crop=\(cropRect), window=\(windowFrame), canvas=\(canvasFrame)")
            return 0
        }
        let bitmap = NSBitmapImageRep(cgImage: canvasImage)
        var count = 0
        var samples = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                samples.withUnsafeMutableBufferPointer { buffer in
                    guard let baseAddress = buffer.baseAddress else { return }
                    bitmap.getPixel(baseAddress, atX: x, y: y)
                }
                guard samples.count >= 3 else { continue }
                if samples[0] > 170,
                   samples[0] > samples[1] + 50,
                   samples[0] > samples[2] + 50 {
                    count += 1
                }
            }
        }
        return count
    }

    /// Maps image-space pixels through the fitted image rect and drags using window-relative mouse coordinates.
    private func dragImagePoint(
        _ startX: Int,
        _ startY: Int,
        to endX: Int,
        _ endY: Int,
        in canvas: XCUIElement,
        window: XCUIElement
    ) {
        let canvasFrame = canvas.frame
        let windowFrame = window.frame
        let scale = min(canvasFrame.width / 256, canvasFrame.height / 256, 1)
        let leftInset = (canvasFrame.width - 256 * scale) / 2
        let topInset = (canvasFrame.height - 256 * scale) / 2

        func coordinate(x: Int, y: Int) -> XCUICoordinate {
            let absolutePoint = CGPoint(
                x: canvasFrame.minX + leftInset + CGFloat(x) * scale,
                y: canvasFrame.minY + topInset + CGFloat(y) * scale
            )
            return window.coordinate(withNormalizedOffset: CGVector(
                dx: (absolutePoint.x - windowFrame.minX) / windowFrame.width,
                dy: (absolutePoint.y - windowFrame.minY) / windowFrame.height
            ))
        }

        coordinate(x: startX, y: startY).click(
            forDuration: 0.1,
            thenDragTo: coordinate(x: endX, y: endY)
        )
    }
}
