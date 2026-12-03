import ImageCore
import SwiftUI
import XCTest
@testable import CaptureOneUI

/// Annotation strokes share the repair arrows' source/output geometry: points
/// are stored source-normalized and mapped through crop/rotation for display.
final class AnnotationGeometryMappingTests: XCTestCase {
    func testStrokesRoundTripThroughRotationMapping() {
        // A 90-degree rotation of a 100x50 source: the output swaps axes.
        let mapping = ICGeometryMapping(sourceSize: CGSize(width: 100, height: 50),
                                        rotationDegrees: 90)
        let canvas = CGSize(width: 300, height: 150)

        // The canvas center must map back to the source center.
        let canvasCenter = CGPoint(x: 150, y: 75)
        let stored = AnnotationsOverlayView.storedPoint(from: canvasCenter, canvas: canvas, mapping: mapping)
        let displayed = AnnotationsOverlayView.displayedPoint(from: stored, canvas: canvas, mapping: mapping)
        XCTAssertEqual(displayed.x, canvasCenter.x, accuracy: 0.5)
        XCTAssertEqual(displayed.y, canvasCenter.y, accuracy: 0.5)
    }

    func testCropShiftsStoredStrokesIntoTheVisibleOutput() {
        // A normalized crop covering the left half of the source: the output
        // shows only that half, so the source's midpoint appears at the edge.
        let mapping = ICGeometryMapping(sourceSize: CGSize(width: 100, height: 100),
                                        cropRect: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        let canvas = CGSize(width: 200, height: 400)

        let stored = CGPoint(x: 0.5, y: 0.5) // source midpoint
        let displayed = AnnotationsOverlayView.displayedPoint(from: stored, canvas: canvas, mapping: mapping)
        XCTAssertEqual(displayed.x, canvas.width, accuracy: 0.5)

        // The output's far corner maps back near the source's crop corner.
        let roundTrip = AnnotationsOverlayView.storedPoint(
            from: CGPoint(x: 0, y: 0), canvas: canvas, mapping: mapping
        )
        XCTAssertEqual(roundTrip.x, 0, accuracy: 0.01)
        XCTAssertEqual(roundTrip.y, 0, accuracy: 0.01)
    }

    func testNilMappingKeepsLegacyViewPixelStrokes() {
        let point = CGPoint(x: 42, y: 21)
        let stored = AnnotationsOverlayView.storedPoint(from: point, canvas: CGSize(width: 300, height: 150), mapping: nil)
        let displayed = AnnotationsOverlayView.displayedPoint(from: point, canvas: CGSize(width: 300, height: 150), mapping: nil)
        XCTAssertEqual(stored, point)
        XCTAssertEqual(displayed, point)
    }
}
