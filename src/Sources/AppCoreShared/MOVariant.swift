import Foundation

/// Measured MOVariant (the class struct 0x672210, superclass
/// VariantBase, instanceSize 48, the classref slot 0x669840):
/// the variant model object. The instance cluster (the 206
/// measured labels) stays unported; this milestone carries the
/// measured class-side key tables the FilterKey serializable
/// mapping rides on.
public class MOVariant: VariantBase {

    // MARK: - the +initialize family (0x17e2a0, the 0x4c74-byte
    // cluster)

    /// Measured +[MOVariant initialize] (0x17e2a0): the class
    /// gate first - objc_opt_class(self) must equal the MOVariant
    /// class (the classref 0x669840; a subclass's +initialize pass
    /// skips the whole build) - then the one-time construction of
    /// the ten class-global tables this section ports: the
    /// 202-entry undoActionNameDict (the global 0x68e1c8, the
    /// dictionaryWithObjects:forKeys:count: at 0x181a0c), the
    /// 30-entry triggerChangesDict (0x68e1d8, the same call at
    /// 0x182a48), the noProcessingKeys (0x68e1d0, the
    /// setWithObjects: at 0x182674), the imageServerKeys
    /// (0x68e1f8, the setWithObjects: at 0x182d34), the
    /// imageServerMetadataKeys (0x68e200, the setWithObjects: at
    /// 0x182d80), the globalKeys (0x68e1b8, the
    /// [NSMutableSet alloc initWithObjects:] at 0x182dd4 plus the
    /// unionSet: with the State-category metadataKeys), the
    /// localAdjustmentKeys (0x68e1c0, the setWithArray: over the
    /// POLocalAdjLayer legacy-key dictionary's allKeys plus the
    /// three-entry addObjectsFromArray:), the imageKeys
    /// (0x68e1e0, the [NSMutableSet setWithArray:] over the
    /// [MOImage imageKeyToModelCoreKeys] allKeys plus the
    /// 20-entry constant array), the highresKeys (0x68e1e8, the
    /// setWithArray: over the 37-entry array) and the
    /// synchronousKeys (0x68e1f0, the setWithObjects: at
    /// 0x182ce0). The Swift static-let initializers render the
    /// one-time build.

    /// The measured undo-name value sources: the main-bundle
    /// localization, the COLocalization helper and the raw
    /// constant string.
    fileprivate enum UndoNameSource {
        /// The mainBundle localizedStringForKey:value:@"" table:nil
        /// send (0x455b80) - 184 of the 202 entries.
        case loc(String)
        /// The [COLocalization localizedString:arguments:] send
        /// (0x455b40, the classref 0x669820, the empty-argument
        /// array singleton 0x5b6ec8) - the dehaze pair and the
        /// fifteen retouching entries ride the helper's table
        /// keys; the port answers the same main-bundle
        /// localization (the m86 convention).
        case coLoc(String)
        /// The constant string as-is: lensRevisionIDGuid's "Lens
        /// Revision" (the CFString 0x5ecb40).
        case raw(String)
    }

