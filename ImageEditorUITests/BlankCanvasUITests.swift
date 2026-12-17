import AppKit
import XCTest

/// Exercises untitled canvases through the same window and menu commands used for file-backed images.
@MainActor
final class BlankCanvasUITests: XCTestCase {

    /// The resize dialog starts at the current dimensions and changes the existing canvas.
    func testResizeCanvasValidatesDimensionsAndCanUndo() throws {
        let app = launchEditor()
        defer { app.terminate() }
        let canvas = app.descendants(matching: .any)["image-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))

        func showResizeDialog() {
            app.menuBars.menuBarItems["Image"].click()
            app.menuItems["Resize Canvas…"].click()
        }

        showResizeDialog()
        let width = app.textFields["resize-canvas-width"]
        let height = app.textFields["resize-canvas-height"]
        let resize = activeSheet(in: app).buttons["Resize"]
        XCTAssertTrue(width.waitForExistence(timeout: 5))
        XCTAssertEqual(width.value as? String, "800")
        XCTAssertEqual(height.value as? String, "600")
        replaceText(in: width, with: "0")
        XCTAssertFalse(resize.isEnabled)
        activeSheet(in: app).buttons["Cancel"].click()

        showResizeDialog()
        XCTAssertTrue(width.waitForExistence(timeout: 5))
        replaceText(in: width, with: "900")
        replaceText(in: height, with: "650")
        resize.click()
        canvas.typeKey("a", modifierFlags: .command)
        let expanded = NSPredicate(format: "value == %@", "x=0,y=0,width=900,height=650")
        expectation(for: expanded, evaluatedWith: canvas)
        waitForExpectations(timeout: 5)

        canvas.typeKey("z", modifierFlags: .command)
        canvas.typeKey("a", modifierFlags: .command)
        let original = NSPredicate(format: "value == %@", "x=0,y=0,width=800,height=600")
        expectation(for: original, evaluatedWith: canvas)
        waitForExpectations(timeout: 5)
    }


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
        XCTAssertTrue(nativeSaveDialog(in: app).buttons["OKButton"].waitForExistence(timeout: 5))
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
        let create = activeSheet(in: app).buttons["Create"]
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(width.waitForExistence(timeout: 5))
        XCTAssertEqual(width.value as? String, "800")
        XCTAssertEqual(height.value as? String, "600")
        for invalid in ["0", "1.5", "abc"] {
            replaceText(in: width, with: invalid)
            XCTAssertFalse(create.isEnabled, "Width \(invalid) must not enable Create")
        }
        activeSheet(in: app).buttons["Cancel"].click()
        XCTAssertTrue(previousLayer.exists)

        requestNewCanvas(in: app)
        let discard = activeSheet(in: app).buttons["Discard"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        activeSheet(in: app).buttons["Cancel"].click()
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
        let discard = activeSheet(in: app).buttons["Discard"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5), "A visible unsaved paste must prompt before New replaces it")
        activeSheet(in: app).buttons["Cancel"].click()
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
        activeSheet(in: app).buttons["Save"].click()
        let savePanelCancel = nativeSaveDialog(in: app).buttons["CancelButton"]
        XCTAssertTrue(savePanelCancel.waitForExistence(timeout: 5), app.debugDescription)
        savePanelCancel.click()
        XCTAssertTrue(app.buttons["Select Layer 2"].exists)
        XCTAssertEqual(app.descendants(matching: .any)["image-canvas"].value as? String, "x=399,y=299,width=2,height=2")

        requestNewCanvas(in: app)
        activeSheet(in: app).buttons["Save"].click()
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
        XCTAssertTrue(nativeSaveDialog(in: app).buttons["OKButton"].waitForExistence(timeout: 5), "The replacement must ask for its own destination")
        nativeSaveDialog(in: app).buttons["CancelButton"].click()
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
        activeSheet(in: app).buttons["Save"].click()
        XCTAssertTrue(app.staticTexts["Unable to Save PNG"].waitForExistence(timeout: 5))
        activeSheet(in: app).buttons["OK"].click()
        XCTAssertTrue(app.buttons["Select Layer 2"].exists)
        try assertCenteredPaste(in: app, atX: 399, y: 299)
    }

