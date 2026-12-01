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
        // The pan (the middle handle) still translates the whole gradient.
        let translated = g.editLinear(initial, handle: .middle, from: initial.middle,
                                      to: CGPoint(x: 0.5, y: 0.6), alternate: true, snap: false)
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

    func testStationaryLinearHandlesPreserveAsymmetricGeometryWithEveryModifier() throws {
        let g = try geometry()
        var initial = LinearGradientMask(start: CGPoint(x: 0.2, y: 0.3), end: CGPoint(x: 0.8, y: 0.6),
                                         middle: CGPoint(x: 0.35, y: 0.375))
        initial.isAsymmetrical = true
        let handles: [GradientMaskViewerGeometry.LinearHandle] = [.start, .middle, .end]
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
        let handles: [GradientMaskViewerGeometry.RadialHandle] = [.center, .left, .right, .top, .bottom, .rotation, .feather]
        for feather in [-0.2, 0.3, 1.2] {
            let initial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
                radius: CGSize(width: 0.4, height: 0.3), rotation: 17, feather: feather, isInverted: true)
            for handle in handles {
                for snap in [false, true] {
                    let anchor = CGPoint(x: 0.201, y: 0.301)
                    XCTAssertEqual(g.editRadial(initial, handle: handle, from: anchor, to: anchor, snap: snap), initial)
                }
            }
        }
    }

    func testNearestLinearHandleWinsInsideOverlappingHitAreasUnderProjection() throws {
        let mappings = [ICGeometryMapping(sourceSize: sourceSize),
            ICGeometryMapping(sourceSize: sourceSize, rotationDegrees: 27,
                cropRect: CGRect(x: 0.2, y: 0.1, width: 0.6, height: 0.7),
                flipVertical: true, keystoneTiltY: 14)]
        for mapping in mappings {
            let g = try geometry(mapping: mapping, zoom: 1.7)
            let center = try XCTUnwrap(g.viewerPoint(CGPoint(x: 0.5, y: 0.5)))
            let start = try XCTUnwrap(g.sourcePoint(CGPoint(x: center.x - 8, y: center.y)))
            let end = try XCTUnwrap(g.sourcePoint(CGPoint(x: center.x + 8, y: center.y)))
            let gradient = LinearGradientMask(start: start, end: end)
            let handles: [(GradientMaskViewerGeometry.LinearHandle, CGPoint)] = [
                (.start, gradient.start), (.middle, gradient.middle), (.end, gradient.end)]
            for (handle, source) in handles {
                let viewer = try XCTUnwrap(g.viewerPoint(source))
                XCTAssertEqual(g.linearHandle(at: viewer, gradient: gradient), handle)
            }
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

    func testHandleHitThresholdIsFourteenViewerPointsAndCoincidentTiesAreStable() throws {
        let g = try geometry()
        var linear = LinearGradientMask(start: CGPoint(x: 0.2, y: 0.5), end: CGPoint(x: 0.8, y: 0.5))
        let start = try XCTUnwrap(g.viewerPoint(linear.start))
        XCTAssertEqual(g.linearHandle(at: CGPoint(x: start.x, y: start.y + 14), gradient: linear), .start)
        XCTAssertNil(g.linearHandle(at: CGPoint(x: start.x, y: start.y + 14.001), gradient: linear))
        linear.middle = linear.start
        XCTAssertEqual(g.linearHandle(at: start, gradient: linear), .middle)
        let radial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5),
            radius: CGSize(width: 0.4, height: 0.3), rotation: 0, feather: 0.2)
        let center = try XCTUnwrap(g.viewerPoint(radial.center))
        XCTAssertEqual(g.radialHandle(at: CGPoint(x: center.x, y: center.y + 14), gradient: radial), .center)
        XCTAssertNil(g.radialHandle(at: CGPoint(x: center.x, y: center.y + 14.001), gradient: radial))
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
                        XCTAssertGreaterThan(hypot(displayed.x - viewer.x, displayed.y - viewer.y), 14)
                        XCTAssertEqual(g.radialHandle(at: viewer, gradient: initial), handle)
                    }
                    let anchor = try XCTUnwrap(g.sourcePoint(displayed))
                    XCTAssertEqual(g.editRadial(initial, handle: .feather, from: anchor, to: anchor, snap: true), initial)
                    let rotation = CGFloat(initial.rotation * .pi / 180)
                    let distance = initial.radius.width * sourceSize.width * (feather == 0 ? -0.1 : 0.1)
                    let captured = g.pixels(anchor)
                    let target = g.normalized(CGPoint(x: captured.x + cos(rotation) * distance,
                                                     y: captured.y + sin(rotation) * distance))
                    let pointer = try XCTUnwrap(g.viewerPoint(target))
                    let edited = g.editRadial(initial, handle: .feather, from: anchor,
                        to: try XCTUnwrap(g.sourcePoint(pointer)), snap: false)
                    XCTAssertEqual(edited.feather, feather == 0 ? 0.2 : 0.8, accuracy: 0.000001)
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
        var rotated = radial
        rotated.rotation = 90
        assertPoint(g.radialPoint(rotated, angle: 0), CGPoint(x: 0.4, y: 0.7))
        XCTAssertEqual(g.radialCurve(rotated).count, 193)
        let edited = g.editRadial(rotated, handle: .right, from: g.radialPoint(rotated, angle: 0),
                                 to: CGPoint(x: 0.4, y: 0.8), snap: false)
        XCTAssertEqual(edited.radius.width, 0.5333333333, accuracy: 0.000001)
        XCTAssertEqual(edited.radius.height, radial.radius.height)
    }

    func testRadialCenterRotationAndFeatherEditingPreserveOtherParameters() throws {
        let g = try geometry()
        let initial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.5), radius: CGSize(width: 0.4, height: 0.3), rotation: 0, feather: 0.25, isInverted: true)
        let translated = g.editRadial(initial, handle: .center, from: initial.center, to: CGPoint(x: 1.2, y: -0.1), snap: false)
        assertPoint(translated.center, CGPoint(x: 1.2, y: -0.1))
        XCTAssertEqual(translated.radius, initial.radius)
        XCTAssertEqual(translated.feather, initial.feather)
        XCTAssertTrue(translated.isInverted)
        let rotation = g.editRadial(initial, handle: .rotation, from: CGPoint(x: 0.5, y: 0.3),
                                    to: CGPoint(x: 0.7, y: 0.5), snap: true)
        XCTAssertEqual(rotation.rotation, 90, accuracy: 0.000001)
        let feather = g.editRadial(initial, handle: .feather, from: g.radialPoint(initial, angle: 0, factor: 0.75),
                                   to: g.radialPoint(initial, angle: 0, factor: 0.5), snap: false)
        XCTAssertEqual(feather.feather, 0.5, accuracy: 0.000001)
        XCTAssertEqual(feather.radius, initial.radius)
        XCTAssertTrue(feather.isInverted)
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
}
