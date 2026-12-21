import AppKit
import XCTest
@testable import ImageEditor

private let red = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
private let green = NSColor(deviceRed: 0, green: 1, blue: 0, alpha: 1)
private let blue = NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1)
private let clear = NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 0)

/// Exercises Move tool resize gestures, their visible pixels, and the associated edit history.
@MainActor
final class PixelResizeTests: XCTestCase {

    func testSmallSelectionAndPasteCanBeMovedByCenterAndResizedByCornerAtActualSize() throws {
        for isPaste in [false, true] {
            let canvas = try CanvasFixture(zoomedIn: false)
            if isPaste {
                let clipboard = try CanvasFixture.bitmap(width: 4, height: 4)
                canvas.image.setFloatingPixelPaste(try XCTUnwrap(canvas.image.beginPixelPaste(clipboard)))
                canvas.view.applySelectionRestoreIfNeeded()
            } else {
                try canvas.drag(from: CGPoint(x: 6, y: 4), to: CGPoint(x: 10, y: 8))
            }
            canvas.view.tool = .movePixels
            try canvas.drag(from: CGPoint(x: 8, y: 6), to: CGPoint(x: 6, y: 5))
            XCTAssertEqual(canvas.outline, "x=4,y=3,width=4,height=4", "isPaste = \(isPaste)")
            try canvas.drag(from: CGPoint(x: 8, y: 7), to: CGPoint(x: 10, y: 8))
            XCTAssertEqual(canvas.outline, "x=4,y=3,width=6,height=5", "isPaste = \(isPaste)")
        }
    }

    func testMovedPixelsRestoredToOriginalSizeBlendOverDestinationInPreviewAndExport() throws {
        let canvas = try CanvasFixture()
        let background = canvas.image.bitmap
        let layer = canvas.image.addLayer(name: "Cutout")
        let translucent = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 0.5)
        for y in 2..<6 {
            for x in 8..<12 {
                background.setColor(blue, atX: x, y: y)
                layer.bitmap.setColor(green, atX: x, y: y)
            }
            for x in 4..<6 {
                layer.bitmap.setColor(translucent, atX: x, y: y)
            }
        }
        try canvas.drag(from: CGPoint(x: 2, y: 2), to: CGPoint(x: 6, y: 6))
        canvas.view.tool = .movePixels
        try canvas.drag(from: CGPoint(x: 4, y: 4), to: CGPoint(x: 10, y: 4))
        try canvas.drag(from: CGPoint(x: 12, y: 6), to: CGPoint(x: 14, y: 8))
        XCTAssertEqual(canvas.outline, "x=8,y=2,width=6,height=6")
        try canvas.drag(from: CGPoint(x: 14, y: 8), to: CGPoint(x: 12, y: 6))
        XCTAssertEqual(canvas.outline, "x=8,y=2,width=4,height=4")

