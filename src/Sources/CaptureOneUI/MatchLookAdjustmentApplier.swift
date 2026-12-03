import AppCoreShared
import CoreGraphics
import DataCore
import Foundation
import ImageCore

public struct MatchLookApplicationResult {
    public let changedKeys: Set<String>
    public let persistenceError: String?
}

/// Converts the difference between two AI looks into non-destructive variant settings.
public enum MatchLookAdjustmentApplier {
    @discardableResult
    public static func apply(
        _ transfer: ColorGradingTransfer,
        options: MatchLookAdjustmentOptions,
        referenceVariantUUID: String,
        to variant: VariantBase,
        persist: Bool = true
    ) -> MatchLookApplicationResult {
        if variant.mcVariant == nil {
            variant.mcVariant = MCVariant(dictionary: [:])
        }
        guard let model = variant.mcVariant else {
            return MatchLookApplicationResult(changedKeys: [], persistenceError: nil)
        }

        let impact = Double(min(1, max(0, transfer.impact)))
        var runtimeValues: [String: Any] = [:]
        var databaseValues: [String: Any] = [:]

        func set(_ value: Double, runtimeKey: String, databaseKey: String? = nil) {
            guard value.isFinite else { return }
            runtimeValues[runtimeKey] = value
            databaseValues[databaseKey ?? runtimeKey] = value
        }

        if let reference = transfer.referenceAnalysis.exposureWhiteBalance,
           let target = transfer.targetAnalysis.exposureWhiteBalance {
            if options.contains(.exposure) {
                set(
                    clamped(current(model, "ZEXPOSURE") + delta(reference.exposure, target.exposure, impact), -4, 4),
                    runtimeKey: "ZEXPOSURE"
                )
            }
            if options.contains(.whiteBalance) {
                // Measured BLOCKED(original parity): the native normalization family is
                // WhiteBalanceExtractor (initWithImagePath:proxyPath:, extractWhiteBalance:
                // outputKelvin:outputTint:error:, whiteBalanceWithKelvin:tint:
                // sourceLCCProfile:destinationLCCProfile:, class helpers getKelvin:tint:
                // forWhitebalance:rawImage: / getWhitebalanceForKelvin:tint:rawImage:) over
                // the Whitebalance RGB-gains object (customWhiteBalanceWithRed:green:blue:),
                // consumed by LayerToNormalizedAdjustmentsMapper/LayerToNormalizedLayerMapper.
                // The camera-specific gains math lives inside ImageCore's compiled
                // per-camera RAW decoders (CCanonRawImageRep, CLeicaRAWImageRep...),
                // so the port preserves the model delta in the reconstructed
                // Kelvin/tint representation until that engine is measurable.
                let kelvin = clamped(
                    current(model, "ZKELVIN", default: 5_000)
                        + delta(reference.temperature, target.temperature, impact),
                    800,
                    14_000
                )
                let tint = clamped(
                    current(model, "ZTINT") + delta(reference.tint, target.tint, impact),
                    -150,
                    150
                )
                runtimeValues["ZKELVIN"] = kelvin
                runtimeValues["ZTINT"] = tint
                if let encoded = try? JSONSerialization.data(
                    withJSONObject: ["kelvin": kelvin, "tint": tint],
                    options: [.sortedKeys]
                ) {
                    databaseValues["ZWHITEBALANCE"] = encoded
                }
            }
        }

        if let reference = transfer.referenceAnalysis.brightnessContrast,
           let target = transfer.targetAnalysis.brightnessContrast {
            if options.contains(.brightness) {
                set(
                    clamped(current(model, "ZBRIGHTNESS") + delta(reference.brightness, target.brightness, impact), -50, 50),
                    runtimeKey: "ZBRIGHTNESS"
                )
            }
            if options.contains(.contrast) {
                set(
                    clamped(current(model, "ZCONTRAST") + delta(reference.contrast, target.contrast, impact), -50, 50),
                    runtimeKey: "ZCONTRAST"
                )
            }
        }

        if let reference = transfer.referenceAnalysis.color,
           let target = transfer.targetAnalysis.color {
            applyColor(
                reference: reference,
                target: target,
                options: options,
                impact: impact,
                model: model,
                runtimeValues: &runtimeValues,
                databaseValues: &databaseValues
            )
        }

        if options.contains(.blackAndWhite),
           let reference = transfer.referenceAnalysis.blackAndWhite,
           let target = transfer.targetAnalysis.blackAndWhite {
            let probability = Double(target.enabledProbability)
                + delta(reference.enabledProbability, target.enabledProbability, impact)
            runtimeValues["ZBW_ENABLED"] = probability >= 0.5
            databaseValues["ZBWENABLED"] = probability >= 0.5
            let runtimeKeys = ["ZBW_RED", "ZBW_YELLOW", "ZBW_GREEN", "ZBW_CYAN", "ZBW_BLUE", "ZBW_MAGENTA"]
            let databaseKeys = ["ZBWRED", "ZBWYELLOW", "ZBWGREEN", "ZBWCYAN", "ZBWBLUE", "ZBWMAGENTA"]
            for index in 0..<min(6, min(reference.colorSensitivities.count, target.colorSensitivities.count)) {
                let value = clamped(
                    current(model, runtimeKeys[index])
                        + delta(reference.colorSensitivities[index], target.colorSensitivities[index], impact),
                    -100,
                    100
                )
                runtimeValues[runtimeKeys[index]] = value
                databaseValues[databaseKeys[index]] = value
            }
        }

        runtimeValues["ZMATCH_LOOK_REF_ID"] = referenceVariantUUID
        runtimeValues["ZMATCH_LOOK_IMPACT"] = impact * 100
        databaseValues["ZAICOLORGRADE"] = true

        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Match Look") {
            for (key, value) in runtimeValues {
                model.setObject(value, forKey: key)
            }
            variant.isModified = !runtimeValues.isEmpty
            variant.objectWillChange.send()
        }

