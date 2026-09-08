import AppCoreShared
import ImageCore
import XCTest
@testable import CaptureOneUI

final class MatchLookAdjustmentApplierTests: XCTestCase {
    func testApplierBlendsSelectedAdjustmentsAndCanUndoAtomically() throws {
        let variant = makeVariant(properties: [
            "ZEXPOSURE": 0.25,
            "ZBRIGHTNESS": 2.0,
            "ZSATURATION": 5.0,
            "ZLEVELS_TBLACK_RGB": 0.0,
            "ZLEVELS_TWHITE_RGB": 1.0
        ])
        let reference = analysis(
            exposure: 1,
            brightness: 20,
            saturation: 30,
            targetLevels: [0.2, 0.8],
            basicHue: 10,
            lumaCurve: [0, 0.1, 0.2, 0.1, 0],
            blackAndWhite: [10, 20, 30, 40, 50, 60]
        )
        let target = analysis(
            exposure: -1,
            brightness: 0,
            saturation: 10,
            targetLevels: [0, 1],
            basicHue: 0,
            lumaCurve: [0, 0, 0, 0, 0],
            blackAndWhite: [0, 0, 0, 0, 0, 0]
        )
        let transfer = ColorGradingTransfer(
            targetVariantUUID: variant.variantUUID,
            referenceAnalysis: reference,
            targetAnalysis: target,
            impact: 0.5
        )

        let result = MatchLookAdjustmentApplier.apply(
            transfer,
            options: [.exposure, .brightness, .saturation, .targetLevels, .basicColorEdits, .lumaCurve, .blackAndWhite],
            referenceVariantUUID: "reference",
            to: variant,
            persist: false
        )

        XCTAssertNil(result.persistenceError)
        XCTAssertEqual(number(variant, "ZEXPOSURE"), 1.25, accuracy: 0.0001)
        XCTAssertEqual(number(variant, "ZBRIGHTNESS"), 12, accuracy: 0.0001)
        XCTAssertEqual(number(variant, "ZSATURATION"), 15, accuracy: 0.0001)
        XCTAssertEqual(number(variant, "ZLEVELS_TBLACK_RGB"), 0.1, accuracy: 0.0001)
        XCTAssertEqual(number(variant, "ZLEVELS_TWHITE_RGB"), 0.9, accuracy: 0.0001)
        XCTAssertEqual((variant.mcVariant?.objectForKey("ZBASIC_COLOR_HUE") as? [Double])?.first, 5)
        XCTAssertEqual(number(variant, "ZBW_CYAN"), 20, accuracy: 0.0001)
        XCTAssertEqual(variant.mcVariant?.objectForKey("ZMATCH_LOOK_REF_ID") as? String, "reference")

        let processSettings = VariantProcessSettingsBuilder.makeSettings(for: variant)
        XCTAssertGreaterThan(processSettings.colorCorrectionList.count, 0)
        XCTAssertTrue(processSettings.blackAndWhite.enabled)
        XCTAssertEqual(processSettings.blackAndWhite.cyan, 20)
        XCTAssertEqual(processSettings.gradationCurves.curveL.count, 5)
        XCTAssertEqual(processSettings.gradationCurves.curveL.points[2].y, 0.6, accuracy: 0.0001)

        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(number(variant, "ZEXPOSURE"), 0.25, accuracy: 0.0001)
        XCTAssertNil(variant.mcVariant?.objectForKey("ZMATCH_LOOK_REF_ID"))
    }

    func testDatabaseAliasesRemainRenderableAfterReload() throws {
        let curve = [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.7), CGPoint(x: 1, y: 1)]
        let balance = ColorBalanceValue(hue: 210, saturation: 30, brightness: -4)
        let variant = makeVariant(properties: [
            "ZHIGHLIGHTRECOVERY": 22.0,
            "ZLEVELSTARGETSHADOW": 0.08,
            "ZLEVELSTARGETHIGHLIGHT": 0.92,
            "ZGRADATIONCURVEY": try JSONEncoder().encode(curve),
            "ZCOLORBALANCESHADOW": try JSONEncoder().encode(balance),
            "ZBWENABLED": true,
            "ZBWCYAN": 31.0
        ])

        let settings = VariantProcessSettingsBuilder.makeSettings(for: variant)

        XCTAssertEqual(settings.highlight, 22)
        XCTAssertEqual(settings.levels.levelsRGB.targetShadow, 0.08)
        XCTAssertEqual(settings.levels.levelsRGB.targetHighlight, 0.92)
        XCTAssertEqual(settings.gradationCurves.curveL.count, 3)
        XCTAssertEqual(settings.colorBalance.shadow, balance)
        XCTAssertTrue(settings.blackAndWhite.enabled)
        XCTAssertEqual(settings.blackAndWhite.cyan, 31)
    }

    private func analysis(
        exposure: Float,
        brightness: Float,
        saturation: Float,
        targetLevels: [Float],
        basicHue: Float,
        lumaCurve: [Float],
        blackAndWhite: [Float]
    ) -> MatchLookAnalysis {
        MatchLookAnalysis(
            exposureWhiteBalance: .init(exposure: exposure, temperature: 0, tint: 0),
            brightnessContrast: .init(contrast: 0, brightness: brightness),
            color: .init(
                unusedModelPrefix: Array(repeating: 0, count: 5),
                highlightsShadows: [0, 0],
                whitesBlacks: [0, 0],
                targetLevels: targetLevels,
                colorBalanceMaster: [1, 1, 1],
                colorBalanceHMS: Array(repeating: 1, count: 9),
                saturation: saturation,
                basicColorEdits: (0..<8).map { index in
                    .init(hue: index == 0 ? basicHue : 0, saturation: 0, lightness: 0)
                },
                lumaCurve: lumaCurve,
                colorChannelCurves: Array(repeating: 0, count: 15)
            ),
            blackAndWhite: .init(enabledProbability: 1, colorSensitivities: blackAndWhite)
        )
    }

    private func makeVariant(properties: [String: Any]) -> VariantBase {
        let variant = VariantBase(variantUUID: UUID().uuidString, image: nil, context: nil)
        variant.mcVariant = MCVariant(dictionary: properties)
        return variant
    }

    private func number(_ variant: VariantBase, _ key: String) -> Double {
        (variant.mcVariant?.objectForKey(key) as? NSNumber)?.doubleValue ?? 0
    }
}
