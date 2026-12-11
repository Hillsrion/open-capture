import AppKit
import ImageCore
import XCTest
@testable import AppCoreShared

/// The comparison tool's Before image: the original CompareBeforeSettingsProvider
/// (AppCoreShared 0x1ba524..0x1babcc) resets every adjustment-layer key that
/// is not one of the 22 geometry keys and clears the local adjustment layers.
final class BeforeSettingsTests: XCTestCase {
    func testBeforeKeepsTheGeometryKeysAndResetsEveryOtherAdjustment() throws {
        let variant = makeVariant(properties: [
            "ZEXPOSURE": 1.0,
            "ZCONTRAST": 8.0,
            "ZBRIGHTNESS": 6.0,
            "ZSATURATION": 12.0,
            "ZKELVIN": 5600.0,
            "ZTINT": 6.0,
            "ZHIGHLIGHTS": -20.0,
            "ZCLARITY_AMOUNT": 30.0,
            "ZSHARP_AMOUNT": 75.0,
            "ZNR_LUMINANCE": 10.0,
            "ZLENS_DISTORTION": 14.0,
            "ZLENS_LIGHT_FALLOFF": 25.0,
            "ZLENS_SHARPNESS_FALLOFF": 40.0,
            "ZCHROMATIC_ABERRATION": true,
            "ZDIFFRACTION": true,
            "ZICC_PROFILE": "Generic RGB",
            "ZTONE_CURVE": "Linear",
            "ZFILM_GRAIN_AMOUNT": 35.0,
            // Geometry: kept.
            "ZCROP_RECT": CGRect(x: 0.1, y: 0.2, width: 0.7, height: 0.6),
            "ZROTATION_ANGLE": 3.5,
            "ZFLIP_HORIZONTAL": true,
            "ZFLIP_VERTICAL": false,
            "ZKEYSTONE_TILTX": 12.0,
            "ZKEYSTONE_TILTY": -4.0,
            "ZKEYSTONE_AMOUNT": 60.0,
            "ZKEYSTONE_ASPECT": 1.2,
            "ZKEYSTONE_SKEW": 3.0,
            // KeystoneFocalLength is MCAdjLayerKeys[57], skipped by geometryKeys.
            "ZKEYSTONE_FOCALLENGTH": 80.0
        ])

        let after = VariantProcessSettingsBuilder.makeSettings(for: variant)
        let before = VariantProcessSettingsBuilder.makeBeforeSettings(for: variant)

        // The adjusted image carries every value.
        XCTAssertEqual(after.exposure, 1)
        XCTAssertEqual(after.kelvin, 5600)
        XCTAssertEqual(after.tint, 6)
        XCTAssertEqual(after.inputProfileID, "Generic RGB")
        XCTAssertEqual(after.toneCurveID, "Linear")
        XCTAssertEqual(after.sharpening.amount, 75)
        XCTAssertEqual(after.noiseReduction.luminance, 10)
        XCTAssertEqual(after.lensCorrection.lightFalloff, 25)
        XCTAssertEqual(after.lensCorrection.sharpnessFalloff, 40)
        XCTAssertTrue(after.lensCorrection.chromaticAberration)
        XCTAssertTrue(after.lensCorrection.diffraction)
        XCTAssertEqual(after.filmGrain.amount, 35)
        XCTAssertEqual(after.geometry.keystoneFocalLength, 80)

        // The Before image: the geometry keys survive ...
        XCTAssertEqual(before.geometry.cropRect, after.geometry.cropRect)
        XCTAssertEqual(before.geometry.rotation, after.geometry.rotation)
        XCTAssertEqual(before.flipHorizontal, after.flipHorizontal)
        XCTAssertEqual(before.flipVertical, after.flipVertical)
        XCTAssertEqual(before.geometry.keystoneTiltX, 12)
        XCTAssertEqual(before.geometry.keystoneTiltY, -4)
        XCTAssertEqual(before.geometry.keystoneAmount, 60)
        XCTAssertEqual(before.geometry.keystoneAspect, 1.2)
        XCTAssertEqual(before.geometry.keystoneSkew, 3)
        XCTAssertEqual(before.lensCorrection.distortion, 14)

        // ... and every other adjustment-layer key takes its default.
        XCTAssertEqual(before.exposure, 0)
        XCTAssertEqual(before.contrast, 0)
        XCTAssertEqual(before.brightness, 0)
        XCTAssertEqual(before.saturation, 0)
        XCTAssertEqual(before.highlight, 0)
        XCTAssertEqual(before.clarity.amount, 0)
        XCTAssertEqual(before.kelvin, 5000)
        XCTAssertEqual(before.tint, 0)
        XCTAssertNil(before.rawWhiteBalance)
        XCTAssertNil(before.inputProfileID)
        XCTAssertEqual(before.toneCurveID, "Auto")
        // The reader's defaults are the ones an unedited variant gets.
        XCTAssertEqual(before.sharpening.amount, 100)
        XCTAssertEqual(before.noiseReduction.luminance, 50)
        XCTAssertEqual(before.filmGrain.amount, 0)
        XCTAssertEqual(before.lensCorrection.lightFalloff, 0)
        XCTAssertEqual(before.lensCorrection.sharpnessFalloff, 0)
        XCTAssertFalse(before.lensCorrection.chromaticAberration)
        XCTAssertFalse(before.lensCorrection.diffraction)
        XCTAssertEqual(before.geometry.keystoneFocalLength, 35)
        XCTAssertEqual(before.levels.levelsRGB.midtone, 1)
        // The Basic color editor's neutral wedges are the same as an unedited variant's.
        XCTAssertEqual(before.colorCorrectionList.count,
                       VariantProcessSettingsBuilder.makeSettings(for: makeVariant(properties: [:])).colorCorrectionList.count)
    }

