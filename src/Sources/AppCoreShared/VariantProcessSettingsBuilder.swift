import CoreGraphics
import Foundation
import ImageCore
import AppKit

/// Builds the immutable ImageCore settings snapshot stored by an original `BatchJob`.
/// Export must not depend on whichever adjustment tool happens to be mounted in the UI.
public enum VariantProcessSettingsBuilder {
    public static func makeSettings(for variant: VariantBase, includeMaskPreviews: Bool = false) -> IC_ProcessSettings {
        makeProcessSettings(for: variant, includeMaskPreviews: includeMaskPreviews)
    }

    /// Captures the committed layer stack preceding the mask being refined.
    public static func makeMaskRefineSettings(for variant: VariantBase, layer: LayerBase) -> IC_ProcessSettings? {
        let localLayers = variant.layers.filter { $0.type != .background }
        guard variant.mcVariant != nil,
              layer.type != .background,
              let layerIndex = localLayers.firstIndex(where: { $0 === layer }),
              layerIndex < 16,
              !localLayers.prefix(16).contains(where: { $0.nativeMaskAsset?.coverMetadata != nil }) else { return nil }

        // Only explicit local values/feature roles may contribute to a guide;
        // the viewer/export path enforces the measured retouching render gate
        // (no per-face records -> no retouching), so no promotion happens.
        var settings = makeProcessSettings(
            for: variant, includeMaskPreviews: false
        )
        // Original IC_MaskRefine 0x11d6cb0...0x11d6cf4 clears the UInt32 maskHdl
        // at IC_ProcessSettings +0x264 + index*0xca0, current slot through 15.
        // SettingsToSettingsExternal 0x115b668...0x115b6b4 resolves this handle
        // via CDrawBufManager; it is NOT visibility. SettingsToSettingsEx
        // 0x115a678...0x115a694 skips local repairs too when the handle is zero.
        // Preserve parameters/order/visibility; nil mask plus no repair arrows
        // models that exclusion in our separate mask/repair representation.
        // IC_MaskRefine then calls ProcessHighresImage(output: 20, true, false)
        // at 0x11d6dcc. Its Adobe RGB guide profile and full-resolution/source-
        // coordinate overrides belong to the guide processor, not this snapshot.
        for index in layerIndex..<settings.localAdjustments.count {
            settings.localAdjustments[index].maskData = nil
            settings.localAdjustments[index].maskWidth = 0
            settings.localAdjustments[index].maskHeight = 0
            settings.localAdjustments[index].repairArrows = []
        }
        return settings
    }

    /// IC_MaskRangeLumaCompute 0x11dc238..0x11dc2a8 excludes current/later
    /// resolved ZERO-COVER handles only, unlike Refine's unconditional exclusion.
    public static func makeLumaRangeSettings(for variant: VariantBase, layer: LayerBase) -> IC_ProcessSettings? {
        let locals = variant.layers.filter { $0.type != .background }
        guard variant.mcVariant != nil, layer.type == .adjustment,
              let index = locals.firstIndex(where: { $0 === layer }), index < 16,
              locals.prefix(16).allSatisfy({ $0.maskLoadingError == nil && $0.nativeMaskAsset?.coverMetadata == nil }) else { return nil }
        var settings = makeProcessSettings(for: variant, includeMaskPreviews: false)
        for slot in index..<settings.localAdjustments.count {
            if slot < locals.count, locals[slot].type == .clone || locals[slot].type == .heal { continue }
            settings.localAdjustments[slot].maskData = nil
            settings.localAdjustments[slot].maskWidth = 0
            settings.localAdjustments[slot].maskHeight = 0
            settings.localAdjustments[slot].repairArrows = []
        }
        // AC createEmptyMaskOfType table 0x4a326c maps named ordinary/filled
        // adjustment roles to cover0, clone to1 and heal to2. Map SEMANTIC
        // cases: our enum raw values are not the original creation enum.
        // TODO(original imported covers): metadata now has immutable ownership,
        // including101/102, but complete native repair rendering is outstanding.
        // Refuse their guide above instead of treating raw coverage as cover0.
        return settings
    }

