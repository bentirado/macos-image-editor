import AppKit
import XCTest

/// Covers creating a fresh selection after moving a prior pixel region.
@MainActor
final class SelectionMoveRegressionUITests: XCTestCase {

    /// Verifies editing tools flank the canvas opposite Layers and remain usable as buttons.
    func testToolsAppearLeftOfCanvasAndLayersOnRight() throws {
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
        let selectOption = app.buttons["Select"]
        let moveOption = app.buttons["Move Pixels"]
        let crop = app.buttons["Crop to Selection"]
        let addLayer = app.buttons["Add Layer"]
        for control in [canvas, selectOption, moveOption, crop, addLayer] {
            guard control.waitForExistence(timeout: 5) else {
                XCTFail("Missing workspace control: \(control)")
                return
            }
        }
        for tool in [selectOption, moveOption, crop] {
            XCTAssertLessThanOrEqual(tool.frame.maxX, canvas.frame.minX)
            XCTAssertGreaterThanOrEqual(tool.frame.midY, canvas.frame.minY)
            XCTAssertLessThanOrEqual(tool.frame.midY, canvas.frame.maxY)
        }
        XCTAssertGreaterThanOrEqual(addLayer.frame.minX, canvas.frame.maxX)
        XCTAssertFalse(crop.isEnabled)
        moveOption.click()
        assertToolSelection(moveOption, otherTool: selectOption)
        selectOption.click()
        assertToolSelection(selectOption, otherTool: moveOption)
        XCTAssertTrue(app.buttons["Zoom Out"].exists)
        XCTAssertTrue(app.staticTexts["Zoom level"].exists)
        XCTAssertTrue(app.buttons["Zoom In"].exists)
        XCTAssertTrue(app.buttons["100%"].exists)
        XCTAssertTrue(app.buttons["Fit"].exists)
        XCTAssertTrue(app.buttons["Save As PNG"].exists)
        XCTAssertTrue(app.buttons["Open Image"].exists)
        XCTAssertFalse(app.staticTexts["Image Editor"].exists, "The content should not repeat the app title")

        let workspaceElements = [
            selectOption,
            moveOption,
            app.buttons["Zoom Out"],
            app.staticTexts["Zoom level"],
            app.buttons["Zoom In"],
            app.buttons["100%"],
            app.buttons["Fit"],
            app.buttons["Save As PNG"],
            app.buttons["Open Image"]
        ]
        let visibleWindowFrame = window.frame.insetBy(dx: -1, dy: -1)
        for element in workspaceElements {
            XCTAssertTrue(element.isHittable, "\(element.label) should be reachable in the workspace")
            XCTAssertTrue(
                visibleWindowFrame.contains(element.frame),
                "\(element.label) should fit within the window bounds"
            )
        }
    }

    /// Verifies a moved region can be followed by a new selection and move.
    func testCanSelectAndMoveAnotherRegionAfterMovingFirstRegion() throws {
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

        dragImagePoint(20, 40, to: 50, 70, in: canvas, window: window)
        assertSelection("x=20,y=40,width=30,height=30", on: canvas)

        canvas.typeKey("m", modifierFlags: [])
        assertToolSelection(moveButton, otherTool: selectButton)
        dragImagePoint(30, 50, to: 50, 50, in: canvas, window: window)
        assertSelection("x=40,y=40,width=30,height=30", on: canvas)

        canvas.typeKey("s", modifierFlags: [])
        assertToolSelection(selectButton, otherTool: moveButton)
        dragImagePoint(80, 40, to: 110, 70, in: canvas, window: window)
        assertSelection("x=80,y=40,width=30,height=30", on: canvas)

        canvas.typeKey("m", modifierFlags: [])
        assertToolSelection(moveButton, otherTool: selectButton)
        dragImagePoint(85, 50, to: 145, 50, in: canvas, window: window)
        assertSelection("x=140,y=40,width=30,height=30", on: canvas)
    }

