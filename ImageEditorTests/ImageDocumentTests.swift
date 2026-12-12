import XCTest
import AppKit
@testable import ImageEditor

/// Tests image document metadata and coordinate dimensions.
final class ImageDocumentTests: XCTestCase {

    func testDefaultBlankDocumentIsUntitledWithOneCleanEditableBackground() throws {
        let document = try XCTUnwrap(ImageDocument.blank())
        XCTAssertNil(document.sourceURL)
        XCTAssertEqual(document.pixelSize, CGSize(width: 800, height: 600))

        let editor = try XCTUnwrap(EditableImage(document: document))
        XCTAssertEqual(editor.layers.map(\.name), ["Background"])
        XCTAssertEqual(editor.layers.first?.id, editor.activeLayerID)
        XCTAssertTrue(editor.activeLayerIsVisible)
        XCTAssertTrue(editor.supportsPixelMovement)
        XCTAssertFalse(editor.hasUnsavedChanges)
        XCTAssertFalse(editor.canUndoPixelMove)
        XCTAssertFalse(editor.canRedoPixelMove)

        let selection = Selection(x: 0, y: 0, geometry: try XCTUnwrap(SelectionGeometry(width: 1, height: 1)))
        XCTAssertNotNil(editor.cutPixels(in: selection))
        XCTAssertTrue(editor.hasUnsavedChanges)
        XCTAssertTrue(editor.undoPixelMove())
        XCTAssertFalse(editor.hasUnsavedChanges)
    }

    func testCustomBlankDocumentExportsOpaqueWhitePixelsAtRequestedDimensions() throws {
        let document = try XCTUnwrap(ImageDocument.blank(width: 7, height: 3))
        let editor = try XCTUnwrap(EditableImage(document: document))
        let data = try XCTUnwrap(ImageExporter.pngData(from: editor))
        let png = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertEqual(png.pixelsWide, 7)
        XCTAssertEqual(png.pixelsHigh, 3)
        for y in 0..<png.pixelsHigh {
            for x in 0..<png.pixelsWide {
                let pixel = try XCTUnwrap(png.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                XCTAssertEqual(pixel.redComponent, 1, accuracy: 0.001)
                XCTAssertEqual(pixel.greenComponent, 1, accuracy: 0.001)
                XCTAssertEqual(pixel.blueComponent, 1, accuracy: 0.001)
                XCTAssertEqual(pixel.alphaComponent, 1, accuracy: 0.001)
            }
        }
    }

    func testBlankDocumentAcceptsOnePixelAndRejectsNonPositiveOrExcessiveDimensions() {
        XCTAssertEqual(ImageDocument.blank(width: 1, height: 1)?.pixelSize, CGSize(width: 1, height: 1))
        for (width, height) in [(0, 1), (1, 0), (-1, 1), (1, -1), (65_536, 65_536), (Int.max, 2)] {
            XCTAssertNil(ImageDocument.blank(width: width, height: height), "Unexpected canvas for \(width) × \(height)")
        }
    }
    
    func testImageDocumentStoresImage() {
        let image = NSImage(
            size: NSSize(width: 640, height: 480)
        )
        
        let url = URL(fileURLWithPath: "/tmp/test-image.png")
        
        let document = ImageDocument(
            image: image,
            sourceURL: url
        )
        
        XCTAssertEqual(document.image.size.width, 640)
        XCTAssertEqual(document.image.size.height, 480)
    }
    
    func testImageDocumentStoresSourceURL() {
        let image = NSImage(
            size: NSSize(width: 640, height: 480)
        )
        
        let url = URL(fileURLWithPath: "/tmp/test-image.png")
        
        let document = ImageDocument(
            image: image,
            sourceURL: url
        )
        
        XCTAssertEqual(document.sourceURL, url)
    }

    /// Verifies that pixel dimensions come from the largest bitmap
    /// representation instead of the image's logical point size.
    func testPixelSizeUsesLargestBitmapRepresentation() {
        let image = NSImage(size: NSSize(width: 300, height: 200))
        func makeBitmap(width: Int, height: Int) -> NSBitmapImageRep? {
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        }

        guard let standardBitmap = makeBitmap(width: 300, height: 200),
              let highResolutionBitmap = makeBitmap(width: 600, height: 400) else {
            XCTFail("Expected to create bitmap representations")
            return
        }
        standardBitmap.size = NSSize(width: 300, height: 200)
        highResolutionBitmap.size = NSSize(width: 300, height: 200)
        image.addRepresentation(standardBitmap)
        image.addRepresentation(highResolutionBitmap)

        let document = ImageDocument(
            image: image,
            sourceURL: URL(fileURLWithPath: "/tmp/retina-image.png")
        )

        XCTAssertEqual(document.pixelSize, CGSize(width: 600, height: 400))
    }

    /// Verifies that images without bitmap representations use their image size.
    func testPixelSizeFallsBackToImageSizeWithoutBitmapRepresentation() {
        let image = NSImage(size: NSSize(width: 320, height: 240))
        let document = ImageDocument(
            image: image,
            sourceURL: URL(fileURLWithPath: "/tmp/vector-image.pdf")
        )

        XCTAssertEqual(document.pixelSize, CGSize(width: 320, height: 240))
    }
}
