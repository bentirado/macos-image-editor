import XCTest
@testable import ImageEditor

/// Verifies gradient geometry, color and alpha interpolation, and selection clipping.
final class RasterGradientTests: XCTestCase {
    private let primary = PaintColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let secondary = PaintColor(red: 0, green: 0, blue: 1, alpha: 0.2)
    private let basePixel: [UInt8] = [40, 80, 120, 255]

    private func render(_ kind: GradientKind, mode: GradientMode = .color,
                        reversed: Bool = false, selection: Selection? = nil) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 64 * 64 * 4)
        if mode == .transparency {
            for offset in stride(from: 0, to: bytes.count, by: 4) {
                bytes.replaceSubrange(offset..<(offset + 4), with: basePixel)
            }
        }
        RasterGradient.draw(from: CGPoint(x: 12, y: 32), to: CGPoint(x: 52, y: 32),
                            kind: kind, mode: mode, primary: primary, secondary: secondary,
                            width: 64, height: 64, rgba: &bytes,
                            selection: selection, reversed: reversed)
        return bytes
    }

    private func pixel(_ bytes: [UInt8], _ x: Int, _ y: Int) -> [UInt8] {
        let i = (y * 64 + x) * 4
        return Array(bytes[i..<(i + 4)])
    }

    func testSevenGradientTypesProduceDistinctDeterministicOutput() {
        let kinds: [GradientKind] = [.linear, .linearReflected, .diamond, .radial,
                                     .conical, .spiralClockwise, .spiralAnticlockwise]
        let outputs = kinds.map { render($0) }
        XCTAssertEqual(outputs, kinds.map { render($0) })
        for i in outputs.indices {
            XCTAssertTrue(outputs[i].contains(where: { $0 != 0 }))
            for j in outputs.indices where j > i {
                XCTAssertNotEqual(outputs[i], outputs[j], "\(kinds[i]) should differ from \(kinds[j])")
            }
        }
    }

    func testColorModeInterpolatesPrimaryToSecondaryAndRightDragReverses() {
        let normal = render(.linear)
        let reversed = render(.linear, reversed: true)
        XCTAssertGreaterThan(pixel(normal, 13, 32)[0], pixel(normal, 13, 32)[2])
        XCTAssertGreaterThan(pixel(normal, 51, 32)[2], pixel(normal, 51, 32)[0])
        XCTAssertEqual(pixel(normal, 13, 32), pixel(reversed, 51, 32))
        XCTAssertEqual(pixel(normal, 51, 32), pixel(reversed, 13, 32))
    }

    func testTransparencyModeChangesAlphaAndPreservesExistingRGB() throws {
        let geometry = try XCTUnwrap(SelectionGeometry(width: 64, height: 64))
        let selection = Selection(x: 4, y: 4, geometry: geometry)
        let bytes = render(.linear, mode: .transparency, selection: selection)
        let first = pixel(bytes, 13, 32)
        let last = pixel(bytes, 51, 32)
        XCTAssertGreaterThan(first[3], last[3])
        XCTAssertEqual(Array(first[0...2]), Array(basePixel[0...2]))
        XCTAssertEqual(Array(last[0...2]), Array(basePixel[0...2]))
        XCTAssertEqual(pixel(bytes, 2, 2), basePixel)
    }
}
