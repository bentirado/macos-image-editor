import AppKit
import XCTest

/// Covers canvas tools and editing workflows that move and resize selected pixels.
@MainActor
final class SelectionMoveRegressionUITests: XCTestCase {

    /// Shift constrains an ellipse selection to a circle.
    func testShiftDragCreatesCircularSelection() throws {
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
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        let canvas = app.descendants(matching: .any)["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        app.buttons["Ellipse Select"].click()
        XCUIElement.perform(withKeyModifiers: .shift) {
            dragImagePoint(100, 100, to: 160, 140, in: canvas, window: window)
        }
        let value = try XCTUnwrap(canvas.value as? String)
        let fields = value.split(separator: ",").compactMap { Int($0.split(separator: "=").last ?? "") }
        XCTAssertEqual(fields.count, 4)
        if fields.count == 4 {
            XCTAssertLessThanOrEqual(abs(fields[2] - fields[3]), 1)
        }
    }

    /// Delete removes pixels while a previously copied region remains available to paste.
    func testDeleteSelectionLeavesClipboardAvailableForPaste() throws {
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
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        let canvas = app.descendants(matching: .any)["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        dragImagePoint(20, 40, to: 50, 70, in: canvas, window: window)
        assertSelection("x=20,y=40,width=30,height=30", on: canvas)
        canvas.typeKey("c", modifierFlags: .command)
        canvas.typeKey(.delete, modifierFlags: [])
        canvas.typeKey("v", modifierFlags: .command)
        assertSelection("x=113,y=113,width=30,height=30", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (128, 128), absentAt: (35, 55))
    }

    /// Delete and Cut handle a floating move, and two undo steps restore its destination then source.
    func testDeleteAndCutWorkOnFloatingMovePixels() throws {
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
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        let canvas = app.descendants(matching: .any)["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        dragImagePoint(20, 40, to: 50, 70, in: canvas, window: window)
        app.buttons["Move Pixels"].click()
        dragImagePoint(35, 55, to: 135, 155, in: canvas, window: window)
        assertSelection("x=120,y=140,width=30,height=30", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (135, 155), absentAt: (35, 55))
        canvas.typeKey(.delete, modifierFlags: [])
        try assertNoRedPixels(on: canvas, at: [(35, 55), (135, 155)])

        canvas.typeKey("z", modifierFlags: .command)
        try assertRedPixels(on: canvas, presentAt: (135, 155), absentAt: (35, 55))
        canvas.typeKey("z", modifierFlags: .command)
        try assertRedPixels(on: canvas, presentAt: (35, 55), absentAt: (135, 155))

        dragImagePoint(35, 55, to: 135, 155, in: canvas, window: window)
        assertSelection("x=120,y=140,width=30,height=30", on: canvas)
        canvas.typeKey("x", modifierFlags: .command)
        try assertNoRedPixels(on: canvas, at: [(35, 55), (135, 155)])
        canvas.typeKey("v", modifierFlags: .command)
        assertSelection("x=113,y=113,width=30,height=30", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (128, 128), absentAt: (35, 55))
        try assertNoRedPixels(on: canvas, at: [(135, 155)])
    }

    /// Escape clears a regular selection outline without changing the selected pixels.
    func testEscapeClearsSelectionOutlineAndKeepsPixels() throws {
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
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        let canvas = app.descendants(matching: .any)["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        dragImagePoint(20, 40, to: 50, 70, in: canvas, window: window)
        assertSelection("x=20,y=40,width=30,height=30", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (35, 55), absentAt: (128, 128))

        canvas.typeKey(.escape, modifierFlags: [])

        assertSelection("No selection", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (35, 55), absentAt: (128, 128))
    }

    /// Escape commits a floating pixel move, clears its outline, and leaves the move undoable.
    func testEscapeCommitsFloatingMoveAndUndoRestoresSource() throws {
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
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        let canvas = app.descendants(matching: .any)["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        dragImagePoint(20, 40, to: 50, 70, in: canvas, window: window)
        app.buttons["Move Pixels"].click()
        dragImagePoint(35, 55, to: 135, 155, in: canvas, window: window)
        assertSelection("x=120,y=140,width=30,height=30", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (135, 155), absentAt: (35, 55))

        canvas.typeKey(.escape, modifierFlags: [])

        assertSelection("No selection", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (135, 155), absentAt: (35, 55))
        canvas.typeKey("z", modifierFlags: .command)
        try assertRedPixels(on: canvas, presentAt: (35, 55), absentAt: (135, 155))
    }

    /// Verifies editing tools flank the canvas opposite Layers and remain usable as buttons.
    func testToolsAppearLeftOfCanvasAndLayersOnRight() throws {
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

    /// Select All replaces the current outline with the full image only in Select mode.
    func testSelectAllShortcutSelectsEntireImageInSelectTool() throws {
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
        let select = app.buttons["Select"]
        let move = app.buttons["Move Pixels"]
        select.click()
        dragImagePoint(20, 40, to: 50, 70, in: canvas, window: window)
        assertSelection("x=20,y=40,width=30,height=30", on: canvas)

        move.click()
        canvas.typeKey("a", modifierFlags: .command)
        assertSelection("x=20,y=40,width=30,height=30", on: canvas)
        assertToolSelection(move, otherTool: select)

        select.click()
        canvas.typeKey("a", modifierFlags: .command)
        assertSelection("x=0,y=0,width=256,height=256", on: canvas)
        assertToolSelection(select, otherTool: move)
        canvas.typeKey("a", modifierFlags: .command)
        assertSelection("x=0,y=0,width=256,height=256", on: canvas)
    }

    /// The canvas shortcut leaves native Select All available in text fields.
    func testSelectAllShortcutInNewCanvasFieldSelectsText() throws {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        defer { app.terminate() }

        app.typeKey("n", modifierFlags: .command)
        let width = app.textFields["new-canvas-width"]
        XCTAssertTrue(width.waitForExistence(timeout: 5), app.debugDescription)
        width.click()
        width.typeKey("a", modifierFlags: .command)
        width.typeText("1234")
        XCTAssertEqual(width.value as? String, "1234")
    }

    /// Select All commits a floating paste so its pixels remain undoable and redoable.
    func testSelectAllCommitsFloatingPasteBeforeReplacingOutline() throws {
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
        dragImagePoint(20, 40, to: 50, 70, in: canvas, window: window)
        assertSelection("x=20,y=40,width=30,height=30", on: canvas)
        canvas.typeKey("c", modifierFlags: .command)
        canvas.typeKey("v", modifierFlags: .command)
        assertSelection("x=113,y=113,width=30,height=30", on: canvas)
        app.buttons["Select"].click()
        canvas.typeKey("a", modifierFlags: .command)
        assertSelection("x=0,y=0,width=256,height=256", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (128, 128), absentAt: (205, 190))

        canvas.typeKey("z", modifierFlags: .command)
        try assertRedPixels(on: canvas, presentAt: (35, 55), absentAt: (128, 128))
        canvas.typeKey("z", modifierFlags: [.command, .shift])
        try assertRedPixels(on: canvas, presentAt: (128, 128), absentAt: (205, 190))
    }

    /// Select All commits a floating move before replacing its outline.
    func testSelectAllCommitsFloatingMoveBeforeReplacingOutline() throws {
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
        dragImagePoint(20, 40, to: 50, 70, in: canvas, window: window)
        assertSelection("x=20,y=40,width=30,height=30", on: canvas)
        app.buttons["Move Pixels"].click()
        dragImagePoint(35, 55, to: 155, 55, in: canvas, window: window)
        assertSelection("x=140,y=40,width=30,height=30", on: canvas)
        app.buttons["Select"].click()
        canvas.typeKey("a", modifierFlags: .command)
        assertSelection("x=0,y=0,width=256,height=256", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (155, 55), absentAt: (35, 55))

        canvas.typeKey("z", modifierFlags: .command)
        try assertRedPixels(on: canvas, presentAt: (35, 55), absentAt: (155, 55))
        canvas.typeKey("z", modifierFlags: [.command, .shift])
        try assertRedPixels(on: canvas, presentAt: (155, 55), absentAt: (35, 55))
    }

    /// Verifies a moved region can be followed by a new selection and move.
    func testCanSelectAndMoveAnotherRegionAfterMovingFirstRegion() throws {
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

    /// A new selection commits both resizes and the move as a single undoable edit.
    func testMovePixelsResizesVisiblePixelsAndRestoresThemWithUndoAndRedo() throws {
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
        let select = app.buttons["Select"]
        let move = app.buttons["Move Pixels"]
        dragImagePoint(20, 40, to: 50, 70, in: canvas, window: window)
        assertSelection("x=20,y=40,width=30,height=30", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (35, 55), absentAt: (65, 60))

        move.click()
        assertToolSelection(move, otherTool: select)
        dragImagePoint(50, 70, to: 80, 80, in: canvas, window: window)
        assertSelection("x=20,y=40,width=60,height=40", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (65, 60), absentAt: (95, 90))

        // Drag beyond the 3:2 rectangle to verify Shift locks the current aspect ratio.
        XCUIElement.perform(withKeyModifiers: .shift) {
            dragImagePoint(80, 80, to: 110, 125, in: canvas, window: window)
        }
        assertSelection("x=20,y=40,width=90,height=60", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (95, 90), absentAt: (95, 115))

        dragImagePoint(65, 70, to: 175, 170, in: canvas, window: window)
        assertSelection("x=130,y=140,width=90,height=60", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (205, 190), absentAt: (35, 55))

        select.click()
        assertToolSelection(select, otherTool: move)
        dragImagePoint(80, 40, to: 110, 70, in: canvas, window: window)
        assertSelection("x=80,y=40,width=30,height=30", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (205, 190), absentAt: (35, 55))

        canvas.typeKey("z", modifierFlags: .command)
        assertSelection("x=20,y=40,width=30,height=30", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (35, 55), absentAt: (205, 190))
        canvas.typeKey("z", modifierFlags: [.command, .shift])
        assertSelection("x=130,y=140,width=90,height=60", on: canvas)
        try assertRedPixels(on: canvas, presentAt: (205, 190), absentAt: (35, 55))
    }

    /// Measures canvas drag handling and draw intervals through XCTest signpost metrics.
    func testMeasureCanvasDragAndDrawSignposts() throws {
        let fixture = try makeFixture()
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            if app.state != .notRunning {
                app.terminate()
            }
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
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            if app.state != .notRunning {
                app.terminate()
            }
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
        // Give the device RGB bitmap explicit components so the fixture renders consistently.
        let clear = NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 0)
        let red = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
        let blue = NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1)
        for y in 0..<256 {
            for x in 0..<256 {
                bitmap.setColor(clear, atX: x, y: y)
            }
        }
        for y in 40..<70 {
            for x in 20..<50 {
                bitmap.setColor(red, atX: x, y: y)
            }
            for x in 80..<110 {
                bitmap.setColor(blue, atX: x, y: y)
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

    /// Samples the red patch away from handles and borders, allowing for display color profiles and Retina scale.
    private func assertRedPixels(
        on canvas: XCUIElement,
        presentAt inside: (Int, Int),
        absentAt outside: (Int, Int),
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let frame = canvas.frame
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: canvas.screenshot().pngRepresentation))
        let imageRect = fittedImageRect(in: CGRect(origin: .zero, size: frame.size), width: 256, height: 256)
        for (point, expected) in [(inside, true), (outside, false)] {
            let x = imageRect.minX + CGFloat(point.0) * imageRect.width / 256
            let y = imageRect.minY + CGFloat(point.1) * imageRect.height / 256
            let color = try XCTUnwrap(bitmap.colorAt(
                x: Int(x * CGFloat(bitmap.pixelsWide) / frame.width),
                y: Int(y * CGFloat(bitmap.pixelsHigh) / frame.height)
            )?.usingColorSpace(.sRGB), file: file, line: line)
            let isRed = color.redComponent > 0.7 && color.greenComponent < 0.4 && color.blueComponent < 0.4
            XCTAssertEqual(isRed, expected, "Image point \(point) rendered as \(color)", file: file, line: line)
        }
    }

    private func assertNoRedPixels(on canvas: XCUIElement, at points: [(Int, Int)],
                                   file: StaticString = #filePath, line: UInt = #line) throws {
        let frame = canvas.frame
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: canvas.screenshot().pngRepresentation), file: file, line: line)
        let imageRect = fittedImageRect(in: CGRect(origin: .zero, size: frame.size), width: 256, height: 256)
        for point in points {
            let x = imageRect.minX + CGFloat(point.0) * imageRect.width / 256
            let y = imageRect.minY + CGFloat(point.1) * imageRect.height / 256
            let color = try XCTUnwrap(bitmap.colorAt(
                x: Int(x * CGFloat(bitmap.pixelsWide) / frame.width),
                y: Int(y * CGFloat(bitmap.pixelsHigh) / frame.height)
            )?.usingColorSpace(.sRGB), file: file, line: line)
            XCTAssertFalse(color.redComponent > 0.7 && color.greenComponent < 0.4 && color.blueComponent < 0.4,
                           "Image point \(point) should not be red, but rendered as \(color)", file: file, line: line)
        }
    }

    /// Fits the fixture at up to 100% in the coordinate system of the supplied canvas frame.
    private func fittedImageRect(in frame: CGRect, width: Int, height: Int) -> CGRect {
        let scale = min(frame.width / CGFloat(width), frame.height / CGFloat(height), 1)
        let size = CGSize(width: CGFloat(width) * scale, height: CGFloat(height) * scale)
        return CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                      width: size.width, height: size.height)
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
        let imageRect = fittedImageRect(in: canvas.frame, width: imageWidth, height: imageHeight)
        let windowFrame = window.frame

        func coordinate(x: Int, y: Int) -> XCUICoordinate {
            let absolutePoint = CGPoint(
                x: imageRect.minX + CGFloat(x) * imageRect.width / CGFloat(imageWidth),
                y: imageRect.minY + CGFloat(y) * imageRect.height / CGFloat(imageHeight)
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
