import XCTest

/// Finds the document window even when the floating Colors panel is visible.
@MainActor
func editorCanvasWindow(in app: XCUIApplication) -> XCUIElement {
    app.windows.containing(.any, identifier: "image-canvas").firstMatch
}