    func testBeforeDropsTheLocalLayersAndTheProtectionMask() throws {
        let variant = makeVariant(properties: ["ZEXPOSURE": 0.5])
        let local = LayerBase(uuid: "local", name: "Local", type: .adjustment, context: nil)
        local.opacity = 0.42
        local.isVisible = false
        local.setMask([0, 1, 1, 0], width: 4, height: 1)
        local.mcLayer = MCAdjLayer(dictionary: ["ZEXPOSURE": 2.0, "ZCLARITY_AMOUNT": 17.0])
        local.repairArrows = [RepairArrow(
            source: CGPoint(x: 0.2, y: 0.3), destination: CGPoint(x: 0.6, y: 0.7), type: .heal,
            radius: 0.04, hardness: 0.75, opacity: 0.8
        )]
        variant.layers.append(local)
        variant.blemishProtectionMask = [0, 1, 1, 0]
        variant.blemishProtectionMaskWidth = 2
        variant.blemishProtectionMaskHeight = 2

        let after = VariantProcessSettingsBuilder.makeSettings(for: variant)
        let before = VariantProcessSettingsBuilder.makeBeforeSettings(for: variant)

        XCTAssertEqual(after.localAdjustments[0].exposure, 2)
        XCTAssertEqual(after.localAdjustments[0].settings.clarity.amount, 17)
        XCTAssertEqual(after.localAdjustments[0].opacity, 0.42)
        XCTAssertFalse(after.localAdjustments[0].isVisible)
        XCTAssertEqual(after.localAdjustments[0].maskData ?? [], [0, 1, 1, 0])
        XCTAssertEqual(after.localAdjustments[0].repairArrows.count, 1)
        XCTAssertNotNil(after.localAdjustments[0].settings.retouching.blemishProtectionMask)

        // MCVariantKeys[3] (the local adjustment layers) is cleared.
        for (index, slot) in before.localAdjustments.enumerated() {
            let empty = IC_LocalAdjustCfg(layerId: UInt32(index))
            XCTAssertEqual(slot.exposure, 0)
            XCTAssertEqual(slot.settings.clarity.amount, 0)
            XCTAssertEqual(slot.opacity, empty.opacity)
            XCTAssertEqual(slot.isVisible, empty.isVisible)
            XCTAssertNil(slot.maskData)
            XCTAssertEqual(slot.maskWidth, 0)
            XCTAssertEqual(slot.maskHeight, 0)
            XCTAssertTrue(slot.repairArrows.isEmpty)
            XCTAssertNil(slot.nativeRepair)
            XCTAssertNil(slot.settings.retouching.blemishProtectionMask)
        }
    }

    func testEveryGeometryKeyTheBuilderKeepsIsAnsweredInTheBeforeImage() throws {
        // The kept keys must be the ones the Before reader consults: a key in
        // the set that the builder never reads would be a silent reset.
        let variant = makeVariant(properties: [
            "ZCROP": "100;100;400;300", "ZROTATION": 90, "ZFLIP": 1,
            "ZKEYSTONE_TILTX": 12.0, "ZLENS_DISTORTION": 14.0
        ])
        let before = VariantProcessSettingsBuilder.makeBeforeSettings(for: variant)
        let after = VariantProcessSettingsBuilder.makeSettings(for: variant)
        XCTAssertEqual(before.lensCorrection.distortion, after.lensCorrection.distortion)
        XCTAssertEqual(before.lensCorrection.distortion, 14)
        XCTAssertEqual(before.geometry.keystoneTiltX, 12)
        XCTAssertEqual(before.geometry.cropRect, after.geometry.cropRect)
        XCTAssertEqual(before.geometry.rotation, after.geometry.rotation)
        XCTAssertEqual(before.flipHorizontal, after.flipHorizontal)
        XCTAssertEqual(before.flipVertical, after.flipVertical)
        XCTAssertEqual(before.geometry.nativeCanvasOrientation, after.geometry.nativeCanvasOrientation)
    }

    func testBeforeDoesNotTouchTheVariant() throws {
        let variant = makeVariant(properties: ["ZEXPOSURE": 1.0, "ZLENS_DISTORTION": 14.0])
        _ = VariantProcessSettingsBuilder.makeBeforeSettings(for: variant)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZEXPOSURE") as? Double, 1)
        XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: variant).exposure, 1)
    }

    private func makeVariant(properties: [String: Any]) -> VariantBase {
        let variant = VariantBase(variantUUID: UUID().uuidString, image: nil, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: properties)
        return variant
    }
}