    private static let undoNameSources: [(String, UndoNameSource)] = [
        ("filmGrainType", .loc("Film Grain Type")),
        ("filmGrainAmount", .loc("Film Grain Amount")),
        ("filmGrainDensity", .loc("Film Grain Density")),
        ("filmGrainGranularity", .loc("Film Grain Granularity")),
        ("geometryCanvasClipping", .loc("Hide Distorted Areas")),
        ("cropOutsideImage", .loc("Crop Outside Image")),
        ("brightness", .loc("Brightness")),
        ("cnrAmount", .loc("Color Noise Reduction")),
        ("cleanLongExposureAmount", .loc("Clean Single Pixel")),
        ("contrast", .loc("Contrast")),
        ("crop", .loc("Crop")),
        ("lensDiffractionCorrectionEnabled", .loc("Diffraction Correction")),
        ("gradationCurveRGB", .loc("Gradation Curve")),
        ("gradationCurveRed", .loc("Red Gradation Curve")),
        ("gradationCurveGreen", .loc("Green Gradation Curve")),
        ("gradationCurveBlue", .loc("Blue Gradation Curve")),
        ("gradationCurveY", .loc("Luma Gradation Curve")),
        ("colorAdjustments", .loc("Color Adjustments")),
        ("exposure", .loc("Exposure")),
        ("technicalProcessingMethod", .loc("Mode")),
        ("iccProfile", .loc("ICC Profile")),
        ("filmCurve", .loc("Film Curve")),
        ("basicColorCorrections", .loc("Color Editor - Basic")),
        ("advancedColorCorrections", .loc("Color Editor - Advanced")),
        ("skinToneColorCorrections", .loc("Color Editor - Skin Tone")),
        ("spots", .loc("Spots")),
        ("correspondingPoints", .loc("Corresponding Points")),
        ("levelsHighlightRGB", .loc("Levels Highlight")),
        ("levelsHighlightRed", .loc("Levels Highlight")),
        ("levelsHighlightGreen", .loc("Levels Highlight")),
        ("levelsHighlightBlue", .loc("Levels Highlight")),
        ("levelsTargetHighlightRGB", .loc("Levels Target Highlight")),
        ("levelsTargetHighlightRed", .loc("Levels Target Highlight")),
        ("levelsTargetHighlightGreen", .loc("Levels Target Highlight")),
        ("levelsTargetHighlightBlue", .loc("Levels Target Highlight")),
        ("levelsShadowRGB", .loc("Levels Shadow")),
        ("levelsShadowRed", .loc("Levels Shadow")),
        ("levelsShadowGreen", .loc("Levels Shadow")),
        ("levelsShadowBlue", .loc("Levels Shadow")),
        ("levelsTargetShadowRGB", .loc("Levels Target Shadow")),
        ("levelsTargetShadowRed", .loc("Levels Target Shadow")),
        ("levelsTargetShadowGreen", .loc("Levels Target Shadow")),
        ("levelsTargetShadowBlue", .loc("Levels Target Shadow")),
        ("levelsMidtoneRGB", .loc("Levels Midtone")),
        ("levelsMidtoneRed", .loc("Levels Midtone")),
        ("levelsMidtoneGreen", .loc("Levels Midtone")),
        ("levelsMidtoneBlue", .loc("Levels Midtone")),
        ("geometryKeystoneTiltX", .loc("Horizontal Keystone Correction")),
        ("geometryKeystoneTiltY", .loc("Vertical Keystone Correction")),
        ("geometryKeystoneAmount", .loc("Keystone Amount")),
        ("geometryKeystoneSkew", .loc("Keystone Skew")),
        ("geometryKeystoneAspect", .loc("Keystone Aspect")),
        ("geometryKeystoneFocalLength", .loc("Keystone Focal Length")),
        ("keystoneRawPoints", .loc("Keystone Points")),
        ("noiseDetailsAmount", .loc("Details Noise Reduction")),
        ("surfaceSmoothnessAmount", .loc("Surface Smoothness")),
        ("noiseReductionAmount", .loc("Luminance Noise Reduction")),
        ("rotation", .loc("Rotation")),
        ("flip", .loc("Flip")),
        ("saturation", .loc("Saturation")),
        ("usmAmount", .loc("Sharpening Amount")),
        ("usmRadius", .loc("Sharpening Radius")),
        ("usmThreshold", .loc("Sharpening Threshold")),
        ("usmHaloControl", .loc("Sharpening Halo Suppression")),
        ("dehazeAmount", .coLoc("DEHAZE_AMOUNT_UNDO_ACTION")),
        ("dehazeColor", .coLoc("DEHAZE_COLOR_UNDO_ACTION")),
        ("whitebalance", .loc("White Balance")),
        ("colorBalance", .loc("Color Balance")),
        ("colorBalanceShadow", .loc("Color Balance Shadow")),
        ("colorBalanceMidtone", .loc("Color Balance Midtone")),
        ("colorBalanceHighlight", .loc("Color Balance Highlight")),
        ("shadowRecovery", .loc("Shadow Recovery")),
        ("highlightRecovery", .loc("Highlight Recovery")),
        ("whiteRecovery", .loc("White Recovery")),
        ("blackRecovery", .loc("Black Recovery")),
        ("clarity", .loc("Clarity")),
        ("clarityStructure", .loc("Clarity Structure")),
        ("clarityMethod", .loc("Clarity Method")),
        ("moire", .loc("Moire")),
        ("bwYellow", .loc("B&&W Yellow")),
        ("bwCyan", .loc("B&&W Cyan")),
        ("bwMagenta", .loc("B&&W Magenta")),
        ("bwRed", .loc("B&&W Red")),
        ("bwGreen", .loc("B&&W Green")),
        ("bwBlue", .loc("B&&W Blue")),
        ("bwEnabled", .loc("B&&W Enabled")),
        ("bwLightToneHue", .loc("B&&W Light Split-tone Hue")),
        ("bwDarkToneHue", .loc("B&&W Dark Split-tone Hue")),
        ("bwLightToneSaturation", .loc("B&&W Light Split-tone Saturation")),
        ("bwDarkToneSaturation", .loc("B&&W Dark Split-tone Saturation")),
        ("lensIDGuid", .loc("Lens Selection")),
        ("lensRevisionIDGuid", .raw("Lens Revision")),
        ("lensFocalLength", .loc("Focal Length")),
        ("lensAperture", .loc("Aperture")),
        ("lensTilt", .loc("Tilt")),
        ("lensTiltDirection", .loc("Tilt Direction")),
        ("lensShift", .loc("Shift")),
        ("lensShiftDirection", .loc("Shift Direction")),
        ("lensShiftXY", .loc("Shift XY")),
        ("lensColorCastEnabled", .loc("Color Cast")),
        ("lensLccLightFalloff", .loc("Uniform Light")),
        ("lensLccLightFalloffAmount", .loc("Uniform Light Amount")),
        ("lensPurpleFringingAmount", .loc("Fringing")),
        ("lensDustRemovalEnabled", .loc("Dust Removal")),
        ("lensCustomChromAbr", .loc("Custom Chromatic Aberration")),
        ("lensCustomChromAbrName", .loc("Custom Chromatic Aberration Name")),
        ("lensDefaultChromAbr", .loc("Default Chromatic Aberration")),
        ("lensChromAbrOrigin", .loc("Chromatic Aberration Origin")),
        ("lensChromAbrEnabled", .loc("Chromatic Aberration Enabled")),
        ("lensDistortion", .loc("Distortion")),
        ("lensRadialBlur", .loc("Sharpness Falloff")),
        ("lensLightFalloff", .loc("Light Falloff")),
        ("lensVignetting", .loc("Vignetting")),
        ("lensOpticCenter", .loc("Optic Center")),
        ("lensOpticCenterEnabled", .loc("Optic Center Enabled")),
        ("lensChromaFringing", .loc("Chroma Fringing")),
        ("lensLCC", .loc("LCC")),
        ("lccProfile", .loc("LCC")),
        ("processingEngine", .loc("Processing Method")),
        ("retouchingBlemishRemovalAmount", .coLoc("RETOUCHING_BLEMISH_REMOVAL_CATEGORY")),
        ("retouchingDarkCirclesReductionAmount", .coLoc("RETOUCHING_DARK_CIRCLES_CATEGORY")),
        ("retouchingSkinEveningAmount", .coLoc("RETOUCHING_EVEN_SKIN_CATEGORY")),
        ("retouchingSkinEveningTexture", .coLoc("RETOUCHING_EVEN_SKIN_TEXTURE")),
        ("retouchingFaceSculptingContouring", .coLoc("RETOUCHING_FACE_SCULPTING_CONTOURING")),
        ("retouchingTeethWhiteningBrightness", .coLoc("RETOUCHING_TEETH_WHITENING_BRIGHTNESS")),
        ("retouchingTeethWhiteningDesaturation", .coLoc("RETOUCHING_TEETH_WHITENING_DESATURATION")),
        ("retouchingEyeBrightLeftIrisAmount", .coLoc("RETOUCHING_EYE_BRIGHTENING_LEFT_IRIS")),
        ("retouchingEyeBrightLeftScleraAmount", .coLoc("RETOUCHING_EYE_BRIGHTENING_LEFT_SCLERA")),
        ("retouchingEyeBrightRightIrisAmount", .coLoc("RETOUCHING_EYE_BRIGHTENING_RIGHT_IRIS")),
        ("retouchingEyeBrightRightScleraAmount", .coLoc("RETOUCHING_EYE_BRIGHTENING_RIGHT_SCLERA")),
        ("retouchingEyeBrightBothIrisAmount", .coLoc("RETOUCHING_EYE_BRIGHTENING_BOTH_IRIS")),
        ("retouchingEyeBrightBothScleraAmount", .coLoc("RETOUCHING_EYE_BRIGHTENING_BOTH_SCLERA")),
        ("retouchingOpacity", .coLoc("RETOUCH_FACES_IMPACT_SLIDER_TITLE")),
        ("retouchingIncludeNeckInBlemishRemoval", .coLoc("RETOUCHING_INCLUDE_NECK")),
        ("retouchingIncludeNeckInSkinEvening", .loc("RETOUCHING_INCLUDE_NECK")),
        ("basic_rating", .loc("Rating")),
        ("color_tag_index", .loc("Color Tag")),
        ("exp_shutterspeed", .loc("Shutter Speed")),
        ("exp_aperture", .loc("Aperture")),
        ("iso", .loc("ISO")),
        ("exp_exposurecompensation", .loc("Exposure Compensation")),
        ("exp_flashmode", .loc("Flash Mode")),
        ("exp_flashcompensation", .loc("Flash Compensation")),
        ("exp_exposureprog", .loc("Exposure Program")),
        ("exp_exposuremode", .loc("Exposure Mode")),
        ("exp_meteringmode", .loc("Metering Mode")),
        ("exp_drivemode", .loc("Drive Mode")),
        ("exp_focallength", .loc("Focal Length")),
        ("exp_whitebalance", .loc("White Balance")),
        ("exp_colorspace", .loc("Color Space")),
        ("exp_dimensions", .loc("Dimensions")),
        ("exp_format", .loc("Format")),
        ("exp_date", .loc("Date Created")),
        ("camera_make", .loc("Camera Make")),
        ("camera_model", .loc("Camera Model")),
        ("camera_serial", .loc("Camera Serial")),
        ("camera_firmware", .loc("Camera Firmware")),
        ("camera_software", .loc("Camera Software")),
        ("camera_owner", .loc("Camera Owner")),
        ("camera_lens", .loc("Camera Lens")),
        ("contact_creator", .loc("Creator")),
        ("contact_creatorstitle", .loc("Creator's Job Title")),
        ("contact_address", .loc("Contact Address")),
        ("contact_city", .loc("Contact City")),
        ("contact_state_province", .loc("Contact State/Province")),
        ("contact_postalcode", .loc("Contact Postal Code")),
        ("contact_country", .loc("Contact Country")),
        ("contact_phones", .loc("Contact Phones")),
        ("contact_emails", .loc("Contact Emails")),
        ("contact_websites", .loc("Contact Websites")),
        ("content_headline", .loc("Content Headline")),
        ("content_description", .loc("Content Description")),
        ("content_keywords", .loc("Keywords")),
        ("content_supplementalcategories", .loc("Supplemental Categories")),
        ("content_category", .loc("Content Category")),
        ("getty_personality", .loc("Personality")),
        ("getty_originalfilename", .loc("Original Filename")),
        ("getty_parentmeid", .loc("Parent MEID")),
        ("content_subjectcode", .loc("Content Subject Code")),
        ("content_descriptionwriter", .loc("Content Description Writer")),
        ("image_datecreated", .loc("Date Created")),
        ("image_intellectualgenre", .loc("Intellectual Genre")),
        ("image_scene", .loc("IPTC Scene")),
        ("image_location", .loc("Image Location")),
        ("image_city", .loc("Image City")),
        ("image_state", .loc("Image State")),
        ("image_isocountrycode", .loc("ISO Country Code")),
        ("image_country", .loc("Image Country")),
        ("status_title", .loc("Title")),
        ("status_jobidentifier", .loc("Job Identifier")),
        ("status_instructions", .loc("Instructions")),
        ("status_provider", .loc("Provider")),
        ("status_source", .loc("Source")),
        ("status_copyrightnotice", .loc("Copyright Notice")),
        ("status_usageterms", .loc("Usage Terms")),
        ("file_size", .loc("File Size")),
        ("processHistory", .loc("processHistory")),
        ("multishot_sequenceid", .loc("Sequence ID")),
        ("multishot_type", .loc("Sequence Type")),
        ("multishot_count", .loc("Sequence Count")),
        ("multishot_total", .loc("Sequence Total")),
        ("multishot_info", .loc("Sequence Info")),
    ]