        let preview = try canvas.snapshot()
        let exported = try canvas.export()
        XCTAssertTrue(canvas.image.commitFloatingPixelMove())
        let committed = try canvas.snapshot()
        assertColor(green, atX: 9, y: 4, in: layer.bitmap)
        XCTAssertEqual(samples(exported), samples(try canvas.export()))
        let visibleBackground = try canvas.displayColor(in: committed, at: CGPoint(x: 9, y: 4))
        XCTAssertGreaterThan(visibleBackground.greenComponent, 0.9)
        let floatingBackground = try canvas.displayColor(in: preview, at: CGPoint(x: 9, y: 4))
        XCTAssertEqual(floatingBackground.greenComponent, visibleBackground.greenComponent, accuracy: 0.05)
        let blended = try canvas.displayColor(in: committed, at: CGPoint(x: 10, y: 4))
        let floatingBlend = try canvas.displayColor(in: preview, at: CGPoint(x: 10, y: 4))
        XCTAssertGreaterThan(blended.redComponent, 0.2)
        XCTAssertGreaterThan(blended.greenComponent, 0.2)
        // Window rendering and the bitmap may use different color profiles.
        XCTAssertGreaterThan(floatingBlend.redComponent, 0.2)
        XCTAssertGreaterThan(floatingBlend.greenComponent, 0.2)
    }

    func testSettledOnePixelResizeShowsOneSampleAtHighZoom() throws {
        let canvas = try CanvasFixture()
        for y in 2..<6 {
            for x in 2..<6 {
                canvas.image.bitmap.setColor(x < 4 ? red : blue, atX: x, y: y)
            }
        }
        try canvas.drag(from: CGPoint(x: 2, y: 2), to: CGPoint(x: 6, y: 6))
        canvas.view.tool = .movePixels
        try canvas.drag(from: CGPoint(x: 6, y: 6), to: CGPoint(x: 3, y: 3))
        XCTAssertEqual(canvas.outline, "x=2,y=2,width=1,height=1")
        let preview = try canvas.snapshot()
        let exported = try canvas.export()
        XCTAssertTrue(canvas.image.commitFloatingPixelMove())
        XCTAssertEqual(samples(exported), samples(try canvas.export()))
        let committed = try canvas.snapshot()
        let pixel = try canvas.displayColor(in: committed, at: CGPoint(x: 2.5, y: 2.5))
        XCTAssertGreaterThan(pixel.redComponent, 0.2)
        XCTAssertGreaterThan(pixel.blueComponent, 0.2)
        // Sample on either side of the pixel center, clear of the selection outline and handles.
        for x in [2.3, 2.7] {
            let displayed = try canvas.displayColor(in: preview, at: CGPoint(x: x, y: 2.5))
            XCTAssertEqual(displayed.redComponent, pixel.redComponent, accuracy: 0.08)
            XCTAssertEqual(displayed.blueComponent, pixel.blueComponent, accuracy: 0.08)
        }
    }

    func testResizingFromAnImageEdgeClampsToOnePixelAndKeepsOppositeCornerFixed() throws {
        let canvas = try CanvasFixture()
        try canvas.drag(from: .zero, to: CGPoint(x: 4, y: 3))
        canvas.view.tool = .movePixels

        // The outer half of the top-left handle lies in the letterboxed margin.
        try canvas.drag(from: CGPoint(x: -0.125, y: -0.125), to: CGPoint(x: 8, y: 7))
        XCTAssertEqual(canvas.outline, "x=3,y=2,width=1,height=1")
        try canvas.drag(from: CGPoint(x: 3, y: 2), to: CGPoint(x: -4, y: -4))
        XCTAssertEqual(canvas.outline, "x=0,y=0,width=4,height=3")
        XCTAssertFalse(canvas.image.hasUnsavedChanges)
        XCTAssertTrue(canvas.image.commitFloatingPixelMove())
        XCTAssertFalse(canvas.image.canUndoPixelMove)
    }

    func testShiftResizesAnAlreadyMovedSelectionFromItsCurrentCorner() throws {
        let canvas = try CanvasFixture()
        try canvas.drag(from: CGPoint(x: 4, y: 4), to: CGPoint(x: 8, y: 6))
        canvas.view.tool = .movePixels
        try canvas.drag(from: CGPoint(x: 6, y: 5), to: CGPoint(x: 7, y: 6))
        XCTAssertEqual(canvas.outline, "x=5,y=5,width=4,height=2")

        try canvas.drag(from: CGPoint(x: 9, y: 5), to: CGPoint(x: 13, y: 1), flags: .shift)
        XCTAssertEqual(canvas.outline, "x=5,y=3,width=8,height=4")
        try canvas.drag(from: CGPoint(x: 8, y: 5), to: CGPoint(x: 20, y: 20))
        XCTAssertEqual(canvas.outline, "x=17,y=18,width=8,height=4")
    }

    func testShrinkWithoutTranslationClearsTheSourceRemainderAndRestoresItOnUndo() throws {
        let canvas = try CanvasFixture()
        for y in 2..<6 {
            for x in 2..<6 {
                canvas.image.bitmap.setColor(red, atX: x, y: y)
            }
        }
        let original = samples(canvas.image.bitmap)
        try canvas.drag(from: CGPoint(x: 2, y: 2), to: CGPoint(x: 6, y: 6))
        canvas.view.tool = .movePixels
        try canvas.drag(from: CGPoint(x: 6, y: 6), to: CGPoint(x: 4, y: 4))
        XCTAssertTrue(canvas.image.commitFloatingPixelMove())
        assertColor(red, atX: 2, y: 2, in: canvas.image.bitmap)
        assertColor(clear, atX: 5, y: 5, in: canvas.image.bitmap)
        XCTAssertTrue(canvas.image.hasUnsavedChanges)
        XCTAssertTrue(canvas.image.undoPixelMove())
        XCTAssertEqual(samples(canvas.image.bitmap), original)
        XCTAssertTrue(canvas.image.redoPixelMove())
        canvas.view.applySelectionRestoreIfNeeded()
        XCTAssertEqual(canvas.outline, "x=2,y=2,width=2,height=2")
        assertColor(clear, atX: 5, y: 5, in: canvas.image.bitmap)
    }

    func testRepeatedResizesKeepOriginalPixelsAndCommitOneUndoableOverlappingMove() throws {
        let canvas = try CanvasFixture()
        let bitmap = canvas.image.bitmap
        for y in 2..<4 {
            for x in 2..<6 {
                bitmap.setColor(x < 4 ? red : blue, atX: x, y: y)
            }
        }
        bitmap.setColor(green, atX: 10, y: 6)
        let original = samples(bitmap)
        assertColor(red, atX: 2, y: 2, in: bitmap)
        try canvas.drag(from: CGPoint(x: 2, y: 2), to: CGPoint(x: 6, y: 4))
        canvas.view.tool = .movePixels
        try canvas.drag(from: CGPoint(x: 6, y: 4), to: CGPoint(x: 3, y: 3))
        XCTAssertEqual(canvas.outline, "x=2,y=2,width=1,height=1")
        try canvas.drag(from: CGPoint(x: 3, y: 3), to: CGPoint(x: 10, y: 6))
        XCTAssertEqual(canvas.outline, "x=2,y=2,width=8,height=4")
        XCTAssertTrue(canvas.image.hasUnsavedChanges)
        let resized = try canvas.export()
        assertColor(red, atX: 2, y: 2, in: resized)
        assertColor(blue, atX: 9, y: 5, in: resized)

        canvas.image.markSaved()
        try canvas.drag(from: CGPoint(x: 10, y: 6), to: CGPoint(x: 8, y: 5))
        XCTAssertTrue(canvas.image.hasUnsavedChanges)
        try canvas.drag(from: CGPoint(x: 8, y: 5), to: CGPoint(x: 10, y: 6))
        XCTAssertFalse(canvas.image.hasUnsavedChanges)
        try canvas.drag(from: CGPoint(x: 5, y: 4), to: CGPoint(x: 6, y: 5))
        XCTAssertEqual(canvas.outline, "x=3,y=3,width=8,height=4")
        let preview = try canvas.export()
        assertColor(clear, atX: 2, y: 2, in: preview)
        assertColor(red, atX: 3, y: 3, in: preview)
        assertColor(blue, atX: 10, y: 6, in: preview)
        XCTAssertEqual(samples(bitmap), original)

        XCTAssertTrue(canvas.image.commitFloatingPixelMove())
        XCTAssertEqual(samples(try canvas.export()), samples(preview))
        XCTAssertTrue(canvas.image.undoPixelMove())
        canvas.view.applySelectionRestoreIfNeeded()
        XCTAssertEqual(canvas.outline, "x=2,y=2,width=4,height=2")
        XCTAssertEqual(samples(canvas.image.bitmap), original)
        XCTAssertFalse(canvas.image.canUndoPixelMove)
        XCTAssertTrue(canvas.image.redoPixelMove())
        canvas.view.applySelectionRestoreIfNeeded()
        XCTAssertEqual(canvas.outline, "x=3,y=3,width=8,height=4")
        XCTAssertEqual(samples(try canvas.export()), samples(preview))
    }

    func testResizedFloatingPasteCompositesOnceOnItsLayerForPreviewExportAndHistory() throws {
        let canvas = try CanvasFixture()
        let base = try XCTUnwrap(canvas.image.layers.first)
        for y in 0..<12 {
            for x in 0..<16 {
                base.bitmap.setColor(blue, atX: x, y: y)
            }
        }
        let upper = canvas.image.addLayer(name: "Upper")
        upper.bitmap.setColor(green, atX: 10, y: 7)
        XCTAssertTrue(canvas.image.setActiveLayer(id: base.id))
        let before = samples(base.bitmap)
        assertColor(blue, atX: 6, y: 6, in: base.bitmap)
        let clipboard = try CanvasFixture.bitmap(width: 4, height: 2)
        for y in 0..<2 {
            for x in 2..<4 {
                clipboard.setColor(NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 0.5), atX: x, y: y)
            }
        }
        let paste = try XCTUnwrap(canvas.image.beginPixelPaste(clipboard))
        canvas.image.setFloatingPixelPaste(paste)
        canvas.view.applySelectionRestoreIfNeeded()
        canvas.view.tool = .movePixels
        try canvas.drag(from: CGPoint(x: 10, y: 7), to: CGPoint(x: 14, y: 9))
        XCTAssertEqual(canvas.outline, "x=6,y=5,width=8,height=4")

        let resizedPaste = try XCTUnwrap(canvas.image.floatingPixelPaste)
        let preview = try XCTUnwrap(canvas.image.compositedBitmap(forPixelPastePreview: resizedPaste))
        let exported = try canvas.export()
        for bitmap in [preview, exported] {
            assertColor(blue, atX: 6, y: 6, in: bitmap)
            assertColor(green, atX: 10, y: 7, in: bitmap)
            let blended = try XCTUnwrap(bitmap.colorAt(x: 13, y: 8)?.usingColorSpace(.deviceRGB))
            XCTAssertGreaterThan(blended.redComponent, 0.3)
            XCTAssertGreaterThan(blended.blueComponent, 0.3)
            XCTAssertEqual(blended.alphaComponent, 1, accuracy: 0.01)
        }
        XCTAssertEqual(samples(base.bitmap), before)
        XCTAssertTrue(canvas.image.commitFloatingPixelPaste())
        XCTAssertEqual(samples(try canvas.export()), samples(exported))
        XCTAssertTrue(canvas.image.undoPixelMove())
        XCTAssertEqual(samples(base.bitmap), before)
        XCTAssertTrue(canvas.image.redoPixelMove())
        canvas.view.applySelectionRestoreIfNeeded()
        XCTAssertEqual(canvas.outline, "x=6,y=5,width=8,height=4")
        XCTAssertEqual(samples(try canvas.export()), samples(exported))
    }

    private func samples(_ bitmap: NSBitmapImageRep) -> Data {
        var result = Data()
        var pixel = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                bitmap.getPixel(&pixel, atX: x, y: y)
                result.append(contentsOf: pixel.map(UInt8.init))
            }
        }
        return result
    }

    private func assertColor(
        _ expected: NSColor, atX x: Int, y: Int, in bitmap: NSBitmapImageRep,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        // Compare the stored primaries before AppKit maps PNG colors to the display profile.
        guard let color = bitmap.colorAt(x: x, y: y), color.colorSpace.colorSpaceModel == .rgb else {
            return XCTFail("Expected an RGB pixel at (\(x), \(y))", file: file, line: line)
        }
        XCTAssertEqual(color.alphaComponent, expected.alphaComponent, accuracy: 0.025, file: file, line: line)
        if expected.alphaComponent > 0 {
            XCTAssertEqual(color.redComponent, expected.redComponent, accuracy: 0.025, file: file, line: line)
            XCTAssertEqual(color.greenComponent, expected.greenComponent, accuracy: 0.025, file: file, line: line)
            XCTAssertEqual(color.blueComponent, expected.blueComponent, accuracy: 0.025, file: file, line: line)
        }
    }
}

