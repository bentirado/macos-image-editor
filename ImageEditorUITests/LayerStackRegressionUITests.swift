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
