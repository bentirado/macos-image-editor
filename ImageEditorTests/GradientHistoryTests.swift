import AppKit
import XCTest
@testable import ImageEditor

/// Verifies gradient edits affect only the active layer and enter pixel history once.
final class GradientHistoryTests: XCTestCase {
    private func makeEditable(width: Int = 4, height: Int = 1) throws -> EditableImage {
        let document = try XCTUnwrap(ImageDocument.blank(width: width, height: height))
        return try XCTUnwrap(EditableImage(document: document))
    }

    private func previewBitmap(_ image: NSImage, file: StaticString = #filePath, line: UInt = #line) throws -> NSBitmapImageRep {
        try XCTUnwrap(image.representations.compactMap { $0 as? NSBitmapImageRep }.first, file: file, line: line)
    }

    func testColorGradientPreviewUsesActiveLayerInStackOrderWithoutMutatingDocument() throws {
        let editable = try makeEditable(width: 4, height: 1)
        let base = try XCTUnwrap(editable.layers.first)
        let baseColor = NSColor(deviceRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)
        base.bitmap.setColor(baseColor, atX: 0, y: 0)
        let top = editable.addLayer(name: "Top")
        let topColor = NSColor(deviceRed: 0.1, green: 0.8, blue: 0.2, alpha: 1)
        top.bitmap.setColor(topColor, atX: 0, y: 0)
        XCTAssertTrue(editable.setActiveLayer(id: base.id))
        let baseBefore = try XCTUnwrap(base.bitmap.colorAt(x: 3, y: 0))
        let topBefore = try XCTUnwrap(top.bitmap.colorAt(x: 0, y: 0))

        let preview = try XCTUnwrap(editable.gradientPreviewImage(
            from: CGPoint(x: 0, y: 0), to: CGPoint(x: 3, y: 0), kind: .linear, mode: .color,
            primary: PaintColor(red: 1, green: 0, blue: 0), secondary: PaintColor(red: 0, green: 0, blue: 1),
            selection: nil, reversed: false
        ))
        let bitmap = try previewBitmap(preview)

        XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: 0, y: 0)).greenComponent, 0.7,
                             "Opaque upper-layer pixels should remain above the active-layer preview")
        XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: 3, y: 0)).blueComponent, 0.9)
        XCTAssertEqual(try XCTUnwrap(base.bitmap.colorAt(x: 3, y: 0)).redComponent,
                       baseBefore.redComponent, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(top.bitmap.colorAt(x: 0, y: 0)).greenComponent,
                       topBefore.greenComponent, accuracy: 0.001)
    }

    func testTransparencyGradientPreviewRevealsLowerLayerWithoutMutatingPixels() throws {
        let editable = try makeEditable(width: 4, height: 1)
        let base = try XCTUnwrap(editable.layers.first)
        let red = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
        let blue = NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1)
        for x in 0..<4 { base.bitmap.setColor(red, atX: x, y: 0) }
        let overlay = editable.addLayer(name: "Blue")
        for x in 0..<4 { overlay.bitmap.setColor(blue, atX: x, y: 0) }
        let overlayBefore = try XCTUnwrap(overlay.bitmap.colorAt(x: 3, y: 0))

        let preview = try XCTUnwrap(editable.gradientPreviewImage(
            from: CGPoint(x: 0, y: 0), to: CGPoint(x: 3, y: 0), kind: .linear, mode: .transparency,
            primary: PaintColor(red: 1, green: 1, blue: 1, alpha: 1),
            secondary: PaintColor(red: 1, green: 1, blue: 1, alpha: 0.2),
            selection: nil, reversed: false
        ))
        let bitmap = try previewBitmap(preview)
        let start = try XCTUnwrap(bitmap.colorAt(x: 0, y: 0))
        let end = try XCTUnwrap(bitmap.colorAt(x: 3, y: 0))

        XCTAssertLessThan(start.redComponent, end.redComponent,
                          "The lower red layer should show through more at the transparent end")
        XCTAssertGreaterThan(start.blueComponent, end.blueComponent)
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 3, y: 0)).blueComponent,
                       overlayBefore.blueComponent, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 3, y: 0)).alphaComponent,
                       overlayBefore.alphaComponent, accuracy: 0.001)
    }

    func testColorGradientUndoRedoRestoresOnlyActiveLayer() throws {
        let document = try XCTUnwrap(ImageDocument.blank(width: 4, height: 2))
        let editable = try XCTUnwrap(EditableImage(document: document))
        let base = try XCTUnwrap(editable.layers.first)
        base.bitmap.setColor(NSColor(deviceRed: 0.1, green: 0.7, blue: 0.2, alpha: 1), atX: 1, y: 0)
        let baseBefore = try XCTUnwrap(base.bitmap.colorAt(x: 1, y: 0))
        let overlay = editable.addLayer(name: "Gradient")
        let originalOverlay = try XCTUnwrap(overlay.bitmap.colorAt(x: 0, y: 0))

        XCTAssertTrue(editable.applyGradient(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 3, y: 0),
                                             kind: .linear, mode: .color,
                                             primary: PaintColor(red: 1, green: 0, blue: 0),
                                             secondary: PaintColor(red: 0, green: 0, blue: 1),
                                             selection: nil, reversed: false))
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 0, y: 0)).redComponent, 1, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 3, y: 0)).blueComponent, 1, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(base.bitmap.colorAt(x: 1, y: 0)).greenComponent,
                       baseBefore.greenComponent, accuracy: 0.001)

        XCTAssertTrue(editable.undoPixelMove())
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 0, y: 0)).alphaComponent,
                       originalOverlay.alphaComponent, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 0, y: 0)).redComponent,
                       originalOverlay.redComponent, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(base.bitmap.colorAt(x: 1, y: 0)).greenComponent,
                       baseBefore.greenComponent, accuracy: 0.001)

        XCTAssertTrue(editable.redoPixelMove())
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 0, y: 0)).redComponent, 1, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 3, y: 0)).blueComponent, 1, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(base.bitmap.colorAt(x: 1, y: 0)).greenComponent,
                       baseBefore.greenComponent, accuracy: 0.001)
    }
}
