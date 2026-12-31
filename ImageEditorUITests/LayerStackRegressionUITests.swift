import AppKit
import XCTest

/// Covers the basic layer controls through the visible macOS interface.
@MainActor
final class LayerStackRegressionUITests: XCTestCase {

    /// Adding, switching, hiding, showing, and deleting layers remains available through the panel.
    func testLayerPanelSupportsCoreLayerWorkflow() throws {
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

        let addLayer = app.buttons["Add Layer"]
        let deleteLayer = app.buttons["Delete Active Layer"]
        XCTAssertTrue(addLayer.waitForExistence(timeout: 5))
        XCTAssertFalse(deleteLayer.isEnabled, "A one-layer document must keep its only layer")

        addLayer.click()
        let selectLayer1 = app.buttons["Select Layer 1"]
        let selectLayer2 = app.buttons["Select Layer 2"]
        XCTAssertTrue(selectLayer1.waitForExistence(timeout: 5))
        XCTAssertTrue(selectLayer2.waitForExistence(timeout: 5))
        XCTAssertTrue(deleteLayer.isEnabled)

        app.buttons["Move Layer 1 Up"].click()
        XCTAssertLessThan(
            selectLayer1.frame.minY,
            selectLayer2.frame.minY,
            "Moving a layer up should update its position in the visible stack"
        )

        selectLayer1.click()
        app.buttons["Hide Layer 1"].click()
        XCTAssertTrue(app.buttons["Show Layer 1"].waitForExistence(timeout: 3))
        app.buttons["Show Layer 1"].click()
        XCTAssertTrue(app.buttons["Hide Layer 1"].waitForExistence(timeout: 3))

        selectLayer2.click()
        deleteLayer.click()
        XCTAssertTrue(selectLayer2.waitForNonExistence(timeout: 3))
        XCTAssertTrue(selectLayer1.exists)
        XCTAssertFalse(deleteLayer.isEnabled, "Deleting down to one layer must disable further deletion")
    }

    /// Layer opacity is edited from that layer's Properties menu and stays undoable.
    func testLayerPropertiesExposeOpacitySlider() throws {
        let fixture = try makeFixture()
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            if app.state != .notRunning { app.terminate() }
            try? FileManager.default.removeItem(at: fixture.directory)
        }

        let window = editorCanvasWindow(in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.sliders["layer-opacity-slider"].exists,
                       "Opacity should be inside layer Properties, not always visible in the panel")

        let layer = app.buttons["Select Layer 1"]
        layer.rightClick()
        let properties = app.menuItems["Properties…"]
        XCTAssertTrue(properties.waitForExistence(timeout: 3))
        XCTAssertTrue(app.menuItems["Flip Horizontal"].exists)
        XCTAssertTrue(app.menuItems["Flip Vertical"].exists)
        properties.click()

