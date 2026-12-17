import XCTest
import AppCoreShared
import ImageCore
@testable import CaptureOneUI

final class ViewerProcessSettingsTests: XCTestCase {
    func testViewerUsesCompleteVariantBuilderWithoutPromotingActiveLayerValues() {
        let variant = makeVariant(properties: [
            "ZEXPOSURE": 1.0,
            "ZDEHAZE_AMOUNT": 22.0,
            "ZLENS_DISTORTION": 14.0,
            "ZCROP_RECT": CGRect(x: 0.1, y: 0.2, width: 0.7, height: 0.6),
            "ZROTATION_ANGLE": 3.5,
            "ZLEVELS_BLACK_RGB": 0.08,
            "ZCURVE_POINTS_LUMA": [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.6), CGPoint(x: 1, y: 1)],
            "ZFILM_GRAIN_AMOUNT": 35.0,
            "ZFILM_GRAIN_DENSITY": 62.0,
            "ZICC_PROFILE": "Generic RGB",
            "ZTONE_CURVE": "Linear"
        ])
        let local = LayerBase(uuid: "local", name: "Local", type: .adjustment, context: nil)
        local.opacity = 0.42
        local.isVisible = false
        local.setMask([0, 1, 1, 0], width: 4, height: 1)
        var localCorrection = IC_ColorCorrection()
        localCorrection.hueRotation = 12
        let encodedCorrection = try! JSONEncoder().encode([localCorrection])
        local.mcLayer = MCAdjLayer(dictionary: [
            "ZEXPOSURE": 2.0,
            "ZCLARITY_AMOUNT": 17.0,
            "ZSTRUCTURE_AMOUNT": 9.0,
            "ZTINT": 4.0,
            "ZHIGHLIGHTS": 31.0,
            "ZSHADOWS": 22.0,
            "ZWHITES": 13.0,
            "ZBLACKS": -8.0,
            "ZDEHAZE_AMOUNT": 16.0,
            "ZMOIRE_AMOUNT": 11.0,
            "ZSHARP_AMOUNT": 75.0,
            "ZSHARP_RADIUS": 1.2,
            "RetouchingBlemishRemovalAmount": 61.0,
            "RetouchingSkinEveningAmount": 52.0,
            "RetouchingSkinEveningTexture": 34.0,
            "RetouchingTeethWhiteningBrightness": 28.0,
            "RetouchingEyeBrightLeftIrisAmount": 43.0,
            "ZLEVELS_MIDTONE_RGB": 0.82,
            "ZCURVE_POINTS_RGB": [
                CGPoint(x: 0, y: 0),
                CGPoint(x: 0.5, y: 0.64),
                CGPoint(x: 1, y: 1)
            ],
            "ZCOLOR_CORRECTIONS": encodedCorrection
        ])
        local.repairArrows = [RepairArrow(
            source: CGPoint(x: 0.2, y: 0.3),
            destination: CGPoint(x: 0.6, y: 0.7),
            type: .heal,
            radius: 0.04,
            hardness: 0.75,
            opacity: 0.8
        )]
        variant.layers.append(local)
        variant.activeLayerIndex = 1
        let controller = AdjustmentToolController()
        controller.bind(to: variant)
        controller.isSoftProofingEnabled = true
        controller.proofingProfileID = "sRGB"
        controller.showGamutWarning = true

        let settings = controller.toProcessSettings()

        XCTAssertEqual(settings.exposure, 1)
        XCTAssertEqual(settings.dehazeAmount, 22)
        XCTAssertEqual(settings.lensCorrection.distortion, 14)
        XCTAssertEqual(settings.geometry.cropRect, CGRect(x: 0.1, y: 0.2, width: 0.7, height: 0.6))
        XCTAssertEqual(settings.geometry.rotation, 3.5)
        XCTAssertEqual(settings.levels.levelsRGB.shadow, 0.08)
        XCTAssertEqual(settings.gradationCurves.curveL.count, 3)
        XCTAssertEqual(settings.filmGrain.amount, 35)
        XCTAssertEqual(settings.filmGrain.size, 62)
        XCTAssertEqual(settings.inputProfileID, "Generic RGB")
        XCTAssertEqual(settings.toneCurveID, "Linear")
        XCTAssertTrue(settings.isSoftProofingEnabled)
        XCTAssertEqual(settings.outputProfileID, "sRGB")
        XCTAssertTrue(settings.showGamutWarning)

