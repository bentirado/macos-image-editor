import XCTest
@testable import ImageEditor

/// Tests unsaved-change decisions for closing the window and quitting the app.
final class UnsavedChangesExitPolicyTests: XCTestCase {

    /// Verifies clean documents preserve the current no-prompt close and quit behavior.
    func testCleanDocumentCanCloseOrQuitWithoutDecision() {
        XCTAssertTrue(UnsavedChangesExitPolicy.shouldCloseWindow(
            hasUnsavedChanges: false,
            choice: nil
        ))
        XCTAssertTrue(UnsavedChangesExitPolicy.shouldQuitApplication(
            hasUnsavedChanges: false,
            choice: nil
        ))
    }

    /// Verifies Discard allows both window close and application quit.
    func testDiscardAllowsCloseAndQuit() {
        XCTAssertTrue(UnsavedChangesExitPolicy.shouldCloseWindow(
            hasUnsavedChanges: true,
            choice: .discard
        ))
        XCTAssertTrue(UnsavedChangesExitPolicy.shouldQuitApplication(
            hasUnsavedChanges: true,
            choice: .discard
        ))
    }

    /// Verifies Cancel keeps the current window open and prevents application termination.
    func testCancelKeepsWindowOpenAndPreventsQuit() {
        XCTAssertFalse(UnsavedChangesExitPolicy.shouldCloseWindow(
            hasUnsavedChanges: true,
            choice: .cancel
        ))
        XCTAssertFalse(UnsavedChangesExitPolicy.shouldQuitApplication(
            hasUnsavedChanges: true,
            choice: .cancel
        ))
    }

    /// Verifies Save allows close and quit only after the PNG write succeeds.
    func testSaveRequiresSuccessfulWriteForCloseAndQuit() {
        XCTAssertTrue(UnsavedChangesExitPolicy.shouldCloseWindow(
            hasUnsavedChanges: true,
            choice: .save,
            saveOutcome: .succeeded
        ))
        XCTAssertTrue(UnsavedChangesExitPolicy.shouldQuitApplication(
            hasUnsavedChanges: true,
            choice: .save,
            saveOutcome: .succeeded
        ))

        for unsuccessfulOutcome in [OpenImageReplacementPolicy.SaveOutcome.cancelled, .failed] {
            XCTAssertFalse(UnsavedChangesExitPolicy.shouldCloseWindow(
                hasUnsavedChanges: true,
                choice: .save,
                saveOutcome: unsuccessfulOutcome
            ))
            XCTAssertFalse(UnsavedChangesExitPolicy.shouldQuitApplication(
                hasUnsavedChanges: true,
                choice: .save,
                saveOutcome: unsuccessfulOutcome
            ))
        }
    }
}
