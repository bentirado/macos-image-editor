import AppKit
import XCTest

/// Covers creating a fresh selection after moving a prior pixel region.
@MainActor
final class SelectionMoveRegressionUITests: XCTestCase {

    /// Ensures toolbar controls retain accessible names and the redundant content heading stays absent.
    func testToolbarControlsRemainAccessibleWithoutRedundantHeading() throws {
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

        let toolPicker = app.descendants(matching: .any)["tool-picker"]
        let toolPickerExists = toolPicker.waitForExistence(timeout: 5)
        XCTAssertTrue(toolPickerExists, "The tool picker needs a stable accessibility identifier")
        if toolPickerExists {
            XCTAssertEqual(toolPicker.label, "Tool", "The tool picker must retain its accessible name")
        }
        let selectOption = app.radioButtons["Select"]
        let moveOption = app.radioButtons["Move Pixels"]
        XCTAssertTrue(selectOption.waitForExistence(timeout: 5))
        XCTAssertTrue(moveOption.waitForExistence(timeout: 5))
        XCTAssertTrue(moveOption.isEnabled, "The image fixture should enable pixel movement")
        XCTAssertTrue(app.buttons["Zoom Out"].exists)
        XCTAssertTrue(app.staticTexts["Zoom level"].exists)
        XCTAssertTrue(app.buttons["Zoom In"].exists)
        XCTAssertTrue(app.buttons["100%"].exists)
        XCTAssertTrue(app.buttons["Fit"].exists)
        XCTAssertTrue(app.buttons["Save As PNG"].exists)
        XCTAssertTrue(app.buttons["Open Image"].exists)
        XCTAssertFalse(app.staticTexts["Image Editor"].exists, "The content should not repeat the app title")

        let toolbarElements = [
            toolPicker,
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
        for element in toolbarElements {
            XCTAssertTrue(element.isHittable, "\(element.label) should be reachable in the toolbar")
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
        let selectButton = app.radioButtons["Select"]
        let moveButton = app.radioButtons["Move Pixels"]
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
            (selected.value as? NSNumber)?.intValue,
            1,
            "Expected \(selected.label) to be selected after its shortcut"
        )
        XCTAssertEqual(
            (otherTool.value as? NSNumber)?.intValue,
            0,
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
        window: XCUIElement
    ) {
        let canvasFrame = canvas.frame
        let windowFrame = window.frame
        let scale = min(canvasFrame.width / 256, canvasFrame.height / 256, 1)
        let displayedWidth = 256 * scale
        let displayedHeight = 256 * scale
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
