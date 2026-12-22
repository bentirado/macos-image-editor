import XCTest
@testable import ImageEditor

/// Tests the color values shared by the color panel and brush.
final class PaintColorTests: XCTestCase {
    func testHSVConversionPreservesColorAndAlpha() {
        let color = PaintColor(red: 0.2, green: 0.6, blue: 0.8, alpha: 0.4)
        let hsv = color.hsv
        let restored = PaintColor(hue: hsv.hue, saturation: hsv.saturation, value: hsv.value, alpha: 0.4)
        XCTAssertEqual(restored.red, color.red, accuracy: 0.00001)
        XCTAssertEqual(restored.green, color.green, accuracy: 0.00001)
        XCTAssertEqual(restored.blue, color.blue, accuracy: 0.00001)
        XCTAssertEqual(restored.alpha, color.alpha, accuracy: 0.00001)
    }

    func testAchromaticColorsHaveFiniteHSV() {
        let hsv = PaintColor(red: 0, green: 0, blue: 0, alpha: 1).hsv
        XCTAssertTrue(hsv.hue.isFinite)
        XCTAssertEqual(hsv.saturation, 0)
        XCTAssertEqual(hsv.value, 0)
    }

    func testSelectingWheelColorFromBlackMakesColorVisibleAndPreservesAlpha() {
        let black = PaintColor(red: 0, green: 0, blue: 0, alpha: 0.4)
        let selected = black.selectingWheelColor(hue: 0, saturation: 1)
        XCTAssertEqual(selected.red, 1, accuracy: 0.00001)
        XCTAssertEqual(selected.green, 0, accuracy: 0.00001)
        XCTAssertEqual(selected.blue, 0, accuracy: 0.00001)
        XCTAssertEqual(selected.alpha, 0.4, accuracy: 0.00001)
    }

    func testSelectingWheelColorPreservesNonblackValue() {
        let gray = PaintColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 0.7)
        let selected = gray.selectingWheelColor(hue: 0, saturation: 1)
        XCTAssertEqual(selected.red, 0.5, accuracy: 0.00001)
        XCTAssertEqual(selected.green, 0, accuracy: 0.00001)
        XCTAssertEqual(selected.blue, 0, accuracy: 0.00001)
        XCTAssertEqual(selected.alpha, 0.7, accuracy: 0.00001)
    }
}