    private static func makeProcessSettings(
        for variant: VariantBase,
        includeMaskPreviews: Bool
    ) -> IC_ProcessSettings {
        guard let model = variant.mcVariant else { return IC_ProcessSettings() }
        let source = PropertySource { model.objectForKey($0) }
        var settings = IC_ProcessSettings()

        settings.exposure = source.float("ZEXPOSURE")
        settings.contrast = source.float("ZCONTRAST")
        settings.brightness = source.float("ZBRIGHTNESS")
        settings.saturation = source.float("ZSATURATION")
        let persistedWhiteBalance = source.whiteBalance()
        settings.kelvin = source.float("ZKELVIN", default: persistedWhiteBalance?.kelvin ?? 5_000)
        settings.tint = source.float("ZTINT", default: persistedWhiteBalance?.tint ?? 0)
        settings.highlight = source.float(["ZHIGHLIGHTS", "ZHIGHLIGHTRECOVERY"])
        settings.shadow = source.float(["ZSHADOWS", "ZSHADOWRECOVERY"])
        settings.white = source.float(["ZWHITES", "ZWHITERECOVERY"])
        settings.black = source.float(["ZBLACKS", "ZBLACKRECOVERY"])
        settings.colorBalance = ColorBalanceStorage.settings(from: model)

        settings.clarity.amount = source.float("ZCLARITY_AMOUNT")
        settings.clarity.structureAmount = source.float("ZSTRUCTURE_AMOUNT")
        settings.clarity.clarityMethod = source.int32("ZCLARITY_METHOD")
        settings.dehazeAmount = source.float("ZDEHAZE_AMOUNT")
        settings.dehazeShadowHue = source.float("ZDEHAZE_SHADOW_HUE")

        settings.sharpening.amount = source.float("ZSHARP_AMOUNT", default: 100)
        settings.sharpening.radius = source.float("ZSHARP_RADIUS", default: 0.8)
        settings.sharpening.threshold = source.float("ZSHARP_THRESHOLD", default: 1)
        settings.sharpening.haloControl = source.float("ZSHARP_HALO")
        settings.noiseReduction.luminance = source.float("ZNR_LUMINANCE", default: 50)
        settings.noiseReduction.details = source.float("ZNR_DETAILS", default: 50)
        settings.noiseReduction.color = source.float("ZNR_COLOR", default: 50)
        settings.noiseReduction.singlePixel = source.float("ZNR_SINGLE_PIXEL")

        settings.lensCorrection.distortion = source.float("ZLENS_DISTORTION")
        settings.lensCorrection.lightFalloff = source.float("ZLENS_LIGHT_FALLOFF")
        settings.lensCorrection.sharpnessFalloff = source.float("ZLENS_SHARPNESS_FALLOFF")
        settings.lensCorrection.chromaticAberration = source.bool("ZCHROMATIC_ABERRATION")
        settings.lensCorrection.diffraction = source.bool("ZDIFFRACTION")
        settings.lensCorrection.lccProfileUUID = source.string("ZLCC_PROFILE_UUID")
        settings.lensCorrection.lccLightFalloffEnabled = source.bool("ZLCC_LIGHTFALLOFF_ENABLED", default: true)
        settings.lensCorrection.lccLightFalloffAmount = source.float("ZLCC_LIGHTFALLOFF_AMOUNT", default: 100)
        settings.lensCorrection.lccDustRemovalEnabled = source.bool("ZLCC_DUSTREMOVAL_ENABLED", default: true)
        settings.lensCorrection.lccUniformityEnabled = source.bool("ZLCC_UNIFORMITY_ENABLED", default: true)

        let canvas = VariantCanvasGeometry(for: variant)
        settings.geometry.cropRect = canvas.cropRect
        settings.geometry.rotation = canvas.rotationAngle
        settings.geometry.nativeCanvasOrientation = canvas.nativeOrientation
        settings.geometry.keystoneTiltX = source.float("ZKEYSTONE_TILTX")
        settings.geometry.keystoneTiltY = source.float("ZKEYSTONE_TILTY")
        settings.geometry.keystoneAmount = source.float("ZKEYSTONE_AMOUNT", default: 100)
        settings.geometry.keystoneAspect = source.float("ZKEYSTONE_ASPECT")
        settings.geometry.keystoneSkew = source.float("ZKEYSTONE_SKEW")
        settings.geometry.keystoneFocalLength = source.float("ZKEYSTONE_FOCALLENGTH", default: 35)
        settings.flipHorizontal = canvas.flipHorizontal
        settings.flipVertical = canvas.flipVertical

        settings.levels.levelsRGB = levels(source, suffix: "RGB")
        settings.levels.levelsR = levels(source, suffix: "R")
        settings.levels.levelsG = levels(source, suffix: "G")
        settings.levels.levelsB = levels(source, suffix: "B")
        settings.gradationCurves.curveX = curve(source.points(["ZCURVE_POINTS_RGB", "ZGRADATIONCURVE"]))
        settings.gradationCurves.curveL = curve(source.points(["ZCURVE_POINTS_LUMA", "ZGRADATIONCURVEY"]))
        settings.gradationCurves.curveR = curve(source.points(["ZCURVE_POINTS_RED", "ZGRADATIONCURVERED"]))
        settings.gradationCurves.curveG = curve(source.points(["ZCURVE_POINTS_GREEN", "ZGRADATIONCURVEGREEN"]))
        settings.gradationCurves.curveB = curve(source.points(["ZCURVE_POINTS_BLUE", "ZGRADATIONCURVEBLUE"]))

        settings.blackAndWhite.enabled = source.bool(["ZBW_ENABLED", "ZBWENABLED"])
        settings.blackAndWhite.red = source.float(["ZBW_RED", "ZBWRED"])
        settings.blackAndWhite.yellow = source.float(["ZBW_YELLOW", "ZBWYELLOW"])
        settings.blackAndWhite.green = source.float(["ZBW_GREEN", "ZBWGREEN"])
        settings.blackAndWhite.cyan = source.float(["ZBW_CYAN", "ZBWCYAN"])
        settings.blackAndWhite.blue = source.float(["ZBW_BLUE", "ZBWBLUE"])
        settings.blackAndWhite.magenta = source.float(["ZBW_MAGENTA", "ZBWMAGENTA"])
        settings.blackAndWhite.splitToneHighlightHue = source.float("ZBW_ST_HL_HUE")
        settings.blackAndWhite.splitToneHighlightSaturation = source.float("ZBW_ST_HL_SAT")
        settings.blackAndWhite.splitToneShadowHue = source.float("ZBW_ST_SH_HUE")
        settings.blackAndWhite.splitToneShadowSaturation = source.float("ZBW_ST_SH_SAT")

        settings.negativeFilm.isEnabled = source.bool("ZNEGATIVE_FILM_ENABLED")
        settings.negativeFilm.filmType = source.int32("ZNEGATIVE_FILM_TYPE")
        settings.filmGrain.amount = source.float("ZFILM_GRAIN_AMOUNT")
        settings.filmGrain.size = source.float(
            "ZFILM_GRAIN_DENSITY",
            default: source.float("ZFILM_GRAIN_SIZE", default: 50)
        )
        settings.filmGrain.granularity = source.float("ZFILM_GRAIN_GRANULARITY")
        settings.filmGrain.type = source.int32("ZFILM_GRAIN_TYPE")
        settings.inputProfileID = source.string("ZICC_PROFILE")
        settings.toneCurveID = source.string("ZTONE_CURVE") ?? "Auto"

        settings.colorCorrectionList = colorCorrections(source)
        var globalRetouching = retouching(source)
        // THE MEASURED IC TAIL (the blemishProtectionMask handle at
        // +0x1f04): the variant-owned protection raster rides the
        // retouching settings. The compiled engine consumes the handle
        // image-side; the port subtracts the coverage from the blemish
        // effect in applyRetouching. A protection UUID without face
        // records stays neutral (the measured render gate).
        if let protectionMask = variant.blemishProtectionMask,
           variant.blemishProtectionMaskWidth > 0, variant.blemishProtectionMaskHeight > 0,
           protectionMask.count == variant.blemishProtectionMaskWidth * variant.blemishProtectionMaskHeight {
            globalRetouching.blemishProtectionMask = (variant.blemishProtectionMaskWidth,
                                                      variant.blemishProtectionMaskHeight,
                                                      protectionMask)
        }

        for (targetIndex, layer) in variant.layers.filter({ $0.type != .background }).prefix(16).enumerated() {
            settings.localAdjustments[targetIndex] = localAdjustment(
                for: layer,
                index: targetIndex,
                imageSize: variant.image?.size,
                includeMaskPreviews: includeMaskPreviews,
                globalRetouching: globalRetouching
            )
        }
        return settings
    }

