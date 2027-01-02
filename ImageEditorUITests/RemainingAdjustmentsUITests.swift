import AppKit
import XCTest

/// Verifies remaining adjustment menu actions and the Curves editor controls.
@MainActor
final class RemainingAdjustmentsUITests: XCTestCase {
    private struct Fixture { let directory: URL; let url: URL }

    func testImmediateAdjustmentCommandsCreateNamedUndoableHistoryEntries() throws {
        let fixture = try makeFixture()
        let app = launchEditor(fixture)
        defer { app.terminate(); try? FileManager.default.removeItem(at: fixture.directory) }
        let menu = app.menuBars.menuBarItems["Adjustments"]

        for (command, expectedTitle) in [("Auto Level", "Auto Level"),
                                         ("Black and White", "Black and White"),
                                         ("Invert Colors", "Invert Colors"),
                                         ("Sepia", "Sepia")] {
            menu.click()
            menu.menus.menuItems[command].click()
            let entry = app.buttons["history-entry-1"]
            XCTAssertTrue(entry.waitForExistence(timeout: 3))
            XCTAssertEqual(entry.label, "History: \(expectedTitle)")
            app.menuBars.menuBarItems["Edit"].click()
            app.menuItems["Undo"].click()
        }
    }

    func testPosterizeSheetAppliesNamedHistoryEntry() throws {
        let fixture = try makeFixture()
        let app = launchEditor(fixture)
        defer { app.terminate(); try? FileManager.default.removeItem(at: fixture.directory) }
        let menu = app.menuBars.menuBarItems["Adjustments"]
        menu.click()
        menu.menus.menuItems["Posterize…"].click()
        let levels = app.sliders["posterize-red"]
        XCTAssertTrue(levels.waitForExistence(timeout: 3))
        levels.adjust(toNormalizedSliderPosition: 0.7)
        app.buttons["adjustment-apply"].click()
        let entry = app.buttons["history-entry-1"]
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        XCTAssertEqual(entry.label, "History: Posterize")
        app.menuBars.menuBarItems["Edit"].click()
        app.menuItems["Undo"].click()
        XCTAssertEqual(app.buttons["history-entry-0"].value as? String, "Current")
    }

