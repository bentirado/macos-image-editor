import AppKit

/// An immutable sampling request shared by the canvas, export, commit and redo.
/// Only the CGImage and format metadata cross threads. Each render owns its bitmap.
nonisolated struct PixelResampler: Sendable {
    private let source: CGImage
    private let colorSpaceName: NSColorSpaceName
    private let bitsPerSample: Int
    private let samplesPerPixel: Int
    private let width: Int
    private let height: Int

    init?(_ bitmap: NSBitmapImageRep, to rectangle: PixelRectangle) {
        guard rectangle.width > 0, rectangle.height > 0, let source = bitmap.cgImage else { return nil }
        self.source = source
        colorSpaceName = bitmap.colorSpaceName
        bitsPerSample = bitmap.bitsPerSample
        samplesPerPixel = bitmap.samplesPerPixel
        width = rectangle.width
        height = rectangle.height
    }

    /// Keep small drops immediate, but avoid blocking the canvas on large inputs or outputs.
    var canRenderImmediately: Bool {
        let limit = 512 * 512
        return source.width <= limit / source.height && width <= limit / height
    }

    /// Interpolate premultiplied colors so transparent edges retain their hue.
    func render() -> NSBitmapImageRep? {
        guard let scaled = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: bitsPerSample, samplesPerPixel: samplesPerPixel,
            hasAlpha: true, isPlanar: false, colorSpaceName: colorSpaceName,
            bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: scaled)?.cgContext else { return nil }
        context.interpolationQuality = .high
        context.setBlendMode(.copy)
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        return scaled
    }

    @concurrent
    func renderPreview() async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return render()?.cgImage
    }
}

/// Retains original pixels and an integer destination in top-left image coordinates.
/// Pointer updates only change the rectangle, so successive resizes sample the same original.
class FloatingPixelSession {
    let id = UUID()
    let initialRectangle: PixelRectangle
    let pixelRegion: NSBitmapImageRep
    let image: NSImage
    private(set) var resizedPreview: NSImage?
    private var previewTask: Task<Void, Never>?

    fileprivate let imageWidth: Int
    fileprivate let imageHeight: Int
    private(set) var destinationRectangle: PixelRectangle
    private(set) var stateToken = UUID()
    private var savedDestination: (rectangle: PixelRectangle, token: UUID)?

    var offset: PixelOffset {
        PixelOffset(x: destinationRectangle.x - initialRectangle.x, y: destinationRectangle.y - initialRectangle.y)
    }

    var isResized: Bool {
        destinationRectangle.width != initialRectangle.width || destinationRectangle.height != initialRectangle.height
    }

    init(pixelRegion: NSBitmapImageRep, initialRectangle: PixelRectangle, imageWidth: Int, imageHeight: Int) {
        self.pixelRegion = pixelRegion
        self.initialRectangle = initialRectangle
        self.destinationRectangle = initialRectangle
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        image = NSImage(size: pixelRegion.size)
        image.addRepresentation(pixelRegion)
    }

    /// On an oversized axis, slide the image between its two flush edges.
    /// On a fitting axis, keep the pasted or moved pixels inside the canvas.
    @discardableResult
    func setOffset(byX x: Int, byY y: Int) -> PixelOffset {
        let width = destinationRectangle.width
        let height = destinationRectangle.height
        let xRange = imageWidth - width
        let yRange = imageHeight - height
        // A resize can leave its fixed corner outside this range. Let the next drag
        // bring that corner inside without snapping the stationary axis.
        let minX = min(0, xRange, destinationRectangle.x) - initialRectangle.x
        let maxX = max(0, xRange, destinationRectangle.x) - initialRectangle.x
        let minY = min(0, yRange, destinationRectangle.y) - initialRectangle.y
        let maxY = max(0, yRange, destinationRectangle.y) - initialRectangle.y
        let dx = min(max(x, minX), maxX)
        let dy = min(max(y, minY), maxY)
        updateDestination(PixelRectangle(x: initialRectangle.x + dx, y: initialRectangle.y + dy, width: width, height: height))
        return offset
    }

    /// Applies the pointer delta to one corner of the gesture's starting rectangle.
    /// The opposite corner stays fixed even when the pointer crosses it or leaves the image.
    func resize(from original: PixelRectangle, corner: SelectionCorner, delta: PixelOffset, maintainAspectRatio: Bool) {
        let left = corner == .topLeft || corner == .bottomLeft
        let top = corner == .topLeft || corner == .topRight
        let anchorX = left ? original.maxX : original.x
        let anchorY = top ? original.maxY : original.y
        var width = min(max(1, original.width + (left ? -delta.x : delta.x)), max(original.width, left ? anchorX : imageWidth - anchorX))
        var height = min(max(1, original.height + (top ? -delta.y : delta.y)), max(original.height, top ? anchorY : imageHeight - anchorY))
        if maintainAspectRatio,
           let geometry = SelectionGeometry(width: Double(original.width), height: Double(original.height)),
           let fitted = geometry.resized(toWidth: Double(width), height: Double(height), maintainAspectRatio: true) {
            width = max(1, Int(fitted.width.rounded()))
            height = max(1, Int(fitted.height.rounded()))
        }
        let resized = PixelRectangle(
            x: left ? anchorX - width : anchorX,
            y: top ? anchorY - height : anchorY,
            width: width, height: height
        )
        guard resized.x < imageWidth, resized.y < imageHeight, resized.maxX > 0, resized.maxY > 0 else { return }
        updateDestination(resized)
    }