        let opacitySlider = app.sliders["layer-opacity-slider"]
        XCTAssertTrue(opacitySlider.waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["layer-opacity-value"].label, "100%")
        XCTAssertFalse(app.buttons["Flip Horizontal"].exists)
        XCTAssertFalse(app.buttons["Flip Vertical"].exists)
    }

    /// The Layers menu exposes layer flips and Properties without unrelated transform or import actions.
    func testLayersMenuContainsFlipAndPropertiesCommands() throws {
        let fixture = try makeFixture()
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            if app.state != .notRunning { app.terminate() }
            try? FileManager.default.removeItem(at: fixture.directory)
        }

        let window = editorCanvasWindow(in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 5), app.debugDescription)
        let layersMenu = app.menuBars.menuBarItems["Layers"]
        XCTAssertTrue(layersMenu.waitForExistence(timeout: 3))
        layersMenu.click()

        XCTAssertTrue(app.menuItems["Flip Horizontal"].exists)
        XCTAssertTrue(app.menuItems["Flip Vertical"].exists)
        XCTAssertTrue(app.menuItems["Layer Properties…"].exists)
        XCTAssertFalse(app.menuItems["Rotate / Zoom Layer…"].exists)
        XCTAssertFalse(app.menuItems["Import from File…"].exists)
    }

    /// The Image menu exposes whole-canvas flips alongside canvas sizing.
    func testImageMenuContainsCanvasFlipCommands() throws {
        let fixture = try makeFixture()
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            if app.state != .notRunning { app.terminate() }
            try? FileManager.default.removeItem(at: fixture.directory)
        }

        XCTAssertTrue(editorCanvasWindow(in: app).waitForExistence(timeout: 5), app.debugDescription)
        let imageMenu = app.menuBars.menuBarItems["Image"]
        XCTAssertTrue(imageMenu.waitForExistence(timeout: 3))
        imageMenu.click()

        XCTAssertTrue(app.menuItems["Flip Horizontal"].exists)
        XCTAssertTrue(app.menuItems["Flip Vertical"].exists)
        XCTAssertTrue(app.menuItems["Resize Canvas…"].exists)
    }

    /// History appears below Layers and shows an icon and label for each state.
    func testHistoryPanelShowsInitialAndCanvasFlipEntries() throws {
        let fixture = try makeFixture()
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            if app.state != .notRunning { app.terminate() }
            try? FileManager.default.removeItem(at: fixture.directory)
        }

        XCTAssertTrue(editorCanvasWindow(in: app).waitForExistence(timeout: 5), app.debugDescription)
        let layersHeading = app.staticTexts["Layers"]
        let historyHeading = app.staticTexts["History"]
        XCTAssertTrue(historyHeading.waitForExistence(timeout: 3))
        XCTAssertLessThan(layersHeading.frame.minY, historyHeading.frame.minY)

        let initialEntry = app.buttons["history-entry-0"]
        XCTAssertTrue(initialEntry.exists)
        XCTAssertEqual(initialEntry.label, "History: Opened Image")
        XCTAssertEqual(initialEntry.value as? String, "Current")

        let imageMenu = app.menuBars.menuBarItems["Image"]
        imageMenu.click()
        let horizontalCommand = imageMenu.menus.menuItems["Flip Horizontal"]
        XCTAssertTrue(horizontalCommand.waitForExistence(timeout: 3))
        horizontalCommand.click()
        let flipEntry = app.buttons["history-entry-1"]
        XCTAssertTrue(flipEntry.waitForExistence(timeout: 3))
        XCTAssertEqual(flipEntry.label, "History: Flip Horizontal")
        XCTAssertNotEqual(flipEntry.label, "Flip Horizontal",
                          "The history row must have a distinct accessible name from the Image menu command")
        XCTAssertEqual(flipEntry.value as? String, "Current")
        XCTAssertEqual(initialEntry.value as? String, "Not current")
    }

    /// Selecting a past history state updates the current marker and branches later edits from it.
    func testSelectingHistoryEntryJumpsAndDropsFutureEntriesAfterNewEdit() throws {
        let fixture = try makeFixture()
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            if app.state != .notRunning { app.terminate() }
            try? FileManager.default.removeItem(at: fixture.directory)
        }

        XCTAssertTrue(editorCanvasWindow(in: app).waitForExistence(timeout: 5), app.debugDescription)
        let imageMenu = app.menuBars.menuBarItems["Image"]
        imageMenu.click()
        let horizontalCommand = imageMenu.menus.menuItems["Flip Horizontal"]
        XCTAssertTrue(horizontalCommand.waitForExistence(timeout: 3))
        horizontalCommand.click()

        let initialEntry = app.buttons["history-entry-0"]
        let horizontalEntry = app.buttons["history-entry-1"]
        XCTAssertTrue(horizontalEntry.waitForExistence(timeout: 3))
        XCTAssertEqual(horizontalEntry.label, "History: Flip Horizontal")
        XCTAssertEqual(horizontalEntry.value as? String, "Current")

        initialEntry.click()
        XCTAssertEqual(initialEntry.value as? String, "Current")
        XCTAssertEqual(horizontalEntry.value as? String, "Not current")

        imageMenu.click()
        imageMenu.menus.menuItems["Flip Vertical"].click()
        let verticalEntry = app.buttons["history-entry-1"]
        XCTAssertTrue(verticalEntry.waitForExistence(timeout: 3))
        XCTAssertEqual(verticalEntry.label, "History: Flip Vertical")
        XCTAssertFalse(app.buttons["history-entry-2"].exists,
                       "Editing from a past state should discard the former future")
        XCTAssertEqual(initialEntry.value as? String, "Not current")
        XCTAssertEqual(verticalEntry.value as? String, "Current")
    }

    /// The history row stays aligned to the window's trailing edge in a wide editor window.
    func testHistoryPanelRemainsPinnedToTrailingEdgeInWideWindow() throws {
        let fixture = try makeFixture()
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        defer {
            if app.state != .notRunning { app.terminate() }
            try? FileManager.default.removeItem(at: fixture.directory)
        }

        let window = editorCanvasWindow(in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 5), app.debugDescription)
        let zoomButton = window.buttons["Zoom"]
        if zoomButton.exists { zoomButton.click() }
        let historyRow = app.buttons["history-entry-0"]
        XCTAssertTrue(historyRow.waitForExistence(timeout: 3))
        XCTAssertGreaterThan(window.frame.width, 1000, "This regression should exercise a wide window")
        XCTAssertLessThanOrEqual(window.frame.maxX - historyRow.frame.maxX, 24,
                                 "The right sidebar should end near the window edge, not leave a trailing gap")
    }

    private struct Fixture {
        let directory: URL
        let url: URL
    }

    private func makeFixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LayerStackRegression-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 32,
            pixelsHigh: 32,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        bitmap.setColor(.red, atX: 8, y: 8)

        // The document's first layer uses the source filename as its initial layer name.
        let url = directory.appendingPathComponent("Layer 1.png")
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: url, options: .atomic)
        return Fixture(directory: directory, url: url)
    }
}