/// Hosts a zoomed canvas in an offscreen window and delivers AppKit events in image coordinates.
@MainActor
private final class CanvasFixture {
    let image: EditableImage
    let view: ImageCanvasView
    let window: NSWindow
    let viewport: CanvasViewport

    var outline: String? { view.accessibilityValue() as? String }

    init(zoomedIn: Bool = true) throws {
        let width = 16
        let height = 12
        let source = try Self.bitmap(width: width, height: height)
        let nsImage = NSImage(size: NSSize(width: width, height: height))
        nsImage.addRepresentation(source)
        image = try XCTUnwrap(EditableImage(document: ImageDocument(
            image: nsImage,
            sourceURL: URL(fileURLWithPath: "/tmp/pixel-resize-test.png")
        )))
        let frame = NSRect(x: 0, y: 0, width: 320, height: 240)
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        view = ImageCanvasView(frame: frame)
        window.contentView = view
        viewport = CanvasViewport(
            canvasWidth: frame.width, canvasHeight: frame.height,
            imageWidth: Double(width), imageHeight: Double(height)
        )
        view.image = nsImage
        view.editableImage = image
        view.imagePixelSize = image.pixelSize
        view.viewport = viewport
        while zoomedIn && viewport.zoomScale < CanvasViewport.maximumZoomScale {
            viewport.zoomIn(around: viewport.canvasCenter)
        }
    }

