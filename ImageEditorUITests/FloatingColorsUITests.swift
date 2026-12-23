import XCTest

/// Verifies visibility of the floating Colors window and brush settings.
@MainActor
final class FloatingColorsUITests: XCTestCase {
    func testColorSwatchesOverlapDiagonally() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows(showColors: true)
        app.activate()
        defer { app.terminate() }

        let colors = app.windows["Colors"]
        guard colors.waitForExistence(timeout: 8) else {
            XCTFail("Colors window did not appear")
            return
        }
        let primary = colors.buttons["Primary"]
        let secondary = colors.buttons["Secondary"]
        guard primary.waitForExistence(timeout: 5), secondary.exists else {
            XCTFail("Color swatches did not appear")
            return
        }
        XCTAssertLessThan(primary.frame.minX, secondary.frame.minX)
        XCTAssertLessThan(primary.frame.minY, secondary.frame.minY)
        XCTAssertTrue(primary.frame.intersects(secondary.frame))
        XCTAssertEqual(primary.frame.width, primary.frame.height, accuracy: 1)
        XCTAssertEqual(secondary.frame.width, secondary.frame.height, accuracy: 1)
        let wheel = colors.descendants(matching: .any)["colors-wheel"]
        let more = colors.buttons["More"]
        XCTAssertTrue(wheel.exists && more.exists)
        XCTAssertLessThanOrEqual(wheel.frame.minY - more.frame.maxY, 2)
    }

    func testCompactColorsPlacesSwatchesAndMoreAboveWheelAndPalette() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows(showColors: true)
        app.activate()
        defer { app.terminate() }

        let colors = app.windows["Colors"]
        guard colors.waitForExistence(timeout: 8) else {
            XCTFail("Colors window did not appear")
            return
        }
        let more = colors.buttons["More"]
        let primary = colors.buttons["Primary"]
        let wheel = colors.descendants(matching: .any)["colors-wheel"]
        let palette = colors.descendants(matching: .any)["colors-palette"]
        guard more.waitForExistence(timeout: 5), primary.exists, wheel.exists, palette.exists else {
            XCTFail("Compact color controls did not appear")
            return
        }
        XCTAssertLessThan(primary.frame.maxX, more.frame.minX)
        XCTAssertLessThan(abs(primary.frame.minY - more.frame.minY), 20)
        XCTAssertLessThanOrEqual(more.frame.maxY, wheel.frame.minY + 2)
        XCTAssertLessThanOrEqual(wheel.frame.maxY, palette.frame.minY + 2)
    }

    func testExpandedColorsUsesCompactTwoColumnLayout() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows(showColors: true)
        app.activate()
        defer { app.terminate() }

        let colors = app.windows["Colors"]
        guard colors.waitForExistence(timeout: 8) else {
            XCTFail("Colors window did not appear")
            return
        }
        let more = colors.buttons["More"]
        guard more.waitForExistence(timeout: 5) else {
            XCTFail("More button did not appear")
            return
        }
        more.click()
        let picker = colors.descendants(matching: .any)["active-color-picker"]
        XCTAssertFalse(picker.exists, "The color selector dropdown should be removed")
        let values = colors.descendants(matching: .any)["color-values"]
        let wheel = colors.descendants(matching: .any)["colors-wheel"]
        let palette = colors.descendants(matching: .any)["colors-palette"]
        guard colors.buttons["Less"].waitForExistence(timeout: 5),
              values.waitForExistence(timeout: 5),
              wheel.waitForExistence(timeout: 5), palette.waitForExistence(timeout: 5) else {
            XCTFail("Expanded color controls did not appear")
            return
        }
        let header = colors.buttons["Less"]
        XCTAssertLessThan(header.frame.midY, wheel.frame.midY)
        XCTAssertLessThan(wheel.frame.midY, palette.frame.midY)
        XCTAssertGreaterThan(values.frame.minX, wheel.frame.maxX)
        XCTAssertLessThan(abs(values.frame.minY - header.frame.minY), 40)
        XCTAssertTrue(colors.frame.contains(colors.textFields["RRGGBB"].frame))
    }

    func testMoreExpandsColorsToTheRightWithoutScrolling() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows(showColors: true)
        app.activate()
        defer { app.terminate() }

        let colors = app.windows["Colors"]
        guard colors.waitForExistence(timeout: 8) else {
            XCTFail("Colors window did not appear")
            return
        }
        let more = colors.buttons["More"]
        guard more.waitForExistence(timeout: 5) else {
            XCTFail("More button did not appear")
            return
        }
        let initial = colors.frame
        more.click()
        let hex = colors.textFields["RRGGBB"]
        guard hex.waitForExistence(timeout: 5) else {
            XCTFail("Expanded hex field did not appear")
            return
        }
        let expanded = colors.frame
        XCTAssertGreaterThan(expanded.width, initial.width)
        XCTAssertEqual(expanded.height, initial.height, accuracy: 2)
        XCTAssertEqual(expanded.minX, initial.minX, accuracy: 2)
        XCTAssertTrue(hex.isHittable)
        XCTAssertTrue(expanded.contains(hex.frame))
        colors.buttons["Less"].click()
        XCTAssertEqual(colors.frame.width, initial.width, accuracy: 2)
    }

    func testViewMenuTogglesColorsWindow() {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows(showColors: true)
        app.activate()
        defer { app.terminate() }

        let colors = app.windows["Colors"]
        let viewMenu = app.menuBars.menuBarItems["View"]
        guard viewMenu.waitForExistence(timeout: 8) else {
            XCTFail("View menu did not appear")
            return
        }
        let initiallyVisible = colors.exists
        viewMenu.click()
        let command = app.menuItems["Colors"]
        guard command.waitForExistence(timeout: 3) else {
            XCTFail("View > Colors did not appear")
            return
        }
        command.click()
        if initiallyVisible {
            XCTAssertFalse(colors.waitForExistence(timeout: 2) && colors.isHittable)
        } else {
            XCTAssertTrue(colors.waitForExistence(timeout: 5))
        }
        viewMenu.click()
        app.menuItems["Colors"].click()
        if initiallyVisible { XCTAssertTrue(colors.waitForExistence(timeout: 5)) }
    }
}