    func testPosterizeSheetExposesLinkedPerChannelLevelControls() throws {
        let fixture = try makeFixture()
        let app = launchEditor(fixture)
        defer { app.terminate(); try? FileManager.default.removeItem(at: fixture.directory) }
        let menu = app.menuBars.menuBarItems["Adjustments"]
        menu.click()
        menu.menus.menuItems["Posterize…"].click()
        XCTAssertTrue(app.sliders["posterize-red"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.sliders["posterize-green"].exists)
        XCTAssertTrue(app.sliders["posterize-blue"].exists)
        XCTAssertTrue(app.checkBoxes["posterize-linked"].exists)
        XCTAssertTrue(app.staticTexts["posterize-red-value"].exists)
        XCTAssertTrue(app.staticTexts["posterize-green-value"].exists)
        XCTAssertTrue(app.staticTexts["posterize-blue-value"].exists)
        app.buttons["adjustment-cancel"].click()
    }

    func testLevelsSheetExposesInputOutputChannelsAutoAndReset() throws {
        let fixture = try makeFixture()
        let app = launchEditor(fixture)
        defer { app.terminate(); try? FileManager.default.removeItem(at: fixture.directory) }
        let menu = app.menuBars.menuBarItems["Adjustments"]
        menu.click()
        menu.menus.menuItems["Levels…"].click()
        let levelsSheet = app.descendants(matching: .any)
        XCTAssertTrue(levelsSheet["levels-input-histogram"].waitForExistence(timeout: 3))
        XCTAssertTrue(levelsSheet["levels-input-controls"].exists)
        XCTAssertTrue(levelsSheet["levels-output-controls"].exists)
        XCTAssertTrue(levelsSheet["levels-output-histogram"].exists)
        XCTAssertTrue(app.sliders["levels-input-black"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.sliders["levels-input-white"].exists)
        XCTAssertTrue(app.sliders["levels-gamma"].exists)
        XCTAssertTrue(app.sliders["levels-output-black"].exists)
        XCTAssertTrue(app.sliders["levels-output-white"].exists)
        XCTAssertTrue(app.checkBoxes["levels-channel-red"].exists)
        XCTAssertTrue(app.checkBoxes["levels-channel-green"].exists)
        XCTAssertTrue(app.checkBoxes["levels-channel-blue"].exists)
        XCTAssertTrue(app.buttons["levels-auto"].exists)
        XCTAssertTrue(app.buttons["adjustment-reset"].exists)
        XCTAssertTrue(app.buttons["adjustment-apply"].exists, "Levels should expose the screenshot's OK action")
        XCTAssertTrue(app.buttons["adjustment-cancel"].exists)
        app.buttons["adjustment-cancel"].click()
    }

    func testCurvesExposesTransferMapAddRemoveAndReset() throws {
        let fixture = try makeFixture()
        let app = launchEditor(fixture)
        defer { app.terminate(); try? FileManager.default.removeItem(at: fixture.directory) }
        let menu = app.menuBars.menuBarItems["Adjustments"]
        menu.click()
        menu.menus.menuItems["Curves…"].click()
        XCTAssertTrue(app.descendants(matching: .any)["curve-editor"].waitForExistence(timeout: 3))
        let transferMap = app.popUpButtons["curve-transfer-map"]
        XCTAssertTrue(transferMap.exists)
        transferMap.click()
        app.menuItems["Luminosity"].click()
        XCTAssertEqual(transferMap.value as? String, "Luminosity")
        app.buttons["curve-add-control-point"].click()
        let addedPoint = app.buttons.matching(NSPredicate(format: "label == %@", "Curve Control Point 2")).firstMatch
        XCTAssertTrue(addedPoint.waitForExistence(timeout: 3))
        let addedPointIdentifier = addedPoint.identifier
        addedPoint.rightClick()
        app.menuItems["Remove Control Point"].click()
        XCTAssertFalse(app.buttons[addedPointIdentifier].exists,
                       "Right-click removal should remove the selected control point")

        app.buttons["curve-add-control-point"].click()
        let resetPoint = app.buttons.matching(NSPredicate(format: "label == %@", "Curve Control Point 2")).firstMatch
        XCTAssertTrue(resetPoint.waitForExistence(timeout: 3))
        let resetPointIdentifier = resetPoint.identifier
        app.buttons["curve-reset"].click()
        XCTAssertFalse(app.buttons[resetPointIdentifier].exists)
        app.buttons["curve-cancel"].click()
        XCTAssertFalse(app.buttons["history-entry-1"].exists)

        menu.click()
        menu.menus.menuItems["Curves…"].click()
        app.buttons["curve-add-control-point"].click()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", "Curve Control Point 2")).firstMatch.exists)
        XCTAssertFalse(app.buttons["curve-apply"].isEnabled, "An identity curve should not create a history entry")
        app.buttons["curve-cancel"].click()
    }

    private func launchEditor(_ fixture: Fixture) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["IMAGE_EDITOR_UI_TEST_IMAGE_PATH"] = fixture.url.path
        app.launchWithoutRestoredWindows()
        app.activate()
        return app
    }

    private func makeFixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RemainingAdjustments-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for y in 0..<8 {
            for x in 0..<8 {
                bitmap.setColor(NSColor(deviceRed: Double(x) / 7,
                                        green: Double(y) / 7,
                                        blue: Double(x + y) / 14,
                                        alpha: 1), atX: x, y: y)
            }
        }
        let url = directory.appendingPathComponent("Adjustment.png")
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url, options: .atomic)
        return Fixture(directory: directory, url: url)
    }
}
