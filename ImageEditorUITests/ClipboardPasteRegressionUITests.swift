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
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: fixture.directory)
        }

        let window = editorCanvasWindow(in: app)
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
        XCTAssertTrue(crop.isHittable, "Crop should remain inside the visible tool palette.")
        crop.click()
        assertSelection("No selection", on: canvas)

        // Drag from the canvas center into the margin. The selection stops at the new image edges.
        selectButton.click()
        dragImagePoint(128, 128, to: 192, 192, in: canvas, window: window)
        let bounds = try selectionBounds(on: canvas)
        XCTAssertEqual(bounds.x + bounds.width, sourceSelection.width)
        XCTAssertEqual(bounds.y + bounds.height, sourceSelection.height)
    }

    /// An ellipse started in the workspace after a floating paste retains its original drag geometry.
    func testEllipseFromMarginAfterFloatingPasteUsesUnclippedDragBounds() throws {
        let fixture = try makeFixture(solid: true)
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: fixture.directory)
        }
        let window = try editorWindow(in: app)
        let canvas = app.descendants(matching: .any)["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        createFullCanvasFloatingPaste(in: app, canvas: canvas, window: window)
        app.buttons["Ellipse Select"].click()
        let image = fittedImageRect(in: canvas.frame)
        let start = canvasMarginPoint(in: canvas.frame, outside: image)
        let end = CGPoint(x: image.minX + image.width * 0.75, y: image.minY + image.height * 0.75)
        canvasCoordinate(start, in: canvas).click(forDuration: 0.1, thenDragTo: canvasCoordinate(end, in: canvas))
        let bounds = try selectionBounds(on: canvas)
        canvas.typeKey("c", modifierFlags: .command)
        let data = try XCTUnwrap(NSPasteboard.general.data(forType: .png))
        let copied = try XCTUnwrap(NSBitmapImageRep(data: data))
        let sx = (start.x - image.minX) * 256 / image.width
        let sy = (start.y - image.minY) * 256 / image.height
        let ex = (end.x - image.minX) * 256 / image.width
        let ey = (end.y - image.minY) * 256 / image.height
        let cx = (sx + ex) / 2, cy = (sy + ey) / 2
        let rx = abs(ex - sx) / 2, ry = abs(ey - sy) / 2
        var mismatches = 0
        var checked = 0
        for y in stride(from: 2, to: copied.pixelsHigh - 2, by: 3) {
            for x in stride(from: 2, to: copied.pixelsWide - 2, by: 3) {
                let dx = (CGFloat(bounds.x + x) + 0.5 - cx) / rx
                let dy = (CGFloat(bounds.y + y) + 0.5 - cy) / ry
                let distance = dx * dx + dy * dy
                guard abs(distance - 1) > 0.15,
                      let color = copied.colorAt(x: x, y: y) else { continue }
                checked += 1
                if (color.alphaComponent > 0.5) != (distance < 1) { mismatches += 1 }
            }
        }
        XCTAssertGreaterThan(checked, 0)
        let probes = [(0, 0), (copied.pixelsWide / 2, copied.pixelsHigh / 2),
                      (copied.pixelsWide / 4, copied.pixelsHigh / 4),
                      (copied.pixelsWide * 3 / 4, copied.pixelsHigh * 3 / 4)]
        let alphaSamples = probes.map { x, y in
            "\(x),\(y)=\(String(describing: copied.colorAt(x: x, y: y)?.alphaComponent))"
        }
        XCTAssertLessThan(mismatches, max(1, checked / 20),
                          "Ellipse must use original workspace origin. bounds=\(bounds), image=\(image), start=\(start), end=\(end), image points=(\(sx),\(sy))→(\(ex),\(ey)), copied=\(copied.pixelsWide)x\(copied.pixelsHigh), alpha=\(alphaSamples), checked=\(checked)")
    }

    /// A drag beginning in the workspace creates an image-clipped selection.
    func testDraggingFromMarginCreatesSelectionInsideImage() throws {
        let fixture = try makeFixture()
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: fixture.directory)
        }
        _ = try editorWindow(in: app)
        let canvas = app.descendants(matching: .any)["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        app.buttons["Select"].click()
        let image = fittedImageRect(in: canvas.frame)
        let margin = canvasMarginPoint(in: canvas.frame, outside: image)
        let end = CGPoint(x: image.minX + image.width * 0.65, y: image.minY + image.height * 0.65)
        canvasCoordinate(margin, in: canvas).click(
            forDuration: 0.1, thenDragTo: canvasCoordinate(end, in: canvas)
        )
        let selection = try selectionBounds(on: canvas)
        XCTAssertGreaterThan(selection.width, 0)
        XCTAssertGreaterThan(selection.height, 0)
        XCTAssertGreaterThanOrEqual(selection.x, 0)
        XCTAssertGreaterThanOrEqual(selection.y, 0)
        XCTAssertLessThanOrEqual(selection.x + selection.width, 256)
        XCTAssertLessThanOrEqual(selection.y + selection.height, 256)
        XCTAssertTrue(selection.x == 0 || selection.y == 0
            || selection.x + selection.width == 256 || selection.y + selection.height == 256)
    }

    /// A click in the canvas view's margin commits a paste covering the entire displayed image.
    func testClickingCanvasMarginCommitsFullCanvasPasteWithoutCreatingSelection() throws {
        let fixture = try makeFixture()
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: fixture.directory)
        }

        let window = try editorWindow(in: app)
        let canvas = app.descendants(matching: .any)["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), app.debugDescription)
        createFullCanvasFloatingPaste(in: app, canvas: canvas, window: window, cutSource: true)

        let pastedRedPixels = redDominantPixelCount(
            in: window.screenshot(), canvasFrame: canvas.frame, windowFrame: window.frame
        )
        XCTAssertGreaterThan(pastedRedPixels, 0, "The floating paste should contain the cut pixels")

        let displayedImage = fittedImageRect(in: canvas.frame)
        let marginPoint = canvasMarginPoint(in: canvas.frame, outside: displayedImage)
        canvasCoordinate(marginPoint, in: canvas).click()

        XCTAssertEqual(canvas.value as? String, "No selection",
                       "A margin click should commit the paste without leaving a degenerate selection")
        let committedRedPixels = redDominantPixelCount(
            in: window.screenshot(), canvasFrame: canvas.frame, windowFrame: window.frame
        )
        XCTAssertGreaterThan(committedRedPixels, 0, "The pasted pixels should remain visible after committing")

        canvas.typeKey("z", modifierFlags: .command)
        let undoneRedPixels = redDominantPixelCount(
            in: window.screenshot(), canvasFrame: canvas.frame, windowFrame: window.frame
        )
        XCTAssertEqual(undoneRedPixels, 0, "Undo should remove the committed paste, leaving the cut source clear")

        canvas.typeKey("z", modifierFlags: [.command, .shift])
        let redoneRedPixels = redDominantPixelCount(
            in: window.screenshot(), canvasFrame: canvas.frame, windowFrame: window.frame
        )
        XCTAssertGreaterThan(redoneRedPixels, 0, "Redo should restore the committed paste")
    }

    /// A drag from the canvas view's margin commits a full-canvas paste and starts a clamped selection.
    func testDraggingFromCanvasMarginAfterFullCanvasPasteStartsSelectionAtImageEdge() throws {
        let fixture = try makeFixture()
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: fixture.directory)
        }

        let window = try editorWindow(in: app)
        let canvas = app.descendants(matching: .any)["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), app.debugDescription)
        createFullCanvasFloatingPaste(in: app, canvas: canvas, window: window)

        let displayedImage = fittedImageRect(in: canvas.frame)
        let marginPoint = canvasMarginPoint(in: canvas.frame, outside: displayedImage)
        let imagePoint = CGPoint(
            x: displayedImage.minX + displayedImage.width * 0.75,
            y: displayedImage.minY + displayedImage.height * 0.75
        )
        canvasCoordinate(marginPoint, in: canvas).click(
            forDuration: 0.1,
            thenDragTo: canvasCoordinate(imagePoint, in: canvas)
        )

        let selection = try selectionBounds(on: canvas)
        XCTAssertGreaterThan(selection.width, 0)
        XCTAssertGreaterThan(selection.height, 0)
        XCTAssertLessThan(selection.width, 256)
        XCTAssertLessThan(selection.height, 256)
        XCTAssertTrue(
            selection.x == 0 || selection.y == 0
                || selection.x + selection.width == 256
                || selection.y + selection.height == 256,
            "The drag should begin at the nearest image edge, got \(selection)"
        )
    }

    /// A click in the canvas view's letterbox margin clears a regular image selection.
    func testClickingCanvasMarginClearsRegularSelection() throws {
        let fixture = try makeFixture()
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: fixture.directory)
        }

        let window = try editorWindow(in: app)
        let canvas = app.descendants(matching: .any)["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Fit"].click()
        dragImagePoint(20, 40, to: 80, 100, in: canvas, window: window)
        assertSelection("x=20,y=40,width=60,height=60", on: canvas)

        let displayedImage = fittedImageRect(in: canvas.frame)
        let marginPoint = canvasMarginPoint(in: canvas.frame, outside: displayedImage)
        canvasCoordinate(marginPoint, in: canvas).click()

        XCTAssertEqual(canvas.value as? String, "No selection",
                       "Clicking the letterbox margin should clear a regular selection")
    }

    /// The visible half of a resize handle remains draggable when it lies in the letterbox.
    func testDraggingOuterHalfOfCanvasEdgeHandleResizesSelection() throws {
        let fixture = try makeFixture()
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: fixture.directory)
        }

        let window = try editorWindow(in: app)
        let canvas = app.descendants(matching: .any)["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Fit"].click()
        dragImagePoint(0, 0, to: 256, 256, in: canvas, window: window)
        assertSelection("x=0,y=0,width=256,height=256", on: canvas)

        let image = fittedImageRect(in: canvas.frame)
        let scale = image.width / 256
        // Choose the side with the most room for a pointer just outside its image edge.
        let candidates = [
            (image.minX - canvas.frame.minX, CGPoint(x: image.minX - 2, y: image.minY + 2), true),
            (image.minY - canvas.frame.minY, CGPoint(x: image.minX + 2, y: image.minY - 2), true),
            (canvas.frame.maxX - image.maxX, CGPoint(x: image.maxX + 2, y: image.maxY - 2), false),
            (canvas.frame.maxY - image.maxY, CGPoint(x: image.maxX - 2, y: image.maxY + 2), false)
        ]
        let side = try XCTUnwrap(candidates.max(by: { $0.0 < $1.0 }))
        XCTAssertGreaterThan(side.0, 4, "The fitted image needs a visible margin for this test")
        let destination = side.2
            ? CGPoint(x: image.minX + 64 * scale, y: image.minY + 64 * scale)
            : CGPoint(x: image.maxX - 64 * scale, y: image.maxY - 64 * scale)
        canvasCoordinate(side.1, in: canvas).click(
            forDuration: 0.1, thenDragTo: canvasCoordinate(destination, in: canvas)
        )

        let selection = try selectionBounds(on: canvas)
        XCTAssertGreaterThan(selection.width, 0)
        XCTAssertGreaterThan(selection.height, 0)
        XCTAssertLessThan(selection.width, 256)
        XCTAssertLessThan(selection.height, 256)
        if side.2 {
            XCTAssertEqual(selection.x + selection.width, 256)
            XCTAssertEqual(selection.y + selection.height, 256)
        } else {
            XCTAssertEqual(selection.x, 0)
            XCTAssertEqual(selection.y, 0)
        }
    }

    private func editorWindow(in app: XCUIApplication) throws -> XCUIElement {
        let window = editorCanvasWindow(in: app)
        if !window.waitForExistence(timeout: 2) {
            app.menuBars.menuBarItems["File"].click()
            app.menuItems["New Window"].click()
        }
        XCTAssertTrue(window.waitForExistence(timeout: 5), app.debugDescription)
        return window
    }

    private func createFullCanvasFloatingPaste(
        in app: XCUIApplication,
        canvas: XCUIElement,
        window: XCUIElement,
        cutSource: Bool = false
    ) {
        XCTAssertTrue(app.buttons["Select"].waitForExistence(timeout: 5))
        app.buttons["Fit"].click()
        dragImagePoint(0, 0, to: 256, 256, in: canvas, window: window)
        assertSelection("x=0,y=0,width=256,height=256", on: canvas)

        canvas.typeKey(cutSource ? "x" : "c", modifierFlags: .command)
        canvas.typeKey("v", modifierFlags: .command)
        assertSelection("x=0,y=0,width=256,height=256", on: canvas)
        let movePixels = app.buttons["Move Pixels"]
        let select = app.buttons["Select"]
        XCTAssertEqual(movePixels.value as? String, "Selected",
                       "Pasting should activate Move Pixels for the floating paste")
        XCTAssertEqual(select.value as? String, "Not selected")

        select.click()

        XCTAssertEqual(select.value as? String, "Selected",
                       "Clicking Select should activate the selection tool")
        XCTAssertEqual(movePixels.value as? String, "Not selected")
    }

    private func fittedImageRect(in canvasFrame: CGRect) -> CGRect {
        let scale = min(canvasFrame.width / 256, canvasFrame.height / 256, 1)
        let width = 256 * scale
        let height = 256 * scale
        return CGRect(
            x: canvasFrame.midX - width / 2,
            y: canvasFrame.midY - height / 2,
            width: width,
            height: height
        )
    }

    /// Chooses a point in the largest available letterbox margin around the displayed image.
    private func canvasMarginPoint(in canvasFrame: CGRect, outside imageRect: CGRect) -> CGPoint {
        let candidates = [
            (CGPoint(x: (canvasFrame.minX + imageRect.minX) / 2, y: imageRect.midY), imageRect.minX - canvasFrame.minX),
            (CGPoint(x: (imageRect.maxX + canvasFrame.maxX) / 2, y: imageRect.midY), canvasFrame.maxX - imageRect.maxX),
            (CGPoint(x: imageRect.midX, y: (canvasFrame.minY + imageRect.minY) / 2), imageRect.minY - canvasFrame.minY),
            (CGPoint(x: imageRect.midX, y: (imageRect.maxY + canvasFrame.maxY) / 2), canvasFrame.maxY - imageRect.maxY)
        ]
        guard let margin = candidates.max(by: { $0.1 < $1.1 }), margin.1 > 12 else {
            XCTFail("Expected a visible margin around the fitted image; canvas=\(canvasFrame), image=\(imageRect)")
            return CGPoint(x: canvasFrame.minX + 1, y: canvasFrame.minY + 1)
        }
        return margin.0
    }

    private func canvasCoordinate(
        _ point: CGPoint,
        in canvas: XCUIElement
    ) -> XCUICoordinate {
        let canvasFrame = canvas.frame
        return canvas.coordinate(withNormalizedOffset: CGVector(
            dx: (point.x - canvasFrame.minX) / canvasFrame.width,
            dy: (point.y - canvasFrame.minY) / canvasFrame.height
        ))
    }

    private struct Fixture {
        let directory: URL
        let url: URL
    }

    private func makeFixture(solid: Bool = false) throws -> Fixture {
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
                bitmap.setColor(solid ? NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1) : clear, atX: x, y: y)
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
        // Exclude the workspace margins, which may be covered by the Colors panel.
        let imageRect = fittedImageRect(in: canvasFrame)
        let canvasRectInWindow = CGRect(
            x: imageRect.minX - windowFrame.minX,
            y: imageRect.minY - windowFrame.minY,
            width: imageRect.width,
            height: imageRect.height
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
