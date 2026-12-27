import XCTest
@testable import ImageEditor

/// Verifies text rasterization, color, and active-selection clipping.
final class TextRasterizerTests: XCTestCase {
    func testDrawUsesRequestedFontSizeAndPrimaryColor() {
        let rgba = render(text: "Text", fontSize: 20, color: PaintColor(red: 1, green: 0, blue: 0))

        XCTAssertTrue(rgba.contains { $0 > 0 })
        XCTAssertTrue(rgba.enumerated().contains { index, value in
            index % 4 == 0 && value > 0
        })
    }

    func testDrawClipsGlyphsToActiveSelection() throws {
        let geometry = try XCTUnwrap(SelectionGeometry(width: 24, height: 72))
        let selection = Selection(x: 0, y: 0, geometry: geometry)
        var rgba = [UInt8](repeating: 0, count: 160 * 80 * 4)

        RasterText.draw(
            text: "Wide text",
            fontName: "Helvetica",
            fontSize: 24,
            origin: CGPoint(x: 8, y: 8),
            color: PaintColor(red: 0, green: 0, blue: 0),
            width: 160,
            height: 80,
            rgba: &rgba,
            selection: selection
        )

        XCTAssertTrue((24..<160).allSatisfy { x in
            (0..<80).allSatisfy { y in rgba[(y * 160 + x) * 4 + 3] == 0 }
        })
        XCTAssertTrue((0..<24).contains { x in
            (0..<80).contains { y in rgba[(y * 160 + x) * 4 + 3] > 0 }
        })
    }

    func testGlyphAtTopOriginDrawsInUpperImageRows() {
        let rgba = render(text: "F", fontSize: 24, color: PaintColor(red: 0, green: 0, blue: 0))
        let upperAlpha = alphaCoverage(in: rgba, rows: 0..<40)
        let lowerAlpha = alphaCoverage(in: rgba, rows: 40..<80)

        XCTAssertGreaterThan(upperAlpha, lowerAlpha)
        XCTAssertGreaterThan(upperAlpha, 0)
    }

    func testBoldItalicAndUnderlineChangeRasterizedText() {
        let regular = render(text: "Style", fontSize: 30, color: PaintColor(red: 0, green: 0, blue: 0))
        let bold = render(text: "Style", fontSize: 30, color: PaintColor(red: 0, green: 0, blue: 0), bold: true)
        let italic = render(text: "Style", fontSize: 30, color: PaintColor(red: 0, green: 0, blue: 0), italic: true)
        let underlined = render(text: "Style", fontSize: 30, color: PaintColor(red: 0, green: 0, blue: 0), underline: true)

        XCTAssertNotEqual(bold, regular)
        XCTAssertNotEqual(italic, regular)
        XCTAssertNotEqual(underlined, regular)
    }

    private func render(text: String, fontSize: Double, color: PaintColor) -> [UInt8] {
        render(text: text, fontSize: fontSize, color: color, bold: false, italic: false, underline: false)
    }

    private func render(text: String, fontSize: Double, color: PaintColor,
                        bold: Bool = false, italic: Bool = false, underline: Bool = false) -> [UInt8] {
        var rgba = [UInt8](repeating: 0, count: 160 * 80 * 4)
        RasterText.draw(
            text: text,
            fontName: "Helvetica",
            fontSize: fontSize,
            origin: CGPoint(x: 8, y: 8),
            color: color,
            width: 160,
            height: 80,
            rgba: &rgba,
            selection: nil,
            bold: bold,
            italic: italic,
            underline: underline
        )
        return rgba
    }

    private func alphaCoverage(in rgba: [UInt8], rows: Range<Int>) -> Int {
        rows.reduce(0) { total, y in
            total + (0..<160).reduce(0) { rowTotal, x in
                rowTotal + (rgba[(y * 160 + x) * 4 + 3] > 0 ? 1 : 0)
            }
        }
    }
}
