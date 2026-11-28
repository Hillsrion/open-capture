import AppCoreShared
import ImageCore
import XCTest
@testable import CaptureOneUI

final class NativeRepairDestinationDragTests: XCTestCase {
    private let press = CGPoint(x: 25, y: 12.5)

    func testExactlySixPointsIsSelectionOnly() throws {
        let (variant, layer, original, viewport, initial) = try fixture()
        var drag = initial
        defer { COUndoRedoManager.shared.clearHistory(for: variant) }
        XCTAssertTrue(drag.retainContext(generation: 4, viewport: viewport, asset: original))
        try drag.advance(to: CGPoint(x: 28, y: 15.5))
        XCTAssertEqual(drag.session.previewArrows, original.coverMetadata?.arrows)
        XCTAssertTrue(try drag.finish(at: CGPoint(x: 28, y: 15.5)))
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testAccumulatedTravelPreviewsAndReleaseCommitsOnlyTheDestination() throws {
        let (variant, layer, original, _, initial) = try fixture()
        let history = COUndoRedoManager.shared
        defer { history.clearHistory(for: variant) }
        var drag = initial
        try drag.advance(to: CGPoint(x: 28, y: 15.5)) // 6 points: do not edit.
        try drag.advance(to: CGPoint(x: 25, y: 15.5)) // 9 accumulated, despite net travel of 3.
        XCTAssertEqual(drag.session.previewArrows[0].destinationY, 15.5)
        XCTAssertEqual(drag.session.previewArrows.map(\.options), [16, 4])
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)

        XCTAssertTrue(try drag.finish(at: CGPoint(x: 90, y: 100)))
        let saved = try XCTUnwrap(layer.nativeMaskAsset?.coverMetadata?.arrows)
        XCTAssertEqual(saved.map(\.options), [16, 0])
        XCTAssertEqual(saved[0].destinationX, 90)
        XCTAssertEqual(saved[0].destinationY, 80) // Release beyond the full canvas is constrained.
        // The measured placement: the source never follows the destination.
        XCTAssertEqual(saved.map(\.sourceXBits), original.coverMetadata?.arrows.map(\.sourceXBits))
        XCTAssertEqual(saved.map(\.sourceYBits), original.coverMetadata?.arrows.map(\.sourceYBits))
        XCTAssertEqual(try layer.nativeMaskAsset?.archive.coveredDrawingRaster(for: original.id),
                       try original.archive.coveredDrawingRaster(for: original.id))
        history.undo(for: variant)
        XCTAssertEqual(variant.activeLayer?.nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)
    }

    func testFrameReplacementDiscardsPreviewAndDoesNotReopenOnRelease() throws {
        let (variant, layer, original, viewport, initial) = try fixture()
        defer { COUndoRedoManager.shared.clearHistory(for: variant) }
        var drag = initial
        try drag.advance(to: CGPoint(x: 55, y: 30))
        XCTAssertFalse(drag.retainContext(generation: 5, viewport: viewport, asset: original))
        XCTAssertThrowsError(try drag.finish(at: CGPoint(x: 57, y: 31)))
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testProjectionHitTestsSourceAndDestinationHandlesSeparately() throws {
        let (_, _, _, _, drag) = try fixture()
        let arrows = drag.session.previewArrows
        // The press point (25, 12.5) is arrow 0's destination, 47.8 px from its
        // source (30, 60), so only the destination handle rule matches.
        XCTAssertEqual(drag.projection.firstDestinationHit(at: press, arrows: arrows), 0)
        XCTAssertNil(drag.projection.firstSourceHit(at: press, arrows: arrows))
        XCTAssertEqual(drag.projection.firstSourceHit(at: CGPoint(x: 30, y: 60), arrows: arrows), 0)
        XCTAssertNil(drag.projection.firstDestinationHit(at: CGPoint(x: 30, y: 60), arrows: arrows))
    }

    private func fixture(zoom: Double = 1) throws -> (VariantBase, LayerBase, NativeMaskAsset, GradientMaskViewportState, NativeRepairDestinationDrag) {
        // Native Save64 filled 3x2 drawing with an empty type-two Cover.
        let bytes = try XCTUnwrap(Data(base64Encoded:
            "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
            "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTEx" +
            "MTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
            "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+IQNNYXAAAAIA//4K////BUNvdmVyACIA////A0hkcgAi/wwCAAAA" +
            "AgAAAAAAAAD+Ff4j/kNJ/kN8//8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAAAAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA" +
            "/gj+N/5FbQ=="))
        let id = try XCTUnwrap(UUID(uuidString: "11111111-1111-4111-8111-111111111111"))
        let arrows = [Float(30), 60].map { x in
            NativeCoverArrow(rawType: 1, sourceXBits: x.bitPattern, sourceYBits: Float(60).bitPattern,
                             destinationXBits: Float(25).bitPattern, destinationYBits: Float(12.5).bitPattern)
        }
        let archive = try NativeMaskArchive(data: bytes).settingCoverArrows(arrows, for: id)
        let asset = try NativeMaskAsset(archive: archive, id: id)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: nil, context: nil)
        let layer = LayerBase(uuid: UUID().uuidString, name: "Heal", type: .heal, context: nil)
        layer.setNativeMaskAsset(asset)
        variant.layers.append(layer)
        variant.activeLayerIndex = 1
        COUndoRedoManager.shared.clearHistory(for: variant)
        let session = try NativeCoverArrowDestinationSession(variant: variant, layer: layer, index: 0)
        let geometry = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 100, rawHeight: 80))
        let viewport = GradientMaskViewportState(settings: IC_ProcessSettings(), sourceSize: geometry.rawSize,
            viewerSize: geometry.canvasSize, zoom: zoom, viewport: CGRect(x: 0, y: 0, width: 1, height: 1))
        let projection = try XCTUnwrap(NativeRepairViewportProjection(geometry: geometry,
            cropPixelRect: CGRect(origin: .zero, size: geometry.canvasSize), viewerSize: viewport.viewerSize,
            zoomLevel: viewport.zoom, viewportRect: viewport.viewport))
        if zoom == 1 { XCTAssertEqual(projection.firstDestinationHit(at: press, arrows: arrows), 0) }
        return (variant, layer, asset, viewport, NativeRepairDestinationDrag(session: session, projection: projection,
            generation: 4, viewport: viewport, start: press))
    }
}