    private static let triggerChangesSources: [(String, [String])] = [
        ("image_country", ["imagePlace"]),
        ("image_state", ["imagePlace"]),
        ("image_city", ["imagePlace"]),
        ("image_location", ["imagePlace"]),
        ("displayName", ["nameAndExtension"]),
        ("color_tag_index", ["colorTagImage"]),
        ("whitebalance", ["temperature", "tint"]),
        ("flip", ["flippedRelativeRotationDegrees"]),
        ("rotation", ["orientation", "flippedRelativeRotationDegrees", "rotationDegrees", "baseRotationDegrees", "absoluteCrop", "absoluteCropWidth", "absoluteCropHeight", "outputCropWidth", "outputCropHeight"]),
        ("crop", ["absoluteCrop", "absoluteCropWidth", "absoluteCropHeight", "outputCropWidth", "outputCropHeight"]),
        ("midtone", ["midtoneX", "midtoneR", "midtoneG", "midtoneB"]),
        ("content_keywords", ["appliedKeywords"]),
        ("moire", ["moireAmount", "moireRadius"]),
        ("lensCurves", ["validPurpleFringing", "validChromAberCurve", "validDistortion", "validSharpnessFalloff", "validLightFalloff", "validDustRemoval"]),
        ("lensIDGuid", ["lensProfile", "lensCurves"]),
        ("lensRevisionIDGuid", ["lensCurves"]),
        ("lensFocalLength", ["lensCurves"]),
        ("lensAperture", ["lensCurves"]),
        ("lensTilt", ["lensCurves"]),
        ("lensTiltDirection", ["lensCurves"]),
        ("lensShift", ["lensCurves"]),
        ("lensShiftDirection", ["lensCurves"]),
        ("lensShiftXY", ["lensCurves"]),
        ("lensDistortion", ["distortionAmount", "distortionEnabled"]),
        ("lensRadialBlur", ["sharpnessFalloffAmount", "sharpnessFalloffEnabled"]),
        ("lensLightFalloff", ["lightFalloffAmount", "lightFalloffEnabled"]),
        ("lensVignetting", ["vignettingAmount", "vignettingEnabled", "vignettingEnabledAmount", "vignettingMethod"]),
        ("geometryCanvasClipping", ["clipDistortedEdges", "absoluteCrop", "absoluteCropWidth", "absoluteCropHeight", "outputCropWidth", "outputCropHeight"]),
        ("cropOutsideImage", ["absoluteCrop", "absoluteCropWidth", "absoluteCropHeight", "outputCropWidth", "outputCropHeight"]),
        ("annotations", ["isAnnotated"]),
    ]

