import Foundation
import XCTest
@testable import ImageEditor

/// Tests choosing and remembering the destination for Save and Save As.
final class SaveDestinationPolicyTests: XCTestCase {

    /// Verifies Save asks for a destination when no successful output exists yet.
    func testSaveWithoutRememberedDestinationRequestsSaveAs() {
        XCTAssertEqual(
            SaveDestinationPolicy.action(isSaveAs: false, rememberedDestination: nil),
            .presentSaveAs
        )
    }

    /// Verifies Save writes directly to the last successfully selected PNG destination.
    func testSaveUsesRememberedDestination() {
        let destination = URL(fileURLWithPath: "/tmp/last-save.png")

        XCTAssertEqual(
            SaveDestinationPolicy.action(isSaveAs: false, rememberedDestination: destination),
            .writeTo(destination)
        )
    }

    /// Verifies Save As always asks for a new destination, even when one is remembered.
    func testSaveAsAlwaysRequestsDestinationSelection() {
        let destination = URL(fileURLWithPath: "/tmp/last-save.png")

        XCTAssertEqual(
            SaveDestinationPolicy.action(isSaveAs: true, rememberedDestination: destination),
            .presentSaveAs
        )
    }

    /// Verifies only a successful atomic-write outcome changes the remembered destination.
    func testOnlySuccessfulWriteUpdatesRememberedDestination() {
        let previous = URL(fileURLWithPath: "/tmp/previous.png")
        let chosen = URL(fileURLWithPath: "/tmp/chosen.png")

        XCTAssertEqual(
            SaveDestinationPolicy.destinationAfterWrite(
                to: chosen,
                outcome: .succeeded,
                previousDestination: previous
            ),
            chosen
        )
        XCTAssertEqual(
            SaveDestinationPolicy.destinationAfterWrite(
                to: chosen,
                outcome: .cancelled,
                previousDestination: previous
            ),
            previous
        )
        XCTAssertEqual(
            SaveDestinationPolicy.destinationAfterWrite(
                to: chosen,
                outcome: .failed,
                previousDestination: previous
            ),
            previous
        )
    }

    /// Verifies a canceled or failed first Save As does not establish a destination.
    func testCanceledOrFailedFirstSaveAsLeavesDestinationEmpty() {
        let chosen = URL(fileURLWithPath: "/tmp/chosen.png")

        XCTAssertNil(
            SaveDestinationPolicy.destinationAfterWrite(
                to: chosen,
                outcome: .cancelled,
                previousDestination: nil
            )
        )
        XCTAssertNil(
            SaveDestinationPolicy.destinationAfterWrite(
                to: chosen,
                outcome: .failed,
                previousDestination: nil
            )
        )
    }

    /// Verifies opening a different image discards the prior output destination.
    func testOpeningNewImageClearsRememberedDestination() {
        XCTAssertNil(SaveDestinationPolicy.destinationAfterOpeningNewImage())
    }
}
