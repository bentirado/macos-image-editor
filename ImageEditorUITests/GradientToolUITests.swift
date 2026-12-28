import XCTest

/// Verifies Gradient tool selection and availability of gradient controls.
@MainActor
final class GradientToolUITests: XCTestCase {
    func testGShortcutSelectsGradientToolAndShowsOptions() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        app.typeKey("g", modifierFlags: [])

        XCTAssertEqual(app.buttons["Gradient"].value as? String, "Selected")
        let descendants = app.descendants(matching: .any)
        XCTAssertTrue(descendants["gradient-type-picker"].exists)
        XCTAssertTrue(descendants["gradient-mode-picker"].exists)
    }
}