    private static func localizedUndoName(
        _ source: UndoNameSource
    ) -> String {
        switch source {
        case .loc(let key):
            return Bundle.main.localizedString(
                forKey: key, value: "", table: nil)
        case .coLoc(let formatKey):
            return Bundle.main.localizedString(
                forKey: formatKey, value: "", table: nil)
        case .raw(let string):
            return string
        }
    }

    /// Measured _undoActionNameDict (the global 0x68e1c8): the
    /// 202-entry adjustment/metadata undo-name table the
    /// FilterKey _displayValueForModelKey: fallback rides on.
    private static let builtUndoActionNameDict: [String: String] = {
        var dict = Dictionary<String, String>(
            minimumCapacity: undoNameSources.count)
        for (key, source) in undoNameSources {
            dict[key] = localizedUndoName(source)
        }
        return dict
    }()

    /// Measured +[MOVariant undoActionNameDict] (0x183680): the
    /// one-liner over the global 0x68e1c8 - now the REAL
    /// 202-entry table the +initialize cluster builds.
    public static func undoActionNameDict() -> [String: String] {
        builtUndoActionNameDict
    }

    /// Measured _triggerChangesDict (the global 0x68e1d8): the
    /// 30-entry metadata-key table - every key maps to the
    /// variant keys whose change it triggers (the 9-entry
    /// arrayWithObjects: at 0x18282c feeds "rotation", the
    /// 2-entry one at 0x1828c0 feeds "moire", the other values
    /// are the binary's NSConstantArrays in the __objc_arrayobj
    /// pool).
    public static func triggerChangesDict() -> [String: [String]] {
        var dict = Dictionary<String, [String]>(
            minimumCapacity: triggerChangesSources.count)
        for (key, keys) in triggerChangesSources {
            dict[key] = keys
        }
        return dict
    }

