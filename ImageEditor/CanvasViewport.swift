import Foundation
import Observation
import CoreGraphics

/// Manages image zoom and pan while preserving image-space coordinate mapping.
@Observable
final class CanvasViewport {
    static let minimumZoomScale = 0.1
    static let maximumZoomScale = 16.0
    static let zoomStep = 1.25

    private(set) var canvasWidth: Double
    private(set) var canvasHeight: Double
    private(set) var imageWidth: Double
    private(set) var imageHeight: Double
    private(set) var zoomScale: Double
    private(set) var panOffset: CGPoint
    private(set) var geometry: ImageDisplayGeometry

    private var fitsWindow = true

    init(
        canvasWidth: Double,
        canvasHeight: Double,
        imageWidth: Double,
        imageHeight: Double
    ) {
        guard Self.validDimension(canvasWidth),
              Self.validDimension(canvasHeight),
              Self.validDimension(imageWidth),
              Self.validDimension(imageHeight) else {
            preconditionFailure("Canvas viewport dimensions must be finite and positive")
        }

        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        let fitScale = Self.fitScale(
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight,
            imageWidth: imageWidth,
            imageHeight: imageHeight
        )
        self.zoomScale = fitScale
        self.panOffset = .zero
        guard let initialGeometry = ImageDisplayGeometry(
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            zoomScale: fitScale,
            panOffset: .zero
        ) else {
            preconditionFailure("Valid viewport dimensions must produce display geometry")
        }
        self.geometry = initialGeometry
    }

    /// Canvas center in AppKit coordinates, useful as a toolbar zoom anchor.
    var canvasCenter: CGPoint {
        CGPoint(x: canvasWidth / 2, y: canvasHeight / 2)
    }

    /// Updates the available view size and keeps Fit mode fitted during layout changes.
    func updateCanvasSize(width: Double, height: Double) {
        guard Self.validDimension(width), Self.validDimension(height),
              width != canvasWidth || height != canvasHeight else {
            return
        }
        canvasWidth = width
        canvasHeight = height
        updateForDimensionChange()
    }

    /// Updates image dimensions; Fit mode automatically recomputes its scale.
    func updateImageSize(width: Double, height: Double) {
        guard Self.validDimension(width), Self.validDimension(height),
              width != imageWidth || height != imageHeight else {
            return
        }
        imageWidth = width
        imageHeight = height
        updateForDimensionChange()
    }

    /// Zooms in by one multiplicative step around a canvas-space point.
    func zoomIn(around point: CGPoint) {
        setZoomScale(zoomScale * Self.zoomStep, around: point)
    }

    /// Zooms out by one multiplicative step around a canvas-space point.
    func zoomOut(around point: CGPoint) {
        setZoomScale(zoomScale / Self.zoomStep, around: point)
    }

    /// Applies a continuous zoom factor around a canvas-space point.
    func zoom(byFactor factor: Double, around point: CGPoint) {
        guard factor.isFinite, factor > 0 else { return }
        setZoomScale(zoomScale * factor, around: point)
    }

    /// Sets 100% zoom, where one image pixel maps to one canvas point.
    func set100Percent(around point: CGPoint) {
        setZoomScale(1, around: point)
    }

    /// Fits and centers the whole image in the current canvas.
    func fitToWindow() {
        fitsWindow = true
        zoomScale = Self.fitScale(
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight,
            imageWidth: imageWidth,
            imageHeight: imageHeight
        )
        panOffset = .zero
        refreshGeometry()
    }

    /// Adds a canvas-space pan delta.
    func pan(by delta: CGPoint) {
        setPanOffset(
            CGPoint(x: panOffset.x + delta.x, y: panOffset.y + delta.y)
        )
    }

    /// Converts AppKit precise trackpad deltas to canvas-space pan movement.
    /// Horizontal deltas retain their direction; AppKit's vertical delta is inverted.
    static func panDelta(forScrollingDeltaX deltaX: CGFloat, scrollingDeltaY deltaY: CGFloat) -> CGPoint {
        CGPoint(x: deltaX, y: -deltaY)
    }

    /// Sets a canvas-space pan offset, constrained so the image cannot be lost entirely.
    func setPanOffset(_ offset: CGPoint) {
        guard offset.x.isFinite, offset.y.isFinite else {
            return
        }
        let clamped = clampedPanOffset(offset)
        guard clamped != panOffset else {
            return
        }
        panOffset = clamped
        fitsWindow = false
        refreshGeometry()
    }

    private func setZoomScale(_ requestedScale: Double, around point: CGPoint) {
        guard point.x.isFinite, point.y.isFinite else {
            return
        }
        // Preserve Fit scales below the normal zoom floor so zooming out from
        // Fit never unexpectedly enlarges a very large image.
        let minimumScale = min(Self.minimumZoomScale, Self.fitScale(
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight,
            imageWidth: imageWidth,
            imageHeight: imageHeight
        ))
        let newScale = min(max(requestedScale, minimumScale), Self.maximumZoomScale)
        guard newScale.isFinite, newScale != zoomScale else {
            return
        }

        let imageAnchor = geometry.clampedImagePoint(fromCanvasPoint: point)
        zoomScale = newScale
        fitsWindow = false

        if let imageAnchor {
            let newWidth = imageWidth * newScale
            let newHeight = imageHeight * newScale
            let centeredX = (canvasWidth - newWidth) / 2
            let centeredY = (canvasHeight - newHeight) / 2
            panOffset = CGPoint(
                x: Double(point.x) - centeredX - Double(imageAnchor.x) * newScale,
                y: Double(point.y) - centeredY - newHeight + Double(imageAnchor.y) * newScale
            )
            panOffset = clampedPanOffset(panOffset)
        }

        refreshGeometry()
    }

    private func updateForDimensionChange() {
        if fitsWindow {
            zoomScale = Self.fitScale(
                canvasWidth: canvasWidth,
                canvasHeight: canvasHeight,
                imageWidth: imageWidth,
                imageHeight: imageHeight
            )
            panOffset = .zero
        } else {
            panOffset = clampedPanOffset(panOffset)
        }
        refreshGeometry()
    }

    private func clampedPanOffset(_ offset: CGPoint) -> CGPoint {
        let displayedWidth = imageWidth * zoomScale
        let displayedHeight = imageHeight * zoomScale
        let maxX = max(0, (displayedWidth - canvasWidth) / 2)
        let maxY = max(0, (displayedHeight - canvasHeight) / 2)
        return CGPoint(
            x: min(max(offset.x, -maxX), maxX),
            y: min(max(offset.y, -maxY), maxY)
        )
    }

    private func refreshGeometry() {
        guard let updatedGeometry = ImageDisplayGeometry(
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            zoomScale: zoomScale,
            panOffset: panOffset
        ) else {
            return
        }
        geometry = updatedGeometry
    }

    private static func fitScale(
        canvasWidth: Double,
        canvasHeight: Double,
        imageWidth: Double,
        imageHeight: Double
    ) -> Double {
        min(canvasWidth / imageWidth, canvasHeight / imageHeight, 1)
    }

    private static func validDimension(_ value: Double) -> Bool {
        value > 0 && value.isFinite
    }
}
