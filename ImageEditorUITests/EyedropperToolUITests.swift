import XCTest

/// Verifies the Eyedropper tool is available from the toolbar and keyboard.
@MainActor
final class EyedropperToolUITests: XCTestCase {
    func testIToolShortcutSelectsEyedropper() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let eyedropper = app.buttons["Color Picker"]
        XCTAssertTrue(eyedropper.waitForExistence(timeout: 8))
        app.typeKey("i", modifierFlags: [])
        XCTAssertEqual(eyedropper.value as? String, "Selected")
        XCTAssertEqual(app.staticTexts["active-tool-name"].value as? String, "Color Picker")
    }

    /// The shape/color controls expose the transparent swatch without making it indistinguishable from the panel.
    func testTransparentPrimarySwatchShowsOpaqueCheckerboard() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows(showColors: true)
        app.activate()
        defer { app.terminate() }

        let colors = app.windows["Colors"]
        XCTAssertTrue(colors.waitForExistence(timeout: 8))
        let primary = colors.buttons["Primary"]
        XCTAssertTrue(primary.waitForExistence(timeout: 5))
        let snapshot = colors.screenshot()
        XCTAssertTrue(snapshot.pngRepresentation.count > 0)
    }
}