    static func bitmap(width: Int, height: Int) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        for y in 0..<height {
            for x in 0..<width {
                bitmap.setColor(clear, atX: x, y: y)
            }
        }
        return bitmap
    }

    func export() throws -> NSBitmapImageRep {
        let data = try XCTUnwrap(ImageExporter.pngData(from: image))
        return try XCTUnwrap(NSBitmapImageRep(data: data))
    }

    func snapshot() throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    /// Converts bottom-left canvas points to top-left bitmap samples at the window's backing scale.
    func displayColor(in snapshot: NSBitmapImageRep, at point: CGPoint) throws -> NSColor {
        let location = viewport.geometry.canvasPoint(fromImagePoint: point)
        let x = Int(location.x * CGFloat(snapshot.pixelsWide) / view.bounds.width)
        let y = Int((view.bounds.height - location.y) * CGFloat(snapshot.pixelsHigh) / view.bounds.height)
        return try XCTUnwrap(snapshot.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
    }

    func drag(from start: CGPoint, to end: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
        func event(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            let location = viewport.geometry.canvasPoint(fromImagePoint: point)
            return try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: view.convert(location, to: nil), modifierFlags: flags,
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }
        view.mouseDown(with: try event(.leftMouseDown, at: start))
        view.mouseDragged(with: try event(.leftMouseDragged, at: end))
        view.mouseUp(with: try event(.leftMouseUp, at: end))
    }
}
