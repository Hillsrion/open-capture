import XCTest
import CoreGraphics
import AppCoreShared
import ImageCore
@testable import CaptureOneUI

final class GradientMaskViewerGeometryTests: XCTestCase {
    private let sourceSize = CGSize(width: 6000, height: 4000)
    private let viewerSize = CGSize(width: 1100, height: 760)

    private func geometry(mapping: ICGeometryMapping? = nil, zoom: Double = 1,
                          viewport: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) throws -> GradientMaskViewerGeometry {
        try XCTUnwrap(GradientMaskViewerGeometry(mapping: mapping ?? ICGeometryMapping(sourceSize: sourceSize),
                                                 viewerSize: viewerSize, zoomLevel: zoom, viewportRect: viewport))
    }

    private func assertPoint(_ actual: CGPoint, _ expected: CGPoint, accuracy: CGFloat = 0.000001,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.x, expected.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: accuracy, file: file, line: line)
    }

    func testFitMarginsAreNotSourceHits() throws {
        let g = try geometry()
        XCTAssertGreaterThan(g.displayRect.minY, 0)
        XCTAssertNil(g.sourcePoint(CGPoint(x: 550, y: 2), requireImageHit: true))
        assertPoint(try XCTUnwrap(g.viewerPoint(.zero)), g.displayRect.origin)
        assertPoint(try XCTUnwrap(g.sourcePoint(CGPoint(x: 550, y: 380), requireImageHit: true)),
                    CGPoint(x: 0.5, y: 0.5))
    }

    func testBijectionAndImageCoreAgreementWithCropKeystoneRotationFlipsAndZoom() throws {
        for rotation in [0.0, 37.0, 90.0] {
            for flipX in [false, true] {
                for flipY in [false, true] {
                    for keystone in [false, true] {
                        let mapping = ICGeometryMapping(sourceSize: sourceSize, rotationDegrees: rotation,
                            cropRect: CGRect(x: 0.12, y: 0.16, width: 0.62, height: 0.65),
                            flipHorizontal: flipX, flipVertical: flipY,
                            keystoneTiltX: keystone ? 13 : 0, keystoneTiltY: keystone ? -17 : 0,
                            keystoneAmount: 73, keystoneAspect: keystone ? 12 : 0,
                            keystoneSkew: keystone ? 7 : 0, keystoneFocalLength: 42)
                        for zoom in [0.5, 1.0, 2.4] {
                            let viewport = CGRect(x: 0.17, y: 0.23, width: 0.4, height: 0.3)
                            let g = try geometry(mapping: mapping, zoom: zoom, viewport: viewport)
                            var compared = 0
                            for y in 1..<5 {
                                for x in 1..<5 {
                                    let output = CGPoint(x: CGFloat(x) / 5, y: CGFloat(y) / 5)
                                    guard let source = mapping.sourceNormalizedPoint(fromOutputNormalizedPoint: output) else { continue }
                                    assertPoint(try XCTUnwrap(mapping.unclippedSourceNormalizedPoint(fromOutputNormalizedPoint: output)), source)
                                    assertPoint(try XCTUnwrap(mapping.unclippedOutputNormalizedPoint(fromSourceNormalizedPoint: source)), output)
                                    assertPoint(try XCTUnwrap(mapping.outputNormalizedPoint(fromSourceNormalizedPoint: source)), output)
                                    let base = CGPoint(x: g.displayRect.minX + output.x * g.displayRect.width,
                                                       y: g.displayRect.minY + output.y * g.displayRect.height)
                                    let expected = CGPoint(x: viewerSize.width / 2 + (base.x - viewerSize.width / 2) * zoom + g.offset.x,
                                                           y: viewerSize.height / 2 + (base.y - viewerSize.height / 2) * zoom + g.offset.y)
                                    let viewer = try XCTUnwrap(g.viewerPoint(source))
                                    assertPoint(viewer, expected, accuracy: 0.00001)
                                    assertPoint(try XCTUnwrap(g.sourcePoint(viewer)), source)
                                    assertPoint(try XCTUnwrap(g.sourcePoint(viewer, requireImageHit: true)), source)
                                    compared += 1
                                }
                            }
                            XCTAssertGreaterThan(compared, 3)
                        }
                    }
                }
            }
        }
    }

    func testUnclippedStoredPointsAndCroppedHandlesAreNotClamped() throws {
        let mapping = ICGeometryMapping(sourceSize: sourceSize, rotationDegrees: 19,
            cropRect: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6), flipHorizontal: true,
            keystoneTiltX: 11, keystoneTiltY: -8)
        let g = try geometry(mapping: mapping, zoom: 1.8)
        for source in [CGPoint(x: -0.2, y: 0.4), CGPoint(x: 1.2, y: 0.7), CGPoint(x: 0.05, y: 0.05)] {
            XCTAssertNil(mapping.outputNormalizedPoint(fromSourceNormalizedPoint: source))
            let output = try XCTUnwrap(mapping.unclippedOutputNormalizedPoint(fromSourceNormalizedPoint: source))
            assertPoint(try XCTUnwrap(mapping.unclippedSourceNormalizedPoint(fromOutputNormalizedPoint: output)), source)
            let viewer = try XCTUnwrap(g.viewerPoint(source))
            assertPoint(try XCTUnwrap(g.sourcePoint(viewer)), source)
            XCTAssertNil(g.sourcePoint(viewer, requireImageHit: true))
        }
    }

    func testRotationWedgesRejectNewDrawing() throws {
        let mapping = ICGeometryMapping(sourceSize: sourceSize, rotationDegrees: 45)
        let g = try geometry(mapping: mapping)
        let viewer = CGPoint(x: g.displayRect.minX + 1, y: g.displayRect.minY + 1)
        XCTAssertNil(g.sourcePoint(viewer, requireImageHit: true))
        XCTAssertNotNil(g.sourcePoint(viewer))
    }

    func testInvalidViewerAndZeroZoomDoNotCreateGeometry() {
        let mapping = ICGeometryMapping(sourceSize: sourceSize)
        let viewport = CGRect(x: 0, y: 0, width: 1, height: 1)
        XCTAssertNil(GradientMaskViewerGeometry(mapping: mapping, viewerSize: .zero, zoomLevel: 1, viewportRect: viewport))
        XCTAssertNil(GradientMaskViewerGeometry(mapping: mapping, viewerSize: viewerSize, zoomLevel: 0, viewportRect: viewport))
    }

    func testTinyRotatedCropProjectsExactlyWithoutSampling() throws {
        let mapping = ICGeometryMapping(sourceSize: sourceSize, rotationDegrees: 37,
            cropRect: CGRect(x: 0.5, y: 0.5, width: 0.00000001, height: 0.00000001),
            flipHorizontal: true, flipVertical: true, keystoneTiltX: 13, keystoneTiltY: -17,
            keystoneAspect: 12, keystoneSkew: 7)
        XCTAssertLessThanOrEqual(mapping.outputSize.width, 2)
        XCTAssertLessThanOrEqual(mapping.outputSize.height, 2)
        let g = try geometry(mapping: mapping, zoom: 2.4,
                             viewport: CGRect(x: 0.17, y: 0.23, width: 0.4, height: 0.3))
        for output in [CGPoint.zero, CGPoint(x: 0.25, y: 0.75), CGPoint(x: 1, y: 1)] {
            let source = try XCTUnwrap(mapping.unclippedSourceNormalizedPoint(fromOutputNormalizedPoint: output))
            assertPoint(try XCTUnwrap(mapping.sourceNormalizedPoint(fromOutputNormalizedPoint: output)), source)
            assertPoint(try XCTUnwrap(mapping.unclippedOutputNormalizedPoint(fromSourceNormalizedPoint: source)), output)
            let base = CGPoint(x: g.displayRect.minX + output.x * g.displayRect.width,
                               y: g.displayRect.minY + output.y * g.displayRect.height)
            let expected = CGPoint(x: viewerSize.width / 2 + (base.x - viewerSize.width / 2) * g.zoom + g.offset.x,
                                   y: viewerSize.height / 2 + (base.y - viewerSize.height / 2) * g.zoom + g.offset.y)
            let viewer = try XCTUnwrap(g.viewerPoint(source))
            assertPoint(viewer, expected, accuracy: 0.00001)
            assertPoint(try XCTUnwrap(g.sourcePoint(viewer)), source)
        }
        let linear = LinearGradientMask(start: CGPoint(x: -0.2, y: 0.4), end: CGPoint(x: 1.2, y: 0.6))
        let handle = try XCTUnwrap(g.viewerPoint(linear.start))
        assertPoint(try XCTUnwrap(g.sourcePoint(handle)), linear.start)
        XCTAssertEqual(g.linearHandle(at: handle, gradient: linear), .start)
        XCTAssertNil(g.sourcePoint(handle, requireImageHit: true))
    }

    func testTinyCropEntirelyInEmptyRotationWedgeStillHasProjection() throws {
        let mapping = ICGeometryMapping(sourceSize: sourceSize, rotationDegrees: 45,
            cropRect: CGRect(x: 0, y: 0, width: 0.00000001, height: 0.00000001))
        let g = try geometry(mapping: mapping, zoom: 1.8)
        let output = CGPoint(x: 0.5, y: 0.5)
        XCTAssertNil(mapping.sourceNormalizedPoint(fromOutputNormalizedPoint: output))
        let source = try XCTUnwrap(mapping.unclippedSourceNormalizedPoint(fromOutputNormalizedPoint: output))
        XCTAssertTrue(source.x < 0 || source.x > 1 || source.y < 0 || source.y > 1)
        assertPoint(try XCTUnwrap(mapping.unclippedOutputNormalizedPoint(fromSourceNormalizedPoint: source)), output)
        let viewer = try XCTUnwrap(g.viewerPoint(source))
        assertPoint(try XCTUnwrap(g.sourcePoint(viewer)), source)
        XCTAssertNil(g.sourcePoint(viewer, requireImageHit: true))
        XCTAssertNotNil(g.viewerPoint(CGPoint(x: 0.5, y: 0.5)))
    }

    func testUnclippedAPIsRejectNonfiniteAndOverflowCoordinates() throws {
        let mapping = ICGeometryMapping(sourceSize: sourceSize, rotationDegrees: 19, keystoneTiltY: 14)
        let g = try geometry(mapping: mapping)
        let invalid: [CGPoint] = [CGPoint(x: CGFloat.nan, y: 0.5), CGPoint(x: 0.5, y: CGFloat.nan),
            CGPoint(x: CGFloat.infinity, y: 0.5), CGPoint(x: 0.5, y: -CGFloat.infinity),
            CGPoint(x: CGFloat.greatestFiniteMagnitude, y: CGFloat.greatestFiniteMagnitude)]
        for point in invalid {
            XCTAssertNil(mapping.unclippedOutputNormalizedPoint(fromSourceNormalizedPoint: point))
            XCTAssertNil(mapping.unclippedSourceNormalizedPoint(fromOutputNormalizedPoint: point))
            XCTAssertNil(g.viewerPoint(point))
            XCTAssertNil(g.sourcePoint(point))
        }
    }

    func testUnclippedAPIsRejectProjectiveHorizonsWithoutIdentityFallback() throws {
        let mapping = ICGeometryMapping(sourceSize: sourceSize, keystoneTiltY: 45)
        // With only Y tilt, depth = -sin(tilt) * (x - 0.5) * source aspect.
        // The forward horizon is where focal + depth = 0.
        let focal: CGFloat = 35.0 / 24
        let horizonX = 0.5 + focal / (sin(CGFloat.pi / 4) * sourceSize.width / sourceSize.height)
        XCTAssertNil(mapping.unclippedOutputNormalizedPoint(fromSourceNormalizedPoint: CGPoint(x: horizonX, y: 0.5)))
        XCTAssertNil(mapping.unclippedOutputNormalizedPoint(fromSourceNormalizedPoint: CGPoint(x: horizonX + 0.0000000001, y: 0.5)))
        // A finite forward image of a very distant source lies near the inverse horizon.
        let vanishing = try XCTUnwrap(mapping.unclippedOutputNormalizedPoint(fromSourceNormalizedPoint: CGPoint(x: 1e12, y: 0.5)))
        XCTAssertNil(mapping.unclippedSourceNormalizedPoint(fromOutputNormalizedPoint: vanishing))
        for x in [horizonX - 0.01, horizonX + 0.01] {
            let source = CGPoint(x: x, y: 0.5)
            let output = try XCTUnwrap(mapping.unclippedOutputNormalizedPoint(fromSourceNormalizedPoint: source))
            assertPoint(try XCTUnwrap(mapping.unclippedSourceNormalizedPoint(fromOutputNormalizedPoint: output)), source)
        }
    }

    func testClippedAPIsKeepSourceCropBoundsAndPixelEdgeTolerance() throws {
        let identity = ICGeometryMapping(sourceSize: sourceSize)
        // The existing output query accepts a millionth-pixel crop-edge tolerance,
        // then clamps; the explicit projection returns the actual negative coordinate.
        let nearEdge = CGPoint(x: -0.5e-6 / sourceSize.width, y: 0.5)
        let source = try XCTUnwrap(identity.unclippedSourceNormalizedPoint(fromOutputNormalizedPoint: nearEdge))
        XCTAssertLessThan(source.x, 0)
        XCTAssertNil(identity.sourceNormalizedPoint(fromOutputNormalizedPoint: nearEdge))
        XCTAssertNil(identity.outputNormalizedPoint(fromSourceNormalizedPoint: source))
        let flipped = ICGeometryMapping(sourceSize: sourceSize, flipHorizontal: true)
        let nearFlippedEdge = CGPoint(x: 0.5e-6 / sourceSize.width, y: 0.5)
        assertPoint(try XCTUnwrap(flipped.outputNormalizedPoint(fromSourceNormalizedPoint: nearFlippedEdge)),
                    CGPoint(x: 1 - nearFlippedEdge.x, y: 0.5))
        let cropped = ICGeometryMapping(sourceSize: sourceSize,
            cropRect: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        XCTAssertNil(cropped.outputNormalizedPoint(fromSourceNormalizedPoint: CGPoint(x: 0.1, y: 0.5)))
        let outside = try XCTUnwrap(cropped.unclippedOutputNormalizedPoint(fromSourceNormalizedPoint: CGPoint(x: 0.1, y: 0.5)))
        XCTAssertLessThan(outside.x, 0)
        let edge = CGPoint(x: 0.25 - 0.5e-6 / sourceSize.width, y: 0.5)
        assertPoint(try XCTUnwrap(cropped.outputNormalizedPoint(fromSourceNormalizedPoint: edge)), CGPoint(x: 0, y: 0.5))
        XCTAssertLessThan(try XCTUnwrap(cropped.unclippedOutputNormalizedPoint(fromSourceNormalizedPoint: edge)).x, 0)
    }

    func testLinearCreationKeepsNativeOrientationAndCenteredOption() throws {
        let g = try geometry()
        let anchor = CGPoint(x: 0.3, y: 0.4), end = CGPoint(x: 0.7, y: 0.6)
        let regular = g.newLinear(from: anchor, to: end, centered: false, snap: false)
        assertPoint(regular.start, anchor)
        assertPoint(regular.end, end)
        assertPoint(regular.middle, CGPoint(x: 0.5, y: 0.5))
        let centered = g.newLinear(from: anchor, to: end, centered: true, snap: false)
        assertPoint(centered.middle, anchor)
        assertPoint(centered.start, CGPoint(x: -0.1, y: 0.2))
        assertPoint(centered.end, end)
    }

    func testShiftUsesSourcePixelAspectNotNormalizedSquare() throws {
        let g = try geometry()
        let anchor = CGPoint(x: 0.2, y: 0.2)
        let snapped = g.snapped(CGPoint(x: 0.4, y: 0.45), about: anchor)
        let dx = (snapped.x - anchor.x) * sourceSize.width
        let dy = (snapped.y - anchor.y) * sourceSize.height
        XCTAssertEqual(dx, dy, accuracy: 0.000001)
        let radial = g.newRadial(from: anchor, to: CGPoint(x: 0.4, y: 0.45), centered: false, circle: true)
        XCTAssertEqual(radial.radius.width * sourceSize.width, radial.radius.height * sourceSize.height, accuracy: 0.000001)
        assertPoint(radial.center, CGPoint(x: 0.3, y: 0.35))
    }

    /// THE MEASURED BOUNDARY DRAG (Main feedMoveGradientStopLineOperation
    /// 0x1013b85c4 / feedMoveGradientStartLineOperation 0x1013b8c3c): the
    /// boundary slides ALONG the gradient axis by the drag's axis-projected
    /// component; the opposite boundary NEVER moves (no mirror); default
    /// keeps the middle's FRACTION, Option anchors the middle absolutely.
    func testLinearBoundarySlidesAlongTheAxisAndNeverMirrors() throws {
        let g = try geometry()
        let initial = LinearGradientMask(start: CGPoint(x: 0.2, y: 0.3), end: CGPoint(x: 0.6, y: 0.5))
        // The drag's axis component: pixels a=(1200,1200) b=(3600,2000),
        // drag=(-1800,400), projected=-0.625 -> the start slides to (-0.05, 0.175).
        let edited = g.editLinear(initial, handle: .start, from: initial.start,
                                  to: CGPoint(x: -0.1, y: 0.4), alternate: false, snap: false)
        assertPoint(edited.start, CGPoint(x: -0.05, y: 0.175))
        assertPoint(edited.end, initial.end)
        // The original middle's fraction (0.5) is preserved: the middle slides
        // proportionally with the moved start.
        assertPoint(edited.middle, CGPoint(x: 0.275, y: 0.3375))
        XCTAssertFalse(edited.isAsymmetrical)
        // A drag PERPENDICULAR to the axis has no axis component: pixel
        // delta (-2400, 7200) dots to zero with the axis (2400, 800), so the
        // boundary cannot move off its line.
        let perpendicular = g.editLinear(initial, handle: .start, from: initial.start,
                                          to: CGPoint(x: -0.2, y: 2.1), alternate: false, snap: false)
        assertPoint(perpendicular.start, initial.start)
        assertPoint(perpendicular.end, initial.end)
        // Option anchors the middle: the end slides, the middle keeps its
        // absolute position and the weight re-derives (asymmetric).
        let anchored = g.editLinear(initial, handle: .end, from: initial.end,
                                    to: CGPoint(x: 0.8, y: 0.8), alternate: true, snap: false)
        assertPoint(anchored.start, initial.start)
        assertPoint(anchored.end, CGPoint(x: 0.84, y: 0.62))
        assertPoint(anchored.middle, initial.middle)
        XCTAssertTrue(anchored.isAsymmetrical)
        // THE MEASURED BAND PAN (feedPanLinearOperation): a drag between the
        // two boundary lines translates the whole gradient.
        let translated = g.editLinear(initial, handle: .band, from: CGPoint(x: 0.3, y: 0.45),
                                      to: CGPoint(x: 0.4, y: 0.65), alternate: true, snap: false)
        assertPoint(translated.start, CGPoint(x: 0.3, y: 0.5))
        assertPoint(translated.end, CGPoint(x: 0.7, y: 0.7))
        assertPoint(translated.middle, CGPoint(x: 0.5, y: 0.6))
    }

    /// The measured END-line Option clamp (feedMoveGradientStartLineOperation
    /// 0x1013b8f70: weight = 1 - dist(middle, start)/dist(newEnd, start),
    /// fcsel-clamped below at 0): once the middle falls beyond the moved END,
    /// the weight clamps and the middle lands ON the moved END.
    func testLinearEndOptionClampsTheAnchoredMiddleOntoTheMovedEnd() throws {
        let g = try geometry()
        var initial = LinearGradientMask(start: CGPoint(x: 0.2, y: 0.3), end: CGPoint(x: 0.6, y: 0.5),
                                         middle: CGPoint(x: 0.45, y: 0.425))
        initial.isAsymmetrical = true
        // Drag the END far toward the START, past the anchored middle:
        // pixels a=(1200,1200) b=(3600,2000), drag=(-1500,-1500) ->
        // projected=-0.75 -> the end lands at (1800, 1400) = (0.3, 0.35),
        // closer to the start (dist 632) than the middle (2700,1700) is
        // (dist 1581).
        let clamped = g.editLinear(initial, handle: .end, from: initial.end,
                                   to: CGPoint(x: 0.35, y: 0.125), alternate: true, snap: false)
        assertPoint(clamped.start, initial.start)
        assertPoint(clamped.end, CGPoint(x: 0.3, y: 0.35))
        assertPoint(clamped.middle, clamped.end)
        XCTAssertTrue(clamped.isAsymmetrical)
    }

    /// THE MEASURED SHIFT ANCHOR (the shift branches of
    /// feedMoveGradientStopLine/StartLineOperation): the weighted middle stays
    /// ABSOLUTELY fixed while the dragged boundary slides along the axis and
    /// the OPPOSITE boundary compensates by -(w / (1 - w)) (or the mirror) of
    /// the projected slide. The middle and the weight are untouched - the old
    /// invented 45-degree boundary snap is gone.
    func testLinearShiftAnchorsTheMiddleAndCompensatesTheOppositeBoundary() throws {
        let g = try geometry()
        let initial = LinearGradientMask(start: CGPoint(x: 0.2, y: 0.3), end: CGPoint(x: 0.6, y: 0.5),
                                         middle: CGPoint(x: 0.3, y: 0.35))
        // The middle sits at w = 0.75 from the END, so dragging the START by
        // the projected -0.625 (pixels (1200,1200) -> (-300,700), slide
        // (-1500,-500)) moves the END by -3x that slide:
        // (3600,2000) + (4500,1500) = (8100,3500) = (1.35, 0.875).
        let shifted = g.editLinear(initial, handle: .start, from: initial.start,
                                   to: CGPoint(x: -0.1, y: 0.4), alternate: true, snap: true)
        assertPoint(shifted.start, CGPoint(x: -0.05, y: 0.175))
        assertPoint(shifted.end, CGPoint(x: 1.35, y: 0.875))
        assertPoint(shifted.middle, initial.middle)
        XCTAssertEqual(shifted.isAsymmetrical, initial.isAsymmetrical)
        // Dragging the END by the projected 0.6 (slide (1440,480)) moves the
        // START by -((1 - w) / w) = -1/3 of the slide:
        // (1200,1200) - (480,160) = (720,1040) = (0.12, 0.26).
        let mirrored = g.editLinear(initial, handle: .end, from: initial.end,
                                    to: CGPoint(x: 0.8, y: 0.8), alternate: false, snap: true)
        assertPoint(mirrored.end, CGPoint(x: 0.84, y: 0.62))
        assertPoint(mirrored.start, CGPoint(x: 0.12, y: 0.26))
        assertPoint(mirrored.middle, initial.middle)
        // A symmetric middle (w = 0.5) halves into a mirrored slide.
        let symmetric = LinearGradientMask(start: CGPoint(x: 0.2, y: 0.3), end: CGPoint(x: 0.6, y: 0.5))
        let half = g.editLinear(symmetric, handle: .start, from: symmetric.start,
                                to: CGPoint(x: -0.1, y: 0.4), alternate: false, snap: true)
        assertPoint(half.start, CGPoint(x: -0.05, y: 0.175))
        assertPoint(half.end, CGPoint(x: 0.85, y: 0.625))
        assertPoint(half.middle, symmetric.middle)
        XCTAssertFalse(half.isAsymmetrical)
    }

    /// THE MEASURED STOP-LINE OPTION CLAMP (feedMoveGradientStopLineOperation
    /// 0x1013b892c): the weight re-derives as |middle - p1| / |p2' - p1|
    /// clamped to [0, 1] - once the dragged START crosses inside the anchored
    /// middle, the middle lands ON the moved START.
    func testLinearStartOptionClampsTheAnchoredMiddleOntoTheMovedStart() throws {
        let g = try geometry()
        var initial = LinearGradientMask(start: CGPoint(x: 0.2, y: 0.3), end: CGPoint(x: 0.6, y: 0.5),
                                          middle: CGPoint(x: 0.45, y: 0.425))
        initial.isAsymmetrical = true
        // Drag the START toward the END: the projected slide is exactly 0.75,
        // so the moved start (3000,1800) = (0.5, 0.45) is closer to the end
        // (dist 632) than the anchored middle (2700,1700) is (dist 949).
        let clamped = g.editLinear(initial, handle: .start, from: initial.start,
                                   to: CGPoint(x: 0.5, y: 0.45), alternate: true, snap: false)
        assertPoint(clamped.start, CGPoint(x: 0.5, y: 0.45))
        assertPoint(clamped.end, initial.end)
        assertPoint(clamped.middle, clamped.start)
        XCTAssertTrue(clamped.isAsymmetrical)
    }

    /// THE MEASURED MIDDLE-LINE ROTATION (feedRotateGradientOperation
    /// 0x1013b8990): the middle-line drag rotates BOTH boundaries about the
    /// weighted middle by the pointer's angular sweep, and Shift snaps the
    /// on-screen direction to 45-degree multiples.
    func testLinearMiddleLineRotatesBothBoundariesAboutTheMiddle() throws {
        let g = try geometry()
        let initial = LinearGradientMask(start: CGPoint(x: 0.2, y: 0.5), end: CGPoint(x: 0.8, y: 0.5))
        // A 30-degree sweep about the middle (3000,2000): the pointer at
        // (3000 + 600*sqrt(3)/2, 2000 + 300).
        let to = g.normalized(CGPoint(x: 3000 + 300 * 3.0.squareRoot(), y: 2300))
        let rotated = g.editLinear(initial, handle: .middle, from: initial.middle,
                                   to: to, alternate: true, snap: false)
        assertPoint(rotated.middle, initial.middle)
        let axis = g.pixels(CGPoint(x: rotated.end.x - rotated.start.x, y: rotated.end.y - rotated.start.y))
        XCTAssertEqual(atan2(axis.y, axis.x), .pi / 6, accuracy: 0.000001)
        XCTAssertEqual(hypot(axis.x, axis.y), 3600, accuracy: 0.000001)
        XCTAssertEqual(g.pixels(rotated.start).x, 1441.155, accuracy: 0.001)
        XCTAssertEqual(g.pixels(rotated.start).y, 1100, accuracy: 0.001)
        // The same 30-degree sweep with Shift snaps the result to 45 degrees.
        let snapped = g.editLinear(initial, handle: .middle, from: initial.middle,
                                   to: to, alternate: false, snap: true)
        let snappedAxis = g.pixels(CGPoint(x: snapped.end.x - snapped.start.x, y: snapped.end.y - snapped.start.y))
        XCTAssertEqual(atan2(snappedAxis.y, snappedAxis.x), .pi / 4, accuracy: 0.000001)
        assertPoint(snapped.middle, initial.middle)
    }

    func testStationaryLinearHandlesPreserveAsymmetricGeometryWithEveryModifier() throws {
        let g = try geometry()
        var initial = LinearGradientMask(start: CGPoint(x: 0.2, y: 0.3), end: CGPoint(x: 0.8, y: 0.6),
                                         middle: CGPoint(x: 0.35, y: 0.375))
        initial.isAsymmetrical = true
        let handles: [GradientMaskViewerGeometry.LinearHandle] = [.start, .middle, .end, .band]
        for handle in handles {
            for alternate in [false, true] {
                for snap in [false, true] {
                    let anchor = CGPoint(x: 0.201, y: 0.301)
                    XCTAssertEqual(g.editLinear(initial, handle: handle, from: anchor, to: anchor,
                                                alternate: alternate, snap: snap), initial)
                }
            }
        }
    }

    func testStationaryRadialHandlesDoNotSnapClampOrChangeGeometry() throws {
        let g = try geometry()
        let handles: [GradientMaskViewerGeometry.RadialHandle] = [.center, .left, .right, .top, .bottom, .rotation, .feather, .outerEdge]
        for feather in [-0.2, 0.3, 1.2] {
            let initial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
                radius: CGSize(width: 0.4, height: 0.3), rotation: 17, feather: feather, isInverted: true)
            for handle in handles {
                for alternate in [false, true] {
                    for snap in [false, true] {
                        let anchor = CGPoint(x: 0.201, y: 0.301)
                        XCTAssertEqual(g.editRadial(initial, handle: handle, from: anchor, to: anchor,
                                                      alternate: alternate, snap: snap), initial)
                    }
                }
            }
        }
    }

    /// THE MEASURED LINEAR HIT TEST (layerCursorAtViewPoint 0x1013b68d8): the
    /// stop line, the start line, then the middle line, each within 10 viewer
    /// points and FIRST MATCH WINS - a pointer near two lines resolves to the
    /// earlier one - and a pointer strictly between the boundary lines pans.
    func testLinearHandleHitTestFollowsTheNativeLineOrder() throws {
        let mappings = [ICGeometryMapping(sourceSize: sourceSize),
            ICGeometryMapping(sourceSize: sourceSize, rotationDegrees: 27,
                cropRect: CGRect(x: 0.2, y: 0.1, width: 0.6, height: 0.7),
                flipVertical: true, keystoneTiltY: 14)]
        for mapping in mappings {
            let g = try geometry(mapping: mapping, zoom: 1.7)
            let center = try XCTUnwrap(g.viewerPoint(CGPoint(x: 0.5, y: 0.5)))
            let start = try XCTUnwrap(g.sourcePoint(CGPoint(x: center.x - 30, y: center.y)))
            let end = try XCTUnwrap(g.sourcePoint(CGPoint(x: center.x + 30, y: center.y)))
            let gradient = LinearGradientMask(start: start, end: end)
            XCTAssertEqual(g.linearHandle(at: try XCTUnwrap(g.viewerPoint(gradient.start)), gradient: gradient), .start)
            XCTAssertEqual(g.linearHandle(at: try XCTUnwrap(g.viewerPoint(gradient.end)), gradient: gradient), .end)
            XCTAssertEqual(g.linearHandle(at: try XCTUnwrap(g.viewerPoint(gradient.middle)), gradient: gradient), .middle)
            // 15 points from every line, strictly inside the band: the pan.
            XCTAssertEqual(g.linearHandle(at: CGPoint(x: center.x - 15, y: center.y), gradient: gradient), .band)
            // 10 points from the stop line is still the stop; just past it and
            // outside the band there is no handle at all.
            XCTAssertEqual(g.linearHandle(at: CGPoint(x: center.x - 40, y: center.y), gradient: gradient), .start)
            XCTAssertNil(g.linearHandle(at: CGPoint(x: center.x - 41.001, y: center.y), gradient: gradient))
            // A narrow gradient: the middle point sits 8 points from the stop
            // line, so the FIRST line wins - the nearest line does not.
            let narrowStart = try XCTUnwrap(g.sourcePoint(CGPoint(x: center.x - 8, y: center.y)))
            let narrowEnd = try XCTUnwrap(g.sourcePoint(CGPoint(x: center.x + 8, y: center.y)))
            let narrow = LinearGradientMask(start: narrowStart, end: narrowEnd)
            XCTAssertEqual(g.linearHandle(at: try XCTUnwrap(g.viewerPoint(narrow.middle)), gradient: narrow), .start)
        }
    }

    func testNearestRadialHandleWinsInsideOverlappingHitAreas() throws {
        let g = try geometry()
        for width in [CGFloat(0.02), 0.1] {
            let gradient = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
                radius: CGSize(width: width, height: 0.2), rotation: 0, feather: 0.2)
            for (handle, source) in g.radialHandles(gradient) {
                XCTAssertEqual(g.radialHandle(at: try XCTUnwrap(g.viewerPoint(source)), gradient: gradient), handle)
            }
        }
    }

    func testHandleHitThresholdIsTenViewerPointsAndCoincidentTiesAreStable() throws {
        let g = try geometry()
        var linear = LinearGradientMask(start: CGPoint(x: 0.2, y: 0.5), end: CGPoint(x: 0.8, y: 0.5))
        let start = try XCTUnwrap(g.viewerPoint(linear.start))
        // The control lines are perpendicular to the axis, so the probes
        // offset along the axis (the x direction for this horizontal gradient).
        XCTAssertEqual(g.linearHandle(at: CGPoint(x: start.x - 10, y: start.y), gradient: linear), .start)
        XCTAssertNil(g.linearHandle(at: CGPoint(x: start.x - 10.001, y: start.y), gradient: linear))
        // A middle coincident with the start: both control lines coincide, and
        // the native's stop line is tested FIRST, so the start wins.
        linear.middle = linear.start
        XCTAssertEqual(g.linearHandle(at: start, gradient: linear), .start)
        let radial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
            radius: CGSize(width: 0.4, height: 0.3), rotation: 0, feather: 0.2)
        let center = try XCTUnwrap(g.viewerPoint(radial.center))
        XCTAssertEqual(g.radialHandle(at: CGPoint(x: center.x, y: center.y + 10), gradient: radial), .center)
        XCTAssertNil(g.radialHandle(at: CGPoint(x: center.x, y: center.y + 10.001), gradient: radial))
    }

    func testCoincidentFeatherHandlesAreOffsetAndKeepCapturedDragRatiosUnderProjection() throws {
        let mappings = [ICGeometryMapping(sourceSize: sourceSize),
            ICGeometryMapping(sourceSize: sourceSize, rotationDegrees: 27,
                cropRect: CGRect(x: 0.2, y: 0.1, width: 0.6, height: 0.7),
                flipVertical: true, keystoneTiltY: 14)]
        for mapping in mappings {
            for zoom in [0.5, 1.0, 2.4] {
                let g = try geometry(mapping: mapping, zoom: zoom)
                for feather in [0.0, 1.0] {
                    let initial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
                        radius: CGSize(width: 0.2, height: 0.12), rotation: 32,
                        feather: feather, isInverted: true)
                    let handles = g.radialHandles(initial)
                    let source = try XCTUnwrap(handles.first { $0.0 == .feather }?.1)
                    let displayed = try XCTUnwrap(g.viewerPoint(source))
                    let origin = try XCTUnwrap(g.viewerPoint(g.radialPoint(initial, angle: 0, factor: CGFloat(1 - feather))))
                    let displacement = hypot(displayed.x - origin.x, displayed.y - origin.y)
                    XCTAssertGreaterThanOrEqual(displacement, 24 - 0.000001)
                    XCTAssertLessThanOrEqual(displacement, 104 + 0.000001)
                    let center = try XCTUnwrap(g.viewerPoint(initial.center))
                    let right = try XCTUnwrap(g.viewerPoint(g.radialPoint(initial, angle: 0)))
                    let length = hypot(right.x - center.x, right.y - center.y)
                    XCTAssertEqual(((displayed.x - origin.x) * (right.x - center.x)
                        + (displayed.y - origin.y) * (right.y - center.y)) / length, 0, accuracy: 0.000001)
                    XCTAssertEqual(g.radialHandle(at: displayed, gradient: initial), .feather)
                    for (handle, point) in handles where handle != .feather {
                        let viewer = try XCTUnwrap(g.viewerPoint(point))
                        // The displaced feather handle only has to clear the
                        // measured 10-point grab tolerance of the others.
                        XCTAssertGreaterThan(hypot(displayed.x - viewer.x, displayed.y - viewer.y), 10)
                        XCTAssertEqual(g.radialHandle(at: viewer, gradient: initial), handle)
                    }
                    let anchor = try XCTUnwrap(g.sourcePoint(displayed))
                    XCTAssertEqual(g.editRadial(initial, handle: .feather, from: anchor, to: anchor,
                                                alternate: false, snap: true), initial)
                    // THE MEASURED INNER-EDGE LAW is a pure function of the
                    // captured anchor, so the displaced handle drags from its
                    // own captured position. Dragging the ring point inward
                    // along its ray halves the drag ratio, halving the inner
                    // fraction (feather 0 -> 0.5); a fully feathered mask
                    // (inner fraction 0) cannot move at all.
                    let inner = CGFloat(1 - feather)
                    let edited = g.editRadial(initial, handle: .feather,
                                              from: g.radialPoint(initial, angle: 0, factor: inner),
                                              to: g.radialPoint(initial, angle: 0, factor: inner / 2),
                                              alternate: false, snap: false)
                    XCTAssertEqual(edited.feather, feather == 0 ? 0.5 : 1.0, accuracy: 0.000001)
                    XCTAssertEqual(edited.radius, initial.radius)
                    XCTAssertEqual(edited.center, initial.center)
                    XCTAssertEqual(edited.rotation, initial.rotation)
                    XCTAssertEqual(edited.isInverted, initial.isInverted)
                }
            }
        }
    }

    func testNearlyCoincidentFeatherHandlesAndThinEllipseAvoidOtherHandles() throws {
        let g = try geometry()
        for feather in [0.005, 0.995] {
            let gradient = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
                radius: CGSize(width: 0.2, height: 0.12), rotation: 0, feather: feather)
            let source = try XCTUnwrap(g.radialHandles(gradient).first { $0.0 == .feather }?.1)
            let displayed = try XCTUnwrap(g.viewerPoint(source))
            let origin = try XCTUnwrap(g.viewerPoint(g.radialPoint(gradient, angle: 0, factor: CGFloat(1 - feather))))
            XCTAssertEqual(hypot(displayed.x - origin.x, displayed.y - origin.y), 24, accuracy: 0.000001)
            XCTAssertEqual(g.radialHandle(at: displayed, gradient: gradient), .feather)
        }
        // Both perpendicular 24-point candidates coincide with the top/bottom
        // handles. The next small offset must remain independently selectable.
        let thin = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
            radius: CGSize(width: 0.2, height: 48 / g.displayRect.height), rotation: 0, feather: 1)
        let handles = g.radialHandles(thin)
        let displayed = try XCTUnwrap(g.viewerPoint(try XCTUnwrap(handles.first { $0.0 == .feather }?.1)))
        let center = try XCTUnwrap(g.viewerPoint(thin.center))
        XCTAssertEqual(hypot(displayed.x - center.x, displayed.y - center.y), 40, accuracy: 0.000001)
        for (handle, source) in handles {
            XCTAssertEqual(g.radialHandle(at: try XCTUnwrap(g.viewerPoint(source)), gradient: thin), handle)
        }
    }

    func testRadialDiametersRotationAndCenteredOption() throws {
        let g = try geometry()
        let radial = g.newRadial(from: CGPoint(x: 0.4, y: 0.4), to: CGPoint(x: 0.6, y: 0.5), centered: true, circle: false)
        assertPoint(radial.center, CGPoint(x: 0.4, y: 0.4))
        XCTAssertEqual(radial.radius.width, 0.4, accuracy: 0.000001)
        XCTAssertEqual(radial.radius.height, 0.2, accuracy: 0.000001)
        XCTAssertEqual(radial.feather, 0.5, accuracy: 0.000001)
        var rotated = radial
        rotated.rotation = 90
        assertPoint(g.radialPoint(rotated, angle: 0), CGPoint(x: 0.4, y: 0.7))
        XCTAssertEqual(g.radialCurve(rotated).count, 193)
        let edited = g.editRadial(rotated, handle: .right, from: g.radialPoint(rotated, angle: 0),
                                 to: CGPoint(x: 0.4, y: 0.8), alternate: false, snap: false)
        XCTAssertEqual(edited.radius.width, 0.5333333333, accuracy: 0.000001)
        XCTAssertEqual(edited.radius.height, radial.radius.height)
    }

    func testRadialCenterRotationAndFeatherEditingPreserveOtherParameters() throws {
        let g = try geometry()
        let initial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5), radius: CGSize(width: 0.4, height: 0.3), rotation: 0, feather: 0.25, isInverted: true)
        let translated = g.editRadial(initial, handle: .center, from: initial.center, to: CGPoint(x: 1.2, y: -0.1),
                                      alternate: true, snap: false)
        assertPoint(translated.center, CGPoint(x: 1.2, y: -0.1))
        XCTAssertEqual(translated.radius, initial.radius)
        XCTAssertEqual(translated.feather, initial.feather)
        XCTAssertTrue(translated.isInverted)
        let rotation = g.editRadial(initial, handle: .rotation, from: CGPoint(x: 0.5, y: 0.3),
                                    to: CGPoint(x: 0.7, y: 0.5), alternate: true, snap: true)
        XCTAssertEqual(rotation.rotation, 90, accuracy: 0.000001)
        let feather = g.editRadial(initial, handle: .feather, from: g.radialPoint(initial, angle: 0, factor: 0.75),
                                   to: g.radialPoint(initial, angle: 0, factor: 0.5), alternate: true, snap: false)
        XCTAssertEqual(feather.feather, 0.5, accuracy: 0.000001)
        XCTAssertEqual(feather.radius, initial.radius)
        XCTAssertTrue(feather.isInverted)
    }

    /// THE MEASURED ANCHOR RESIZE (feedResizeMaskOperation 0x1012f2f58): the
    /// drag scales the handle's half axis by the pointer's DISTANCE RATIO from
    /// the center - not by the drag's axis projection. An off-axis drag gives
    /// sqrt(5)/2 here; the old invented law would have said 0.8.
    func testRadialAnchorResizeUsesTheDragDistanceRatioNotTheAxisProjection() throws {
        let g = try geometry()
        let initial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5), radius: CGSize(width: 0.4, height: 0.3),
                                         rotation: 0, feather: 0.5)
        // Pixels: center (3000,2000), right handle (4200,2000), pointer
        // (4200,2600): |end| = 600*sqrt(5), |start| = 1200.
        let edited = g.editRadial(initial, handle: .right, from: CGPoint(x: 0.7, y: 0.5),
                                  to: CGPoint(x: 0.7, y: 0.65), alternate: false, snap: false)
        XCTAssertEqual(edited.radius.width, 0.2 * 2.2360679775, accuracy: 0.000001)
        XCTAssertEqual(edited.radius.height, 0.3, accuracy: 0.000001)
        assertPoint(edited.center, initial.center)
        XCTAssertEqual(edited.feather, initial.feather)
        XCTAssertFalse(edited.isInverted)
        // Shift scales the OTHER axis by the same ratio - a uniform resize,
        // not a forced circle.
        let uniform = g.editRadial(initial, handle: .right, from: CGPoint(x: 0.7, y: 0.5),
                                   to: CGPoint(x: 0.7, y: 0.65), alternate: false, snap: true)
        XCTAssertEqual(uniform.radius.width, 0.2 * 2.2360679775, accuracy: 0.000001)
        XCTAssertEqual(uniform.radius.height, 0.15 * 2.2360679775, accuracy: 0.000001)
    }

    /// THE MEASURED OPTION RESIZE (feedResizeMaskOperation's two alt blocks):
    /// the ratio anchor slides toward the dragged handle by
    /// (0.5 + inner/2) of its offset, and the center then re-derives as
    /// center + (center - anchor) * (ratio - 1). A drag that swings the
    /// pointer more than 90 degrees around the anchor NEGATES the ratio,
    /// moving the center the other way.
    func testRadialOptionResizeSlidesTheCenterByTheSignedRatio() throws {
        let g = try geometry()
        let initial = RadialGradientMask(center: CGPoint(x: 0.3, y: 0.4), radius: CGSize(width: 0.2, height: 0.15),
                                         rotation: 0, feather: 0.5)
        // Pixels: center (1800,1600), half-width 600; the ratio anchor slides
        // to (2250,1600) = center + 0.75*u. Dragging the right handle from
        // (2400,1600) to (2700,1600) gives the ratio 3.
        let edited = g.editRadial(initial, handle: .right, from: CGPoint(x: 0.4, y: 0.4),
                                  to: CGPoint(x: 0.45, y: 0.4), alternate: true, snap: false)
        assertPoint(edited.center, CGPoint(x: 0.15, y: 0.4))
        XCTAssertEqual(edited.radius.width, 0.6, accuracy: 0.000001)
        XCTAssertEqual(edited.radius.height, 0.15, accuracy: 0.000001)
        XCTAssertEqual(edited.feather, initial.feather)
        // Dragging straight through to (900,1600): the ray swings a full 180
        // degrees, so the ratio negates to -9 and the center moves the
        // opposite way.
        let flipped = g.editRadial(initial, handle: .right, from: CGPoint(x: 0.4, y: 0.4),
                                  to: CGPoint(x: 0.15, y: 0.4), alternate: true, snap: false)
        assertPoint(flipped.center, CGPoint(x: 1.05, y: 0.4))
        XCTAssertEqual(flipped.radius.width, 1.8, accuracy: 0.000001)
    }

    /// THE MEASURED INNER EDGE (feedResizeInnerEdgeOperation 0x1012f31c4):
    /// the inner fraction scales by the drag ratio; pushing it past the outer
    /// edge swaps the two ellipses and INVERTS the mask. Shift resizes about
    /// the feather band's midpoint (inner + 1) / 2 instead.
    func testRadialFeatherScalesTheInnerEdgeAndInvertsPastTheOuterEdge() throws {
        let g = try geometry()
        let initial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5), radius: CGSize(width: 0.4, height: 0.3),
                                         rotation: 0, feather: 0.5)
        // Pixels: center (3000,2000), half-width 1200; the inner ring point
        // (3600,2000) dragged to (3900,2000) scales the inner fraction 0.5
        // by the ratio 1.5 (feather 0.5 -> 0.25), touching nothing else.
        let edited = g.editRadial(initial, handle: .feather, from: g.radialPoint(initial, angle: 0, factor: 0.5),
                                  to: g.radialPoint(initial, angle: 0, factor: 0.75), alternate: false, snap: false)
        XCTAssertEqual(edited.feather, 0.25, accuracy: 0.000001)
        XCTAssertEqual(edited.radius, initial.radius)
        assertPoint(edited.center, initial.center)
        XCTAssertEqual(edited.rotation, initial.rotation)
        XCTAssertFalse(edited.isInverted)
        // Dragging to (1500,2000) gives the ratio 2.5: the inner fraction
        // would be 1.25, past the outer edge. The ellipses swap (the axes
        // scale by 1.25) and the mask INVERTS.
        let crossed = g.editRadial(initial, handle: .feather, from: g.radialPoint(initial, angle: 0, factor: 0.5),
                                  to: CGPoint(x: 0.25, y: 0.5), alternate: false, snap: false)
        XCTAssertTrue(crossed.isInverted)
        XCTAssertEqual(crossed.radius.width, 0.5, accuracy: 0.000001)
        XCTAssertEqual(crossed.radius.height, 0.375, accuracy: 0.000001)
        XCTAssertEqual(crossed.feather, 0.2, accuracy: 0.000001)
        // The same drag with Shift crosses the (inner + 1) / 2 bound instead:
        // the axes still scale by the dragged 1.25, but the new inner fraction
        // is (inner * (1 - 2.5) + 1) / 1.25 = 0.2 (feather 0.8).
        let shifted = g.editRadial(initial, handle: .feather, from: g.radialPoint(initial, angle: 0, factor: 0.5),
                                  to: CGPoint(x: 0.25, y: 0.5), alternate: false, snap: true)
        XCTAssertTrue(shifted.isInverted)
        XCTAssertEqual(shifted.radius.width, 0.5, accuracy: 0.000001)
        XCTAssertEqual(shifted.radius.height, 0.375, accuracy: 0.000001)
        XCTAssertEqual(shifted.feather, 0.8, accuracy: 0.000001)
    }

    /// THE MEASURED ROTATION (feedRotateRadialOperation 0x1012f3558): the
    /// pointer's angular sweep adds to the rotation and NO modifier is read -
    /// the old invented 45-degree snap is gone.
    func testRadialRotationFollowsThePointerSweepWithoutSnapping() throws {
        let g = try geometry()
        let initial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5), radius: CGSize(width: 0.4, height: 0.3),
                                         rotation: 10, feather: 0.5)
        // A 30-degree sweep from the center: pointer at (3000 + 600*sqrt(3),
        // 2600) relative to center (3000,2000).
        let rotated = g.editRadial(initial, handle: .rotation, from: CGPoint(x: 0.7, y: 0.5),
                                   to: g.normalized(CGPoint(x: 3000 + 600 * 3.0.squareRoot(), y: 2600)),
                                   alternate: true, snap: true)
        XCTAssertEqual(rotated.rotation, 40, accuracy: 0.000001)
        XCTAssertEqual(rotated.radius, initial.radius)
        XCTAssertEqual(rotated.feather, initial.feather)
    }

    func testHandleHitsUseProjectedViewerPointsIncludingOutsideImage() throws {
        let mapping = ICGeometryMapping(sourceSize: sourceSize, rotationDegrees: 27,
            cropRect: CGRect(x: 0.2, y: 0.1, width: 0.6, height: 0.7), flipVertical: true, keystoneTiltY: 14)
        let g = try geometry(mapping: mapping, zoom: 1.7)
        let linear = LinearGradientMask(start: CGPoint(x: -0.05, y: 0.4), end: CGPoint(x: 0.6, y: 0.6))
        XCTAssertEqual(g.linearHandle(at: try XCTUnwrap(g.viewerPoint(linear.start)), gradient: linear), .start)
        let radial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5), radius: CGSize(width: 0.5, height: 0.3), rotation: 32, feather: 0.3)
        for (handle, source) in g.radialHandles(radial) {
            XCTAssertEqual(g.radialHandle(at: try XCTUnwrap(g.viewerPoint(source)), gradient: radial), handle)
        }
    }

    /// THE MEASURED OUTER EDGE (feedResizeOuterEdgeOperation 0x1012f3388):
    /// dragging the outer ellipse's edge scales the mask while the inner
    /// ellipse stays fixed (inner' = inner / |ratio|). The native reads no
    /// Option on this operation.
    func testRadialOuterEdgeResizesKeepingTheInnerEllipse() throws {
        let g = try geometry()
        let initial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.6), radius: CGSize(width: 0.4, height: 0.3),
                                         rotation: 27, feather: 0.4)
        let anchor = g.radialPoint(initial, angle: 0.7)
        let to = CGPoint(x: initial.center.x + (anchor.x - initial.center.x) * 1.5,
                         y: initial.center.y + (anchor.y - initial.center.y) * 1.5)
        let edited = g.editRadial(initial, handle: .outerEdge, from: anchor, to: to,
                                  alternate: true, snap: false)
        XCTAssertEqual(edited.radius.width, 0.6, accuracy: 0.000001)
        XCTAssertEqual(edited.radius.height, 0.45, accuracy: 0.000001)
        XCTAssertEqual(edited.feather, 0.6, accuracy: 0.000001)
        XCTAssertEqual(edited.center, initial.center)
        XCTAssertEqual(edited.rotation, initial.rotation)
        XCTAssertEqual(edited.isInverted, initial.isInverted)
    }

    /// Pushing the outer edge past the inner ellipse (|ratio| < inner) swaps
    /// the two ellipses and inverts the mask: the outer becomes the old inner
    /// (radius *= inner) and the dragged edge becomes the new inner fraction.
    func testRadialOuterEdgeCrossoverPastTheInnerEdgeSwapsAndInverts() throws {
        let g = try geometry()
        let initial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.6), radius: CGSize(width: 0.4, height: 0.3),
                                         rotation: 27, feather: 0.5, isInverted: true)
        let anchor = g.radialPoint(initial, angle: 0.7)
        let to = CGPoint(x: initial.center.x + (anchor.x - initial.center.x) * 0.25,
                         y: initial.center.y + (anchor.y - initial.center.y) * 0.25)
        let edited = g.editRadial(initial, handle: .outerEdge, from: anchor, to: to,
                                  alternate: false, snap: false)
        XCTAssertEqual(edited.radius.width, 0.2, accuracy: 0.000001)
        XCTAssertEqual(edited.radius.height, 0.15, accuracy: 0.000001)
        XCTAssertEqual(edited.feather, 0.5, accuracy: 0.000001)
        XCTAssertEqual(edited.isInverted, false)
    }

    /// Shift resizes about the feather band's midpoint (inner + 1) / 2: at
    /// |ratio| = 0.8 the inner fraction collapses toward the center, and at
    /// |ratio| = 0.5 (inside the midpoint) only the inversion flips.
    func testRadialOuterEdgeShiftResizesAboutTheBandMidpoint() throws {
        let g = try geometry()
        let initial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5), radius: CGSize(width: 0.4, height: 0.3),
                                         rotation: 17, feather: 0.5)
        let anchor = g.radialPoint(initial, angle: 0.9)
        func drag(_ ratio: CGFloat) -> CGPoint {
            CGPoint(x: initial.center.x + (anchor.x - initial.center.x) * ratio,
                    y: initial.center.y + (anchor.y - initial.center.y) * ratio)
        }
        let identity = g.editRadial(initial, handle: .outerEdge, from: anchor, to: drag(1),
                                    alternate: false, snap: true)
        XCTAssertEqual(identity, initial)
        let shrunk = g.editRadial(initial, handle: .outerEdge, from: anchor, to: drag(0.8),
                                  alternate: false, snap: true)
        XCTAssertEqual(shrunk.radius.width, 0.32, accuracy: 0.000001)
        XCTAssertEqual(shrunk.radius.height, 0.24, accuracy: 0.000001)
        XCTAssertEqual(shrunk.feather, 0.125, accuracy: 0.000001)
        XCTAssertEqual(shrunk.isInverted, false)
        let crossed = g.editRadial(initial, handle: .outerEdge, from: anchor, to: drag(0.5),
                                   alternate: false, snap: true)
        XCTAssertEqual(crossed.radius.width, 0.4, accuracy: 0.000001)
        XCTAssertEqual(crossed.radius.height, 0.3, accuracy: 0.000001)
        XCTAssertEqual(crossed.feather, 0.5, accuracy: 0.000001)
        XCTAssertEqual(crossed.isInverted, true)
    }

    /// THE MEASURED RING HITS (layerCursorAtViewPoint 0x1012f2104): the
    /// outer ellipse's edge resolves to the outer-edge drag before the inner
    /// ellipse's edge resolves to the feather, each path edge within 5
    /// viewer points.
    func testRadialEdgeRingHitsFollowTheNativeOrder() throws {
        let mapping = ICGeometryMapping(sourceSize: sourceSize, rotationDegrees: 27,
            cropRect: CGRect(x: 0.2, y: 0.1, width: 0.6, height: 0.7), flipVertical: true, keystoneTiltY: 14)
        let g = try geometry(mapping: mapping, zoom: 1.7)
        let gradient = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5), radius: CGSize(width: 0.4, height: 0.3),
                                          rotation: 17, feather: 0.4)
        let center = try XCTUnwrap(g.viewerPoint(gradient.center))
        let outer = try XCTUnwrap(g.viewerPoint(g.radialPoint(gradient, angle: .pi / 4)))
        let inner = try XCTUnwrap(g.viewerPoint(g.radialPoint(gradient, angle: 3 * .pi / 4, factor: 0.6)))
        XCTAssertEqual(g.radialHandle(at: outer, gradient: gradient), .outerEdge)
        XCTAssertEqual(g.radialHandle(at: inner, gradient: gradient), .feather)
        // The band also hits inside the edge (the mask side).
        let inward = CGPoint(x: center.x - outer.x, y: center.y - outer.y)
        let inwardLength = hypot(inward.x, inward.y)
        XCTAssertEqual(g.radialHandle(at: CGPoint(x: outer.x + inward.x / inwardLength * 3,
                                                  y: outer.y + inward.y / inwardLength * 3),
                                       gradient: gradient), .outerEdge)
        // The 5-point boundary is exact under a similarity mapping, so a
        // circle with no keystone pins it.
        let plain = try geometry(zoom: 2)
        let circle = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
                                        radius: CGSize(width: 0.3, height: 0.3), rotation: 0, feather: 0.4)
        let circleCenter = try XCTUnwrap(plain.viewerPoint(circle.center))
        let circleEdge = try XCTUnwrap(plain.viewerPoint(plain.radialPoint(circle, angle: .pi / 4)))
        let radius = hypot(circleEdge.x - circleCenter.x, circleEdge.y - circleCenter.y)
        let unit = CGPoint(x: (circleEdge.x - circleCenter.x) / radius, y: (circleEdge.y - circleCenter.y) / radius)
        XCTAssertEqual(plain.radialHandle(at: circleEdge, gradient: circle), .outerEdge)
        XCTAssertEqual(plain.radialHandle(at: CGPoint(x: circleEdge.x + unit.x * 4.9,
                                                      y: circleEdge.y + unit.y * 4.9),
                                          gradient: circle), .outerEdge)
        XCTAssertNil(plain.radialHandle(at: CGPoint(x: circleEdge.x + unit.x * 5.1,
                                                    y: circleEdge.y + unit.y * 5.1),
                                        gradient: circle))
    }

    /// THE MEASURED CREATE MINIMUMS (feedCreateLinearOperation 0x1013b8178,
    /// feedCreateRadialOperation 0x1012f2b88): both create ops refuse a
    /// drag of 10 view points or less - only strictly longer drags create.
    func testCreateDragMinimumRefusesTenViewPointsOrLess() throws {
        let g = try geometry()
        XCTAssertFalse(g.createDragMeetsMinimum(from: .zero, to: .zero))
        XCTAssertFalse(g.createDragMeetsMinimum(from: .zero, to: CGPoint(x: 6, y: 8)))
        XCTAssertFalse(g.createDragMeetsMinimum(from: .zero, to: CGPoint(x: 10, y: 0)))
        XCTAssertTrue(g.createDragMeetsMinimum(from: .zero, to: CGPoint(x: 10.001, y: 0)))
        XCTAssertTrue(g.createDragMeetsMinimum(from: .zero, to: CGPoint(x: 6, y: 8.001)))
    }
}