    /// Measured _noProcessingKeys (the global 0x68e1d0, the
    /// setWithObjects: at 0x182674): the five keys whose changes
    /// never dirty the processing.
    public static func noProcessingKeys() -> Set<String> {
        ["absoluteCrop", "adjustmentLayer", "processCounter",
         "keystoneRawPoints", "cropOutsideImage"]
    }

    /// Measured _imageServerKeys (the global 0x68e1f8, the
    /// setWithObjects: at 0x182d34): the five keys the image
    /// server rides on.
    public static func imageServerKeys() -> Set<String> {
        ["crop", "rotation", "absoluteRotation", "rotationDegrees",
         "processCounter"]
    }

    /// Measured _imageServerMetadataKeys (the global 0x68e200,
    /// the setWithObjects: at 0x182d80): the four metadata keys.
    public static func imageServerMetadataKeys() -> Set<String> {
        ["basic_rating", "color_tag_index", "isEditable",
         "displayName"]
    }

    /// The recorded [MOVariant(State) metadataKeys] demand (the
    /// send 0x456b00 at 0x182df8, the State-category cluster at
    /// 0xf3a0c is unported): the globalKeys union rides on it -
    /// the stand answers nothing until the cluster lands.
    public static var metadataKeysDemands = 0

    /// Measured _globalKeys (the global 0x68e1b8): the eleven
    /// geometry keys' [NSMutableSet alloc initWithObjects:] at
    /// 0x182dd4, then the unionSet: with the State-category
    /// metadataKeys (the unported demand).
    private static let builtGlobalKeys: Set<String> = {
        metadataKeysDemands += 1
        var keys: Set<String> = [
            "geometryCanvasClipping", "geometryKeystoneTiltX",
            "geometryKeystoneTiltY", "geometryKeystoneAmount",
            "geometryKeystoneSkew", "geometryKeystoneAspect",
            "geometryKeystoneFocalLength", "cropOutsideImage",
            "rotation", "crop", "flip",
        ]
        return keys
    }()