    private static func localAdjustment(
        for layer: LayerBase,
        index: Int,
        imageSize: CGSize?,
        includeMaskPreviews: Bool,
        globalRetouching: IC_RetouchingSettings
    ) -> IC_LocalAdjustCfg {
        let source = PropertySource { layer.mcLayer?.objectForKey($0) }
        var config = IC_LocalAdjustCfg(layerId: UInt32(index))
        config.opacity = min(max(layer.opacity > 1 ? layer.opacity / 100 : layer.opacity, 0), 1)
        config.isVisible = layer.isVisible
        // Preview opt-in belongs to the viewer, never an immutable export job.
        config.maskData = includeMaskPreviews ? layer.renderingMask : layer.mask
        let maskSize = includeMaskPreviews ? layer.resolvedRenderingMaskSize(imageSize: imageSize)
            : layer.resolvedMaskSize(imageSize: imageSize)
        if let maskSize {
            config.maskWidth = Int(maskSize.width)
            config.maskHeight = Int(maskSize.height)
        }
        config.repairArrows = layer.repairArrows.map { arrow in
            IC_RepairArrow(
                source: arrow.sourcePoint,
                destination: arrow.destinationPoint,
                kind: arrow.type == .heal ? .heal : .clone,
                radius: arrow.radius,
                hardness: arrow.hardness,
                opacity: arrow.opacity
            )
        }
        if let asset = layer.nativeMaskAsset, let cover = asset.coverMetadata {
            // Defensive boundary even if a legacy caller manually supplied a
            // transient preview or synthetic arrows. Owned Cover is not that
            // representation and must not leak an invented repair into export.
            config.maskData = nil; config.maskWidth = 0; config.maskHeight = 0
            config.repairArrows = []
            config.nativeRepairOwner = asset.id
            switch (layer.type, asset.nativeRepair) {
            case (.clone, .clone?), (.clone, .zonedClone?), (.heal, .heal?), (.heal, .zonedHeal?):
                config.nativeRepair = asset.nativeRepair
            // A cleared or fully removed repair is not an unsupported
            // active layer that should suppress another repair in the stack.
            case (.clone, nil) where cover.type == 1: break
            case (.heal, nil) where cover.type == 2: break
            default: config.nativeRepair = .unsupported
            }
        }
        config.settings.exposure = source.float("ZEXPOSURE")
        config.settings.contrast = source.float("ZCONTRAST")
        config.settings.brightness = source.float("ZBRIGHTNESS")
        config.settings.saturation = source.float("ZSATURATION")
        config.settings.kelvin = source.float("ZKELVIN")
        config.settings.tint = source.float("ZTINT")
        config.settings.clarity.amount = source.float(["ZCLARITY_AMOUNT", "ZCLARITY"])
        config.settings.clarity.structureAmount = source.float(["ZSTRUCTURE_AMOUNT", "ZCLARITYSTRUCTURE"])
        config.settings.clarity.clarityMethod = source.int32(["ZCLARITY_METHOD", "ZCLARITYMETHOD"])
        config.settings.moire.amount = source.float(["ZMOIRE_AMOUNT", "ZMOIRE"])
        config.settings.moire.type = source.int32("ZMOIRE_PATTERN")
        config.settings.colorBalance = ColorBalanceStorage.settings(from: layer.mcLayer)
        config.settings.hdr.highlights = source.float(["ZHIGHLIGHTS", "ZHIGHLIGHTRECOVERY"])
        config.settings.hdr.shadows = source.float(["ZSHADOWS", "ZSHADOWRECOVERY"])
        config.settings.hdr.whites = source.float(["ZWHITES", "ZWHITERECOVERY"])
        config.settings.hdr.blacks = source.float(["ZBLACKS", "ZBLACKRECOVERY"])
        config.settings.dehazeAmount = source.float(["ZDEHAZE_AMOUNT", "ZDEHAZEAMOUNT"])
        config.settings.dehazeShadowHue = source.float("ZDEHAZE_SHADOW_HUE")
        config.settings.sharpening.amount = source.float("ZSHARP_AMOUNT")
        config.settings.sharpening.radius = source.float("ZSHARP_RADIUS", default: 0.8)
        config.settings.sharpening.threshold = source.float("ZSHARP_THRESHOLD", default: 1)
        config.settings.sharpening.haloControl = source.float("ZSHARP_HALO")
        config.settings.levels.levelsRGB = levels(source, suffix: "RGB")
        config.settings.levels.levelsR = levels(source, suffix: "R")
        config.settings.levels.levelsG = levels(source, suffix: "G")
        config.settings.levels.levelsB = levels(source, suffix: "B")
        config.settings.gradationCurves.curveX = curve(source.points("ZCURVE_POINTS_RGB"))
        config.settings.gradationCurves.curveL = curve(source.points("ZCURVE_POINTS_LUMA"))
        config.settings.gradationCurves.curveR = curve(source.points("ZCURVE_POINTS_RED"))
        config.settings.gradationCurves.curveG = curve(source.points("ZCURVE_POINTS_GREEN"))
        config.settings.gradationCurves.curveB = curve(source.points("ZCURVE_POINTS_BLUE"))
        config.settings.colorCorrectionList = colorCorrections(source)
        let localRetouching = retouching(source)
        if let roleName = source.string(CORetouchFaceDetectionManager.featureRoleKey),
           let role = CORetouchFaceDetectionManager.FeatureRole(rawValue: roleName) {
            config.settings.retouching = retouching(globalRetouching, for: role)
        } else {
            // THE MEASURED RENDER GATE (fillRetouchingLayerProcessSettings,
            // AppCoreShared 0x119b4): variant-level retouch amounts NEVER
            // render on their own - the native requires per-face
            // retouching-layer records (the "RetouchingLayers" complex
            // value) and fills an EMPTY face list otherwise. The invented
            // global fallback that used to promote the variant amounts onto
            // the first local layer is gone; only the generated
            // feature-mask layers (the port's per-face record carriers)
            // and the layer's own explicit retouch keys contribute.
            config.settings.retouching = localRetouching
        }
        // The protection raster is a single variant-owned rider (the IC tail
        // handle at +0x1f04): every layer's retouching pass consults the
        // same image-owned mask, so it rides each layer's retouching config.
        config.settings.retouching.blemishProtectionMask = globalRetouching.blemishProtectionMask
        // Measured on the real Sarah document (188 populated rows each): the ZLEVELS*
        // VARCHAR packing is FOUR semicolon-separated doubles with six decimals
        // ("1.000000;1.000000;1.000000;1.000000"), and ZGRADATIONCURVE* carries the
        // curve as semicolon-separated "x,y" pairs (now parsed in points(_:), so
        // the document's four real non-default 3-point curves render instead of
        // falling back to the default). The levels' four channels stay BLOCKED on
        // the compiled engine: MC2ICSettingsFiller.fillProcessSettings (0x3f9b30)
        // reads them through ModelCore's C++ GetValue (0x3f9b80/0x3f9d60), and the
        // real document's rows are all defaults, so the channel order cannot be
        // disambiguated; the runtime/UI keys above remain the rendered source.
        return config
    }