    fileprivate func updateDestination(_ rectangle: PixelRectangle) {
        guard rectangle != destinationRectangle else { return }
        if rectangle.width != destinationRectangle.width || rectangle.height != destinationRectangle.height {
            previewTask?.cancel()
            previewTask = nil
            resizedPreview = nil
        }
        destinationRectangle = rectangle
        if let savedDestination, savedDestination.rectangle == rectangle {
            stateToken = savedDestination.token
        } else {
            stateToken = UUID()
        }
    }

    /// Cache one destination-sized preview across repaints and translations. A subsequent
    /// resize cancels publication of the previous size, even if sampling has already begun.
    func prepareSettledPreview(onReady: @escaping @MainActor () -> Void) {
        guard isResized, resizedPreview == nil, previewTask == nil,
              let sampler = PixelResampler(pixelRegion, to: destinationRectangle) else { return }
        if sampler.canRenderImmediately {
            if let pixels = sampler.render()?.cgImage {
                resizedPreview = NSImage(cgImage: pixels, size: .zero)
            }
            return
        }
        previewTask = Task { [weak self] in
            let pixels = await sampler.renderPreview()
            guard let self, !Task.isCancelled else { return }
            previewTask = nil
            guard let pixels else { return }
            resizedPreview = NSImage(cgImage: pixels, size: .zero)
            onReady()
        }
    }

    /// Tracks the visible rectangle when a floating preview is saved.
    func markDestinationSaved() -> UUID {
        savedDestination = (destinationRectangle, stateToken)
        return stateToken
    }

    var hasSavedDestination: Bool { savedDestination != nil }
}

/// A floating cutout whose initial rectangle is cleared when the transform is applied.
final class PixelMoveSession: FloatingPixelSession {
    var shape: SelectionShape = .rectangle
    var sourceRectangle: PixelRectangle { initialRectangle }
    var isTransformed: Bool { destinationRectangle != sourceRectangle }

    /// Moves freely beyond the canvas while retaining the original floating pixels.
    @discardableResult
    override func setOffset(byX x: Int, byY y: Int) -> PixelOffset {
        // Leave room for rectangle edge arithmetic even for extreme programmatic offsets.
        let limit = Int.max / 4
        let dx = min(max(x, -limit), limit)
        let dy = min(max(y, -limit), limit)
        updateDestination(PixelRectangle(x: initialRectangle.x + dx, y: initialRectangle.y + dy,
                                         width: destinationRectangle.width, height: destinationRectangle.height))
        return offset
    }

    /// Counts both snapshots, including row padding. Until the destination is
    /// captured, reserve the cost of a same-sized move.
    func undoMemoryCost(previousDestination: NSBitmapImageRep?) -> Int {
        let previous = previousDestination ?? pixelRegion
        let (sourceBytes, sourceOverflow) = pixelRegion.bytesPerPlane.multipliedReportingOverflow(by: pixelRegion.numberOfPlanes)
        let (destinationBytes, destinationOverflow) = previous.bytesPerPlane.multipliedReportingOverflow(by: previous.numberOfPlanes)
        let (cost, overflow) = sourceBytes.addingReportingOverflow(destinationBytes)
        return sourceOverflow || destinationOverflow || overflow || cost <= 0 ? Int.max : cost
    }

    var undoMemoryCostInBytes: Int { undoMemoryCost(previousDestination: nil) }
}

/// A floating clipboard image initially centered within the canvas.
final class PixelPasteSession: FloatingPixelSession {
    /// The destination pixels that contribute to the canvas after positioning and scaling.
    var visibleRectangle: PixelRectangle {
        let destination = destinationRectangle
        let x = max(0, destination.x)
        let y = max(0, destination.y)
        return PixelRectangle(x: x, y: y, width: min(imageWidth, destination.maxX) - x,
                              height: min(imageHeight, destination.maxY) - y)
    }

    init(pixelRegion: NSBitmapImageRep, imageWidth: Int, imageHeight: Int) {
        let initialRectangle = PixelRectangle(
            x: (imageWidth - pixelRegion.pixelsWide) / 2,
            y: (imageHeight - pixelRegion.pixelsHigh) / 2,
            width: pixelRegion.pixelsWide, height: pixelRegion.pixelsHigh
        )
        super.init(pixelRegion: pixelRegion, initialRectangle: initialRectangle, imageWidth: imageWidth, imageHeight: imageHeight)
    }
}
