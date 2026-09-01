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
        local.mcLayer = MCAdjLayer(dictionary: ["ZEXPOSURE": 2.0, "ZCLARITY_AMOUNT": 17.0])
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

    func testBuilderUsesToolDefaultsWhenLegacyVariantOmitsDetailKeys() {
        let settings = VariantProcessSettingsBuilder.makeSettings(for: makeVariant(properties: [:]))

        XCTAssertEqual(settings.sharpening.amount, 100)
        XCTAssertEqual(settings.sharpening.radius, 0.8)
        XCTAssertEqual(settings.sharpening.threshold, 1)
        XCTAssertEqual(settings.noiseReduction.luminance, 50)
        XCTAssertEqual(settings.noiseReduction.details, 50)
        XCTAssertEqual(settings.noiseReduction.color, 50)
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