    private static func retouching(
        _ source: IC_RetouchingSettings,
        for role: CORetouchFaceDetectionManager.FeatureRole
    ) -> IC_RetouchingSettings {
        var value = IC_RetouchingSettings()
        // The layer opacity and the per-face records travel with every
        // role; the engine applies the opacity only to the five skin
        // fields and bounds every effect by the face rects.
        value.layerOpacity = source.layerOpacity
        value.faces = source.faces
        switch role {
        case .faceSkin:
            value.blemishRemovalAmount = source.blemishRemovalAmount
            value.faceSculptingContouring = source.faceSculptingContouring
            value.skinEveningAmount = source.skinEveningAmount
            value.skinEveningTexture = source.skinEveningTexture
            value.includeNeckInBlemishRemoval = source.includeNeckInBlemishRemoval
            value.includeNeckInSkinEvening = source.includeNeckInSkinEvening
        case .darkCircles:
            value.darkCirclesReductionAmount = source.darkCirclesReductionAmount
        case .teeth:
            value.teethWhiteningBrightness = source.teethWhiteningBrightness
            value.teethWhiteningDesaturation = source.teethWhiteningDesaturation
        case .leftEye:
            value.eyeBrightBothIrisAmount = max(
                source.eyeBrightBothIrisAmount,
                source.eyeBrightLeftIrisAmount
            )
            value.eyeBrightBothScleraAmount = max(
                source.eyeBrightBothScleraAmount,
                source.eyeBrightLeftScleraAmount
            )
        case .rightEye:
            value.eyeBrightBothIrisAmount = max(
                source.eyeBrightBothIrisAmount,
                source.eyeBrightRightIrisAmount
            )
            value.eyeBrightBothScleraAmount = max(
                source.eyeBrightBothScleraAmount,
                source.eyeBrightRightScleraAmount
            )
        case .neck:
            if source.includeNeckInBlemishRemoval {
                value.blemishRemovalAmount = source.blemishRemovalAmount
            }
            if source.includeNeckInSkinEvening {
                value.skinEveningAmount = source.skinEveningAmount
                value.skinEveningTexture = source.skinEveningTexture
            }
        }
        return value
    }

