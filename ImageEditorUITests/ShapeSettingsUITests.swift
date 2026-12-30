import AppKit
import XCTest

/// Verifies that toolbar changes update a pending shape before it is applied.
@MainActor
final class ShapeSettingsUITests: XCTestCase {
    func testChangingToFilledUpdatesPendingShape() throws {
        let app = XCUIApplication()
        app.launchWithoutRestoredWindows()
        app.activate()
        defer { app.terminate() }

        let canvas = editorCanvasWindow(in: app).descendants(matching: .any)["image-canvas"]
        guard canvas.waitForExistence(timeout: 8) else {
            XCTFail("Editor canvas did not appear")
            return
        }
        app.typeKey("o", modifierFlags: [])
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.43, dy: 0.43))
        let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.57, dy: 0.57))
        start.click(forDuration: 0.1, thenDragTo: end)

        let filled = app.radioButtons["Filled"]
        guard filled.waitForExistence(timeout: 5) else {
            XCTFail("Shape style picker did not appear.\n\(app.debugDescription)")
            return
        }
        filled.click()
        XCTAssertEqual((filled.value as? NSNumber)?.intValue, 1)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: canvas.screenshot().pngRepresentation))
        let center = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
        XCTAssertLessThan(center.redComponent, 0.5, "The committed shape should have a filled center")
    }
}
