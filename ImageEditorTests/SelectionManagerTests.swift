import XCTest
import AppKit
@testable import ImageEditor

/// Tests creating, moving, resizing, and clearing selection state.
final class SelectionManagerTests: XCTestCase {

    /// Moving and resizing the outline preserves its normalized freehand shape.
    func testLassoBoundaryMovesAndResizesWithoutLosingShape() throws {
        let shape: SelectionShape = .lasso([CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1)])
        let manager = SelectionManager()
        manager.createSelection(x: 2, y: 3, width: 8, height: 8, shape: shape)
        manager.moveSelection(toX: 4, y: 5)
        let moved = try XCTUnwrap(manager.selection)
        XCTAssertEqual(moved.shape, shape)
        XCTAssertTrue(moved.contains(imagePoint: CGPoint(x: 5, y: 6)))
        XCTAssertFalse(moved.contains(imagePoint: CGPoint(x: 11, y: 12)))
        let resized = try XCTUnwrap(moved.resized(from: .bottomRight, to: CGPoint(x: 20, y: 21), maintainAspectRatio: true))
        XCTAssertEqual(resized.shape, shape)
        XCTAssertTrue(resized.contains(imagePoint: CGPoint(x: 6, y: 7)))
        XCTAssertFalse(resized.contains(imagePoint: CGPoint(x: 18, y: 19)))
    }
    
    func testCreateSelection() {
        // Arrange
        let manager = SelectionManager()
        
        // Act
        manager.createSelection(x: 50, y: 75, width: 200, height: 100)
        
        // Assert
        XCTAssertEqual(manager.selection?.x, 50)
        XCTAssertEqual(manager.selection?.y, 75)
        XCTAssertEqual(manager.selection?.geometry.width, 200)
    }
    
    func testMoveSelection() {
        // Arrange
        let manager = SelectionManager()
        
        // Act
        manager.createSelection(x: 50, y: 75, width: 200, height: 100)
        
        manager.moveSelection(toX: 100, y: 125)
        
        // Assert
        XCTAssertEqual(manager.selection?.x, 100)
        XCTAssertEqual(manager.selection?.y, 125)
        XCTAssertEqual(manager.selection?.geometry.width, 200)
        XCTAssertEqual(manager.selection?.geometry.height, 100)
    }

    /// Verifies that moving a selection keeps it within image bounds.
    func testMoveSelectionClampsToImageBounds() {
        let manager = SelectionManager()
        manager.createSelection(x: 50, y: 75, width: 200, height: 100)

        manager.moveSelection(
            toX: 500,
            y: 400,
            clampedToImageWidth: 300,
            height: 250
        )

        XCTAssertEqual(manager.selection?.x, 100)
        XCTAssertEqual(manager.selection?.y, 150)
        XCTAssertEqual(manager.selection?.geometry.width, 200)
        XCTAssertEqual(manager.selection?.geometry.height, 100)
    }

    /// Verifies that negative move positions clamp to the image origin.
    func testMoveSelectionClampsToImageOrigin() {
        let manager = SelectionManager()
        manager.createSelection(x: 50, y: 75, width: 200, height: 100)

        manager.moveSelection(
            toX: -20,
            y: -30,
            clampedToImageWidth: 300,
            height: 250
        )

        XCTAssertEqual(manager.selection?.x, 0)
        XCTAssertEqual(manager.selection?.y, 0)
    }
    
    func testClearSelection() {
        // Arrange
        let manager = SelectionManager()
        
        // Act
        manager.createSelection(x: 50, y: 75, width: 200, height: 100)
        
        manager.clearSelection()
        
        // Assert
        XCTAssertNil(manager.selection)
        
    }
    
    func testMoveWithoutExistingSelection() {
        // Arrange
        let manager = SelectionManager()
        
        // Act
        manager.moveSelection(toX: 100, y: 125)
        
        // Assert
        XCTAssertNil(manager.selection)
    }
    
    func testInvalidDimensionsDoNotReplaceExistingSelection() {
        // Arrange
        let manager = SelectionManager()
        
        manager.createSelection(x: 50, y: 75, width: 200, height: 100)
        
        // Act
        manager.createSelection(x: 0, y: 0, width: -100, height: 100)
        
        // Assert
        XCTAssertEqual(manager.selection?.x, 50)
        XCTAssertEqual(manager.selection?.y, 75)
        
    }
    
    func testResizeSelectionMaintainsAspectRatio() {
        // Arrange
        let manager = SelectionManager()
        
        manager.createSelection(x: 50, y: 75, width: 200, height: 100)
        
        // Act
        manager.resizeSelection(
            toWidth: 300,
            maintainAspectRatio: true
        )
        
        // Assert
        XCTAssertEqual(manager.selection?.x, 50)
        XCTAssertEqual(manager.selection?.y, 75)
        XCTAssertEqual(manager.selection?.geometry.width, 300)
        XCTAssertEqual(manager.selection?.geometry.height, 150)

    }

    /// Verifies that resizing changes dimensions while preserving the origin.
    func testResizeSelectionToDimensions() {
        let manager = SelectionManager()
        manager.createSelection(x: 50, y: 75, width: 200, height: 100)

        manager.resizeSelection(toWidth: 300, height: 150)

        XCTAssertEqual(manager.selection?.x, 50)
        XCTAssertEqual(manager.selection?.y, 75)
        XCTAssertEqual(manager.selection?.geometry.width, 300)
        XCTAssertEqual(manager.selection?.geometry.height, 150)
    }
    
    func testResizeSelectionWithoutAspectRatio() {
        // Arrange
        let manager = SelectionManager()
        
        manager.createSelection(x: 50, y: 75, width: 200, height: 100)
        
        // Act
        manager.resizeSelection(
            toWidth: 300,
            maintainAspectRatio: false
        )
        
        // Assert
        XCTAssertEqual(manager.selection?.geometry.width, 300)
        XCTAssertEqual(manager.selection?.geometry.height, 100)
    }
    
    func testResizeWithoutExistingSelection() {
        // Arrange
        let manager = SelectionManager()
        
        // Act
        manager.resizeSelection(
            toWidth: 300,
            maintainAspectRatio: true
        )
        
        // Assert
        XCTAssertNil(manager.selection)
    }
}
