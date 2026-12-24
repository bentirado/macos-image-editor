import XCTest
@testable import ImageEditor

/// Verifies rasterized shape coverage, colors, and clipping.
final class RasterShapeTests: XCTestCase {
    private let primary = PaintColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let secondary = PaintColor(red: 0, green: 0, blue: 1, alpha: 1)

    private func render(_ kind: ShapeKind, mode: ShapeMode, width: Double = 3,
                        reversed: Bool = false, selection: Selection? = nil) -> [UInt8] {
        var settings = ShapeSettings()
        settings.kind = kind
        settings.mode = mode
        settings.width = width
        var bytes = [UInt8](repeating: 0, count: 64 * 64 * 4)
        let a = CGPoint(x: 10, y: 12), b = CGPoint(x: 52, y: 50)
        RasterShape.stroke(from: reversed ? b : a, to: reversed ? a : b,
            settings: settings, primary: primary, secondary: secondary,
            width: 64, height: 64, rgba: &bytes, selection: selection)
        return bytes
    }

    private func pixel(_ bytes: [UInt8], _ x: Int, _ y: Int) -> ArraySlice<UInt8> {
        let i = (y * 64 + x) * 4
        return bytes[i..<(i + 4)]
    }

    func testFilledShapesHaveDistinctSilhouettesAndUsePrimary() {
        let rectangle = render(.rectangle, mode: .filled)
        let ellipse = render(.ellipse, mode: .filled)
        let triangle = render(.triangle, mode: .filled)
        for bytes in [rectangle, ellipse, triangle] {
            XCTAssertEqual(Array(pixel(bytes, 31, 33)), [255, 0, 0, 255])
            XCTAssertEqual(pixel(bytes, 2, 2).last, 0)
        }
        XCTAssertGreaterThan(pixel(rectangle, 12, 14).last ?? 0, 0)
        XCTAssertEqual(pixel(ellipse, 12, 14).last, 0)
        XCTAssertEqual(pixel(triangle, 12, 14).last, 0)
        XCTAssertNotEqual(ellipse, triangle)
    }

    func testOutlineAndFillUseSeparateColors() {
        let outline = render(.rectangle, mode: .outline)
        let filled = render(.rectangle, mode: .filled)
        let both = render(.rectangle, mode: .outlineAndFill)
        XCTAssertEqual(pixel(outline, 31, 33).last, 0)
        XCTAssertEqual(Array(pixel(filled, 31, 33)), [255, 0, 0, 255])
        XCTAssertEqual(Array(pixel(both, 31, 33)), [0, 0, 255, 255])
        XCTAssertEqual(Array(pixel(both, 31, 12)), [255, 0, 0, 255])
        XCTAssertNotEqual(render(.rectangle, mode: .outline, width: 1),
                          render(.rectangle, mode: .outline, width: 6))
    }

    func testReverseDragAndSelectionClipping() throws {
        for kind in [ShapeKind.rectangle, .ellipse, .triangle] {
            XCTAssertEqual(render(kind, mode: .filled), render(kind, mode: .filled, reversed: true))
        }
        let geometry = try XCTUnwrap(SelectionGeometry(width: 8, height: 8))
        let selection = Selection(x: 24, y: 24, geometry: geometry)
        let clipped = render(.rectangle, mode: .filled, selection: selection)
        XCTAssertEqual(pixel(clipped, 15, 15).last, 0)
        XCTAssertEqual(Array(pixel(clipped, 27, 27)), [255, 0, 0, 255])
    }

    func testShapeChoicesUseShiftForEqualSides() {
        XCTAssertEqual(Set(ShapeKind.allCases.map(\.rawValue)), ["rectangle", "ellipse", "triangle"])
        for kind in [ShapeKind.rectangle, .ellipse] {
            var settings = ShapeSettings()
            settings.kind = kind
            let start = CGPoint(x: 50, y: 45), end = CGPoint(x: 10, y: 20)
            let free = settings.bounds(from: start, to: end)
            let constrained = settings.bounds(from: start, to: end, constrained: true)
            XCTAssertEqual(free.size, CGSize(width: 40, height: 25))
            XCTAssertEqual(constrained, CGRect(x: 25, y: 20, width: 25, height: 25))
        }
    }

    func testInvalidBufferAndCoordinatesLeavePixelsUntouched() {
        var bytes: [UInt8] = [1, 2, 3, 4]
        RasterShape.stroke(from: .zero, to: CGPoint(x: 1, y: 1), settings: ShapeSettings(),
            primary: primary, secondary: secondary, width: 2, height: 1, rgba: &bytes)
        XCTAssertEqual(bytes, [1, 2, 3, 4])
        RasterShape.stroke(from: CGPoint(x: CGFloat.nan, y: 0), to: .zero, settings: ShapeSettings(),
            primary: primary, secondary: secondary, width: 1, height: 1, rgba: &bytes)
        XCTAssertEqual(bytes, [1, 2, 3, 4])
    }
}
