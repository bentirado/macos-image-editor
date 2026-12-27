import XCTest

/// Verifies keyboard selection and editing lifecycle for the Text tool.
@MainActor
final class TextToolUITests: XCTestCase {
    func testTShortcutSelectsTextTool() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let textTool = app.buttons["Text"]
        XCTAssertTrue(textTool.waitForExistence(timeout: 8))
        app.typeKey("t", modifierFlags: [])

        XCTAssertEqual(textTool.value as? String, "Selected")
        XCTAssertEqual(app.staticTexts["active-tool-name"].value as? String, "Text")
    }

    func testTextToolbarExposesInstalledFontsAndStyleOptions() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        app.typeKey("t", modifierFlags: [])

        let fontPicker = app.popUpButtons["text-font-picker"]
        XCTAssertTrue(fontPicker.waitForExistence(timeout: 5))
        let descendants = app.descendants(matching: .any)
        for identifier in ["text-bold-toggle", "text-italic-toggle", "text-underline-toggle"] {
            let control = descendants[identifier]
            XCTAssertTrue(control.exists)
            XCTAssertGreaterThanOrEqual(control.frame.width, 30, "\(identifier) should be at least 30 points wide")
            XCTAssertGreaterThanOrEqual(control.frame.height, 30, "\(identifier) should be at least 30 points tall")
        }

        fontPicker.click()
        XCTAssertGreaterThan(app.menuItems.count, 5)
    }

    func testCanvasTextEditorSupportsNewlinesAndEscapeCancels() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        app.typeKey("t", modifierFlags: [])
        let canvas = app.groups["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()

        let editor = app.textViews["canvas-text-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.typeText("First line\nSecond line")
        XCTAssertTrue((editor.value as? String)?.contains("Second line") == true)
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
    }

    func testCanvasTextEditorStartsEmptyAfterCanvasClick() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        app.typeKey("t", modifierFlags: [])
        let canvas = app.groups["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()

        let editor = app.textViews["canvas-text-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "")
    }

    func testSequentialTypingKeepsInsertionAtEnd() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        app.typeKey("t", modifierFlags: [])
        let canvas = app.groups["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()

        let editor = app.textViews["canvas-text-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.typeText("ABC")
        editor.typeText("D")

        XCTAssertEqual(editor.value as? String, "ABCD")
    }

    func testClickingElsewhereCommitsTextAndEnablesUndo() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        app.typeKey("t", modifierFlags: [])
        let canvas = app.groups["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).click()

        let editor = app.textViews["canvas-text-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.typeText("Committed text")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.7)).click()

        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        app.menuBars.menuBarItems["Edit"].click()
        XCTAssertTrue(app.menuItems["Undo"].isEnabled)
    }
}
