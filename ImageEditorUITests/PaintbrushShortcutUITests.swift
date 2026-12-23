import XCTest

/// Verifies keyboard selection of the paintbrush tool.
@MainActor
final class PaintbrushShortcutUITests: XCTestCase {
    func testToolbarIdentifiesSelectedTool() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let indicator = app.staticTexts["active-tool-name"]
        guard indicator.waitForExistence(timeout: 8) else {
            XCTFail("Active tool indicator did not appear")
            return
        }
        app.buttons["Select"].click()
        XCTAssertEqual(indicator.value as? String, "Select")
        app.typeKey("b", modifierFlags: [])
        XCTAssertEqual(indicator.value as? String, "Paintbrush")
    }

    func testSwitchingToPaintbrushKeepsCanvasPositionAndSize() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let canvas = app.descendants(matching: .any)["image-canvas"]
        guard canvas.waitForExistence(timeout: 8) else {
            XCTFail("Canvas did not appear")
            return
        }
        app.buttons["Select"].click()
        let initialFrame = canvas.frame
        app.typeKey("b", modifierFlags: [])
        XCTAssertEqual(app.buttons["Paintbrush"].value as? String, "Selected")
        XCTAssertTrue(app.staticTexts["Size"].waitForExistence(timeout: 5))
        XCTAssertEqual(canvas.frame, initialFrame, "Selecting Paintbrush must not shift the canvas")
        app.buttons["Select"].click()
        XCTAssertEqual(canvas.frame, initialFrame, "Leaving Paintbrush must not shift the canvas")
    }

    func testBSelectsPaintbrush() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let brush = app.buttons["Paintbrush"]
        guard brush.waitForExistence(timeout: 8) else {
            XCTFail("Paintbrush tool did not appear")
            return
        }
        app.typeKey("b", modifierFlags: [])
        XCTAssertEqual(brush.value as? String, "Selected")
    }
}