    /// Measured +[MOVariant globalKeys] (0x183698): the one-liner
    /// over the global 0x68e1b8.
    public static func globalKeys() -> Set<String> {
        builtGlobalKeys
    }

    /// The recorded [POLocalAdjLayer layerKeyForLegacyKeyDictionary]
    /// demand (the send 0x454500 at 0x182e2c, the classref
    /// 0x669860; the POLocalAdjLayer cluster at 0x673e30 is
    /// unported): the localAdjustmentKeys base rides on its
    /// allKeys.
    public static var layerKeyForLegacyKeyDictionaryDemands = 0

    /// Measured _localAdjustmentKeys (the global 0x68e1c0): the
    /// [NSSet setWithArray:] at 0x182edc over the
    /// [NSArray arrayWithArray:[[POLocalAdjLayer
    /// layerKeyForLegacyKeyDictionary] allKeys]] with the
    /// three-entry addObjectsFromArray: at 0x182ec4 (the
    /// arrayWithObjects:count:3 at 0x182eac: whitebalance,
    /// temperature, tint).
    private static let builtLocalAdjustmentKeys: Set<String> = {
        layerKeyForLegacyKeyDictionaryDemands += 1
        var keys: Set<String> = ["whitebalance", "temperature", "tint"]
        return keys
    }()

    /// Measured +[MOVariant localAdjustmentKeys] (0x1836a4): the
    /// one-liner over the global 0x68e1c0.
    public static func localAdjustmentKeys() -> Set<String> {
        builtLocalAdjustmentKeys
    }

    /// The recorded [MOImage imageKeyToModelCoreKeys] demand (the
    /// send 0x44df60 at 0x182a80, the classref 0x669800; the
    /// MOImage cluster at 0x671db0 is unported): the imageKeys
    /// base rides on its allKeys.
    public static var imageKeyToModelCoreKeysDemands = 0

    /// Measured _imageKeys (the global 0x68e1e0): the
    /// [NSMutableSet setWithArray:] over the
    /// [MOImage imageKeyToModelCoreKeys] allKeys, then the
    /// addObjectsFromArray: with the binary's 20-entry constant
    /// array (the __objc_arrayobj entry 0x602348, the data pool
    /// slice 0x601228).
    private static let builtImageKeys: Set<String> = {
        imageKeyToModelCoreKeysDemands += 1
        var keys: Set<String> = [
            "displayName", "imageFileName", "driveMode",
            "exposureMode", "exposureProgram", "flashMode",
            "gps_altitude", "gps_latitude", "gps_longitude",
            "importDuplicateCheckState", "isInsideCatalog",
            "isOffline", "isTrashed", "metadataUpdated",
            "meteringMode", "status_url", "vendor_whitebalance",
            "whiteBalance", "isCloud", "isCloudOnly",
        ]
        return keys
    }()

    /// Measured +[MOVariant imageKeys] (0x18368c): the one-liner
    /// over the global 0x68e1e0.
    public static func imageKeys() -> Set<String> {
        builtImageKeys
    }

    /// Measured _highresKeys (the global 0x68e1e8): the
    /// setWithArray: at 0x182c60 over the 37-entry
    /// arrayWithObjects:count: at 0x182c48 - the sharpening,
    /// noise, moire, lens and retouching keys.
    public static func highresKeys() -> Set<String> {
        [
            "usmMethod", "usmAmount", "usmRadius", "usmThreshold",
            "usmHaloControl", "noiseDetailsAmount",
            "surfaceSmoothnessAmount", "noiseReductionAmount",
            "cnrAmount", "cleanLongExposureAmount", "moire",
            "lensPurpleFringingAmount", "lensDustRemovalEnabled",
            "lensRadialBlur", "lensChromAbrOrigin",
            "lensCustomChromAbr", "lensCustomChromAbrName",
            "lensDefaultChromAbr", "lensChromAbrEnabled", "spots",
            "correspondingPoints", "processingEngine",
            "filmGrainAmount", "filmGrainDensity",
            "filmGrainGranularity", "filmGrainType", "clarity",
            "clarityStructure", "clarityMethod", "maskUUID",
            "enabled", "retouchingEyeBrightLeftIrisAmount",
            "retouchingEyeBrightLeftScleraAmount",
            "retouchingEyeBrightRightIrisAmount",
            "retouchingEyeBrightRightScleraAmount",
            "retouchingEyeBrightBothIrisAmount",
            "retouchingEyeBrightBothScleraAmount",
        ]
    }

