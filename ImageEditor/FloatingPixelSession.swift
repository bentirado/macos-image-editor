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
    fileprivate(set) var stateToken = UUID()
    private var savedDestination: (rectangle: PixelRectangle, rotation: Double, token: UUID)?
    private(set) var rotationRadians: Double = 0
    var rotationState: Double { rotationRadians }

    /// Sets an absolute clockwise rotation about the destination center.
    func setRotation(radians: Double) {
        guard radians.isFinite else { return }
        let turn = 2 * Double.pi
        var angle = radians.truncatingRemainder(dividingBy: turn)
        if abs(angle) < 0.00000001 || abs(abs(angle) - turn) < 0.00000001 { angle = 0 }
        guard angle != rotationRadians else { return }
        rotationRadians = angle
        updateStateToken()
    }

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
        updateStateToken()
    }

    fileprivate func updateStateToken() {
        if let savedDestination, savedDestination.rectangle == destinationRectangle,
           savedDestination.rotation == rotationState {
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
        savedDestination = (destinationRectangle, rotationState, stateToken)
        return stateToken
    }

    var hasSavedDestination: Bool { savedDestination != nil }
}

/// A floating cutout whose initial rectangle is cleared when the transform is applied.
final class PixelMoveSession: FloatingPixelSession {
    var shape: SelectionShape = .rectangle
    var sourceRectangle: PixelRectangle { initialRectangle }
    var isTransformed: Bool { destinationRectangle != sourceRectangle || rotationRadians != 0 }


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

/// Rasterizes a rotated selection around its center in top-left image coordinates.
struct RotatedMove {
    let rectangle: PixelRectangle
    let shape: SelectionShape
    let pixels: NSBitmapImageRep