        var persistenceError: String?
        if persist, DataCoreManager.shared.db != nil {
            do {
                try DataCoreManager.shared.writer().applyStyleAdjustments(
                    variantUUID: variant.variantUUID,
                    adjustments: databaseValues
                )
            } catch {
                persistenceError = error.localizedDescription
            }
        }

        NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
        return MatchLookApplicationResult(
            changedKeys: Set(runtimeValues.keys),
            persistenceError: persistenceError
        )
    }

    private static func applyColor(
        reference: MatchLookColorAnalysis,
        target: MatchLookColorAnalysis,
        options: MatchLookAdjustmentOptions,
        impact: Double,
        model: MCVariant,
        runtimeValues: inout [String: Any],
        databaseValues: inout [String: Any]
    ) {
        if options.contains(.hdrHighlightShadow) {
            applyPair(
                reference.highlightsShadows,
                target.highlightsShadows,
                runtimeKeys: ["ZHIGHLIGHTS", "ZSHADOWS"],
                databaseKeys: ["ZHIGHLIGHTRECOVERY", "ZSHADOWRECOVERY"],
                range: -100...100,
                impact: impact,
                model: model,
                runtimeValues: &runtimeValues,
                databaseValues: &databaseValues
            )
        }
        if options.contains(.hdrWhiteBlack) {
            applyPair(
                reference.whitesBlacks,
                target.whitesBlacks,
                runtimeKeys: ["ZWHITES", "ZBLACKS"],
                databaseKeys: ["ZWHITERECOVERY", "ZBLACKRECOVERY"],
                range: -100...100,
                impact: impact,
                model: model,
                runtimeValues: &runtimeValues,
                databaseValues: &databaseValues
            )
        }
        if options.contains(.targetLevels), reference.targetLevels.count >= 2, target.targetLevels.count >= 2 {
            let shadow = clamped(
                current(model, "ZLEVELS_TBLACK_RGB") + delta(reference.targetLevels[0], target.targetLevels[0], impact),
                0,
                1
            )
            let highlight = clamped(
                current(model, "ZLEVELS_TWHITE_RGB", default: 1) + delta(reference.targetLevels[1], target.targetLevels[1], impact),
                0,
                1
            )
            runtimeValues["ZLEVELS_TBLACK_RGB"] = min(shadow, highlight)
            runtimeValues["ZLEVELS_TWHITE_RGB"] = max(shadow, highlight)
            databaseValues["ZLEVELSTARGETSHADOW"] = min(shadow, highlight)
            databaseValues["ZLEVELSTARGETHIGHLIGHT"] = max(shadow, highlight)
            databaseValues["ZLEVELSTARGETENABLE"] = true
        }
        if options.contains(.saturation) {
            let value = clamped(
                current(model, "ZSATURATION") + delta(reference.saturation, target.saturation, impact),
                -100,
                100
            )
            runtimeValues["ZSATURATION"] = value
            databaseValues["ZSATURATION"] = value
        }

        if options.contains(.colorBalanceHMS) || options.contains(.colorBalanceMaster) {
            var settings = ColorBalanceStorage.settings(from: model)
            if options.contains(.colorBalanceMaster) {
                settings.master = blendedWheel(
                    current: settings.master,
                    referenceRGB: reference.colorBalanceMaster,
                    targetRGB: target.colorBalanceMaster,
                    impact: impact
                )
            }
            if options.contains(.colorBalanceHMS) {
                settings.shadow = blendedWheel(
                    current: settings.shadow,
                    referenceRGB: triplet(reference.colorBalanceHMS, at: 0),
                    targetRGB: triplet(target.colorBalanceHMS, at: 0),
                    impact: impact
                )
                settings.midtone = blendedWheel(
                    current: settings.midtone,
                    referenceRGB: triplet(reference.colorBalanceHMS, at: 1),
                    targetRGB: triplet(target.colorBalanceHMS, at: 1),
                    impact: impact
                )
                settings.highlight = blendedWheel(
                    current: settings.highlight,
                    referenceRGB: triplet(reference.colorBalanceHMS, at: 2),
                    targetRGB: triplet(target.colorBalanceHMS, at: 2),
                    impact: impact
                )
            }
            let normalized = ColorBalanceStorage.normalizedSettings(settings)
            let encoded: [(String, String, ColorBalanceValue)] = [
                (ColorBalanceStorageKeys.master, "ZCOLORBALANCE", normalized.master),
                (ColorBalanceStorageKeys.shadow, "ZCOLORBALANCESHADOW", normalized.shadow),
                (ColorBalanceStorageKeys.midtone, "ZCOLORBALANCEMIDTONE", normalized.midtone),
                (ColorBalanceStorageKeys.highlight, "ZCOLORBALANCEHIGHLIGHT", normalized.highlight)
            ]
            for (runtimeKey, databaseKey, value) in encoded {
                if let data = try? JSONEncoder().encode(value) {
                    runtimeValues[runtimeKey] = data
                    databaseValues[databaseKey] = data
                }
            }
        }

        if options.contains(.basicColorEdits) {
            var hues = BasicColorCorrectionBridge.values(model.objectForKey("ZBASIC_COLOR_HUE"))
            var saturations = BasicColorCorrectionBridge.values(model.objectForKey("ZBASIC_COLOR_SAT"))
            var lightness = BasicColorCorrectionBridge.values(model.objectForKey("ZBASIC_COLOR_LUM"))
            for index in 0..<min(8, min(reference.basicColorEdits.count, target.basicColorEdits.count)) {
                hues[index] = clamped(hues[index] + delta(reference.basicColorEdits[index].hue, target.basicColorEdits[index].hue, impact), -30, 30)
                saturations[index] = clamped(saturations[index] + delta(reference.basicColorEdits[index].saturation, target.basicColorEdits[index].saturation, impact), -100, 100)
                lightness[index] = clamped(lightness[index] + delta(reference.basicColorEdits[index].lightness, target.basicColorEdits[index].lightness, impact), -100, 100)
            }
            runtimeValues["ZBASIC_COLOR_HUE"] = hues
            runtimeValues["ZBASIC_COLOR_SAT"] = saturations
            runtimeValues["ZBASIC_COLOR_LUM"] = lightness
            if let data = try? JSONEncoder().encode(BasicColorCorrectionBridge.corrections(
                hue: hues,
                saturation: saturations,
                lightness: lightness
            )) {
                databaseValues["ZCOLORCORRECTIONS"] = data
            }
        }

        if options.contains(.lumaCurve) {
            let curve = blendedCurve(
                current: points(model.objectForKey("ZCURVE_POINTS_LUMA")),
                reference: reference.lumaCurve,
                target: target.lumaCurve,
                impact: impact
            )
            runtimeValues["ZCURVE_POINTS_LUMA"] = curve
            databaseValues["ZGRADATIONCURVEY"] = try? JSONEncoder().encode(curve)
        }
        if options.contains(.colorChannelCurves) {
            let channels = [
                ("ZCURVE_POINTS_RED", "ZGRADATIONCURVERED"),
                ("ZCURVE_POINTS_GREEN", "ZGRADATIONCURVEGREEN"),
                ("ZCURVE_POINTS_BLUE", "ZGRADATIONCURVEBLUE")
            ]
            for (index, keys) in channels.enumerated() {
                let curve = blendedCurve(
                    current: points(model.objectForKey(keys.0)),
                    reference: Array(reference.colorChannelCurves.dropFirst(index * 5).prefix(5)),
                    target: Array(target.colorChannelCurves.dropFirst(index * 5).prefix(5)),
                    impact: impact
                )
                runtimeValues[keys.0] = curve
                databaseValues[keys.1] = try? JSONEncoder().encode(curve)
            }
        }

        // Measured BLOCKED(original parity): the iteration driver is the Main-side
        // MatchLookJobManager (stripped Swift, with MatchLookJobResultsHandler); the
        // IC side of the loop is compiled inside ImageCore's process-settings fill
        // (MatchLookIC2MC adjustmentsFromSettingsContainer:processSettings:flags:
        // processSettingsMatchLookLayerIndex:variantLookLayerIndex:... 0x1e5650 bridges
        // it). Direct interpolation stays deterministic here; the private
        // convergence/clipping pass is not statically portable.
    }

    private static func applyPair(
        _ reference: [Float],
        _ target: [Float],
        runtimeKeys: [String],
        databaseKeys: [String],
        range: ClosedRange<Double>,
        impact: Double,
        model: MCVariant,
        runtimeValues: inout [String: Any],
        databaseValues: inout [String: Any]
    ) {
        for index in 0..<min(2, min(reference.count, target.count)) {
            let value = clamped(
                current(model, runtimeKeys[index]) + delta(reference[index], target[index], impact),
                range.lowerBound,
                range.upperBound
            )
            runtimeValues[runtimeKeys[index]] = value
            databaseValues[databaseKeys[index]] = value
        }
    }

    private static func blendedWheel(
        current: ColorBalanceValue,
        referenceRGB: [Float],
        targetRGB: [Float],
        impact: Double
    ) -> ColorBalanceValue {
        guard referenceRGB.count >= 3, targetRGB.count >= 3 else { return current }
        let currentPoint = ColorWheelMath.polarToCartesian(hue: current.hue, saturation: current.saturation)
        let referencePoint = wheelPoint(referenceRGB)
        let targetPoint = wheelPoint(targetRGB)
        let result = ColorWheelMath.cartesianToPolar(
            x: currentPoint.x + (referencePoint.x - targetPoint.x) * impact,
            y: currentPoint.y + (referencePoint.y - targetPoint.y) * impact
        )
        return ColorBalanceValue(
            hue: result.hue,
            saturation: clamped(result.saturation, 0, 100),
            brightness: current.brightness
        )
    }

    private static func wheelPoint(_ rgb: [Float]) -> CGPoint {
        let maximum = max(rgb[0], max(rgb[1], rgb[2]))
        guard maximum > 0 else { return .zero }
        let hsl = ColorCorrectionKernels.rgbToHsl(
            r: rgb[0] / maximum,
            g: rgb[1] / maximum,
            b: rgb[2] / maximum
        )
        return ColorWheelMath.polarToCartesian(
            hue: Double(hsl.h * 360),
            saturation: Double(hsl.s * 100)
        )
    }

    private static func blendedCurve(
        current: [CGPoint],
        reference: [Float],
        target: [Float],
        impact: Double
    ) -> [CGPoint] {
        let xValues: [Double] = [0, 0.25, 0.5, 0.75, 1]
        return xValues.enumerated().map { index, x in
            let change = index < reference.count && index < target.count
                ? delta(reference[index], target[index], impact)
                : 0
            return CGPoint(x: x, y: clamped(sample(current, at: x) + change, 0, 1))
        }
    }

    private static func sample(_ points: [CGPoint], at x: Double) -> Double {
        let sorted = points.sorted { $0.x < $1.x }
        guard let first = sorted.first else { return x }
        if x <= first.x { return first.y }
        guard let last = sorted.last else { return x }
        if x >= last.x { return last.y }
        for pair in zip(sorted, sorted.dropFirst()) where x <= pair.1.x {
            let width = pair.1.x - pair.0.x
            guard width > 0 else { return pair.1.y }
            let amount = (x - pair.0.x) / width
            return pair.0.y + (pair.1.y - pair.0.y) * amount
        }
        return x
    }

    private static func points(_ object: Any?) -> [CGPoint] {
        if let points = object as? [CGPoint], !points.isEmpty { return points }
        if let data = object as? Data,
           let points = try? JSONDecoder().decode([CGPoint].self, from: data),
           !points.isEmpty {
            return points
        }
        return [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)]
    }

    private static func triplet(_ values: [Float], at index: Int) -> [Float] {
        Array(values.dropFirst(index * 3).prefix(3))
    }

    private static func current(_ model: MCVariant, _ key: String, default defaultValue: Double = 0) -> Double {
        (model.objectForKey(key) as? NSNumber)?.doubleValue ?? defaultValue
    }

    private static func delta(_ reference: Float, _ target: Float, _ impact: Double) -> Double {
        (Double(reference) - Double(target)) * impact
    }

    private static func clamped(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(upper, max(lower, value))
    }
}
