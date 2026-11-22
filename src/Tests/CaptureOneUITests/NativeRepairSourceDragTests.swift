import AppCoreShared
import ImageCore
import XCTest
@testable import CaptureOneUI

final class NativeRepairSourceDragTests: XCTestCase {
    private let press = CGPoint(x: 30, y: 20)

    func testExactlySixPointsIsSelectionOnly() throws {
        let (variant, layer, original, viewport, initial) = try fixture()
        var drag = initial
        defer { COUndoRedoManager.shared.clearHistory(for: variant) }
        XCTAssertTrue(drag.retainContext(generation: 4, viewport: viewport, asset: original))
        try drag.advance(to: CGPoint(x: 33, y: 23))
        XCTAssertEqual(drag.session.previewArrows, original.coverMetadata?.arrows)
        XCTAssertTrue(try drag.finish(at: CGPoint(x: 33, y: 23)))
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    func testAccumulatedTravelPreviewsAndReleaseCommitsOnlyTheSource() throws {
        let (variant, layer, original, _, initial) = try fixture()
        let history = COUndoRedoManager.shared
        defer { history.clearHistory(for: variant) }
        var drag = initial
        try drag.advance(to: CGPoint(x: 33, y: 23)) // 6 points: do not edit.
        try drag.advance(to: CGPoint(x: 30, y: 23)) // 9 accumulated, despite net travel of 3.
        XCTAssertEqual(drag.session.previewArrows[0].sourceY, 23)
        XCTAssertEqual(drag.session.previewArrows.map(\.options), [16, 4])
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)

        XCTAssertTrue(try drag.finish(at: CGPoint(x: 90, y: 100)))
        let saved = try XCTUnwrap(layer.nativeMaskAsset?.coverMetadata?.arrows)
        XCTAssertEqual(saved.map(\.options), [16, 0])
        XCTAssertEqual(saved[0].sourceX, 90)
        XCTAssertEqual(saved[0].sourceY, 80) // Release beyond the full canvas is constrained.
        XCTAssertEqual(saved.map(\.destinationXBits), original.coverMetadata?.arrows.map(\.destinationXBits))
        XCTAssertEqual(saved.map(\.destinationYBits), original.coverMetadata?.arrows.map(\.destinationYBits))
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

    func testNudgeUsesViewPointStepsAndCommitsRepeatsAsOneNamedUndo() throws {
        let (variant, layer, original, viewport, drag) = try fixture(zoom: 2)
        let history = COUndoRedoManager.shared
        defer { history.clearHistory(for: variant) }
        var nudge = NativeRepairSourceNudge(session: drag.session, projection: drag.projection,
                                            generation: drag.generation, viewport: viewport)
        XCTAssertTrue(nudge.retainContext(generation: drag.generation, viewport: viewport, asset: original))
        XCTAssertTrue(try nudge.advance(.right, shift: false))
        XCTAssertEqual(nudge.previewArrows[0].sourceX, 30.5)
        XCTAssertTrue(try nudge.advance(.right, shift: true))
        XCTAssertTrue(try nudge.advance(.up, shift: false))
        XCTAssertEqual(nudge.previewArrows[0].sourceY, 19.5)
        XCTAssertTrue(try nudge.advance(.down, shift: true))
        XCTAssertTrue(try nudge.advance(.left, shift: false))
        XCTAssertEqual(nudge.previewArrows[0].sourceX, 32.5)
        XCTAssertEqual(nudge.previewArrows[0].sourceY, 22)
        XCTAssertEqual(nudge.previewArrows.map(\.options), [16, 4])
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)

        XCTAssertTrue(try nudge.finish())
        let saved = try XCTUnwrap(layer.nativeMaskAsset?.coverMetadata?.arrows)
        XCTAssertEqual(saved[0].sourceX, 32.5)
        XCTAssertEqual(saved[0].sourceY, 22)
        XCTAssertEqual(saved.map(\.options), [16, 0])
        XCTAssertEqual(saved.map(\.destinationXBits), original.coverMetadata?.arrows.map(\.destinationXBits))
        XCTAssertEqual(saved.map(\.destinationYBits), original.coverMetadata?.arrows.map(\.destinationYBits))
        XCTAssertEqual(history.stack(for: variant).currentItem?.name, "Move Mask Selection Point")
        history.undo(for: variant)
        XCTAssertEqual(variant.activeLayer?.nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)
        history.redo(for: variant)
        XCTAssertEqual(variant.activeLayer?.nativeMaskAsset?.coverMetadata?.arrows, saved)
    }

