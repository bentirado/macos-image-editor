import AppKit
import XCTest

/// Verifies the image adjustment sheets, live previews, and commit/cancel behavior.
@MainActor
final class ImageAdjustmentsUITests: XCTestCase {
    private struct Fixture { let directory: URL; let url: URL }

    func testAdjustmentMenusOpenTheirNamedSheetsAndExposeExpectedSliders() throws {
        let fixture = try makeFixture()
        let app = launchEditor(fixture)
        defer { app.terminate(); try? FileManager.default.removeItem(at: fixture.directory) }

        let menu = app.menuBars.menuBarItems["Adjustments"]
        menu.click()
        menu.menus.menuItems["Brightness/Contrast…"].click()
        let descendants = app.descendants(matching: .any)
        XCTAssertTrue(descendants["adjustment-preview"].waitForExistence(timeout: 3))
        XCTAssertTrue(descendants["adjustment-brightness"].exists)
        XCTAssertTrue(descendants["adjustment-contrast"].exists)
        app.buttons["adjustment-cancel"].click()

        menu.click()
        menu.menus.menuItems["Hue/Saturation…"].click()
        XCTAssertTrue(descendants["adjustment-preview"].waitForExistence(timeout: 3))
        XCTAssertTrue(descendants["adjustment-hue"].exists)
        XCTAssertTrue(descendants["adjustment-saturation"].exists)
        app.buttons["adjustment-cancel"].click()
    }

    func testChangingSliderUpdatesPreviewAndCancelLeavesHistoryUnchanged() throws {
        let fixture = try makeFixture()
        let app = launchEditor(fixture)
        defer { app.terminate(); try? FileManager.default.removeItem(at: fixture.directory) }

        let menu = app.menuBars.menuBarItems["Adjustments"]
        menu.click()
        menu.menus.menuItems["Brightness/Contrast…"].click()
        let descendants = app.descendants(matching: .any)
        let preview = descendants["adjustment-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        let slider = descendants["adjustment-brightness"]
        XCTAssertTrue(slider.waitForExistence(timeout: 3))
        let previewBefore = preview.screenshot().image.tiffRepresentation
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).click()
        let previewAfter = preview.screenshot().image.tiffRepresentation
        XCTAssertNotEqual(previewAfter, previewBefore,
                          "Moving the brightness slider should update the live image preview")
        app.buttons["adjustment-cancel"].click()
        XCTAssertTrue(app.buttons["history-entry-0"].exists)
        XCTAssertFalse(app.buttons["history-entry-1"].exists,
                       "Cancel should discard the preview without adding a history entry")
    }

    func testApplyRecordsNamedAdjustmentInHistory() throws {
        let fixture = try makeFixture()
        let app = launchEditor(fixture)
        defer { app.terminate(); try? FileManager.default.removeItem(at: fixture.directory) }

        let menu = app.menuBars.menuBarItems["Adjustments"]
        menu.click()
        menu.menus.menuItems["Hue/Saturation…"].click()
        let saturation = app.sliders["adjustment-saturation"]
        XCTAssertTrue(saturation.waitForExistence(timeout: 3))
        saturation.adjust(toNormalizedSliderPosition: 0.9)
        app.buttons["adjustment-apply"].click()
        let applied = app.buttons["history-entry-1"]
        XCTAssertTrue(applied.waitForExistence(timeout: 3))
        XCTAssertEqual(applied.label, "History: Hue/Saturation")
        XCTAssertEqual(applied.value as? String, "Current")
    }