    private static func retouching(_ source: PropertySource) -> IC_RetouchingSettings {
        var value = IC_RetouchingSettings()
        value.layerOpacity = source.float([
            "RetouchingOpacity", "ZRETOUCHINGOPACITY", "ZRETOUCHING_OPACITY"
        ], default: 100)
        // The per-face records (the variant's "RetouchingLayers" complex
        // value, ModelCore VariantKey 4 - one record per detected face,
        // max 32). The rects bound every retouch effect (the engine's
        // per-face crop) and the record amounts override the variant
        // mirrors (the measured GetRetouchingLayerValue precedence:
        // per-face dictionary first); the records are the render GATE -
        // without them the retouching stays neutral everywhere.
        let records = (source.value("RetouchingLayers") ?? source.value("ZRETOUCHINGLAYERS")) as? [[String: Any]] ?? []
        let faceColumns = CORetouchFaceDetectionManager.SettingsKeys.FaceRecord.self
        value.faces = records.prefix(32).compactMap { record in
            guard let rect = record["ZFACE"] as? CGRect, !rect.isEmpty else { return nil }
            var face = IC_RetouchFace()
            face.rect = rect
            func float(_ column: String) -> Float? {
                (record[column] as? NSNumber)?.floatValue
            }
            // The Face complex value's fifth field (the detected face's
            // size ratio) lands in the per-face struct's +0x10 faceScale
            // float; the records carry it as the flat ZFACESIZERATIO
            // column next to ZFACE.
            face.faceScale = float(CORetouchFaceDetectionManager.SettingsKeys.faceSizeRatio) ?? 1.0
            face.blemishRemovalAmount = float(faceColumns.blemishRemovalAmount)
            face.darkCirclesReductionAmount = float(faceColumns.darkCirclesReductionAmount)
            face.faceSculptingContouring = float(faceColumns.faceSculptingContouring)
            face.skinEveningAmount = float(faceColumns.skinEveningAmount)
            face.skinEveningTexture = float(faceColumns.skinEveningTexture)
            face.teethWhiteningBrightness = float(faceColumns.teethWhiteningBrightness)
            face.teethWhiteningDesaturation = float(faceColumns.teethWhiteningDesaturation)
            face.eyeBrightLeftIrisAmount = float(faceColumns.eyeBrightLeftIrisAmount)
            face.eyeBrightRightIrisAmount = float(faceColumns.eyeBrightRightIrisAmount)
            face.eyeBrightBothIrisAmount = float(faceColumns.eyeBrightBothIrisAmount)
            face.eyeBrightLeftScleraAmount = float(faceColumns.eyeBrightLeftScleraAmount)
            face.eyeBrightRightScleraAmount = float(faceColumns.eyeBrightRightScleraAmount)
            face.eyeBrightBothScleraAmount = float(faceColumns.eyeBrightBothScleraAmount)
            face.opacity = float(faceColumns.opacity)
            face.includeNeckInBlemishRemoval = record[faceColumns.includeNeckInBlemishRemoval] as? Bool
            face.includeNeckInSkinEvening = record[faceColumns.includeNeckInSkinEvening] as? Bool
            return face
        }
        value.blemishRemovalAmount = source.float([
            "RetouchingBlemishRemovalAmount", "ZRETOUCHINGBLEMISHREMOVALAMOUNT",
            "ZRETOUCHING_BLEMISH_REMOVAL_AMOUNT", "ZBLEMISH_AMOUNT"
        ])
        value.darkCirclesReductionAmount = source.float([
            "RetouchingDarkCirclesReductionAmount", "ZRETOUCHINGDARKCIRCLESREDUCTIONAMOUNT",
            "ZRETOUCHING_DARK_CIRCLES_REDUCTION_AMOUNT", "ZRETOUCH_FACE_SMOOTHING"
        ])
        value.faceSculptingContouring = source.float([
            "RetouchingFaceSculptingContouring", "ZRETOUCHINGFACESCULPTINGCONTOURING",
            "ZRETOUCHING_FACE_SCULPTING_CONTOURING", "ZRETOUCH_FACE_UNIFORMITY"
        ])
        value.skinEveningAmount = source.float([
            "RetouchingSkinEveningAmount", "ZRETOUCHINGSKINEVENINGAMOUNT",
            "ZRETOUCHING_SKIN_EVENING_AMOUNT", "ZEVEN_SKIN_AMOUNT"
        ])
        value.skinEveningTexture = source.float([
            "RetouchingSkinEveningTexture", "ZRETOUCHINGSKINEVENINGTEXTURE",
            "ZRETOUCHING_SKIN_EVENING_TEXTURE", "ZEVEN_SKIN_TEXTURE"
        ])
        value.teethWhiteningBrightness = source.float([
            "RetouchingTeethWhiteningBrightness", "ZRETOUCHINGTEETHWHITENINGBRIGHTNESS",
            "ZRETOUCHING_TEETH_WHITENING_BRIGHTNESS", "ZRETOUCH_TEETH_IMPACT"
        ])
        value.teethWhiteningDesaturation = source.float([
            "RetouchingTeethWhiteningDesaturation", "ZRETOUCHINGTEETHWHITENINGDESATURATION",
            "ZRETOUCHING_TEETH_WHITENING_DESATURATION", "ZRETOUCH_TEETH_IMPACT"
        ])
        value.eyeBrightLeftIrisAmount = source.float([
            "RetouchingEyeBrightLeftIrisAmount", "ZRETOUCHINGEYEBRIGHTLEFTIRISAMOUNT",
            "ZRETOUCHING_EYE_BRIGHT_LEFT_IRIS_AMOUNT", "ZRETOUCH_EYES_L_IMPACT"
        ])
        value.eyeBrightLeftScleraAmount = source.float([
            "RetouchingEyeBrightLeftScleraAmount", "ZRETOUCHINGEYEBRIGHTLEFTSCLERAAMOUNT",
            "ZRETOUCHING_EYE_BRIGHT_LEFT_SCLERA_AMOUNT", "ZRETOUCH_EYES_L_IMPACT"
        ])
        value.eyeBrightRightIrisAmount = source.float([
            "RetouchingEyeBrightRightIrisAmount", "ZRETOUCHINGEYEBRIGHTRIGHTIRISAMOUNT",
            "ZRETOUCHING_EYE_BRIGHT_RIGHT_IRIS_AMOUNT", "ZRETOUCH_EYES_R_IMPACT"
        ])
        value.eyeBrightRightScleraAmount = source.float([
            "RetouchingEyeBrightRightScleraAmount", "ZRETOUCHINGEYEBRIGHTRIGHTSCLERAAMOUNT",
            "ZRETOUCHING_EYE_BRIGHT_RIGHT_SCLERA_AMOUNT", "ZRETOUCH_EYES_R_IMPACT"
        ])
        value.eyeBrightBothIrisAmount = source.float([
            "RetouchingEyeBrightBothIrisAmount", "ZRETOUCHINGEYEBRIGHTBOTHIRISAMOUNT",
            "ZRETOUCHING_EYE_BRIGHT_BOTH_IRIS_AMOUNT"
        ])
        value.eyeBrightBothScleraAmount = source.float([
            "RetouchingEyeBrightBothScleraAmount", "ZRETOUCHINGEYEBRIGHTBOTHSCLERAAMOUNT",
            "ZRETOUCHING_EYE_BRIGHT_BOTH_SCLERA_AMOUNT"
        ])
        value.includeNeckInBlemishRemoval = source.bool([
            "RetouchingIncludeNeckInBlemishRemoval", "ZRETOUCHINGINCLUDENECKINBLEMISHREMOVAL",
            "ZRETOUCHING_INCLUDE_NECK_IN_BLEMISH_REMOVAL"
        ])
        value.includeNeckInSkinEvening = source.bool([
            "RetouchingIncludeNeckInSkinEvening", "ZRETOUCHINGINCLUDENECKINSKINEVENING",
            "ZRETOUCHING_INCLUDE_NECK_IN_SKIN_EVENING"
        ])
        return value
    }

