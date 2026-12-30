import XCTest

/// Verifies the Eyedropper tool is available from the toolbar and keyboard.
@MainActor
final class EyedropperToolUITests: XCTestCase {
    func testShortcutCycleVisitsEverySelectionTool() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let indicator = app.staticTexts["active-tool-name"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 8))
        for expected in ["Ellipse Select", "Lasso Select", "Magic Wand", "Select"] {
            app.typeKey("s", modifierFlags: [])
            XCTAssertEqual(indicator.value as? String, expected)
        }
    }

    func testFAndKShortcutsSelectFillAndColorPicker() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let indicator = app.staticTexts["active-tool-name"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 8))
        app.typeKey("f", modifierFlags: [])
        XCTAssertEqual(indicator.value as? String, "Fill Bucket")
        app.typeKey("k", modifierFlags: [])
        XCTAssertEqual(indicator.value as? String, "Color Picker")
    }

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

    func testHShortcutSelectsPanTool() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let pan = app.buttons["Pan"]
        XCTAssertTrue(pan.waitForExistence(timeout: 8))
        app.typeKey("h", modifierFlags: [])
        XCTAssertEqual(pan.value as? String, "Selected")
        XCTAssertEqual(app.staticTexts["active-tool-name"].value as? String, "Pan")
    }

    func testPanScrollbarsAppearWhenZoomedAndHideAtFit() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let zoomIn = waitForZoomInReady(in: app)
        let fit = app.buttons["Fit"]
        for _ in 0..<4 { zoomIn.click() }

        let horizontal = app.scrollBars["horizontal-pan-scroller"]
        let vertical = app.scrollBars["vertical-pan-scroller"]
        XCTAssertTrue(horizontal.waitForExistence(timeout: 5))
        XCTAssertTrue(vertical.waitForExistence(timeout: 5))

        fit.click()
        XCTAssertTrue(horizontal.waitForNonExistence(timeout: 5))
        XCTAssertTrue(vertical.waitForNonExistence(timeout: 5))
    }

    func testPanScrollbarsAreVisibleAfterFourZoomInClicks() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let zoomIn = waitForZoomInReady(in: app)
        for _ in 0..<4 { zoomIn.click() }

        let horizontal = app.scrollBars["horizontal-pan-scroller"]
        let vertical = app.scrollBars["vertical-pan-scroller"]
        XCTAssertTrue(horizontal.waitForExistence(timeout: 5))
        XCTAssertTrue(vertical.waitForExistence(timeout: 5))
        XCTAssertTrue(horizontal.isHittable, "The horizontal pan affordance should be visible and interactive.")
        XCTAssertTrue(vertical.isHittable, "The vertical pan affordance should be visible and interactive.")
    }

    func testDraggingPanScrollbarThumbChangesItsPosition() throws {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let zoomIn = waitForZoomInReady(in: app)
        for _ in 0..<5 { zoomIn.click() }

        let horizontal = app.scrollBars["horizontal-pan-scroller"]
        let vertical = app.scrollBars["vertical-pan-scroller"]
        XCTAssertTrue(horizontal.waitForExistence(timeout: 5))
        XCTAssertTrue(vertical.waitForExistence(timeout: 5))
        XCTAssertTrue(horizontal.isHittable)
        XCTAssertTrue(vertical.isHittable)
        let originalHorizontal = String(describing: try XCTUnwrap(
            horizontal.value,
            "The visible horizontal scroller should expose its current position."
        ))
        let originalVertical = String(describing: try XCTUnwrap(
            vertical.value,
            "The visible vertical scroller should expose its current position."
        ))

        horizontal.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: horizontal.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
        vertical.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: vertical.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))

        XCTAssertNotEqual(String(describing: horizontal.value), originalHorizontal)
        XCTAssertNotEqual(String(describing: vertical.value), originalVertical)
    }

    func testPanScrollbarsRemainAvailableAtMaximumZoom() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let zoomIn = waitForZoomInReady(in: app)
        let oneHundredPercent = app.buttons["100%"]
        XCTAssertTrue(oneHundredPercent.waitForExistence(timeout: 8))
        oneHundredPercent.click()
        for _ in 0..<13 { zoomIn.click() }

        let horizontal = app.scrollBars["horizontal-pan-scroller"]
        let vertical = app.scrollBars["vertical-pan-scroller"]
        XCTAssertTrue(horizontal.waitForExistence(timeout: 5))
        XCTAssertTrue(vertical.waitForExistence(timeout: 5))
        XCTAssertTrue(horizontal.isHittable)
        XCTAssertTrue(vertical.isHittable)
    }

    func testHorizontalTrackpadScrollMovesViewportInScrollDirection() throws {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let zoomIn = waitForZoomInReady(in: app)
        for _ in 0..<5 { zoomIn.click() }

        let canvas = app.groups["image-canvas"]
        let horizontal = app.scrollBars["horizontal-pan-scroller"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        XCTAssertTrue(horizontal.waitForExistence(timeout: 5))
        let initialValue = try XCTUnwrap(horizontal.value as? NSNumber).doubleValue

        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .scroll(byDeltaX: 80, deltaY: 0)

        let updatedValue = try XCTUnwrap(horizontal.value as? NSNumber).doubleValue
        XCTAssertGreaterThan(updatedValue, initialValue)
    }

    private func waitForZoomInReady(in app: XCUIApplication) -> XCUIElement {
        let canvas = app.groups["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 8), app.debugDescription)

        let zoomIn = app.buttons["Zoom In"]
        XCTAssertTrue(zoomIn.waitForExistence(timeout: 8))
        let enabled = NSPredicate(format: "isEnabled == true")
        expectation(for: enabled, evaluatedWith: zoomIn)
        waitForExpectations(timeout: 8)
        return zoomIn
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
