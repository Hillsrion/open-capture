import CoreGraphics
import Foundation
import ImageCore
import XCTest
@testable import AppCoreShared

final class MaskRefineProcessSettingsTests: XCTestCase {
    func testLumaExcludesNormalCoversButKeepsLaterCloneAndHealEvenWithoutArrows() throws {
        let variant = makeVariant(properties: ["ZEXPOSURE": 1.5])
        let earlier = makeLayer("earlier", exposure: 2)
        let current = makeLayer("current", exposure: 3)
        let clone = makeLayer("clone", exposure: 4, type: .clone)
        let heal = makeLayer("heal", exposure: 5, type: .heal)
        let later = makeLayer("later", exposure: 6)
        variant.layers += [earlier, current, clone, heal, later]
        let luma = try XCTUnwrap(VariantProcessSettingsBuilder.makeLumaRangeSettings(for: variant, layer: current))
        let refine = try XCTUnwrap(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: current))
        XCTAssertEqual(luma.exposure, 1.5)
        XCTAssertEqual(luma.localAdjustments[0].maskData, earlier.mask)
        assertExcluded(luma.localAdjustments[1]); assertExcluded(luma.localAdjustments[4])
        XCTAssertEqual(luma.localAdjustments[2].maskData, clone.mask)
        XCTAssertEqual(luma.localAdjustments[3].maskData, heal.mask)
        XCTAssertTrue(luma.localAdjustments[2].repairArrows.isEmpty)
        assertExcluded(refine.localAdjustments[2]); assertExcluded(refine.localAdjustments[3])
    }

    func testLumaPreservesLaterRepairArrowsAndIgnoresTheirTransientPreviews() throws {
        let variant = makeVariant()
        let current = makeLayer("current")
        let repair = makeLayer("repair", type: .heal)
        repair.repairArrows = [RepairArrow(source: CGPoint(x: 0.2, y: 0.3), destination: CGPoint(x: 0.6, y: 0.7),
                                         type: .heal, radius: 0.04, hardness: 0.75, opacity: 0.8)]
        variant.layers += [current, repair]
        XCTAssertTrue(repair.setMaskPreview([0, 0], width: 2, height: 1, owner: UUID()))
        let settings = try XCTUnwrap(VariantProcessSettingsBuilder.makeLumaRangeSettings(for: variant, layer: current))
        XCTAssertEqual(settings.localAdjustments[1].maskData, repair.mask)
        XCTAssertEqual(settings.localAdjustments[1].repairArrows.count, 1)
        XCTAssertEqual(settings.localAdjustments[1].repairArrows[0].kind, .heal)
        XCTAssertNotNil(repair.maskPreviewOwner)
    }

    func testLumaRefusesOpaqueImportedMaskRolesRatherThanGuessingZeroCover() throws {
        let variant = makeVariant()
        let current = makeLayer("current"), imported = makeLayer("imported")
        variant.layers += [current, imported]
        imported.maskLoadingError = "Unsupported native Cover/Hdr type101"
        XCTAssertNil(VariantProcessSettingsBuilder.makeLumaRangeSettings(for: variant, layer: current))
        let refine = try XCTUnwrap(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: current))
        assertExcluded(refine.localAdjustments[1])
        variant.layers.swapAt(1, 2)
        XCTAssertNil(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: current))
        imported.maskLoadingError = nil
        XCTAssertNotNil(VariantProcessSettingsBuilder.makeLumaRangeSettings(for: variant, layer: current))
    }

    func testSnapshotPreservesGlobalSettingsAndEarlierLocalStack() throws {
        let variant = makeVariant(properties: [
            "ZEXPOSURE": 1.25, "ZCONTRAST": 12, "ZBRIGHTNESS": 7, "ZSATURATION": -4,
            "ZKELVIN": 6200, "ZTINT": 3, "ZHIGHLIGHTS": 24, "ZSHADOWS": 18,
            "ZWHITES": 11, "ZBLACKS": -9, "ZCLARITY_AMOUNT": 21, "ZSTRUCTURE_AMOUNT": 14,
            "ZDEHAZE_AMOUNT": 17, "ZSHARP_AMOUNT": 80, "ZNR_LUMINANCE": 34,
            "ZLENS_DISTORTION": 8, "ZLCC_PROFILE_UUID": "synthetic-lcc",
            "ZCROP_RECT": CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.7),
            "ZROTATION_ANGLE": 2.5, "ZKEYSTONE_TILTX": 4, "ZFLIP_HORIZONTAL": true,
            "ZLEVELS_BLACK_RGB": 0.08, "ZBW_ENABLED": true, "ZBW_RED": 23,
            "ZNEGATIVE_FILM_ENABLED": true, "ZFILM_GRAIN_AMOUNT": 19,
            "ZICC_PROFILE": "Synthetic input profile", "ZTONE_CURVE": "Linear",
            "ZCURVE_POINTS_LUMA": [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.6), CGPoint(x: 1, y: 1)]
        ])
        let earlier = makeLayer("earlier", exposure: 2)
        earlier.opacity = 42
        earlier.mcLayer?.setObject(31, forKey: "ZCLARITY")
        earlier.mcLayer?.setObject(27, forKey: "ZHIGHLIGHTRECOVERY")
        earlier.mcLayer?.setObject(18, forKey: "RetouchingBlemishRemovalAmount")
        let hidden = makeLayer("hidden", exposure: 3)
        hidden.isVisible = false
        let current = makeLayer("current", exposure: 4)
        let later = makeLayer("later", exposure: 5)
        variant.layers += [earlier, hidden, current, later]
        variant.activeLayerIndex = 1 // The explicit target, not the selected tool, sets the boundary.
        let full = VariantProcessSettingsBuilder.makeSettings(for: variant)
        let snapshot = try XCTUnwrap(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: current))

        XCTAssertEqual(snapshot.exposure, full.exposure)
        XCTAssertEqual(snapshot.contrast, full.contrast)
        XCTAssertEqual(snapshot.brightness, full.brightness)
        XCTAssertEqual(snapshot.saturation, full.saturation)
        XCTAssertEqual(snapshot.kelvin, full.kelvin)
        XCTAssertEqual(snapshot.tint, full.tint)
        XCTAssertEqual(snapshot.highlight, full.highlight)
        XCTAssertEqual(snapshot.shadow, full.shadow)
        XCTAssertEqual(snapshot.white, full.white)
        XCTAssertEqual(snapshot.black, full.black)
        XCTAssertEqual(snapshot.clarity.amount, full.clarity.amount)
        XCTAssertEqual(snapshot.clarity.structureAmount, full.clarity.structureAmount)
        XCTAssertEqual(snapshot.dehazeAmount, full.dehazeAmount)
        XCTAssertEqual(snapshot.sharpening.amount, full.sharpening.amount)
        XCTAssertEqual(snapshot.noiseReduction.luminance, full.noiseReduction.luminance)
        XCTAssertEqual(snapshot.lensCorrection.distortion, full.lensCorrection.distortion)
        XCTAssertEqual(snapshot.lensCorrection.lccProfileUUID, full.lensCorrection.lccProfileUUID)
        XCTAssertEqual(snapshot.geometry.cropRect, full.geometry.cropRect)
        XCTAssertEqual(snapshot.geometry.rotation, full.geometry.rotation)
        XCTAssertEqual(snapshot.geometry.keystoneTiltX, full.geometry.keystoneTiltX)
        XCTAssertEqual(snapshot.flipHorizontal, full.flipHorizontal)
        XCTAssertEqual(snapshot.levels.levelsRGB.shadow, full.levels.levelsRGB.shadow)
        XCTAssertEqual(snapshot.blackAndWhite.enabled, full.blackAndWhite.enabled)
        XCTAssertEqual(snapshot.blackAndWhite.red, full.blackAndWhite.red)
        XCTAssertEqual(snapshot.negativeFilm.isEnabled, full.negativeFilm.isEnabled)
        XCTAssertEqual(snapshot.filmGrain.amount, full.filmGrain.amount)
        XCTAssertEqual(snapshot.inputProfileID, full.inputProfileID)
        XCTAssertEqual(snapshot.toneCurveID, full.toneCurveID)
        XCTAssertEqual(snapshot.gradationCurves.curveL.count, 3)
        XCTAssertEqual(snapshot.gradationCurves.curveL.points[1].y, full.gradationCurves.curveL.points[1].y)
        XCTAssertEqual(snapshot.localAdjustments.count, 16)
        XCTAssertEqual(snapshot.localAdjustments.map(\.layerId), full.localAdjustments.map(\.layerId))
        XCTAssertEqual(snapshot.localAdjustments[0].settings.exposure, 2)
        XCTAssertEqual(snapshot.localAdjustments[0].settings.clarity.amount, 31)
        XCTAssertEqual(snapshot.localAdjustments[0].settings.hdr.highlights, 27)
        XCTAssertEqual(snapshot.localAdjustments[0].settings.retouching.blemishRemovalAmount, 18)
        XCTAssertEqual(snapshot.localAdjustments[0].opacity, 0.42)
        XCTAssertEqual(snapshot.localAdjustments[0].maskData, earlier.mask)
        XCTAssertEqual(snapshot.localAdjustments[0].maskWidth, 2)
        XCTAssertEqual(snapshot.localAdjustments[0].maskHeight, 1)
        XCTAssertFalse(snapshot.localAdjustments[1].isVisible)
        XCTAssertEqual(snapshot.localAdjustments[1].maskData, hidden.mask)
        for index in 2..<16 { assertExcluded(snapshot.localAdjustments[index]) }
        XCTAssertTrue(snapshot.localAdjustments[2].isVisible)
        XCTAssertEqual(snapshot.localAdjustments[2].opacity, current.opacity)
        XCTAssertEqual(snapshot.localAdjustments[2].settings.exposure, 4)
        XCTAssertEqual(snapshot.localAdjustments[3].settings.exposure, 5)
        XCTAssertEqual(current.mask, [0.25, 0.75])
        XCTAssertTrue(current.isVisible)
        XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments[2].maskData, current.mask)
    }

    func testSnapshotUsesCommittedMasksWithoutClearingPreviews() throws {
        let variant = makeVariant()
        let earlier = makeLayer("earlier")
        let current = makeLayer("current")
        variant.layers += [earlier, current]
        let owner = UUID()
        XCTAssertTrue(earlier.setMaskPreview([1, 1, 1], width: 1, height: 3, owner: owner))
        XCTAssertTrue(current.setMaskPreview([0, 0, 0], width: 3, height: 1, owner: owner))
        let snapshot = try XCTUnwrap(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: current))
        XCTAssertEqual(snapshot.localAdjustments[0].maskData, [0.25, 0.75])
        XCTAssertEqual(snapshot.localAdjustments[0].maskWidth, 2)
        XCTAssertEqual(snapshot.localAdjustments[0].maskHeight, 1)
        assertExcluded(snapshot.localAdjustments[1])
        XCTAssertEqual(earlier.renderingMask, [1, 1, 1])
        XCTAssertEqual(current.renderingMask, [0, 0, 0])
        XCTAssertEqual(earlier.maskPreviewOwner, owner)
        XCTAssertEqual(current.maskPreviewOwner, owner)
    }

    func testMaskHandleExclusionAlsoExcludesCurrentAndLaterRepairs() throws {
        let variant = makeVariant()
        let earlier = makeLayer("earlier", type: .heal)
        let current = makeLayer("current", type: .clone)
        let later = makeLayer("later", type: .heal)
        for layer in [earlier, current, later] {
            layer.repairArrows = [RepairArrow(source: CGPoint(x: 0.2, y: 0.3),
                                             destination: CGPoint(x: 0.6, y: 0.7),
                                             type: layer.type == .heal ? .heal : .clone,
                                             radius: 0.04, hardness: 0.75, opacity: 0.8)]
        }
        variant.layers += [earlier, current, later]
        let snapshot = try XCTUnwrap(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: current))
        let repair = try XCTUnwrap(snapshot.localAdjustments[0].repairArrows.first)
        XCTAssertEqual(repair.kind, .heal)
        XCTAssertEqual(repair.source, earlier.repairArrows[0].sourcePoint)
        XCTAssertEqual(repair.destination, earlier.repairArrows[0].destinationPoint)
        XCTAssertEqual(repair.radius, 0.04)
        XCTAssertEqual(repair.hardness, 0.75)
        XCTAssertEqual(repair.opacity, 0.8)
        assertExcluded(snapshot.localAdjustments[1])
        assertExcluded(snapshot.localAdjustments[2])
        XCTAssertEqual(current.repairArrows.count, 1)
        XCTAssertEqual(later.repairArrows.count, 1)
        earlier.repairArrows[0].sourcePoint = .zero
        earlier.setMask([1], width: 1, height: 1)
        earlier.mcLayer?.setObject(9, forKey: "ZEXPOSURE")
        XCTAssertEqual(snapshot.localAdjustments[0].repairArrows[0].source, CGPoint(x: 0.2, y: 0.3))
        XCTAssertEqual(snapshot.localAdjustments[0].maskData, [0.25, 0.75])
        XCTAssertEqual(snapshot.localAdjustments[0].settings.exposure, 1)
    }

    func testGuideDoesNotPromoteGlobalRetouchingOntoEarlierNeutralLayer() throws {
        let variant = makeVariant(properties: ["RetouchingBlemishRemovalAmount": 65])
        let earlier = makeLayer("earlier")
        let current = makeLayer("current")
        current.mcLayer?.setObject(43, forKey: "RetouchingBlemishRemovalAmount")
        variant.layers += [earlier, current]
        let snapshot = try XCTUnwrap(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: current))
        XCTAssertTrue(snapshot.localAdjustments[0].settings.retouching.isNeutral)
        XCTAssertEqual(snapshot.localAdjustments[1].settings.retouching.blemishRemovalAmount, 43)
        assertExcluded(snapshot.localAdjustments[1])
        // The viewer/export path enforces the same measured gate: the
        // variant-level amount renders nowhere without per-face records
        // (fillRetouchingLayerProcessSettings, AppCoreShared 0x119b4).
        XCTAssertTrue(VariantProcessSettingsBuilder.makeSettings(for: variant).localAdjustments[0]
            .settings.retouching.isNeutral)
    }

    func testEarlierGeneratedRetouchRoleStillUsesItsGlobalAmounts() throws {
        let variant = makeVariant(properties: ["RetouchingTeethWhiteningBrightness": 52,
                                               "RetouchingBlemishRemovalAmount": 65])
        let teeth = makeLayer("teeth")
        teeth.mcLayer?.setObject(CORetouchFaceDetectionManager.FeatureRole.teeth.rawValue,
                                 forKey: CORetouchFaceDetectionManager.featureRoleKey)
        let current = makeLayer("current")
        variant.layers += [teeth, current]
        let snapshot = try XCTUnwrap(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: current))
        XCTAssertEqual(snapshot.localAdjustments[0].settings.retouching.teethWhiteningBrightness, 52)
        XCTAssertEqual(snapshot.localAdjustments[0].settings.retouching.blemishRemovalAmount, 0)
        XCTAssertEqual(snapshot.localAdjustments[0].maskData, teeth.mask)
    }

    func testFirstLocalExcludesEntireLocalStackWithoutChangingGlobals() throws {
        let variant = makeVariant(properties: ["ZEXPOSURE": 1.5])
        let first = makeLayer("first", exposure: 7)
        variant.layers += [first, makeLayer("later", exposure: 9)]
        let snapshot = try XCTUnwrap(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: first))
        XCTAssertEqual(snapshot.exposure, 1.5)
        for config in snapshot.localAdjustments { assertExcluded(config) }
    }

    func testSixteenthLocalKeepsEveryEarlierSlotWithoutCompaction() throws {
        let variant = makeVariant()
        let locals = (0..<18).map { makeLayer("local-\($0)", exposure: Float($0 + 1)) }
        locals[4].isVisible = false
        variant.layers += locals
        let snapshot = try XCTUnwrap(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: locals[15]))
        for index in 0..<15 {
            XCTAssertEqual(snapshot.localAdjustments[index].layerId, UInt32(index))
            XCTAssertEqual(snapshot.localAdjustments[index].settings.exposure, Float(index + 1))
            XCTAssertEqual(snapshot.localAdjustments[index].maskData, locals[index].mask)
        }
        XCTAssertFalse(snapshot.localAdjustments[4].isVisible)
        assertExcluded(snapshot.localAdjustments[15])
        XCTAssertNil(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: locals[16]))
        XCTAssertNil(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: locals[17]))
    }

    func testRejectsMissingModelBackgroundAndForeignLayerEvenWithMatchingUUID() throws {
        let variant = makeVariant()
        let current = makeLayer("current")
        variant.layers.append(current)
        let background = try XCTUnwrap(variant.layers.first)
        XCTAssertNil(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: background))
        XCTAssertNil(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: makeLayer("current")))
        let foreign = makeVariant()
        foreign.layers.append(current)
        let other = makeLayer("other")
        foreign.layers.append(other)
        XCTAssertNil(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: other))
        variant.mcVariant = nil
        XCTAssertNil(VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: current))
    }

    private func makeVariant(properties: [String: Any] = [:]) -> VariantBase {
        let variant = VariantBase(variantUUID: UUID().uuidString, image: nil, context: nil)
        variant.mcVariant = MCVariant(dictionary: properties)
        return variant
    }

    private func makeLayer(_ id: String, exposure: Float = 1, type: LayerBase.LayerType = .adjustment) -> LayerBase {
        let layer = LayerBase(uuid: id, name: id, type: type, context: nil)
        layer.mcLayer = MCAdjLayer(dictionary: ["ZEXPOSURE": exposure])
        layer.setMask([0.25, 0.75], width: 2, height: 1)
        return layer
    }

    private func assertExcluded(_ config: IC_LocalAdjustCfg, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(config.maskData, file: file, line: line)
        XCTAssertEqual(config.maskWidth, 0, file: file, line: line)
        XCTAssertEqual(config.maskHeight, 0, file: file, line: line)
        XCTAssertTrue(config.repairArrows.isEmpty, file: file, line: line)
    }
}