    func testNudgeClampsToFullCanvasAndAStaleFrameCannotCommit() throws {
        let (variant, layer, original, viewport, drag) = try fixture()
        let history = COUndoRedoManager.shared
        defer { history.clearHistory(for: variant) }
        var nudge = NativeRepairSourceNudge(session: drag.session, projection: drag.projection,
                                            generation: drag.generation, viewport: viewport)
        for _ in 0..<7 { XCTAssertTrue(try nudge.advance(.left, shift: true)) }
        XCTAssertEqual(nudge.previewArrows[0].sourceX, 0)
        XCTAssertEqual(nudge.previewArrows[0].sourceY, 20)
        XCTAssertFalse(nudge.retainContext(generation: drag.generation + 1, viewport: viewport, asset: original))
        XCTAssertEqual(drag.session.state, .cancelled)
        XCTAssertFalse(try nudge.finish())
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertFalse(history.canUndo)
    }

    func testNudgeAtCanvasBoundaryDoesNotRecordAnotherEdit() throws {
        let (variant, layer, _, viewport, drag) = try fixture()
        let history = COUndoRedoManager.shared
        defer { history.clearHistory(for: variant) }
        XCTAssertTrue(try drag.session.commitSource(.init(x: 0, y: 60)))
        history.clearHistory(for: variant)
        let saved = try XCTUnwrap(layer.nativeMaskAsset)
        let next = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 0)
        var nudge = NativeRepairSourceNudge(session: next, projection: drag.projection,
                                            generation: drag.generation, viewport: viewport)
        XCTAssertTrue(try nudge.advance(.left, shift: false))
        XCTAssertTrue(try nudge.finish())
        XCTAssertEqual(layer.nativeMaskAsset, saved)
        XCTAssertFalse(history.canUndo)
    }

    func testDeleteRemovesOnlyTheSelectedOrdinalAndUndoDoesNotReviveSelection() throws {
        let (variant, layer, original, _, _) = try fixture()
        let history = COUndoRedoManager.shared
        defer { history.clearHistory(for: variant) }
        let selection = try XCTUnwrap(NativeRepairArrowSelection(variant: variant, layer: layer, asset: original, index: 1))
        XCTAssertTrue(try selection.delete(from: variant, layer: layer))
        XCTAssertEqual(layer.nativeMaskAsset?.coverMetadata?.arrows, Array(try XCTUnwrap(original.coverMetadata).arrows.prefix(1)))
        XCTAssertFalse(try selection.delete(from: variant, layer: layer), "Do not reinterpret an old ordinal")
        XCTAssertTrue(history.canUndo)
        history.undo(for: variant)
        let restored = try XCTUnwrap(variant.activeLayer)
        XCTAssertEqual(restored.nativeMaskAsset, original)
        XCTAssertFalse(selection.matches(variant: variant, layer: restored))
        XCTAssertFalse(history.canUndo)
    }

    func testDeleteRejectsReadOnlyAndDifferentLayerWithSameAsset() throws {
        let (variant, layer, original, _, _) = try fixture()
        defer { COUndoRedoManager.shared.clearHistory(for: variant) }
        let selection = try XCTUnwrap(NativeRepairArrowSelection(variant: variant, layer: layer, asset: original, index: 0))
        variant.isReadOnly = true
        XCTAssertFalse(try selection.delete(from: variant, layer: layer))
        variant.isReadOnly = false
        let other = LayerBase(uuid: layer.uuid, name: "Replacement", type: .heal, context: nil)
        other.setNativeMaskAsset(original)
        variant.layers[1] = other
        XCTAssertFalse(try selection.delete(from: variant, layer: other))
        XCTAssertEqual(layer.nativeMaskAsset, original)
        XCTAssertEqual(other.nativeMaskAsset, original)
        XCTAssertFalse(COUndoRedoManager.shared.canUndo)
    }

    private func fixture(zoom: Double = 1) throws -> (VariantBase, LayerBase, NativeMaskAsset, GradientMaskViewportState, NativeRepairSourceDrag) {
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
            NativeCoverArrow(rawType: 1, sourceXBits: x.bitPattern, sourceYBits: Float(20).bitPattern,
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
        let session = try NativeCoverArrowSourceSession(variant: variant, layer: layer, index: 0)
        let geometry = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 100, rawHeight: 80))
        let viewport = GradientMaskViewportState(settings: IC_ProcessSettings(), sourceSize: geometry.rawSize,
            viewerSize: geometry.canvasSize, zoom: zoom, viewport: CGRect(x: 0, y: 0, width: 1, height: 1))
        let projection = try XCTUnwrap(NativeRepairViewportProjection(geometry: geometry,
            cropPixelRect: CGRect(origin: .zero, size: geometry.canvasSize), viewerSize: viewport.viewerSize,
            zoomLevel: viewport.zoom, viewportRect: viewport.viewport))
        if zoom == 1 { XCTAssertEqual(projection.firstSourceHit(at: press, arrows: arrows), 0) }
        return (variant, layer, asset, viewport, NativeRepairSourceDrag(session: session, projection: projection,
            generation: 4, viewport: viewport, start: press))
    }
}
