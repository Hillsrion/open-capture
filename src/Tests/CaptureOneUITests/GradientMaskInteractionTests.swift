import XCTest
import AppCoreShared
import DataCore
import ImageCore
@testable import CaptureOneUI

@MainActor
final class GradientMaskInteractionTests: XCTestCase {
    private var variants: [VariantBase] = []
    private let linear = LinearGradientMask(start: CGPoint(x: 0.1, y: 0.2), end: CGPoint(x: 0.8, y: 0.7))

    override func tearDown() {
        AdjustmentToolController.shared.bind(to: nil)
        for variant in variants { COUndoRedoManager.shared.clearHistory(for: variant) }
        variants = []
        super.tearDown()
    }

    func testPreviewDoesNotChangeCommittedMaskGeometryOrHistoryAndCancelRestoresRendering() async throws {
        let (variant, layer) = makeVariant()
        let controller = AdjustmentToolController.shared
        let baseline = COUndoRedoManager.shared.stack(for: variant).currentItem?.id
        controller.previewLinearGradient(linear)
        try await waitForPreview(layer)
        let parameters = try GradientMaskGeometry.parameters(linear: linear, dimensions: .init(width: 41, height: 21))
        XCTAssertEqual(layer.renderingMask, try parameters.raster(width: 41, height: 21).pixels.map { Float($0) / 255 })
        XCTAssertEqual(layer.mask, Array(repeating: 0, count: 41 * 21))
        XCTAssertNil(layer.linearGradient)
        XCTAssertNil(layer.nativeProceduralParameters)
        XCTAssertEqual(COUndoRedoManager.shared.stack(for: variant).currentItem?.id, baseline)
        controller.cancelGradientPreview()
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertEqual(layer.renderingMask, layer.mask)
    }

    func testSupersededPreviewAndSelectionChangeCannotPublishIntoPreviousTarget() async throws {
        let (_, oldLayer) = makeVariant()
        let controller = AdjustmentToolController.shared
        controller.currentLinearGradient = linear
        controller.previewLinearGradient(linear)
        let (_, layer) = makeVariant()
        XCTAssertNil(controller.currentLinearGradient)
        let radial = RadialGradientMask(center: CGPoint(x: 0.5, y: 0.6), radius: CGSize(width: 0.8, height: 0.6), rotation: 27, feather: 0.35)
        controller.previewLinearGradient(linear)
        controller.previewRadialGradient(radial)
        try await waitForPreview(layer)
        XCTAssertNil(oldLayer.maskPreviewOwner)
        XCTAssertEqual(oldLayer.renderingMask, oldLayer.mask)
        let parameters = try GradientMaskGeometry.parameters(radial: radial, dimensions: .init(width: 41, height: 21))
        XCTAssertEqual(layer.renderingMask, try parameters.raster(width: 41, height: 21).pixels.map { Float($0) / 255 })
    }

    func testPublishedPreviewIsClearedImmediatelyWhenBindingChanges() async throws {
        let (_, layer) = makeVariant()
        AdjustmentToolController.shared.previewLinearGradient(linear)
        try await waitForPreview(layer)
        AdjustmentToolController.shared.bind(to: nil)
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertEqual(layer.renderingMask, layer.mask)
    }

    func testFailedWorkerClearsPreviousCoverageInsteadOfShowingItUnderNewHandles() async throws {
        let (_, layer) = makeVariant()
        let controller = AdjustmentToolController.shared
        controller.previewLinearGradient(linear)
        try await waitForPreview(layer)
        // Float32 coordinates fit, but their difference overflows in the
        // native evaluator. This fails in the worker, not in UI parameter encoding.
        let invalid = LinearGradientMask(start: CGPoint(x: 8e36, y: 8e36), end: CGPoint(x: -8e36, y: -8e36))
        let parameters = try GradientMaskGeometry.parameters(linear: invalid, dimensions: .init(width: 41, height: 21))
        XCTAssertThrowsError(try parameters.raster(width: 41, height: 21))
        controller.previewLinearGradient(invalid)
        for _ in 0..<200 {
            if layer.maskPreviewOwner == nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertEqual(layer.renderingMask, layer.mask)
        XCTAssertNil(layer.nativeProceduralParameters)
        AppCommandCenter.shared.notice = nil
    }

    func testCommitCreatesNativeCoverageAndOneUndoRedoTransaction() throws {
        let (variant, layer) = makeVariant()
        let controller = AdjustmentToolController.shared
        controller.currentLinearGradient = linear
        controller.commitLinearGradient(linear)
        let parameters = try XCTUnwrap(layer.nativeProceduralParameters)
        XCTAssertEqual(parameters.kind, .linear)
        let pixels = try parameters.raster(width: 41, height: 21).pixels.map { Float($0) / 255 }
        XCTAssertEqual(layer.mask, pixels)
        XCTAssertNotNil(layer.linearGradient)
        XCTAssertNil(controller.currentLinearGradient)
        XCTAssertNil(layer.maskPreviewOwner)
        let history = COUndoRedoManager.shared
        history.undo(for: variant)
        XCTAssertEqual(variant.activeLayer?.mask, Array(repeating: 0, count: 41 * 21))
        XCTAssertNil(variant.activeLayer?.linearGradient)
        XCTAssertFalse(history.stack(for: variant).canUndo)
        history.redo(for: variant)
        XCTAssertEqual(variant.activeLayer?.mask, pixels)
        XCTAssertEqual(variant.activeLayer?.nativeProceduralParameters, parameters)
    }

    func testUnsupportedLayerAndReadOnlyVariantRejectWithoutMutation() throws {
        let (variant, layer) = makeVariant()
        let before = layer.mask
        for type in [LayerBase.LayerType.background, .clone, .heal] {
            layer.type = type
            XCTAssertThrowsError(try GradientMaskEditor.applyLinear(linear, to: variant))
            XCTAssertEqual(layer.mask, before)
        }
        layer.type = .adjustment
        variant.isReadOnly = true
        XCTAssertThrowsError(try GradientMaskEditor.applyLinear(linear, to: variant))
        XCTAssertEqual(layer.mask, before)
        XCTAssertNil(layer.nativeProceduralParameters)
    }

    private func waitForPreview(_ layer: LayerBase) async throws {
        for _ in 0..<200 {
            if layer.maskPreviewOwner != nil { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Gradient preview did not publish within two seconds")
    }

    private func makeVariant() -> (VariantBase, LayerBase) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/gradient-test.raw", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 41, "ZHEIGHT": 21])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(uuid: UUID().uuidString, name: "Gradient", type: .adjustment, context: variant.managedObjectContext)
        layer.setMask(Array(repeating: 0, count: 41 * 21), width: 41, height: 21)
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        variants.append(variant)
        AdjustmentToolController.shared.bind(to: variant)
        return (variant, layer)
    }
}