    /// Measured _synchronousKeys (the global 0x68e1f0): the
    /// fourteen-key setWithObjects: at 0x182ce0 - the geometry
    /// and lens keys whose changes propagate synchronously.
    public static func synchronousKeys() -> Set<String> {
        [
            "rotation", "flip", "lensDistortion", "lensIDGuid",
            "lensRevisionIDGuid", "geometryKeystoneTiltX",
            "geometryKeystoneTiltY", "geometryKeystoneAmount",
            "geometryKeystoneSkew", "geometryKeystoneAspect",
            "geometryKeystoneFocalLength", "geometryCanvasClipping",
            "lensShiftXY", "crop",
        ]
    }

    /// Measured +[MOVariant(Defaults) modelKeysForImgCoreKeys]
    /// (0x8ddfc): the once-static (the sentinel 0x68dca8, the
    /// cache 0x68dcb0) - the block 0x8de2c answers
    /// [[NSDictionary alloc] initWithDictionary:] over the
    /// NSConstantDictionary 0x604b88 - the 77-entry ImgCore
    /// key table (ImgCore key -> model key; the tail's two
    /// entries are the measured inversions over the caption
    /// and copyright slots).
    public static func modelKeysForImgCoreKeys() -> [String: String] {
        imgCoreKeys
    }

    /// Measured +[MOVariant(Defaults)
    /// modelKeysForLegacyImgCoreKeys] (0x8de64): the
    /// once-static (the sentinel 0x68dcb8, the cache
    /// 0x68dcc0) over the NSConstantDictionary 0x604bb0 - the
    /// 14-entry legacy ImgCore key table.
    public static func modelKeysForLegacyImgCoreKeys() -> [String: String] {
        legacyImgCoreKeys
    }