        XCTAssertEqual(settings.localAdjustments[0].settings.exposure, 2)
        XCTAssertEqual(settings.localAdjustments[0].settings.clarity.amount, 17)
        XCTAssertEqual(settings.localAdjustments[0].settings.clarity.structureAmount, 9)
        XCTAssertEqual(settings.localAdjustments[0].settings.tint, 4)
        XCTAssertEqual(settings.localAdjustments[0].settings.hdr.highlights, 31)
        XCTAssertEqual(settings.localAdjustments[0].settings.hdr.shadows, 22)
        XCTAssertEqual(settings.localAdjustments[0].settings.hdr.whites, 13)
        XCTAssertEqual(settings.localAdjustments[0].settings.hdr.blacks, -8)
        XCTAssertEqual(settings.localAdjustments[0].settings.dehazeAmount, 16)
        XCTAssertEqual(settings.localAdjustments[0].settings.moire.amount, 11)
        XCTAssertEqual(settings.localAdjustments[0].settings.sharpening.amount, 75)
        XCTAssertEqual(settings.localAdjustments[0].settings.sharpening.radius, 1.2)
        XCTAssertEqual(settings.localAdjustments[0].settings.retouching.blemishRemovalAmount, 61)
        XCTAssertEqual(settings.localAdjustments[0].settings.retouching.skinEveningAmount, 52)
        XCTAssertEqual(settings.localAdjustments[0].settings.retouching.skinEveningTexture, 34)
        XCTAssertEqual(settings.localAdjustments[0].settings.retouching.teethWhiteningBrightness, 28)
        XCTAssertEqual(settings.localAdjustments[0].settings.retouching.eyeBrightLeftIrisAmount, 43)
        XCTAssertEqual(settings.localAdjustments[0].settings.levels.levelsRGB.midtone, 0.82)
        XCTAssertEqual(settings.localAdjustments[0].settings.gradationCurves.curveX.count, 3)
        XCTAssertEqual(settings.localAdjustments[0].settings.colorCorrectionList.count, 1)
        XCTAssertEqual(
            settings.localAdjustments[0].settings.colorCorrectionList.corrections[0].hueRotation,
            12
        )
        XCTAssertEqual(settings.localAdjustments[0].opacity, 0.42)
        XCTAssertFalse(settings.localAdjustments[0].isVisible)
        XCTAssertEqual(settings.localAdjustments[0].maskData ?? [], [0, 1, 1, 0])
        XCTAssertEqual(settings.localAdjustments[0].maskWidth, 4)
        XCTAssertEqual(settings.localAdjustments[0].maskHeight, 1)
        XCTAssertEqual(settings.localAdjustments[0].repairArrows.count, 1)
        XCTAssertEqual(settings.localAdjustments[0].repairArrows[0].kind, .heal)
        XCTAssertEqual(settings.localAdjustments[0].repairArrows[0].radius, 0.04)
        XCTAssertEqual(settings.localAdjustments[0].repairArrows[0].hardness, 0.75)
        XCTAssertEqual(settings.localAdjustments[0].repairArrows[0].opacity, 0.8)
    }

    func testBaseCharacteristicsFilmGrainNegativeAndFlipPersistIntoBuilder() {
        let variant = makeVariant(properties: [:])
        let controller = AdjustmentToolController()
        controller.bind(to: variant)
        let committed = expectation(
            forNotification: .COVariantProcessSettingsDidChange,
            object: variant
        )

        controller.iccProfile = "Adobe RGB (1998)"
        controller.toneCurve = "FilmStandard"
        controller.flipHorizontal = true
        controller.flipVertical = true
        controller.negativeFilmEnabled = true
        controller.negativeFilmType = 1
        controller.filmGrainAmount = 24
        controller.filmGrainDensity = 71
        controller.filmGrainGranularity = 38
        controller.filmGrainType = .silverRich
        wait(for: [committed], timeout: 1)

        let settings = VariantProcessSettingsBuilder.makeSettings(for: variant)
        XCTAssertEqual(settings.inputProfileID, "Adobe RGB (1998)")
        XCTAssertEqual(settings.toneCurveID, "FilmStandard")
        XCTAssertTrue(settings.flipHorizontal)
        XCTAssertTrue(settings.flipVertical)
        XCTAssertTrue(settings.negativeFilm.isEnabled)
        XCTAssertEqual(settings.negativeFilm.filmType, 1)
        XCTAssertEqual(settings.filmGrain.amount, 24)
        XCTAssertEqual(settings.filmGrain.size, 71)
        XCTAssertEqual(settings.filmGrain.granularity, 38)
        XCTAssertEqual(settings.filmGrain.type, IC_FilmGrainType.silverRich.rawValue)
    }

    func testRetouchSlidersCommitMeasuredSettingsKeys() {
        let variant = makeVariant(properties: [:])
        let controller = AdjustmentToolController()
        controller.bind(to: variant)
        let committed = expectation(
            forNotification: .COVariantProcessSettingsDidChange,
            object: variant
        )

        controller.darkCirclesAmount = 55
        controller.blemishAmount = 40
        controller.includeNeckInBlemishRemoval = true
        controller.retouchingOpacity = 35
        wait(for: [committed], timeout: 1)

        // The sliders commit the measured Z-form keys, not the legacy
        // CamelCase ones (see CORetouchFaceDetectionManager.SettingsKeys).
        let keys = CORetouchFaceDetectionManager.SettingsKeys.self
        XCTAssertEqual(variant.mcVariant?.objectForKey(keys.darkCirclesReductionAmount) as? Double, 55)
        XCTAssertEqual(variant.mcVariant?.objectForKey(keys.blemishRemovalAmount) as? Double, 40)
        XCTAssertEqual(variant.mcVariant?.objectForKey(keys.includeNeckInBlemishRemoval) as? Bool, true)
        XCTAssertEqual(variant.mcVariant?.objectForKey(keys.opacity) as? Double, 35)
        XCTAssertNil(variant.mcVariant?.objectForKey("RetouchingDarkCirclesReductionAmount"))

        // The refresh path reads the same keys back.
        let reloaded = AdjustmentToolController()
        reloaded.bind(to: variant)
        XCTAssertEqual(reloaded.darkCirclesAmount, 55)
        XCTAssertEqual(reloaded.blemishAmount, 40)
        XCTAssertTrue(reloaded.includeNeckInBlemishRemoval)
        XCTAssertEqual(reloaded.retouchingOpacity, 35)
    }

    func testBuilderAcceptsOriginalDatabaseAliasesForLocalAdjustments() {
        let variant = makeVariant(properties: [:])
        let local = LayerBase(uuid: "legacy-local", name: "Legacy Local", type: .adjustment, context: nil)
        local.setMask([1], width: 1, height: 1)
        local.mcLayer = MCAdjLayer(dictionary: [
            "ZCLARITY": 23.0,
            "ZCLARITYSTRUCTURE": 14.0,
            "ZCLARITYMETHOD": 3,
            "ZHIGHLIGHTRECOVERY": 35.0,
            "ZSHADOWRECOVERY": 26.0,
            "ZWHITERECOVERY": 17.0,
            "ZBLACKRECOVERY": -9.0,
            "ZDEHAZEAMOUNT": 12.0,
            "ZMOIRE": 8.0,
            "ZRETOUCHINGBLEMISHREMOVALAMOUNT": 47.0,
            "ZRETOUCHINGSKINEVENINGTEXTURE": 39.0,
            "ZRETOUCHINGTEETHWHITENINGDESATURATION": 31.0,
            "ZRETOUCHINGINCLUDENECKINSKINEVENING": true
        ])
        variant.layers.append(local)

        let settings = VariantProcessSettingsBuilder.makeSettings(for: variant)
        let adjustment = settings.localAdjustments[0].settings

        XCTAssertEqual(adjustment.clarity.amount, 23)
        XCTAssertEqual(adjustment.clarity.structureAmount, 14)
        XCTAssertEqual(adjustment.clarity.clarityMethod, 3)
        XCTAssertEqual(adjustment.hdr.highlights, 35)
        XCTAssertEqual(adjustment.hdr.shadows, 26)
        XCTAssertEqual(adjustment.hdr.whites, 17)
        XCTAssertEqual(adjustment.hdr.blacks, -9)
        XCTAssertEqual(adjustment.dehazeAmount, 12)
        XCTAssertEqual(adjustment.moire.amount, 8)
        XCTAssertEqual(adjustment.retouching.blemishRemovalAmount, 47)
        XCTAssertEqual(adjustment.retouching.skinEveningTexture, 39)
        XCTAssertEqual(adjustment.retouching.teethWhiteningDesaturation, 31)
        XCTAssertTrue(adjustment.retouching.includeNeckInSkinEvening)
        XCTAssertEqual(adjustment.retouching.layerOpacity, 100)
    }

    func testBuilderUsesToolDefaultsWhenLegacyVariantOmitsDetailKeys() {
        let settings = VariantProcessSettingsBuilder.makeSettings(for: makeVariant(properties: [:]))

        XCTAssertEqual(settings.sharpening.amount, 100)
        XCTAssertEqual(settings.sharpening.radius, 0.8)
        XCTAssertEqual(settings.sharpening.threshold, 1)
        XCTAssertEqual(settings.noiseReduction.luminance, 50)
        XCTAssertEqual(settings.noiseReduction.details, 50)
        XCTAssertEqual(settings.noiseReduction.color, 50)
    }

    func testBuilderCarriesTheVariantOwnedBlemishProtectionMaskIntoTheRetouchingSettings() {
        // THE MEASURED IC TAIL (the blemishProtectionMask handle at
        // +0x1f04): the variant-owned protection raster rides the
        // retouching settings of every local adjustment.
        let variant = makeVariant(properties: [:])
        let local = LayerBase(uuid: "plain", name: "Plain", type: .adjustment, context: nil)
        local.setMask([1], width: 1, height: 1)
        variant.layers.append(local)
        variant.ensureBlemishProtectionMask(width: 2, height: 3)
        variant.setBlemishProtectionMask([0, 0.5, 1, 0.25, 0.75, 0])

        let settings = VariantProcessSettingsBuilder.makeSettings(for: variant)

        let carried = settings.localAdjustments[0].settings.retouching.blemishProtectionMask
        XCTAssertEqual(carried?.width, 2)
        XCTAssertEqual(carried?.height, 3)
        XCTAssertEqual(carried?.samples, [0, 0.5, 1, 0.25, 0.75, 0])

        // Without a protection mask nothing is carried - the field stays
        // nil and the gate test's isNeutral law is untouched.
        let bare = makeVariant(properties: [:])
        bare.layers.append(LayerBase(uuid: "plain2", name: "Plain 2", type: .adjustment, context: nil))
        XCTAssertNil(VariantProcessSettingsBuilder.makeSettings(for: bare)
            .localAdjustments[0].settings.retouching.blemishProtectionMask)
    }

    func testRetouchAmountsNeverRenderWithoutPerFaceRecords() {
        // THE MEASURED RENDER GATE (fillRetouchingLayerProcessSettings,
        // AppCoreShared 0x119b4): without per-face retouching-layer
        // records the native skips the retouching fill entirely (or
        // fills an empty face list when only the blemish protection
        // mask UUID is present) - variant-level amounts alone NEVER
        // render retouch effects.
        let variant = makeVariant(properties: [
            "RetouchingBlemishRemovalAmount": 61.0,
            "RetouchingSkinEveningAmount": 52.0,
            "RetouchingTeethWhiteningBrightness": 28.0,
            "RetouchingOpacity": 40.0
        ])
        let local = LayerBase(uuid: "plain", name: "Plain", type: .adjustment, context: nil)
        local.setMask([1], width: 1, height: 1)
        variant.layers.append(local)

        let settings = VariantProcessSettingsBuilder.makeSettings(for: variant)

        XCTAssertTrue(settings.localAdjustments[0].settings.retouching.isNeutral)
        XCTAssertTrue(settings.localAdjustments[0].settings.retouching.faces.isEmpty)
        // The protection UUID alone does not open the gate either: the
        // native fills an EMPTY face list (faceCount 0), so no amounts
        // reach the engine.
        let protected = makeVariant(properties: [
            "RetouchingBlemishRemovalAmount": 61.0,
            "ZRETOUCHINGBLEMISHPROTECTIONMASKUUID": "protection-uuid"
        ])
        let plain = LayerBase(uuid: "plain2", name: "Plain 2", type: .adjustment, context: nil)
        plain.setMask([1], width: 1, height: 1)
        protected.layers.append(plain)
        let protectedSettings = VariantProcessSettingsBuilder.makeSettings(for: protected)
        XCTAssertTrue(protectedSettings.localAdjustments[0].settings.retouching.isNeutral)
    }

    func testBuilderRoutesVariantRetouchingValuesToGeneratedFeatureMasks() {
        let variant = makeVariant(properties: [
            "RetouchingSkinEveningAmount": 60.0,
            "RetouchingSkinEveningTexture": 40.0,
            "RetouchingIncludeNeckInSkinEvening": true,
            "RetouchingDarkCirclesReductionAmount": 45.0,
            "RetouchingTeethWhiteningBrightness": 30.0,
            "RetouchingEyeBrightBothIrisAmount": 25.0,
            "RetouchingEyeBrightLeftIrisAmount": 55.0,
            "RetouchingOpacity": 70.0,
            "RetouchingLayers": [[
                "ZFACE": CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.5),
                "ZSKINEVENINGAMOUNT": 90.0,
                "ZFACESIZERATIO": 0.5
            ], [
                "ZFACE": CGRect(x: 0.6, y: 0.1, width: 0.2, height: 0.2)
            ]]
        ])
        for role in CORetouchFaceDetectionManager.FeatureRole.allCases {
            let layer = LayerBase(uuid: role.rawValue, name: role.rawValue, type: .adjustment, context: nil)
            layer.setMask([1], width: 1, height: 1)
            layer.mcLayer = MCAdjLayer(dictionary: [
                CORetouchFaceDetectionManager.featureRoleKey: role.rawValue
            ])
            variant.layers.append(layer)
        }

        let settings = VariantProcessSettingsBuilder.makeSettings(for: variant)
        let byID = Dictionary(uniqueKeysWithValues: settings.localAdjustments.prefix(6).map {
            (Int($0.layerId), $0.settings.retouching)
        })

        XCTAssertEqual(byID[0]?.skinEveningAmount, 60)
        XCTAssertEqual(byID[0]?.teethWhiteningBrightness, 0)
        XCTAssertEqual(byID[1]?.darkCirclesReductionAmount, 45)
        XCTAssertEqual(byID[2]?.teethWhiteningBrightness, 30)
        // The renderer adds the common amount to the side-specific
        // amount and clamps it. Collapsing with max would give 55, not 80.
        XCTAssertEqual(byID[3]?.eyeBrightBothIrisAmount, 25)
        XCTAssertEqual(byID[3]?.eyeBrightLeftIrisAmount, 55)
        XCTAssertEqual(byID[4]?.eyeBrightLeftIrisAmount, 0)
        XCTAssertEqual(byID[4]?.eyeBrightBothIrisAmount, 25)
        XCTAssertEqual(byID[5]?.skinEveningAmount, 60)
        XCTAssertEqual(byID[5]?.skinEveningTexture, 40)
        XCTAssertEqual(byID[5]?.blemishRemovalAmount, 0)
        // The layer opacity is variant-wide, so every generated role layer
        // carries it (the engine scales only the five skin fields).
        XCTAssertEqual(byID[0]?.layerOpacity, 70)
        XCTAssertEqual(byID[2]?.layerOpacity, 70)
        XCTAssertEqual(byID[5]?.layerOpacity, 70)
        // The per-face records travel with every role layer: the engine
        // bounds each effect by the face rects and applies each face's
        // own amounts (the measured GetRetouchingLayerValue precedence:
        // the per-face dictionary overrides the variant mirrors).
        XCTAssertEqual(byID[0]?.faces.count, 2)
        XCTAssertEqual(byID[0]?.faces.first?.rect, CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.5))
        XCTAssertEqual(byID[0]?.faces.first?.skinEveningAmount, 90)
        XCTAssertEqual(byID[0]?.skinEveningAmount, 60)
        XCTAssertEqual(byID[2]?.faces.count, 2)
        // The teeth mask must never receive the skin adjustment.
        XCTAssertNil(byID[2]?.faces.first?.skinEveningAmount)
        XCTAssertEqual(byID[5]?.faces.first?.skinEveningAmount, 90)
        // The Face complex value's fifth field (the faceSizeRatio) travels
        // into the per-face struct's +0x10 faceScale; a record without the
        // column keeps the neutral default.
        XCTAssertEqual(byID[0]?.faces.first?.faceScale, 0.5)
        XCTAssertEqual(byID[0]?.faces.last?.faceScale, 1.0)
        XCTAssertEqual(byID[2]?.faces.first?.faceScale, 0.5)
    }

    func testDatabaseCurveStringsRenderInsteadOfFallingBackToTheDefault() {
        // The measured ZGRADATIONCURVE* VARCHAR form from the real Sarah
        // document (four rows carry this exact 3-point curve): semicolon-
        // separated "x,y" pairs, three decimals.
        let variant = makeVariant(properties: [
            "ZGRADATIONCURVE": "0.000,0.000;0.353,0.565;1.000,1.000",
            "ZGRADATIONCURVEY": "0.000,0.000;1.000,1.000"
        ])
        let config = VariantProcessSettingsBuilder.makeSettings(for: variant)
        let curve = config.gradationCurves.curveX
        XCTAssertEqual(curve.count, 3)
        XCTAssertEqual(curve.points[0].x, 0, accuracy: 0.0001)
        XCTAssertEqual(curve.points[1].x, 0.353, accuracy: 0.0001)
        XCTAssertEqual(curve.points[1].y, 0.565, accuracy: 0.0001)
        XCTAssertEqual(curve.points[2].x, 1, accuracy: 0.0001)
        // The luma curve's default two points still parse from the same form.
        XCTAssertEqual(config.gradationCurves.curveL.count, 2)

        // Malformed strings keep the default curve rather than an empty one.
        let broken = makeVariant(properties: ["ZGRADATIONCURVE": "not;acurve"])
        XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: broken)
            .gradationCurves.curveX.count, 2)
    }

    private func makeVariant(properties: [String: Any]) -> VariantBase {
        let variant = VariantBase(
            variantUUID: UUID().uuidString,
            image: nil,
            context: ObjectContext()
        )
        variant.mcVariant = MCVariant(dictionary: properties)
        return variant
    }
}