    private static func colorCorrections(_ source: PropertySource) -> IC_ColorCorrectionList {
        var list = IC_ColorCorrectionList()
        let encoded = source.value("ZCOLOR_CORRECTIONS") ?? source.value("ZCOLORCORRECTIONS")
        var corrections: [IC_ColorCorrection]
        if let data = encoded as? Data,
           let decoded = try? JSONDecoder().decode([IC_ColorCorrection].self, from: data) {
            corrections = decoded
        } else if let decoded = encoded as? [IC_ColorCorrection] {
            corrections = decoded
        } else {
            corrections = []
        }

        // The reconstructed Basic editor stores its eight sliders separately. The
        // original serializes equivalent wedges into colorCorrectionList, so bridge
        // them here to make both interactive edits and Match Look affect rendering.
        corrections.append(contentsOf: BasicColorCorrectionBridge.corrections(
            hue: BasicColorCorrectionBridge.values(source.value("ZBASIC_COLOR_HUE")),
            saturation: BasicColorCorrectionBridge.values(source.value("ZBASIC_COLOR_SAT")),
            lightness: BasicColorCorrectionBridge.values(source.value("ZBASIC_COLOR_LUM"))
        ))
        list.count = UInt32(min(corrections.count, 35))
        for (index, correction) in corrections.prefix(35).enumerated() {
            list.corrections[index] = correction
        }
        return list
    }