    func testCancelOversizedPasteKeepsSelectionAndExpandCanBeUndoneSeparately() throws {
        let app = launchEditor()
        defer { app.terminate() }
        requestNewCanvas(in: app)
        app.buttons["100%"].click()
        let canvas = app.descendants(matching: .any)["image-canvas"]
        let center = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.click(forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 15, dy: 7)))
        let previousSelection = try XCTUnwrap(canvas.value as? String)
        XCTAssertNotEqual(previousSelection, "No selection")
        try withClipboardPNG(width: 96, height: 12) {
            app.typeKey("v", modifierFlags: .command)
            let expand = activeSheet(in: app).buttons["Expand Canvas"]
            XCTAssertTrue(expand.waitForExistence(timeout: 5))
            XCTAssertTrue(activeSheet(in: app).buttons["Keep Canvas Size"].exists)
            activeSheet(in: app).buttons["Cancel"].click()
            XCTAssertEqual(canvas.value as? String, previousSelection)
            app.menuBars.menuBarItems["Edit"].click()
            XCTAssertFalse(app.menuItems["Undo"].isEnabled)
            app.typeKey(.escape, modifierFlags: [])

            app.typeKey("v", modifierFlags: .command)
            expand.click()
            XCTAssertEqual(canvas.value as? String, "x=0,y=7,width=96,height=12")
            XCTAssertEqual(app.buttons["Move Pixels"].value as? String, "Selected")
            app.typeKey("z", modifierFlags: .command)
            XCTAssertEqual(canvas.value as? String, "No selection")
            app.typeKey("z", modifierFlags: .command)
            app.typeKey("v", modifierFlags: .command)
            XCTAssertTrue(expand.waitForExistence(timeout: 5), "Undo expansion must restore the 74-pixel canvas")
            activeSheet(in: app).buttons["Cancel"].click()
        }
    }

    func testKeepCanvasAllowsDraggingOversizedPasteAndSavingChosenColumns() throws {
        let directory = try makeSaveDirectory()
        let app = launchEditor()
        defer { app.terminate() }
        requestNewCanvas(in: app)
        app.buttons["100%"].click()
        let canvas = app.descendants(matching: .any)["image-canvas"]
        try withClipboardPNG(width: 96, height: 12) {
            app.typeKey("v", modifierFlags: .command)
            let keep = activeSheet(in: app).buttons["Keep Canvas Size"]
            XCTAssertTrue(keep.waitForExistence(timeout: 5))
            keep.click()
            XCTAssertEqual(canvas.value as? String, "x=-11,y=7,width=96,height=12")
            let center = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            center.click(forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 18, dy: 0)))
            XCTAssertEqual(canvas.value as? String, "x=0,y=7,width=96,height=12")
            app.buttons["Select"].click()
            center.click()
            app.typeKey("s", modifierFlags: .command)
            saveUntitledPNG(in: app, to: directory)
            let saved = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: directory.appendingPathComponent("Untitled.png"))))
            XCTAssertEqual(saved.pixelsWide, 74)
            XCTAssertEqual(saved.pixelsHigh, 26)
            let left = try XCTUnwrap(saved.colorAt(x: 0, y: 7)?.usingColorSpace(.deviceRGB))
            let right = try XCTUnwrap(saved.colorAt(x: 73, y: 7)?.usingColorSpace(.deviceRGB))
            XCTAssertGreaterThan(left.redComponent, 0.9)
            XCTAssertLessThan(left.blueComponent, 0.1)
            XCTAssertGreaterThan(right.blueComponent, 0.9)
            XCTAssertLessThan(right.redComponent, 0.1)
        }
    }

    func testKeepCanvasShowsOversizedRetinaTIFFOnDefaultCanvas() throws {
        let app = launchEditor()
        defer { app.terminate() }
        let canvas = app.descendants(matching: .any)["image-canvas"]
        try withLargeClipboardImage {
            app.typeKey("v", modifierFlags: .command)
            let keep = activeSheet(in: app).buttons["Keep Canvas Size"]
            XCTAssertTrue(keep.waitForExistence(timeout: 5))
            keep.click()
            XCTAssertEqual(canvas.value as? String, "x=-200,y=-150,width=1200,height=900")
            app.activate()
            try assertVisiblePasteColors(on: canvas)
        }
    }

    func testExpandingForRetinaTIFFEnablesUndoAndRestoresDefaultCanvas() throws {
        let app = launchEditor()
        defer { app.terminate() }
        let canvas = app.descendants(matching: .any)["image-canvas"]
        try withLargeClipboardImage {
            app.typeKey("v", modifierFlags: .command)
            let expand = activeSheet(in: app).buttons["Expand Canvas"]
            XCTAssertTrue(expand.waitForExistence(timeout: 5))
            expand.click()
            XCTAssertEqual(canvas.value as? String, "x=0,y=0,width=1200,height=900")
            app.typeKey("z", modifierFlags: .command)
            let removed = NSPredicate(format: "value == %@", "No selection")
            expectation(for: removed, evaluatedWith: canvas)
            waitForExpectations(timeout: 5)
            app.menuBars.menuBarItems["Edit"].click()
            let undo = app.menuItems["Undo"]
            XCTAssertTrue(undo.isEnabled)
            undo.click()
            app.activate()
            let center = try canvasColor(in: canvas.screenshot().image, atFractionX: 0.5)
            XCTAssertGreaterThan(min(center.redComponent, center.greenComponent, center.blueComponent), 0.9)
            app.typeKey("v", modifierFlags: .command)
            XCTAssertTrue(expand.waitForExistence(timeout: 5))
            activeSheet(in: app).buttons["Keep Canvas Size"].click()
            XCTAssertEqual(canvas.value as? String, "x=-200,y=-150,width=1200,height=900")
        }
    }

    /// A layer switch after a large screenshot paste must not disable the document's Undo command.
    func testExpandedRetinaPasteStaysUndoableAfterAddingLayer() throws {
        let app = launchEditor()
        defer { app.terminate() }
        let canvas = app.descendants(matching: .any)["image-canvas"]
        try withLargeClipboardImage {
            app.typeKey("v", modifierFlags: .command)
            let expand = activeSheet(in: app).buttons["Expand Canvas"]
            XCTAssertTrue(expand.waitForExistence(timeout: 5))
            expand.click()
            XCTAssertEqual(canvas.value as? String, "x=0,y=0,width=1200,height=900")
            app.buttons["Add Layer"].click()
            XCTAssertTrue(app.buttons["Select Layer 2"].exists)
            app.menuBars.menuBarItems["Edit"].click()
            let undo = app.menuItems["Undo"]
            XCTAssertTrue(undo.isEnabled, "Add Layer should be undoable after committing the paste")
            undo.click()
            app.activate()
            XCTAssertFalse(app.buttons["Select Layer 2"].exists, "The first Undo should remove the new layer")
            app.typeKey("z", modifierFlags: .command)
            app.typeKey("z", modifierFlags: .command)
            app.typeKey("v", modifierFlags: .command)
            XCTAssertTrue(expand.waitForExistence(timeout: 5), "Undo should restore the original 800 × 600 canvas")
            activeSheet(in: app).buttons["Cancel"].click()
        }
    }


    /// Samples the rendered canvas away from selection handles and the red/blue boundary.
    private func assertVisiblePasteColors(on canvas: XCUIElement) throws {
        let screenshot = canvas.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "Oversized paste preview"
        add(attachment)
        let left = try canvasColor(in: screenshot.image, atFractionX: 0.42)
        let right = try canvasColor(in: screenshot.image, atFractionX: 0.58)
        XCTAssertGreaterThan(left.redComponent, max(left.greenComponent, left.blueComponent) + 0.5, "Left preview sample: \(left)")
        XCTAssertGreaterThan(right.blueComponent, max(right.redComponent, right.greenComponent) + 0.5, "Right preview sample: \(right)")
    }

    private func canvasColor(in image: NSImage, atFractionX fraction: CGFloat) throws -> NSColor {
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let x = Int(CGFloat(bitmap.pixelsWide) * fraction)
        return try XCTUnwrap(bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
    }

    /// The pixel dimensions exceed the default canvas on both axes, while the point size fits.
    private func withLargeClipboardImage(perform: () throws -> Void) throws {
        let channels = 4
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 900, bitsPerSample: 8,
            samplesPerPixel: channels, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB,
            bytesPerRow: 1200 * channels, bitsPerPixel: 8 * channels
        ))
        bitmap.size = NSSize(width: 600, height: 450)
        let bytes = try XCTUnwrap(bitmap.bitmapData)
        for x in 0..<1200 {
            bytes[x * channels] = x < 600 ? 255 : 0
            bytes[x * channels + 1] = 0
            bytes[x * channels + 2] = x < 600 ? 0 : 255
            bytes[x * channels + 3] = 255
        }
        for y in 1..<900 {
            (bytes + y * bitmap.bytesPerRow).update(from: bytes, count: bitmap.bytesPerRow)
        }
        let data = try XCTUnwrap(bitmap.representation(using: .tiff, properties: [:]))
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertEqual(decoded.size, NSSize(width: 600, height: 450))
        try withClipboardData(data, type: .tiff, perform: perform)
    }

    private func makeSaveDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BlankCanvas-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func saveUntitledPNG(in app: XCUIApplication, to directory: URL) {
        let savePanel = nativeSaveDialog(in: app)
        XCTAssertTrue(savePanel.waitForExistence(timeout: 5), app.debugDescription)
        app.typeKey("g", modifierFlags: [.command, .shift])
        let goToFolder = app.sheets.firstMatch
        XCTAssertTrue(goToFolder.waitForExistence(timeout: 5), app.debugDescription)
        app.typeText(directory.path)
        app.typeKey(.return, modifierFlags: [])

        let folderSheetDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: goToFolder
        )
        XCTAssertEqual(XCTWaiter.wait(for: [folderSheetDismissed], timeout: 5), .completed, app.debugDescription)

        let save = savePanel.buttons["OKButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), app.debugDescription)
        save.click()

        let output = directory.appendingPathComponent("Untitled.png")
        let fileWritten = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in FileManager.default.fileExists(atPath: output.path) },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [fileWritten], timeout: 10), .completed,
                       "Save panel closed without creating \(output.path). \(app.debugDescription)")
    }

    private func requestNewCanvas(in app: XCUIApplication) {
        app.typeKey("n", modifierFlags: .command)
        replaceText(in: app.textFields["new-canvas-width"], with: "74")
        replaceText(in: app.textFields["new-canvas-height"], with: "26")
        activeSheet(in: app).buttons["Create"].click()
    }

    private func launchEditor() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        app.activate()
        return app
    }

    /// Returns the active SwiftUI sheet or alert, avoiding duplicate Touch Bar button labels.
    private func activeSheet(in app: XCUIApplication) -> XCUIElement {
        app.sheets.firstMatch
    }

    /// Returns the native save dialog, whose Save button can share a title with Touch Bar controls.
    private func nativeSaveDialog(in app: XCUIApplication) -> XCUIElement {
        app.dialogs["save-panel"]
    }

    private func replaceText(in field: XCUIElement, with text: String) {
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(text)
    }

    /// A two-pixel-square external PNG gives an exact center for each requested canvas size.
    private func assertCenteredPaste(in app: XCUIApplication, atX x: Int, y: Int) throws {
        try withClipboardPNG(width: 2, height: 2) {
            app.typeKey("v", modifierFlags: .command)
            let canvas = app.descendants(matching: .any)["image-canvas"]
            let expected = "x=\(x),y=\(y),width=2,height=2"
            let selection = NSPredicate(format: "value == %@", expected)
            expectation(for: selection, evaluatedWith: canvas)
            waitForExpectations(timeout: 5)
        }
    }

    /// The left eight columns are red and the remaining columns are blue.
    private func withClipboardPNG(width: Int, height: Int, perform: () throws -> Void) throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        for row in 0..<height {
            for column in 0..<width {
                var pixel = column < 8 ? [255, 0, 0, 255] : [0, 0, 255, 255]
                bitmap.setPixel(&pixel, atX: column, y: row)
            }
        }
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try withClipboardData(png, type: .png, perform: perform)
    }

    private func withClipboardData(_ data: Data, type: NSPasteboard.PasteboardType, perform: () throws -> Void) throws {
        let clipboard = NSPasteboard.general
        let originalItems = (clipboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
        clipboard.clearContents()
        XCTAssertTrue(clipboard.setData(data, forType: type))
        let fixtureChangeCount = clipboard.changeCount
        defer {
            if clipboard.changeCount == fixtureChangeCount {
                clipboard.clearContents()
                if !originalItems.isEmpty { clipboard.writeObjects(originalItems) }
            }
        }

        try perform()
    }
}
