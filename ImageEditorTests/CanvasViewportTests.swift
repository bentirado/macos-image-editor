import CoreGraphics
import XCTest
@testable import ImageEditor

/// Tests zoom, fit, pan, and coordinate preservation for the canvas viewport.
final class CanvasViewportTests: XCTestCase {

    /// Verifies zoom uses bounded multiplicative steps and exposes a 100% reset.
    func testZoomStepsStayWithinSupportedRange() {
        var viewport = makeViewport()
        XCTAssertEqual(viewport.zoomScale, 0.5, accuracy: 0.0001)

        viewport.zoomIn(around: CGPoint(x: 200, y: 150))
        XCTAssertEqual(viewport.zoomScale, 0.625, accuracy: 0.0001)

        viewport.set100Percent(around: CGPoint(x: 200, y: 150))
        XCTAssertEqual(viewport.zoomScale, 1, accuracy: 0.0001)

        for _ in 0..<40 {
            viewport.zoomIn(around: CGPoint(x: 200, y: 150))
        }
        XCTAssertEqual(viewport.zoomScale, CanvasViewport.maximumZoomScale, accuracy: 0.0001)

        for _ in 0..<80 {
            viewport.zoomOut(around: CGPoint(x: 200, y: 150))
        }
        XCTAssertEqual(viewport.zoomScale, CanvasViewport.minimumZoomScale, accuracy: 0.0001)
    }

    /// Verifies Fit to Window restores fit scale and clears prior pan offset.
    func testFitToWindowRestoresFittedScaleAndCentersImage() {
        var viewport = makeViewport()
        viewport.set100Percent(around: CGPoint(x: 200, y: 150))
        viewport.pan(by: CGPoint(x: 75, y: -40))

        viewport.fitToWindow()

        XCTAssertEqual(viewport.zoomScale, 0.5, accuracy: 0.0001)
        XCTAssertEqual(viewport.panOffset, .zero)
        XCTAssertEqual(viewport.geometry.x, 0, accuracy: 0.0001)
        XCTAssertEqual(viewport.geometry.y, 0, accuracy: 0.0001)
    }

    /// Verifies zooming around the pointer keeps the same image coordinate under it.
    func testZoomPreservesImagePointUnderPointer() throws {
        var viewport = makeViewport()
        let pointer = CGPoint(x: 137, y: 91)
        let imagePointBeforeZoom = try XCTUnwrap(viewport.geometry.imagePoint(fromCanvasPoint: pointer))

        viewport.zoomIn(around: pointer)

        let canvasPointAfterZoom = viewport.geometry.canvasPoint(fromImagePoint: imagePointBeforeZoom)
        XCTAssertEqual(canvasPointAfterZoom.x, pointer.x, accuracy: 0.0001)
        XCTAssertEqual(canvasPointAfterZoom.y, pointer.y, accuracy: 0.0001)
    }

    /// Verifies continuous gesture zoom accepts scale factors and keeps the pointer anchor fixed.
    func testMagnificationZoomPreservesImagePointUnderPointer() throws {
        var viewport = makeViewport()
        viewport.set100Percent(around: CGPoint(x: 200, y: 150))
        let pointer = CGPoint(x: 137, y: 91)
        let imagePointBeforeZoom = try XCTUnwrap(viewport.geometry.imagePoint(fromCanvasPoint: pointer))

        viewport.zoom(byFactor: 1.5, around: pointer)

        XCTAssertEqual(viewport.zoomScale, 1.5, accuracy: 0.0001)
        let canvasPointAfterZoom = viewport.geometry.canvasPoint(fromImagePoint: imagePointBeforeZoom)
        XCTAssertEqual(canvasPointAfterZoom.x, pointer.x, accuracy: 0.0001)
        XCTAssertEqual(canvasPointAfterZoom.y, pointer.y, accuracy: 0.0001)
    }

    /// Verifies gesture zoom clamps invalid factors and respects supported zoom bounds.
    func testMagnificationZoomClampsScaleAndIgnoresInvalidFactors() {
        var viewport = makeViewport()
        viewport.set100Percent(around: viewport.canvasCenter)

        viewport.zoom(byFactor: 0, around: viewport.canvasCenter)
        XCTAssertEqual(viewport.zoomScale, 1, accuracy: 0.0001)

        viewport.zoom(byFactor: 100, around: viewport.canvasCenter)
        XCTAssertEqual(viewport.zoomScale, CanvasViewport.maximumZoomScale, accuracy: 0.0001)
    }

    /// Verifies image and canvas coordinates round-trip at non-fit zoom with a pan offset.
    func testCoordinateMappingRoundTripsAtZoomAndPan() throws {
        var viewport = makeViewport()
        viewport.set100Percent(around: CGPoint(x: 200, y: 150))
        viewport.pan(by: CGPoint(x: -80, y: 45))
        let imagePoint = CGPoint(x: 320, y: 210)

        let canvasPoint = viewport.geometry.canvasPoint(fromImagePoint: imagePoint)
        let convertedImagePoint = try XCTUnwrap(viewport.geometry.imagePoint(fromCanvasPoint: canvasPoint))

        XCTAssertEqual(convertedImagePoint.x, imagePoint.x, accuracy: 0.0001)
        XCTAssertEqual(convertedImagePoint.y, imagePoint.y, accuracy: 0.0001)
    }

    /// Trackpad X delta pans right while AppKit's vertical scroll direction is inverted.
    func testPanDeltaPreservesHorizontalTrackpadDirectionAndInvertsVertical() {
        let delta = CanvasViewport.panDelta(forScrollingDeltaX: 18, scrollingDeltaY: 27)

        XCTAssertEqual(delta.x, 18, accuracy: 0.0001)
        XCTAssertEqual(delta.y, -27, accuracy: 0.0001)
    }

    private func makeViewport() -> CanvasViewport {
        CanvasViewport(
            canvasWidth: 400,
            canvasHeight: 300,
            imageWidth: 800,
            imageHeight: 600
        )
    }
}