    /// Measures canvas drag handling and draw intervals through XCTest signpost metrics.
    func testMeasureCanvasDragAndDrawSignposts() throws {
        let fixture = try makeFixture()
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launch()
        app.activate()
        defer {
            if app.state != .notRunning {
                app.terminate()
            }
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

        let subsystem = "ImageEditor"
        let metrics: [XCTMetric] = [
            XCTOSSignpostMetric(subsystem: subsystem, category: "Canvas", name: "Drag Event"),
            XCTOSSignpostMetric(subsystem: subsystem, category: "Canvas", name: "Canvas Draw")
        ]
        measure(metrics: metrics) {
            dragImagePoint(20, 40, to: 80, 100, in: canvas, window: window)
        }
    }

    /// Measures pixel-move drag and drawing intervals on a large canvas with three visible layers.
    func testMeasureLargeLayeredCanvasMoveSignposts() throws {
        let fixture = try makeLargeFixture(width: 2048, height: 2048)
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launch()
        app.activate()
        defer {
            if app.state != .notRunning {
                app.terminate()
            }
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

        let addLayer = app.buttons["Add Layer"]
        XCTAssertTrue(addLayer.waitForExistence(timeout: 5))
        addLayer.click()
        XCTAssertTrue(app.buttons["Select Layer 2"].waitForExistence(timeout: 5))
        addLayer.click()
        XCTAssertTrue(app.buttons["Select Layer 3"].waitForExistence(timeout: 5))

        let selectButton = app.buttons["Select"]
        let moveButton = app.buttons["Move Pixels"]
        XCTAssertTrue(selectButton.waitForExistence(timeout: 5))
        XCTAssertTrue(moveButton.isEnabled)
        dragImagePoint(
            512,
            512,
            to: 768,
            768,
            in: canvas,
            window: window,
            imageWidth: 2048,
            imageHeight: 2048
        )
        XCTAssertEqual((canvas.value as? String), "x=512,y=512,width=256,height=256")
        moveButton.click()

        let metrics: [XCTMetric] = [
            XCTOSSignpostMetric(subsystem: "ImageEditor", category: "Canvas", name: "Drag Event"),
            XCTOSSignpostMetric(subsystem: "ImageEditor", category: "Canvas", name: "Canvas Draw")
        ]
        var selectionCenterX = 640
        measure(metrics: metrics) {
            dragImagePoint(
                selectionCenterX,
                640,
                to: selectionCenterX + 256,
                640,
                in: canvas,
                window: window,
                imageWidth: 2048,
                imageHeight: 2048
            )
            selectionCenterX += 256
        }
    }

    private struct Fixture {
        let directory: URL
        let url: URL
    }

    private func makeFixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SelectionMoveRegression-\(UUID().uuidString)", isDirectory: true)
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
        for y in 0..<256 {
            for x in 0..<256 {
                bitmap.setColor(.clear, atX: x, y: y)
            }
        }
        for y in 40..<70 {
            for x in 20..<50 {
                bitmap.setColor(.red, atX: x, y: y)
            }
            for x in 80..<110 {
                bitmap.setColor(.blue, atX: x, y: y)
            }
        }

        let url = directory.appendingPathComponent("selection-move-fixture.png")
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: url, options: .atomic)
        return Fixture(directory: directory, url: url)
    }

    private func makeLargeFixture(width: Int, height: Int) throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SelectionMoveLargeRegression-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytesPerRow = width * 4
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else {
            throw FixtureError.couldNotCreateLargeBitmap
        }

        for y in 0..<height {
            for x in 0..<width {
                let offset = y * bytesPerRow + x * 4
                bytes[offset] = UInt8((x * 13 + y * 3) & 0xFF)
                bytes[offset + 1] = UInt8((x * 5 + y * 17) & 0xFF)
                bytes[offset + 2] = UInt8((x * 11 + y * 7) & 0xFF)
                bytes[offset + 3] = 255
            }
        }

        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        bitmap.size = NSSize(width: width, height: height)
        let url = directory.appendingPathComponent("Layer 1.png")
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: url, options: .atomic)
        return Fixture(directory: directory, url: url)
    }

    private enum FixtureError: Error {
        case couldNotCreateLargeBitmap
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

    private func assertToolSelection(_ selected: XCUIElement, otherTool: XCUIElement) {
        XCTAssertEqual(
            selected.value as? String,
            "Selected",
            "Expected \(selected.label) to be selected"
        )
        XCTAssertEqual(
            otherTool.value as? String,
            "Not selected",
            "Expected \(otherTool.label) to be deselected"
        )
    }

    /// Maps top-left-origin image pixels through the fitted image rectangle inside the canvas.
    private func dragImagePoint(
        _ startX: Int,
        _ startY: Int,
        to endX: Int,
        _ endY: Int,
        in canvas: XCUIElement,
        window: XCUIElement,
        imageWidth: Int = 256,
        imageHeight: Int = 256
    ) {
        let canvasFrame = canvas.frame
        let windowFrame = window.frame
        let scale = min(
            canvasFrame.width / CGFloat(imageWidth),
            canvasFrame.height / CGFloat(imageHeight),
            1
        )
        let displayedWidth = CGFloat(imageWidth) * scale
        let displayedHeight = CGFloat(imageHeight) * scale
        let leftInset = (canvasFrame.width - displayedWidth) / 2
        let topInset = (canvasFrame.height - displayedHeight) / 2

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
