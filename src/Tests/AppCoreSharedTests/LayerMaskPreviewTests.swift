import AppCoreShared
import ImageCore
import XCTest

final class LayerMaskPreviewTests: XCTestCase {
    func testPreviewIsViewerOnlyAndCannotEnterHistoryOrExportSettings() throws {
        let variant = VariantBase(variantUUID: UUID().uuidString, image: nil, context: nil)
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(uuid: "drawing", name: "Drawing", context: nil)
        layer.setMask([0, 1, 0, 1], width: 4, height: 1)
        variant.layers.append(layer)
        let preview: [Float] = [0.25, 0.75, 0.25, 0.75]
        let owner = UUID()
        XCTAssertTrue(layer.setMaskPreview(preview, width: 2, height: 2, owner: owner))
        XCTAssertEqual(layer.mask, [0, 1, 0, 1])
        XCTAssertEqual(layer.maskSize, CGSize(width: 4, height: 1))
        XCTAssertEqual(layer.renderingMask, preview)
        XCTAssertEqual(layer.resolvedRenderingMaskSize(), CGSize(width: 2, height: 2))

        let viewer = VariantProcessSettingsBuilder.makeSettings(for: variant, includeMaskPreviews: true).localAdjustments[0]
        XCTAssertEqual(viewer.maskData, preview)
        XCTAssertEqual(viewer.maskWidth, 2)
        XCTAssertEqual(viewer.maskHeight, 2)
        let immutable = VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments[0]
        XCTAssertEqual(immutable.maskData, layer.mask)
        XCTAssertEqual(immutable.maskWidth, 4)
        XCTAssertEqual(immutable.maskHeight, 1)
        let recipe = OutputRecipe(name: "JPEG", recipe: MCRecipe(dictionary: [:]), context: ObjectContext())
        let exported = ExportTranslator().translate(variant: variant, recipe: recipe).0.localAdjustments[0]
        XCTAssertEqual(exported.maskData, layer.mask)
        XCTAssertEqual(exported.maskWidth, 4)
        XCTAssertEqual(exported.maskHeight, 1)
        let copied = try XCTUnwrap(COVariantHistorySnapshot(variant: variant).makeLayerCopies(context: nil).last)
        XCTAssertEqual(copied.mask, layer.mask)
        XCTAssertEqual(copied.renderingMask, layer.mask)
        XCTAssertNil(copied.maskPreviewOwner)
        XCTAssertFalse(variant.isModified)
    }

    func testOnlyOwnerCanReplaceOrClearPreview() {
        let layer = LayerBase(uuid: "drawing", name: "Drawing", context: nil)
        layer.setMask([0, 1], width: 2, height: 1)
        let owner = UUID(), other = UUID()
        XCTAssertTrue(layer.setMaskPreview([0.2, 0.8], width: 2, height: 1, owner: owner))
        XCTAssertFalse(layer.setMaskPreview([1, 1], width: 2, height: 1, owner: other))
        layer.clearMaskPreview(owner: other)
        XCTAssertEqual(layer.renderingMask, [0.2, 0.8])
        XCTAssertEqual(layer.maskPreviewOwner, owner)
        XCTAssertTrue(layer.setMaskPreview([0.4, 0.6], width: 2, height: 1, owner: owner))
        layer.clearMaskPreview(owner: owner)
        XCTAssertEqual(layer.renderingMask, layer.mask)
        XCTAssertNil(layer.maskPreviewOwner)
    }

    func testCanonicalMaskAndUUIDChangesInvalidateTransientPixels() {
        let layer = LayerBase(uuid: "drawing", name: "Drawing", context: nil)
        layer.setMask([0, 1], width: 2, height: 1)
        let owner = UUID()
        XCTAssertTrue(layer.setMaskPreview([0.2, 0.8], width: 2, height: 1, owner: owner))
        layer.setMask([1, 0], width: 1, height: 2)
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertEqual(layer.renderingMask, [1, 0])
        XCTAssertEqual(layer.resolvedRenderingMaskSize(), CGSize(width: 1, height: 2))
        XCTAssertTrue(layer.setMaskPreview([0.5, 0.5], width: 1, height: 2, owner: owner))
        layer.maskUUID = UUID().uuidString
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertEqual(layer.renderingMask, [1, 0])
        XCTAssertTrue(layer.setMaskPreview([0.5, 0.5], width: 1, height: 2, owner: owner))
        layer.mask = nil
        XCTAssertNil(layer.renderingMask)
        XCTAssertNil(layer.maskPreviewOwner)
        XCTAssertNil(layer.resolvedRenderingMaskSize())
    }

    func testInvalidPreviewDoesNotDisplaceOwnedValidPreview() {
        let layer = LayerBase(uuid: "drawing", name: "Drawing", context: nil)
        let owner = UUID()
        XCTAssertTrue(layer.setMaskPreview([0, 1], width: 2, height: 1, owner: owner))
        XCTAssertFalse(layer.setMaskPreview([0], width: 2, height: 1, owner: owner))
        XCTAssertFalse(layer.setMaskPreview([0], width: 0, height: 1, owner: owner))
        XCTAssertFalse(layer.setMaskPreview([0], width: Int.max, height: 2, owner: owner))
        XCTAssertFalse(layer.setMaskPreview([.nan], width: 1, height: 1, owner: owner))
        XCTAssertFalse(layer.setMaskPreview([.infinity], width: 1, height: 1, owner: owner))
        XCTAssertEqual(layer.renderingMask, [0, 1])
        XCTAssertEqual(layer.maskPreviewOwner, owner)
    }
}