    private static func levels(_ source: PropertySource, suffix: String) -> IC_Levels {
        var value = IC_Levels()
        let isRGB = suffix == "RGB"
        value.shadow = source.float(
            isRGB ? ["ZLEVELS_BLACK_RGB", "ZLEVELSSHADOW"] : ["ZLEVELS_BLACK_\(suffix)"]
        )
        value.highlight = source.float(
            isRGB ? ["ZLEVELS_WHITE_RGB", "ZLEVELSHIGHLIGHT"] : ["ZLEVELS_WHITE_\(suffix)"],
            default: 1
        )
        value.midtone = source.float(
            isRGB ? ["ZLEVELS_MIDTONE_RGB", "ZMIDTONE"] : ["ZLEVELS_MIDTONE_\(suffix)"],
            default: 1
        )
        value.targetShadow = source.float(
            isRGB ? ["ZLEVELS_TBLACK_RGB", "ZLEVELSTARGETSHADOW"] : ["ZLEVELS_TBLACK_\(suffix)"]
        )
        value.targetHighlight = source.float(
            isRGB ? ["ZLEVELS_TWHITE_RGB", "ZLEVELSTARGETHIGHLIGHT"] : ["ZLEVELS_TWHITE_\(suffix)"],
            default: 1
        )
        return value
    }