    /// The measured constant dictionary 0x604b88 (count 77,
    /// the key array 0x600050, the value array 0x6002b8).
    static let imgCoreKeys: [String: String] = [
        "IB_F_EXP_SHUTTERSPEED": "exp_shutterspeed",
        "IB_F_PIXELHEIGHT": "pixelHeight",
        "IB_F_PIXELWIDTH": "pixelWidth",
        "IB_I_BASIC_RATING": "basic_rating",
        "IB_I_EXP_DRIVEMODE": "exp_drivemode",
        "IB_I_EXP_EXPOSUREMODE": "exp_exposuremode",
        "IB_I_EXP_EXPOSUREPROG": "exp_exposureprog",
        "IB_I_EXP_FLASHMODE": "exp_flashmode",
        "IB_I_EXP_METERINGMODE": "exp_meteringmode",
        "IB_I_EXP_WHITEBALANCE": "exp_whitebalance",
        "IB_I_HEIGHT": "height",
        "IB_I_ISO": "iso",
        "IB_I_MULTISHOT_COUNT": "multishot_count",
        "IB_I_MULTISHOT_TOTAL": "multishot_total",
        "IB_I_MULTISHOT_TYPE": "multishot_type",
        "IB_I_WIDTH": "width",
        "IB_S_BASIC_URGENCY": "color_tag_index",
        "IB_S_CAMERA_FIRMWARE": "camera_firmware",
        "IB_S_CAMERA_LENS": "camera_lens",
        "IB_S_CAMERA_MAKE": "camera_make",
        "IB_S_CAMERA_MODEL": "camera_model",
        "IB_S_CAMERA_OWNER": "camera_owner",
        "IB_S_CAMERA_SERIAL": "camera_serial",
        "IB_S_CAMERA_SOFTWARE": "camera_software",
        "IB_S_CONTACT_ADDRESS": "contact_address",
        "IB_S_CONTACT_CITY": "contact_city",
        "IB_S_CONTACT_COUNTRY": "contact_country",
        "IB_S_CONTACT_CREATOR": "contact_creator",
        "IB_S_CONTACT_CREATORSTITLE": "contact_creatorstitle",
        "IB_S_CONTACT_EMAILS": "contact_emails",
        "IB_S_CONTACT_PHONES": "contact_phones",
        "IB_S_CONTACT_POSTALCODE": "contact_postalcode",
        "IB_S_CONTACT_STATE_PROVINCE": "contact_state_province",
        "IB_S_CONTACT_WEBSITES": "contact_websites",
        "IB_S_CONTENT_CATEGORY": "content_category",
        "IB_S_CONTENT_DESCRIPTION": "content_description",
        "IB_S_CONTENT_DESCRIPTIONWRITER": "content_descriptionwriter",
        "IB_S_CONTENT_HEADLINE": "content_headline",
        "IB_S_CONTENT_KEYWORDS": "content_keywords",
        "IB_S_CONTENT_SUBJECTCODE": "content_subjectcode",
        "IB_S_CONTENT_SUPPLEMENTALCATEGORIES": "content_supplementalcategories",
        "IB_S_DISPLAYNAME": "cameraDisplayName",
        "IB_S_EXP_COLORSPACE": "exp_colorspace",
        "IB_S_EXP_DATE": "exp_date",
        "IB_S_EXP_DIMENSIONS": "exp_dimensions",
        "IB_S_EXP_EXPOSURECOMPENSATION": "exp_exposurecompensation",
        "IB_S_EXP_FLASHCOMPENSATION": "exp_flashcompensation",
        "IB_S_EXP_FORMAT": "exp_format",
        "IB_S_FILE_SIZE": "file_size",
        "IB_S_GETTY_ORIGINALFILENAME": "getty_originalfilename",
        "IB_S_GETTY_PARENTMEID": "getty_parentmeid",
        "IB_S_GETTY_PERSONALITY": "getty_personality",
        "IB_S_GPS_ALTITUDE": "gps_altitude",
        "IB_S_GPS_LATITUDE": "gps_latitude",
        "IB_S_GPS_LONGITUDE": "gps_longitude",
        "IB_S_IMAGE_CITY": "image_city",
        "IB_S_IMAGE_COUNTRY": "image_country",
        "IB_S_IMAGE_DATECREATED": "image_datecreated",
        "IB_S_IMAGE_INTELLECTUALGENRE": "image_intellectualgenre",
        "IB_S_IMAGE_ISOCOUNTRYCODE": "image_isocountrycode",
        "IB_S_IMAGE_LOCATION": "image_location",
        "IB_S_IMAGE_SCENE": "image_scene",
        "IB_S_IMAGE_STATE": "image_state",
        "IB_S_MULTISHOT_SEQUENCEID": "multishot_sequenceid",
        "IB_S_MULTISHOT_SEQUENCEINFO": "multishot_info",
        "IB_S_PRODUCTID": "productID",
        "IB_S_STATUS_COPYRIGHTNOTICE": "status_copyrightnotice",
        "IB_S_STATUS_INSTRUCTIONS": "status_instructions",
        "IB_S_STATUS_JOBIDENTIFIER": "status_jobidentifier",
        "IB_S_STATUS_PROVIDER": "status_provider",
        "IB_S_STATUS_SOURCE": "status_source",
        "IB_S_STATUS_TITLE": "status_title",
        "IB_S_STATUS_URL": "status_url",
        "IB_S_STATUS_USAGETERMS": "status_usageterms",
        "IB_S_VENDOR_WHITEBALANCE": "vendor_whitebalance",
        "exp_aperture": "IB_S_BASIC_CAPTION",
        "exp_focallength": "IB_S_BASIC_COPYRIGHT",
    ]

    /// The measured constant dictionary 0x604bb0 (count 14,
    /// the key array 0x600520, the value array 0x600590) - the
    /// tail carries the measured description->total and
    /// copyrightnotice->numProcessed inversions.
    static let legacyImgCoreKeys: [String: String] = [
        "IB_S_BASIC_FILENAME": "basic_filename",
        "IB_S_BASIC_RATING": "basic_rating",
        "IB_S_EXP_APERTURE": "exp_aperture",
        "IB_S_EXP_DRIVEMODE": "exp_drivemode",
        "IB_S_EXP_EXPOSUREMODE": "exp_exposuremode",
        "IB_S_EXP_EXPOSUREPROG": "exp_exposureprog",
        "IB_S_EXP_FLASHMODE": "exp_flashmode",
        "IB_S_EXP_FOCALLENGTH": "exp_focallength",
        "IB_S_EXP_ISO": "iso",
        "IB_S_EXP_METERINGMODE": "exp_meteringmode",
        "IB_S_EXP_SHUTTERSPEED": "exp_shutterspeed",
        "IB_S_EXP_WHITEBALANCE": "exp_whitebalance",
        "content_description": "total",
        "status_copyrightnotice": "numProcessed",
    ]
}
