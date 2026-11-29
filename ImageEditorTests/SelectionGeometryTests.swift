import XCTest
import AppKit
@testable import ImageEditor

/// Tests selection dimensions and boundary behavior.
final class SelectionGeometryTests: XCTestCase {

    func testResizeMaintainsAspectRatio() {

        // Arrange
        let selection = SelectionGeometry(width: 200, height: 100)!

        // Act
        let resized = selection.resized(toWidth: 300, maintainAspectRatio: true)

        // Assert
        XCTAssertEqual(resized?.width, 300)
        XCTAssertEqual(resized?.height, 150)
    }
    
    func testResizeWithoutMaintainingAspectRatio() {
        
        // Arrange
        let selection = SelectionGeometry(width: 200, height: 100)!
        
        // Act
        let resized = selection.resized(toWidth: 300, maintainAspectRatio: false)
        
        // Assert
        XCTAssertEqual(resized?.width, 300)
        XCTAssertEqual(resized?.height, 100)
    }

    /// Verifies that a ratio-locked resize fits inside the dragged dimensions.
    func testResizeWithAspectRatioFitsWithinRequestedDimensions() {
        let selection = SelectionGeometry(width: 200, height: 100)!

        let resized = selection.resized(
            toWidth: 500,
            height: 200,
            maintainAspectRatio: true
        )

        XCTAssertEqual(resized?.width, 400)
        XCTAssertEqual(resized?.height, 200)
    }
    
    func testRejectsZeroHeight() {
        
        // Arrange
        let selection = SelectionGeometry(width: 200, height: 0)
        
        // Assert
        XCTAssertNil(selection)
    }
    
    func testResizeRejectsNegativeWidth() {
        
        // Arrange
        let selection = SelectionGeometry(width: -200, height: 100)
        
        // Assert
        XCTAssertNil(selection)
    }
    
    func testResizeRejectsNegativeHeight() {
        
        // Arrange
        let selection = SelectionGeometry(width: 200, height: -100)
        
        // Assert
        XCTAssertNil(selection)
    }
    
    func testRejectsInfiniteWidth() {
         
        // Arrange
        let selection = SelectionGeometry(width: .infinity, height: 100)
        
        // Assert
        XCTAssertNil(selection)
    }
    
    func testRejectsInfiniteResizeWidth() {
        
        // Arrange
        let selection = SelectionGeometry(width: 200, height: 100)!
        
        // Act
        let resized = selection.resized(toWidth: .infinity, maintainAspectRatio: true)
        
        // Assert
        XCTAssertNil(resized)
    }
    
    func testRejectsNaNHeight () {
        
        // Arrange
        let selection = SelectionGeometry(width: 200, height: .nan)
        
        // Assert
        XCTAssertNil(selection)
    }
    
    func testRejectsNaNResizeWidth() {
        
        // Arrange
        let selection = SelectionGeometry(width: 200, height: 100)!
        
        // Act
        let resized = selection.resized(toWidth: .nan, maintainAspectRatio: true)
        
        // Assert
        XCTAssertNil(resized)
    }
    
    func testSelectionStoresPositionAndGeometry() {
        
        // Arrange
        let geometry = SelectionGeometry(width: 200, height: 100)!
        
        let selection = Selection(x: 50, y: 75, geometry: geometry)
        
        // AssertDone
        XCTAssertEqual(selection.x, 50)
        XCTAssertEqual(selection.y, 75)
        XCTAssertEqual(selection.geometry.width, 200)
        XCTAssertEqual(selection.geometry.height, 100)
    }

    /// Verifies that hit-testing includes the selection's edges.
    func testSelectionContainsImagePointsWithinInclusiveBounds() {
        let selection = Selection(
            x: 50,
            y: 75,
            geometry: SelectionGeometry(width: 200, height: 100)!
        )

        XCTAssertTrue(selection.contains(imagePoint: CGPoint(x: 50, y: 75)))
        XCTAssertTrue(selection.contains(imagePoint: CGPoint(x: 150, y: 125)))
        XCTAssertTrue(selection.contains(imagePoint: CGPoint(x: 250, y: 175)))
        XCTAssertFalse(selection.contains(imagePoint: CGPoint(x: 251, y: 175)))
    }

    /// Verifies that resizing from the top-left keeps the opposite corner fixed.
    func testResizeFromTopLeftKeepsBottomRightAnchorFixed() {
        let selection = Selection(
            x: 40,
            y: 30,
            geometry: SelectionGeometry(width: 80, height: 40)!
        )

        let resized = selection.resized(
            from: .topLeft,
            to: CGPoint(x: 20, y: 10),
            maintainAspectRatio: false
        )

        XCTAssertEqual(resized?.x, 20)
        XCTAssertEqual(resized?.y, 10)
        XCTAssertEqual(resized?.geometry.width, 100)
        XCTAssertEqual(resized?.geometry.height, 60)
    }

    /// Verifies that resizing from the top-right keeps the opposite corner fixed.
    func testResizeFromTopRightKeepsBottomLeftAnchorFixed() {
        let selection = Selection(
            x: 40,
            y: 30,
            geometry: SelectionGeometry(width: 80, height: 40)!
        )

        let resized = selection.resized(
            from: .topRight,
            to: CGPoint(x: 150, y: 10),
            maintainAspectRatio: false
        )

        XCTAssertEqual(resized?.x, 40)
        XCTAssertEqual(resized?.y, 10)
        XCTAssertEqual(resized?.geometry.width, 110)
        XCTAssertEqual(resized?.geometry.height, 60)
    }

    /// Verifies that Shift-style ratio locking preserves the opposite corner.
    func testRatioLockedCornerResizeKeepsOppositeCornerFixed() {
        let selection = Selection(
            x: 40,
            y: 30,
            geometry: SelectionGeometry(width: 80, height: 40)!
        )

        let resized = selection.resized(
            from: .topRight,
            to: CGPoint(x: 160, y: 0),
            maintainAspectRatio: true
        )

        XCTAssertEqual(resized?.x, 40)
        XCTAssertEqual(resized?.y, 10)
        XCTAssertEqual(resized?.geometry.width, 120)
        XCTAssertEqual(resized?.geometry.height, 60)
    }

    /// Verifies that resizing from the bottom-left keeps the opposite corner fixed.
    func testResizeFromBottomLeftKeepsTopRightAnchorFixed() {
        let selection = Selection(
            x: 40,
            y: 30,
            geometry: SelectionGeometry(width: 80, height: 40)!
        )

        let resized = selection.resized(
            from: .bottomLeft,
            to: CGPoint(x: 20, y: 100),
            maintainAspectRatio: false
        )

        XCTAssertEqual(resized?.x, 20)
        XCTAssertEqual(resized?.y, 30)
        XCTAssertEqual(resized?.geometry.width, 100)
        XCTAssertEqual(resized?.geometry.height, 70)
    }

    /// Verifies that resizing rejects crossing the fixed opposite corner.
    func testResizeRejectsCrossingOppositeCorner() {
        let selection = Selection(
            x: 40,
            y: 30,
            geometry: SelectionGeometry(width: 80, height: 40)!
        )

        XCTAssertNil(
            selection.resized(
                from: .bottomRight,
                to: CGPoint(x: 20, y: 100),
                maintainAspectRatio: false
            )
        )
    }
    
}