    func testResetRestoresNeutralValuesInExistingAdjustmentSheet() throws {
        let fixture = try makeFixture()
        let app = launchEditor(fixture)
        defer { app.terminate(); try? FileManager.default.removeItem(at: fixture.directory) }

        let menu = app.menuBars.menuBarItems["Adjustments"]
        menu.click()
        menu.menus.menuItems["Brightness/Contrast…"].click()
        let descendants = app.descendants(matching: .any)
        let brightness = descendants["adjustment-brightness"]
        XCTAssertTrue(brightness.waitForExistence(timeout: 3))
        brightness.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).click()
        let reset = app.buttons["adjustment-reset"]
        XCTAssertTrue(reset.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["adjustment-apply"].isEnabled,
                      "Changing a control should enable Apply before Reset")
        reset.click()
        XCTAssertFalse(app.buttons["adjustment-apply"].isEnabled,
                       "Reset should restore neutral controls without creating an edit")
        app.buttons["adjustment-cancel"].click()
        XCTAssertFalse(app.buttons["history-entry-1"].exists)
    }

    func testResetRestoresNeutralValuesInLevelsAndColorBalanceSheets() throws {
        let fixture = try makeFixture()
        let app = launchEditor(fixture)
        defer { app.terminate(); try? FileManager.default.removeItem(at: fixture.directory) }

        let menu = app.menuBars.menuBarItems["Adjustments"]
        let descendants = app.descendants(matching: .any)
        for (command, sliderID) in [("Levels…", "adjustment-gamma"),
                                    ("Color Balance…", "adjustment-shadows-red")] {
            menu.click()
            menu.menus.menuItems[command].click()
            let slider = descendants[sliderID]
            XCTAssertTrue(slider.waitForExistence(timeout: 3), "Expected \(sliderID)")
            slider.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).click()
            let reset = app.buttons["adjustment-reset"]
            XCTAssertTrue(reset.waitForExistence(timeout: 3))
            XCTAssertTrue(app.buttons["adjustment-apply"].isEnabled,
                          "Changing \(command) should enable Apply before Reset")
            reset.click()
            XCTAssertFalse(app.buttons["adjustment-apply"].isEnabled,
                           "Reset should return \(command) to neutral")
            app.buttons["adjustment-cancel"].click()
            XCTAssertFalse(app.buttons["history-entry-1"].exists)
        }
    }

    func testColorBalanceShowsOnlySelectedTonalRangeChannels() throws {
        let fixture = try makeFixture()
        let app = launchEditor(fixture)
        defer { app.terminate(); try? FileManager.default.removeItem(at: fixture.directory) }

        let menu = app.menuBars.menuBarItems["Adjustments"]
        menu.click()
        menu.menus.menuItems["Color Balance…"].click()
        let descendants = app.descendants(matching: .any)
        let tones = descendants["adjustment-color-balance-tones"]
        XCTAssertTrue(tones.waitForExistence(timeout: 3))
        XCTAssertTrue(descendants["adjustment-shadows-red"].exists)
        XCTAssertTrue(descendants["adjustment-shadows-green"].exists)
        XCTAssertTrue(descendants["adjustment-shadows-blue"].exists)
        XCTAssertFalse(descendants["adjustment-midtones-red"].exists)
        XCTAssertFalse(descendants["adjustment-highlights-red"].exists)

        tones.buttons["Midtones"].click()
        XCTAssertTrue(descendants["adjustment-midtones-red"].waitForExistence(timeout: 3))
        XCTAssertTrue(descendants["adjustment-midtones-green"].exists)
        XCTAssertTrue(descendants["adjustment-midtones-blue"].exists)
        XCTAssertFalse(descendants["adjustment-shadows-red"].exists)
        XCTAssertFalse(descendants["adjustment-highlights-red"].exists)

        tones.buttons["Highlights"].click()
        XCTAssertTrue(descendants["adjustment-highlights-red"].waitForExistence(timeout: 3))
        XCTAssertTrue(descendants["adjustment-highlights-green"].exists)
        XCTAssertTrue(descendants["adjustment-highlights-blue"].exists)
        XCTAssertFalse(descendants["adjustment-midtones-red"].exists)
        XCTAssertFalse(descendants["adjustment-shadows-red"].exists)
        app.buttons["adjustment-cancel"].click()
    }

    private func launchEditor(_ fixture: Fixture) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        return app
    }

    private func makeFixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageAdjustments-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.setColor(NSColor(deviceRed: 0.2, green: 0.4, blue: 0.7, alpha: 1), atX: 8, y: 8)
        let url = directory.appendingPathComponent("Adjustment.png")
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url, options: .atomic)
        return Fixture(directory: directory, url: url)
    }
}
