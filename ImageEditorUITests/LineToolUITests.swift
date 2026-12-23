import XCTest

/// Verifies the line shortcut and committing a line through the canvas.
@MainActor
final class LineToolUITests: XCTestCase {
    func testLineShortcutAndReturnCommit() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let window = editorCanvasWindow(in: app)
        let canvas = window.descendants(matching: .any)["image-canvas"]
        guard canvas.waitForExistence(timeout: 8) else {
            XCTFail("Editor canvas did not appear")
            return
        }
        app.typeKey("l", modifierFlags: [])
        XCTAssertEqual(app.buttons["Line"].value as? String, "Selected")
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.45))
        let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.55))
        start.click(forDuration: 0.1, thenDragTo: end)
        app.typeKey(.return, modifierFlags: [])
        app.menuBars.menuBarItems["Edit"].click()
        XCTAssertTrue(app.menuItems["Undo"].isEnabled)
        app.menuItems["Undo"].click()
    }
}