    private static func curve(_ points: [CGPoint]) -> ICCurve {
        var curve = ICCurve()
        let clamped = Array(points.prefix(16))
        curve.count = Int32(clamped.count)
        for (index, point) in clamped.enumerated() {
            curve.points[index] = ICCurvePoint(x: Float(point.x), y: Float(point.y))
        }
        if let first = clamped.first {
            curve.startPoint = ICCurvePoint(x: Float(first.x), y: Float(first.y))
        }
        if let last = clamped.last {
            curve.endPoint = ICCurvePoint(x: Float(last.x), y: Float(last.y))
        }
        return curve
    }
}

private struct PropertySource {
    let value: (String) -> Any?

    func float(_ key: String, default defaultValue: Float = 0) -> Float {
        if let value = value(key) as? NSNumber { return value.floatValue }
        if let value = value(key) as? String, let number = Float(value) { return number }
        return defaultValue
    }

    func float(_ keys: [String], default defaultValue: Float = 0) -> Float {
        for key in keys where value(key) != nil {
            return float(key, default: defaultValue)
        }
        return defaultValue
    }

    func double(_ key: String, default defaultValue: Double = 0) -> Double {
        if let value = value(key) as? NSNumber { return value.doubleValue }
        if let value = value(key) as? String, let number = Double(value) { return number }
        return defaultValue
    }

    func int32(_ key: String, default defaultValue: Int32 = 0) -> Int32 {
        if let value = value(key) as? NSNumber { return value.int32Value }
        if let value = value(key) as? String, let number = Int32(value) { return number }
        return defaultValue
    }

    func int32(_ keys: [String], default defaultValue: Int32 = 0) -> Int32 {
        for key in keys where value(key) != nil {
            return int32(key, default: defaultValue)
        }
        return defaultValue
    }

    func bool(_ key: String, default defaultValue: Bool = false) -> Bool {
        if let value = value(key) as? Bool { return value }
        if let value = value(key) as? NSNumber { return value.boolValue }
        if let value = value(key) as? String {
            return ["1", "true", "yes"].contains(value.lowercased())
        }
        return defaultValue
    }

    func bool(_ keys: [String], default defaultValue: Bool = false) -> Bool {
        for key in keys where value(key) != nil {
            return bool(key, default: defaultValue)
        }
        return defaultValue
    }

    func string(_ key: String) -> String? {
        value(key) as? String
    }

    func rect(_ key: String) -> CGRect? {
        if let rect = value(key) as? CGRect { return rect }
        if let value = value(key) as? NSValue { return value.rectValue }
        if let string = value(key) as? String { return NSRectFromString(string) }
        return nil
    }

    func points(_ key: String) -> [CGPoint] {
        if let points = value(key) as? [CGPoint] { return points }
        if let data = value(key) as? Data,
           let points = try? JSONDecoder().decode([CGPoint].self, from: data) {
            return points
        }
        if let string = value(key) as? String {
            // The measured ZGRADATIONCURVE* VARCHAR form (real Sarah document,
            // including a real non-default curve): semicolon-separated "x,y"
            // pairs, three decimals - "0.000,0.000;0.353,0.565;1.000,1.000".
            let pairs = string.split(separator: ";").compactMap { pair -> CGPoint? in
                let parts = pair.split(separator: ",")
                guard parts.count == 2,
                      let x = Double(parts[0].trimmingCharacters(in: .whitespaces)),
                      let y = Double(parts[1].trimmingCharacters(in: .whitespaces)) else { return nil }
                return CGPoint(x: x, y: y)
            }
            if !pairs.isEmpty { return pairs }
        }
        return [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)]
    }

    func points(_ keys: [String]) -> [CGPoint] {
        for key in keys where value(key) != nil {
            return points(key)
        }
        return [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)]
    }

    func whiteBalance() -> (kelvin: Float, tint: Float)? {
        guard let data = value("ZWHITEBALANCE") as? Data,
              let decoded = try? JSONSerialization.jsonObject(with: data),
              let object = decoded as? [String: NSNumber],
              let kelvin = object["kelvin"]?.floatValue,
              let tint = object["tint"]?.floatValue else {
            return nil
        }
        return (kelvin, tint)
    }
}
