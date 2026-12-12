import AppKit
import XCTest

/// Exercises untitled canvases through the same window and menu commands used for file-backed images.
@MainActor
final class BlankCanvasUITests: XCTestCase {

    func testLaunchAcceptsClipboardPixelsOnDefaultCanvasAndFirstSaveAsksForDestination() throws {
        let app = launchEditor()
        defer { app.terminate() }

        XCTAssertTrue(app.staticTexts["Untitled"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Select Background"].exists)
        XCTAssertTrue(app.buttons["Add Layer"].isEnabled)
        XCTAssertTrue(app.buttons["Save As PNG"].isEnabled)
        try assertCenteredPaste(in: app, atX: 399, y: 299)
        XCTAssertEqual(app.buttons["Move Pixels"].value as? String, "Selected")

        app.typeKey("s", modifierFlags: .command)
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.buttons["Select Background"].exists)
    }

    func testNewValidatesDimensionsAndProtectsEditsBeforeReplacingCanvas() throws {
        let app = launchEditor()
        defer { app.terminate() }
        let addLayer = app.buttons["Add Layer"]
        XCTAssertTrue(addLayer.waitForExistence(timeout: 5))
        addLayer.click()
        let previousLayer = app.buttons["Select Layer 2"]
        XCTAssertTrue(previousLayer.exists)

        let width = app.textFields["new-canvas-width"]
        let height = app.textFields["new-canvas-height"]
        let create = app.buttons["Create"]
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(width.waitForExistence(timeout: 5))
        XCTAssertEqual(width.value as? String, "800")
        XCTAssertEqual(height.value as? String, "600")
        for invalid in ["0", "1.5", "abc"] {
            replaceText(in: width, with: invalid)
            XCTAssertFalse(create.isEnabled, "Width \(invalid) must not enable Create")
        }
        app.buttons["Cancel"].click()
        XCTAssertTrue(previousLayer.exists)

        requestNewCanvas(in: app)
        let discard = app.buttons["Discard"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        app.buttons["Cancel"].click()
        XCTAssertTrue(previousLayer.exists)

        requestNewCanvas(in: app)
        discard.click()
        XCTAssertFalse(previousLayer.exists)
        XCTAssertTrue(app.buttons["Select Background"].exists)
        try assertCenteredPaste(in: app, atX: 36, y: 12)
    }

    func testNewPromptsBeforeDiscardingAFloatingPasteOnACleanCanvas() throws {
        let app = launchEditor()
        defer { app.terminate() }
        try assertCenteredPaste(in: app, atX: 399, y: 299)
        let canvas = app.descendants(matching: .any)["image-canvas"]

        requestNewCanvas(in: app)
        let discard = app.buttons["Discard"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5), "A visible unsaved paste must prompt before New replaces it")
        app.buttons["Cancel"].click()
        XCTAssertEqual(canvas.value as? String, "x=399,y=299,width=2,height=2")
        XCTAssertEqual(app.buttons["Move Pixels"].value as? String, "Selected")

        requestNewCanvas(in: app)
        discard.click()
        XCTAssertEqual(canvas.value as? String, "No selection")
        try assertCenteredPaste(in: app, atX: 36, y: 12)
    }

    func testReplacementSavePreservesEditsOnCancelAndWritesOldCanvasBeforeStartingNewDocument() throws {
        let directory = try makeSaveDirectory()

        let app = launchEditor()
        defer { app.terminate() }
        app.buttons["Add Layer"].click()
        try assertCenteredPaste(in: app, atX: 399, y: 299)

        requestNewCanvas(in: app)
        app.buttons["Save"].click()
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.click()
        XCTAssertTrue(app.buttons["Select Layer 2"].exists)
        XCTAssertEqual(app.descendants(matching: .any)["image-canvas"].value as? String, "x=399,y=299,width=2,height=2")

        requestNewCanvas(in: app)
        app.buttons["Save"].click()
        saveUntitledPNG(in: app, to: directory)

        let replacementInstalled = NSPredicate(format: "exists == false")
        expectation(for: replacementInstalled, evaluatedWith: app.buttons["Select Layer 2"])
        waitForExpectations(timeout: 5)
        let output = directory.appendingPathComponent("Untitled.png")
        let saved = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: output)))
        XCTAssertEqual(saved.pixelsWide, 800)
        XCTAssertEqual(saved.pixelsHigh, 600)
        let pixel = try XCTUnwrap(saved.colorAt(x: 399, y: 299)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(pixel.alphaComponent, 0.9)
        XCTAssertGreaterThan(pixel.redComponent, 0.9)
        XCTAssertLessThan(pixel.greenComponent, 0.25)
        XCTAssertLessThan(pixel.blueComponent, 0.25)

        try assertCenteredPaste(in: app, atX: 36, y: 12)
        app.typeKey("s", modifierFlags: .command)
        XCTAssertTrue(app.buttons["OKButton"].waitForExistence(timeout: 5), "The replacement must ask for its own destination")
        cancel.click()
    }

    func testReplacementSaveReportsWriteFailureAndKeepsEditedCanvas() throws {
        let directory = try makeSaveDirectory()
        let app = launchEditor()
        defer { app.terminate() }
        app.typeKey("s", modifierFlags: .command)
        saveUntitledPNG(in: app, to: directory)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Untitled.png").path))
        try FileManager.default.removeItem(at: directory)

        app.buttons["Add Layer"].click()
        requestNewCanvas(in: app)
        app.buttons["Save"].click()
        XCTAssertTrue(app.staticTexts["Unable to Save PNG"].waitForExistence(timeout: 5))
        app.buttons["OK"].click()
        XCTAssertTrue(app.buttons["Select Layer 2"].exists)
        try assertCenteredPaste(in: app, atX: 399, y: 299)
    }

    private func makeSaveDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BlankCanvas-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func saveUntitledPNG(in app: XCUIApplication, to directory: URL) {
        let save = app.buttons["OKButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(directory.path)
        app.typeKey(.return, modifierFlags: [])
        save.click()
    }

    private func requestNewCanvas(in app: XCUIApplication) {
        app.typeKey("n", modifierFlags: .command)
        replaceText(in: app.textFields["new-canvas-width"], with: "74")
        replaceText(in: app.textFields["new-canvas-height"], with: "26")
        app.buttons["Create"].click()
    }

    private func launchEditor() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        app.activate()
        return app
    }

    private func replaceText(in field: XCUIElement, with text: String) {
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(text)
    }

    /// A two-pixel-square external PNG gives an exact center for each requested canvas size.
    private func assertCenteredPaste(in app: XCUIApplication, atX x: Int, y: Int) throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        var red = [255, 0, 0, 255]
        for row in 0..<2 {
            for column in 0..<2 { bitmap.setPixel(&red, atX: column, y: row) }
        }
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let clipboard = NSPasteboard.general
        let originalItems = (clipboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
        clipboard.clearContents()
        XCTAssertTrue(clipboard.setData(png, forType: .png))
        let fixtureChangeCount = clipboard.changeCount
        defer {
            if clipboard.changeCount == fixtureChangeCount {
                clipboard.clearContents()
                if !originalItems.isEmpty { clipboard.writeObjects(originalItems) }
            }
        }

        app.typeKey("v", modifierFlags: .command)
        let canvas = app.descendants(matching: .any)["image-canvas"]
        let expected = "x=\(x),y=\(y),width=2,height=2"
        let selection = NSPredicate(format: "value == %@", expected)
        expectation(for: selection, evaluatedWith: canvas)
        waitForExpectations(timeout: 5)
    }
}