    static func render(_ source: NSBitmapImageRep, rectangle: PixelRectangle,
                       shape: SelectionShape, radians: Double) -> RotatedMove? {
        let w = Double(rectangle.width), h = Double(rectangle.height)
        guard w > 0, h > 0 else { return nil }
        let c = cos(radians), s = sin(radians)
        func rotate(_ p: CGPoint) -> CGPoint {
            let x = Double(p.x) * w - w / 2
            let y = Double(p.y) * h - h / 2
            let rx = Double(rectangle.x) + w / 2 + c * x - s * y
            let ry = Double(rectangle.y) + h / 2 + s * x + c * y
            return CGPoint(x: rx, y: ry)
        }
        let corners = [CGPoint.zero, CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)].map(rotate)
        func snap(_ x: Double) -> Double { abs(x - x.rounded()) < 0.00000001 ? x.rounded() : x }
        let left = Int(floor(snap(Double(corners.map(\.x).min()!))))
        let top = Int(floor(snap(Double(corners.map(\.y).min()!))))
        let right = Int(ceil(snap(Double(corners.map(\.x).max()!))))
        let bottom = Int(ceil(snap(Double(corners.map(\.y).max()!))))
        let bounds = PixelRectangle(x: left, y: top, width: right - left, height: bottom - top)
        let polygon: [CGPoint]
        switch shape {
        case .mask:
            polygon = []
        case .rectangle:
            polygon = [CGPoint.zero, CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
        case .ellipse:
            polygon = ellipsePoints(in: CGRect(x: 0, y: 0, width: 1, height: 1))
        case let .clippedEllipse(rect):
            polygon = clipPolygon(ellipsePoints(in: rect))
        case let .lasso(points):
            polygon = clipPolygon(points)
        }
        let transformed: [CGPoint] = polygon.map(rotate).map { point in
            let x = (Double(point.x) - Double(left)) / Double(bounds.width)
            let y = (Double(point.y) - Double(top)) / Double(bounds.height)
            return CGPoint(x: x, y: y)
        }
        guard let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: bounds.width,
            pixelsHigh: bounds.height, bitsPerSample: source.bitsPerSample,
            samplesPerPixel: source.samplesPerPixel, hasAlpha: true, isPlanar: false,
            colorSpaceName: source.colorSpaceName, bytesPerRow: 0, bitsPerPixel: 0),
            let output = pixels.bitmapData else { return nil }
        output.initialize(repeating: 0, count: pixels.bytesPerRow * pixels.pixelsHigh)
        let rotatedShape: SelectionShape
        if case .mask = shape {
            let sourceRows = (0..<rectangle.height).map {
                shape.pixelSpans(row: $0, width: rectangle.width, height: rectangle.height)
            }
            let rows: [[Range<Int>]] = (0..<bounds.height).map { y in
                var spans: [Range<Int>] = []
                var start: Int?
                for x in 0..<bounds.width {
                    let dx = Double(left + x) + 0.5 - Double(rectangle.x) - w / 2
                    let dy = Double(top + y) + 0.5 - Double(rectangle.y) - h / 2
                    let sx = Int(floor(c * dx + s * dy + w / 2))
                    let sy = Int(floor(-s * dx + c * dy + h / 2))
                    let inside = sy >= 0 && sy < sourceRows.count && sourceRows[sy].contains { $0.contains(sx) }
                    if inside && start == nil { start = x }
                    if !inside, let first = start { spans.append(first..<x); start = nil }
                }
                if let first = start { spans.append(first..<bounds.width) }
                return spans
            }
            rotatedShape = .mask(width: bounds.width, rows: rows)
        } else {
            rotatedShape = .lasso(transformed)
        }
        // Core Graphics interpolates premultiplied colors for free-angle rotations.
        // Exact quarter turns use the sample permutation below without resampling.
        let quarterTurns = radians / (.pi / 2)
        if abs(quarterTurns - quarterTurns.rounded()) > 0.00000001,
           let image = source.cgImage,
           let context = NSGraphicsContext(bitmapImageRep: pixels)?.cgContext {
            context.interpolationQuality = .high
            context.translateBy(x: Double(rectangle.x) + w / 2 - Double(left),
                                y: Double(bottom) - Double(rectangle.y) - h / 2)
            context.rotate(by: -radians)
            context.draw(image, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
            return RotatedMove(rectangle: bounds, shape: rotatedShape, pixels: pixels)
        }
        let packed = !source.isPlanar && source.bitsPerPixel.isMultiple(of: 8)
            && source.bitsPerPixel == pixels.bitsPerPixel && source.bitmapFormat == pixels.bitmapFormat
        let input = source.bitmapData
        var samples = [Int](repeating: 0, count: source.samplesPerPixel)
        for y in 0..<bounds.height {
            for span in rotatedShape.pixelSpans(row: y, width: bounds.width, height: bounds.height) {
                for x in span {
                    let dx = Double(left + x) + 0.5 - Double(rectangle.x) - w / 2
                    let dy = Double(top + y) + 0.5 - Double(rectangle.y) - h / 2
                    let sx = Int(floor(snap(c * dx + s * dy + w / 2)))
                    let sy = Int(floor(snap(-s * dx + c * dy + h / 2)))
                    guard sx >= 0, sy >= 0, sx < source.pixelsWide, sy < source.pixelsHigh else { continue }
                    if packed, let input {
                        let bytes = source.bitsPerPixel / 8
                        (output + y * pixels.bytesPerRow + x * bytes).update(
                            from: input + sy * source.bytesPerRow + sx * bytes, count: bytes)
                    } else {
                        samples.withUnsafeMutableBufferPointer { buffer in
                            if let base = buffer.baseAddress {
                                source.getPixel(base, atX: sx, y: sy)
                                pixels.setPixel(base, atX: x, y: y)
                            }
                        }
                    }
                }
            }
        }
        return RotatedMove(rectangle: bounds, shape: rotatedShape, pixels: pixels)
    }

    private static func ellipsePoints(in rect: CGRect) -> [CGPoint] {
        (0..<256).map { index in
            let angle = Double(index) * 2 * .pi / 256
            return CGPoint(x: rect.midX + cos(angle) * rect.width / 2,
                           y: rect.midY + sin(angle) * rect.height / 2)
        }
    }

    /// Clips paths whose original selection extended beyond its stored bounds.
    private static func clipPolygon(_ points: [CGPoint]) -> [CGPoint] {
        var result = points
        for edge in 0..<4 {
            guard var previous = result.last else { return [] }
            let input = result
            result = []
            func distance(_ p: CGPoint) -> CGFloat {
                switch edge {
                case 0: return p.x
                case 1: return 1 - p.x
                case 2: return p.y
                default: return 1 - p.y
                }
            }
            for current in input {
                let a = distance(previous), b = distance(current)
                if (a >= 0) != (b >= 0) {
                    let t = a / (a - b)
                    result.append(CGPoint(x: previous.x + t * (current.x - previous.x),
                                          y: previous.y + t * (current.y - previous.y)))
                }
                if b >= 0 { result.append(current) }
                previous = current
            }
        }
        return result
    }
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
