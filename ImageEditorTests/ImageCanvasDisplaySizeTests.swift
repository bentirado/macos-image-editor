import AppKit
import XCTest
@testable import ImageEditor

/// Tests that canvas geometry follows the editable image's current pixel dimensions.
final class ImageCanvasDisplaySizeTests: XCTestCase {

    /// Verifies a crop from a 2x bitmap keeps the rendered aspect ratio of the cropped image.
    func testDisplayGeometryUsesCroppedPixelAspectRatioForRetinaSource() throws {
        let logicalSize = CGSize(width: 6, height: 4)
        let image = NSImage(size: logicalSize)
        let sourceBitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 12,
            pixelsHigh: 8,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        sourceBitmap.size = logicalSize
        for y in 0..<sourceBitmap.pixelsHigh {
            for x in 0..<sourceBitmap.pixelsWide {
                sourceBitmap.setColor(.clear, atX: x, y: y)
            }
        }
        image.addRepresentation(sourceBitmap)
        let document = ImageDocument(
            image: image,
            sourceURL: URL(fileURLWithPath: "/tmp/retina-crop-aspect-test.png")
        )
        let editableImage = try XCTUnwrap(EditableImage(document: document))
        XCTAssertEqual(document.pixelSize, CGSize(width: 12, height: 8))
        XCTAssertEqual(document.image.size, logicalSize)

        let cropSelection = Selection(
            x: 2,
            y: 1,
            geometry: try XCTUnwrap(SelectionGeometry(width: 3, height: 5))
        )
        XCTAssertTrue(editableImage.crop(to: cropSelection))
        XCTAssertEqual(editableImage.pixelSize, CGSize(width: 3, height: 5))

        let displaySize = try XCTUnwrap(
            ImageCanvas.displayPixelSize(document: document, editableImage: editableImage)
        )
        XCTAssertEqual(displaySize, editableImage.pixelSize)

        let displayGeometry = try XCTUnwrap(ImageDisplayGeometry(
            canvasWidth: 300,
            canvasHeight: 300,
            imageWidth: Double(displaySize.width),
            imageHeight: Double(displaySize.height)
        ))
        let renderedAspectRatio = displayGeometry.width / displayGeometry.height
        let croppedImageAspectRatio = editableImage.nsImage.size.width / editableImage.nsImage.size.height
        XCTAssertEqual(renderedAspectRatio, croppedImageAspectRatio, accuracy: 0.000_001)
        XCTAssertEqual(renderedAspectRatio, 3.0 / 5.0, accuracy: 0.000_001)
    }
}
