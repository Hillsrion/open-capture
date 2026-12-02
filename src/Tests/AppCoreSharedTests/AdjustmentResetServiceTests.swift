import AppCoreShared
import XCTest

/// The measured Reset All law (AppCoreShared 0xd90b8 MOVariant.resetToDefaults
/// -> 0xd8ca4 resetToDefaultsWithKeys:): Reset All REMOVES the structures the
/// gated keys own - removeAllLocalAdjustmentLayers under
/// _localAdjustmentLayersKey, removeAllRetouchingLayers under
/// _retouchingLayersKey, and removeBlemishProtectionMask under
/// _retouchingBlemishProtectionMaskUUIDKey (the local layers are disabled
/// first, ZENABLED=0, before the removal) - and then clears the property
/// keys. It does NOT merely clear layer adjustments while preserving masks
/// and layer identity.
final class AdjustmentResetServiceTests: XCTestCase {
    func testResetAllRemovesLayersAndTheBlemishProtectionMask() {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/synthetic-reset.nef", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        let mc = MCVariant(dictionary: ["ZEXPOSURE": 1.5, "ZCONTRAST": 3])
        variant.mcVariant = mc

        let local = LayerBase(uuid: "reset-layer", name: "Brushed", type: .adjustment, context: nil)
        local.isVisible = true
        let mcLayer = MCAdjLayer(dictionary: ["ZEXPOSURE": 2])
        local.mcLayer = mcLayer
        variant.layers.append(local)
        mc.layers.append(mcLayer)

        XCTAssertTrue(variant.ensureBlemishProtectionMask(width: 2, height: 1))
        variant.setBlemishProtectionMask([0.5, 0.75])
        XCTAssertNotNil(variant.blemishProtectionMaskUUID)
        XCTAssertNotNil(variant.blemishProtectionMask)

        COAdjustmentResetService.shared.reset(variant, mode: .all)
        defer { COUndoRedoManager.shared.clearHistory(for: variant) }

        // The property keys clear.
        XCTAssertNil(mc.objectForKey("ZEXPOSURE"))
        XCTAssertNil(mc.objectForKey("ZCONTRAST"))
        // The local layers are removed (and were disabled first).
        XCTAssertTrue(mc.layers.isEmpty)
        XCTAssertEqual(mcLayer.objectForKey("ZENABLED") as? Int, 0)
        // The variant-owned blemish protection mask is removed with its UUID key.
        XCTAssertNil(variant.blemishProtectionMaskUUID)
        XCTAssertNil(variant.blemishProtectionMask)
        XCTAssertEqual(variant.blemishProtectionMaskWidth, 0)
        XCTAssertEqual(variant.blemishProtectionMaskHeight, 0)
    }

    func testResetAllLeavesAVariantWithoutProtectionMaskUntouched() {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/synthetic-reset2.nef", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        let mc = MCVariant(dictionary: ["ZEXPOSURE": 1])
        variant.mcVariant = mc

        COAdjustmentResetService.shared.reset(variant, mode: .all)
        defer { COUndoRedoManager.shared.clearHistory(for: variant) }

        XCTAssertNil(mc.objectForKey("ZEXPOSURE"))
        XCTAssertNil(variant.blemishProtectionMaskUUID)
    }
}
