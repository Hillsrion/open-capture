import AppKit
import CoreGraphics
import ImageCore
import XCTest
@testable import CaptureOneUI

final class NativeRepairViewportProjectionTests: XCTestCase {
    private let centeredViewport = CGRect(x: 0, y: 0, width: 1, height: 1)

    func testActualCropFitsThenZoomsAndPansWithNativeRotationAndFlip() throws {
        let geometry = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 100, rawHeight: 80,
                                                             rotation: 90, flip: .horizontal))
        let crop = CGRect(x: 10, y: 25, width: 40, height: 20)
        let projection = try XCTUnwrap(NativeRepairViewportProjection(
            geometry: geometry, cropPixelRect: crop, viewerSize: CGSize(width: 300, height: 200), zoomLevel: 2,
            viewportRect: CGRect(x: 0.375, y: 0.125, width: 0.5, height: 0.5)
        ))

        // Base fit is 300x150, zoom doubles it, and viewer-relative pan is (-75, 50).
        XCTAssertEqual(projection.displayRect, CGRect(x: -225, y: 0, width: 600, height: 300))
        let raw = NativeCoverArrow.Point(x: 35, y: 52)
        let viewer = CGPoint(x: 45, y: 150)
        XCTAssertEqual(projection.topLeftCanvasPoint(fromViewerPoint: viewer), CGPoint(x: 28, y: 65))
        XCTAssertEqual(projection.rawPoint(fromViewerPoint: viewer), raw)
        XCTAssertEqual(projection.viewerPoint(fromRawPoint: CGPoint(x: 35, y: 52)), viewer)

        let outside = NativeCoverArrow.Point(x: 45, y: 22)
        let outsideViewer = CGPoint(x: 495, y: 0)
        XCTAssertEqual(projection.viewerPoint(fromRawPoint: CGPoint(x: 45, y: 22)), outsideViewer)
        XCTAssertEqual(projection.rawPoint(fromViewerPoint: outsideViewer), outside)
        XCTAssertEqual(projection.firstSourceHit(at: outsideViewer, arrows: [arrow(x: 45, y: 22)]), 0)
    }

    func testDragClampsToFullCanvasNotCropOrFitMargins() throws {
        let geometry = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 100, rawHeight: 80))
        let projection = try XCTUnwrap(NativeRepairViewportProjection(
            geometry: geometry, cropPixelRect: CGRect(x: 25, y: 20, width: 50, height: 30),
            viewerSize: CGSize(width: 100, height: 100), zoomLevel: 1, viewportRect: centeredViewport
        ))
        XCTAssertEqual(projection.displayRect, CGRect(x: 0, y: 20, width: 100, height: 60))

        let outsideCrop = CGPoint(x: -30, y: 95)
        XCTAssertEqual(projection.topLeftCanvasPoint(fromViewerPoint: outsideCrop, clampToCanvas: true),
                       CGPoint(x: 10, y: 67.5))
        XCTAssertEqual(projection.rawPoint(fromViewerPoint: outsideCrop, clampToCanvas: true),
                       NativeCoverArrow.Point(x: 10, y: 67.5))

        let bottomLeft = CGPoint(x: -100, y: 160)
        XCTAssertEqual(projection.rawPoint(fromViewerPoint: bottomLeft), NativeCoverArrow.Point(x: -25, y: 100))
        XCTAssertEqual(projection.rawPoint(fromViewerPoint: bottomLeft, clampToCanvas: true),
                       NativeCoverArrow.Point(x: 0, y: 80))

        let topRight = CGPoint(x: 200, y: -100)
        XCTAssertEqual(projection.topLeftCanvasPoint(fromViewerPoint: topRight, clampToCanvas: true),
                       CGPoint(x: 100, y: 0))
        XCTAssertEqual(projection.rawPoint(fromViewerPoint: topRight, clampToCanvas: true),
                       NativeCoverArrow.Point(x: 100, y: 0))
    }

    func testIntegerEdgeSpillIsDisplayedButDragUsesFloatCanvasBounds() throws {
        let geometry = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 100, rawHeight: 80, rotation: 45))
        let size = CGSize(width: geometry.canvasSize.width.rounded(.up), height: geometry.canvasSize.height.rounded(.up))
        let crop = CGRect(origin: .zero, size: size)
        let projection = try XCTUnwrap(NativeRepairViewportProjection(
            geometry: geometry, cropPixelRect: crop, viewerSize: size, zoomLevel: 1, viewportRect: centeredViewport
        ))

        XCTAssertEqual(projection.displayRect, crop)
        XCTAssertEqual(projection.topLeftCanvasPoint(fromViewerPoint: .zero),
                       CGPoint(x: 0, y: geometry.canvasSize.height - size.height))
        XCTAssertEqual(projection.topLeftCanvasPoint(fromViewerPoint: CGPoint(x: size.width, y: size.height),
                                                     clampToCanvas: true),
                       CGPoint(x: geometry.canvasSize.width, y: geometry.canvasSize.height))
        let raw = try XCTUnwrap(projection.rawPoint(fromViewerPoint: .zero, clampToCanvas: true))
        // This corner is in a rotation wedge. It must not be clamped in raw space.
        XCTAssertEqual(Float(bitPattern: raw.yBits), -50, accuracy: 0.0001)
    }

    func testSourceHitUsesInclusiveTwelveViewPointRadiusWithRawFloatBridge() throws {
        for zoom in [1.0, 2.0] {
            let projection = try identityProjection(zoom: zoom)
            let arrows = [arrow(x: 50, y: 50)]
            XCTAssertEqual(projection.firstSourceHit(at: CGPoint(x: 62, y: 50), arrows: arrows), 0)
            XCTAssertEqual(projection.firstSourceHit(at: CGPoint(x: 50, y: 62), arrows: arrows), 0)
            // Just outside in Double view coordinates, still on the boundary after Float32 conversion.
            XCTAssertEqual(projection.firstSourceHit(at: CGPoint(x: CGFloat(62).nextUp, y: 50), arrows: arrows), 0)
            XCTAssertNil(projection.firstSourceHit(at: CGPoint(x: 62.001, y: 50), arrows: arrows))
            XCTAssertNil(projection.firstSourceHit(at: CGPoint(x: 59, y: 59), arrows: arrows))
        }
    }

    func testFirstSourceHitUsesVectorOrderAndIgnoresDestinationAndLine() throws {
        let projection = try identityProjection()
        let first = arrow(x: 40, y: 50)
        let second = arrow(x: 50, y: 50)
        let invalid = arrow(x: .nan, y: 50)
        let pointer = CGPoint(x: 50, y: 50)
        XCTAssertEqual(projection.firstSourceHit(at: pointer, arrows: [first, second]), 0)
        XCTAssertEqual(projection.firstSourceHit(at: pointer, arrows: [invalid, second, first]), 1)
        XCTAssertNil(projection.firstSourceHit(at: CGPoint(x: 60, y: 50), arrows: [first]))
        XCTAssertNil(projection.firstSourceHit(at: CGPoint(x: 80, y: 50), arrows: [first]))
        XCTAssertNil(projection.firstSourceHit(at: pointer, arrows: []))
    }

    func testManualSourceRoundsInAppKitViewSpaceBeforeRawProjection() throws {
        let projection = try identityProjection(zoom: 2)
        // View (50.5, 49.5) in AppKit is (50.5, 50.5). Float32
        // ties round to (51,51) before both axes are inverse-zoomed.
        XCTAssertEqual(projection.rawManualSource(at: CGPoint(x: 50.5, y: 49.5)),
                       NativeCoverArrow.Point(x: 50.5, y: 49.5))
        XCTAssertNil(projection.rawManualSource(at: CGPoint(x: -1, y: 50)))
        XCTAssertNil(projection.rawManualSource(at: CGPoint(x: CGFloat.nan, y: 50)))
        let fitted = try identityProjection(zoom: 0.5)
        XCTAssertNil(fitted.rawManualSource(at: CGPoint(x: 10, y: 50)))
    }

    func testSourcePickRequiresExactOptionModifier() {
        XCTAssertTrue(NativeRepairSourcePickGesture.isSourceModifier(.option))
        XCTAssertTrue(NativeRepairSourcePickGesture.isSourceModifier(.init(rawValue: 0x80002)))
        for flags: NSEvent.ModifierFlags in [[], [.option, .shift], [.option, .command], [.option, .control]] {
            XCTAssertFalse(NativeRepairSourcePickGesture.isSourceModifier(flags))
        }
    }

    func testInvalidLayoutAndNonfinitePointsReturnNil() throws {
        let geometry = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 100, rawHeight: 100))
        let crop = CGRect(origin: .zero, size: geometry.canvasSize)
        for invalidCrop in [CGRect.zero, .null, .infinite, CGRect(x: 0, y: 0, width: -1, height: 10)] {
            XCTAssertNil(NativeRepairViewportProjection(geometry: geometry, cropPixelRect: invalidCrop,
                viewerSize: crop.size, zoomLevel: 1, viewportRect: centeredViewport))
        }
        for size in [CGSize.zero, CGSize(width: -1, height: 100), CGSize(width: CGFloat.infinity, height: 100)] {
            XCTAssertNil(NativeRepairViewportProjection(geometry: geometry, cropPixelRect: crop,
                viewerSize: size, zoomLevel: 1, viewportRect: centeredViewport))
        }
        for zoom in [0, -1, Double.nan, .infinity, .leastNonzeroMagnitude, .greatestFiniteMagnitude] {
            XCTAssertNil(NativeRepairViewportProjection(geometry: geometry, cropPixelRect: crop,
                viewerSize: crop.size, zoomLevel: zoom, viewportRect: centeredViewport))
        }
        XCTAssertNil(NativeRepairViewportProjection(geometry: geometry, cropPixelRect: crop, viewerSize: crop.size,
            zoomLevel: 1, viewportRect: CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1)))

        let projection = try identityProjection()
        let invalidPointer = CGPoint(x: CGFloat.infinity, y: 0)
        XCTAssertNil(projection.topLeftCanvasPoint(fromViewerPoint: invalidPointer, clampToCanvas: true))
        XCTAssertNil(projection.rawPoint(fromViewerPoint: CGPoint(x: CGFloat.greatestFiniteMagnitude, y: 0)))
        XCTAssertNil(projection.viewerPoint(fromRawPoint: CGPoint(x: CGFloat.nan, y: 0)))
        XCTAssertNil(projection.firstSourceHit(at: invalidPointer, arrows: [arrow(x: 50, y: 50)]))
    }

    func testNormalizedImageBridgeRoundTripsRawPixels() throws {
        // The mode-101 analysis space: normalized points over the full
        // canvas, origin top left, bridged through the same raw<->canvas
        // transform the viewer-point paths use.
        let projection = try identityProjection()
        // The raw pixel is the Cover's top-down scanline space: (10, 25)
        // raw is (0.10, 0.25) normalized on the identity 100x100 canvas.
        let raw = NativeCoverArrow.Point(x: 10, y: 25)
        let normalized = try XCTUnwrap(projection.normalizedImagePoint(fromRawPixel: raw))
        XCTAssertEqual(normalized.x, 0.10, accuracy: 1e-6)
        XCTAssertEqual(normalized.y, 0.25, accuracy: 1e-6)
        let roundTrip = try XCTUnwrap(projection.rawPixel(fromNormalizedImagePoint: normalized))
        XCTAssertEqual(roundTrip.x, raw.x, accuracy: 1e-4)
        XCTAssertEqual(roundTrip.y, raw.y, accuracy: 1e-4)
        XCTAssertEqual(projection.rawPixelSize, CGSize(width: 100, height: 100))
        // The bridge stays inside the image for edge pixels.
        let corner = try XCTUnwrap(projection.normalizedImagePoint(fromRawPixel: .init(x: 0, y: 0)))
        XCTAssertEqual(corner.x, 0, accuracy: 1e-6)
        XCTAssertEqual(corner.y, 0, accuracy: 1e-6)
        // Out-of-range points transform without clamping (the caller gates
        // on containsRawPixel); only non-finite inputs fail.
        XCTAssertNil(projection.normalizedImagePoint(fromRawPixel: .init(x: .infinity, y: 0)))
        XCTAssertNil(projection.rawPixel(fromNormalizedImagePoint: CGPoint(x: CGFloat.nan, y: 0.5)))
    }

    private func identityProjection(zoom: Double = 1) throws -> NativeRepairViewportProjection {
        let geometry = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 100, rawHeight: 100))
        return try XCTUnwrap(NativeRepairViewportProjection(
            geometry: geometry, cropPixelRect: CGRect(origin: .zero, size: geometry.canvasSize),
            viewerSize: geometry.canvasSize, zoomLevel: zoom, viewportRect: centeredViewport
        ))
    }

    private func arrow(x: Float, y: Float) -> NativeCoverArrow {
        NativeCoverArrow(rawType: 1, sourceXBits: x.bitPattern, sourceYBits: y.bitPattern,
                         destinationXBits: Float(80).bitPattern, destinationYBits: Float(50).bitPattern)
    }
}
