import XCTest
@testable import ImageEditor

/// Tests line coverage, styles, curves, caps, and layer history.
final class RasterLineTests: XCTestCase {
    private let red = PaintColor(red: 1, green: 0, blue: 0, alpha: 0.5)

    private func settings(_ style: LineStyle = .solid, start: LineCap = .none,
                          end: LineCap = .none) -> LineSettings {
        LineSettings(width: 3, style: style, startCap: start, endCap: end)
    }

    private func render(control: CGPoint? = nil, settings: LineSettings) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 64 * 32 * 4)
        RasterLine.stroke(start: CGPoint(x: 10, y: 20), end: CGPoint(x: 54, y: 20),
            control: control, settings: settings, color: red, width: 64, height: 32, rgba: &bytes)
        return bytes
    }

    func testStraightAndCurvedLinesHaveDifferentCoverage() {
        let straight = render(settings: settings())
        let curved = render(control: CGPoint(x: 32, y: 0), settings: settings())
        XCTAssertGreaterThan(straight[(20 * 64 + 32) * 4 + 3], 0)
        XCTAssertGreaterThan(curved[(10 * 64 + 32) * 4 + 3], 0)
        XCTAssertNotEqual(straight, curved)
    }

    func testStylesAndEndCapsChangeCoverage() {
        let solid = render(settings: settings())
        let dashed = render(settings: settings(.dashed))
        let dotted = render(settings: settings(.dotted))
        let caps = render(settings: settings(start: .filledArrow, end: .openArrow))
        XCTAssertNotEqual(solid, dashed)
        XCTAssertNotEqual(dashed, dotted)
        XCTAssertNotEqual(solid, caps)
    }

    func testOpenArrowsHaveClearInteriorsAtBothEnds() {
        let paths = [
            [CGPoint(x: 20, y: 25), CGPoint(x: 80, y: 25)],
            [CGPoint(x: 20, y: 25), CGPoint(x: 40, y: 25),
             CGPoint(x: 60, y: 15), CGPoint(x: 80, y: 15)]
        ]
        for points in paths {
            var bytes = [UInt8](repeating: 0, count: 100 * 48 * 4)
            let arrows = LineSettings(width: 4, startCap: .openArrow, endCap: .openArrow)
            RasterLine.stroke(points: points, settings: arrows, color: red,
                              width: 100, height: 48, rgba: &bytes)
            func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[(y * 100 + x) * 4 + 3] }
            let endY = Int(points[points.count - 1].y)
            XCTAssertEqual(alpha(23, 25), 0, "Start arrow interior must be clear")
            XCTAssertEqual(alpha(76, endY), 0, "End arrow interior must be clear")
            XCTAssertGreaterThan(alpha(31, 30), 0, "Start arrow edge must remain visible")
            XCTAssertGreaterThan(alpha(68, endY + 5), 0, "End arrow edge must remain visible")
            XCTAssertGreaterThan(alpha(40, 25), 0, "Shaft must remain visible")
        }
    }

    func testFilledAndOpenArrowsHaveMatchingOuterDimensions() {
        func renderArrows(_ cap: LineCap) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 160 * 80 * 4)
            RasterLine.stroke(points: [CGPoint(x: 35, y: 40), CGPoint(x: 125, y: 40)],
                settings: LineSettings(width: 10, startCap: cap, endCap: cap), color: red,
                width: 160, height: 80, rgba: &bytes)
            return bytes
        }
        // Half coverage excludes faint antialiasing at the outer edge.
        func bounds(_ bytes: [UInt8], columns: Range<Int>) -> CGRect {
            var xs: [Int] = [], ys: [Int] = []
            for y in 0..<80 {
                for x in columns where bytes[(y * 160 + x) * 4 + 3] >= 64 {
                    xs.append(x)
                    ys.append(y)
                }
            }
            guard let minX = xs.min(), let maxX = xs.max(),
                  let minY = ys.min(), let maxY = ys.max() else { return .null }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }
        let filled = renderArrows(.filledArrow), open = renderArrows(.openArrow)
        for columns in [0..<60, 100..<160] {
            let a = bounds(filled, columns: columns), b = bounds(open, columns: columns)
            XCTAssertFalse(a.isNull || b.isNull)
            XCTAssertEqual(a.minX, b.minX, accuracy: 1)
            XCTAssertEqual(a.maxX, b.maxX, accuracy: 1)
            XCTAssertEqual(a.minY, b.minY, accuracy: 1)
            XCTAssertEqual(a.maxY, b.maxY, accuracy: 1)
        }
    }

    func testMultipleCurvePointsShapeTheLineAndZeroPointsDrawStraight() {
        let start = CGPoint(x: 4, y: 22), end = CGPoint(x: 60, y: 22)
        let middle = [CGPoint(x: 20, y: 5), CGPoint(x: 42, y: 10)]
        var curved = [UInt8](repeating: 0, count: 64 * 32 * 4)
        var straight = curved
        var curveSettings = settings()
        curveSettings.curvePointCount = 2
        RasterLine.stroke(points: [start] + middle + [end], settings: curveSettings,
            color: red, width: 64, height: 32, rgba: &curved)
        curveSettings.curvePointCount = 0
        RasterLine.stroke(points: [start, end], settings: curveSettings,
            color: red, width: 64, height: 32, rgba: &straight)
        XCTAssertGreaterThan(straight[(22 * 64 + 32) * 4 + 3], 0)
        XCTAssertNotEqual(curved, straight)
        XCTAssertGreaterThan(curved[(5 * 64 + 20) * 4 + 3], 0)
        XCTAssertGreaterThan(curved[(10 * 64 + 42) * 4 + 3], 0)
    }

    func testSelectionClipsLineAndAlphaIsPreserved() throws {
        let geometry = try XCTUnwrap(SelectionGeometry(width: 8, height: 8))
        let selection = Selection(x: 8, y: 8, geometry: geometry)
        var bytes = [UInt8](repeating: 0, count: 32 * 32 * 4)
        RasterLine.stroke(start: CGPoint(x: -5, y: 12), end: CGPoint(x: 40, y: 12),
            control: nil, settings: settings(), color: red, width: 32, height: 32,
            rgba: &bytes, selection: selection)
        XCTAssertGreaterThan(bytes[(12 * 32 + 12) * 4 + 3], 0)
        XCTAssertEqual(bytes[(12 * 32 + 4) * 4 + 3], 0)
        XCTAssertLessThanOrEqual(bytes[(12 * 32 + 12) * 4 + 3], 128)
    }

    func testInvalidBufferAndCoordinatesLeavePixelsUntouched() {
        var bytes: [UInt8] = [1, 2, 3, 4]
        RasterLine.stroke(start: .zero, end: CGPoint(x: 1, y: 1), control: nil,
            settings: settings(), color: red, width: 2, height: 1, rgba: &bytes)
        XCTAssertEqual(bytes, [1, 2, 3, 4])
        RasterLine.stroke(start: CGPoint(x: CGFloat.nan, y: 0), end: .zero, control: nil,
            settings: settings(), color: red, width: 1, height: 1, rgba: &bytes)
        XCTAssertEqual(bytes, [1, 2, 3, 4])
    }

    func testLineEditsOnlyActiveLayerAndSupportsUndoRedo() throws {
        let document = try XCTUnwrap(ImageDocument.blank(width: 24, height: 16))
        let image = try XCTUnwrap(EditableImage(document: document))
        let base = try XCTUnwrap(image.layers.first)
        let overlay = image.addLayer(name: "Line")
        XCTAssertTrue(image.paint(points: [CGPoint(x: 3, y: 8), CGPoint(x: 20, y: 8)],
            settings: BrushSettings(size: 3, opacity: 1, hardness: 1), color: red,
            selection: nil, line: settings()))
        XCTAssertEqual(try XCTUnwrap(base.bitmap.colorAt(x: 12, y: 8)).alphaComponent, 1, accuracy: 0.01)
        XCTAssertGreaterThan(try XCTUnwrap(overlay.bitmap.colorAt(x: 12, y: 8)).alphaComponent, 0)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 12, y: 8)).alphaComponent, 0, accuracy: 0.01)
        XCTAssertTrue(image.redoPixelMove())
        XCTAssertGreaterThan(try XCTUnwrap(overlay.bitmap.colorAt(x: 12, y: 8)).alphaComponent, 0)
    }

    func testPendingLineCommitsBeforeAddingLayer() throws {
        let document = try XCTUnwrap(ImageDocument.blank(width: 24, height: 16))
        let image = try XCTUnwrap(EditableImage(document: document))
        let base = try XCTUnwrap(image.layers.first)
        image.hasPendingLine = true
        XCTAssertTrue(image.requiresSaveConfirmation)
        var commits = 0
        image.commitPendingLine = { [weak image] in
            guard let image else { return }
            commits += 1
            image.hasPendingLine = false
            _ = image.paint(points: [CGPoint(x: 3, y: 8), CGPoint(x: 20, y: 8)],
                settings: BrushSettings(size: 3, opacity: 1, hardness: 1), color: self.red,
                selection: nil, line: self.settings())
        }
        let overlay = image.addLayer(name: "Next")
        XCTAssertEqual(commits, 1)
        XCTAssertEqual(try XCTUnwrap(base.bitmap.colorAt(x: 12, y: 8)).greenComponent, 0.5, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(overlay.bitmap.colorAt(x: 12, y: 8)).alphaComponent, 0, accuracy: 0.01)
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertEqual(try XCTUnwrap(base.bitmap.colorAt(x: 12, y: 8)).greenComponent, 1, accuracy: 0.01)
    }

    func testSplineExtendsBeyondHandleBoundsWhenCommitted() throws {
        let points = [CGPoint(x: 10, y: 160), CGPoint(x: 130, y: 40),
                      CGPoint(x: 260, y: 40), CGPoint(x: 380, y: 160)]
        let bounds = try XCTUnwrap(RasterLine.bounds(points: points))
        XCTAssertLessThan(bounds.minY, 35)
        let document = try XCTUnwrap(ImageDocument.blank(width: 400, height: 200))
        let image = try XCTUnwrap(EditableImage(document: document))
        let overlay = image.addLayer(name: "Curve")
        var line = settings()
        line.curvePointCount = 2
        XCTAssertTrue(image.paint(points: points, settings: BrushSettings(size: 3, opacity: 1, hardness: 1),
            color: red, selection: nil, line: line))
        let hasPixelsAboveHandles = (25..<35).contains { y in
            (140..<250).contains { x in (overlay.bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0 }
        }
        XCTAssertTrue(hasPixelsAboveHandles, "Spline pixels outside the handle bounds must survive the commit")
        XCTAssertTrue(image.undoPixelMove())
        XCTAssertTrue(image.redoPixelMove())
    }
}
