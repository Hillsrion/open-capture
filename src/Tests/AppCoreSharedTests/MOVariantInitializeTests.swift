import XCTest
@testable import AppCoreShared

/// The measured +[MOVariant initialize] laws (milestone 89 - the
/// 0x4c74-byte cluster at 0x17e2a0): the ten class-global tables
/// the one-time build constructs - the 202-entry
/// undoActionNameDict, the 30-entry triggerChangesDict, the
/// processing and server key sets, and the five accessor
/// one-liners with their three recorded unported demands.
final class MOVariantInitializeTests: XCTestCase {

    // MARK: - the undoActionNameDict (0x68e1c8, 0x181a0c)

    func testTheUndoActionNameDict() {
        let dict = MOVariant.undoActionNameDict()
        XCTAssertEqual(dict.count, 202, "the measured pair count")

        // The main-bundle localization entries - the missing
        // table answers the localization key itself (the m86
        // convention).
        XCTAssertEqual(dict["filmGrainType"], "Film Grain Type")
        XCTAssertEqual(dict["geometryCanvasClipping"], "Hide Distorted Areas")
        XCTAssertEqual(dict["bwYellow"], "B&&W Yellow")
        XCTAssertEqual(dict["basic_rating"], "Rating")
        XCTAssertEqual(dict["processHistory"], "processHistory")
        XCTAssertEqual(dict["contact_creatorstitle"], "Creator's Job Title")

        // The COLocalization helper subset (the seventeen
        // table-key entries - the dehaze pair and the retouching
        // family).
        XCTAssertEqual(dict["dehazeAmount"], "DEHAZE_AMOUNT_UNDO_ACTION")
        XCTAssertEqual(dict["dehazeColor"], "DEHAZE_COLOR_UNDO_ACTION")
        XCTAssertEqual(
            dict["retouchingOpacity"], "RETOUCH_FACES_IMPACT_SLIDER_TITLE")
        XCTAssertEqual(
            dict["retouchingEyeBrightBothIrisAmount"],
            "RETOUCHING_EYE_BRIGHTENING_BOTH_IRIS")

        // The one RAW entry (the CFString 0x5ecb40).
        XCTAssertEqual(dict["lensRevisionIDGuid"], "Lens Revision")
    }

    // MARK: - the triggerChangesDict (0x68e1d8, 0x182a48)

    func testTheTriggerChangesDict() {
        let dict = MOVariant.triggerChangesDict()
        XCTAssertEqual(dict.count, 30, "the measured pair count")

        XCTAssertEqual(dict["image_country"], ["imagePlace"])
        XCTAssertEqual(dict["image_state"], ["imagePlace"])
        XCTAssertEqual(dict["displayName"], ["nameAndExtension"])
        XCTAssertEqual(dict["color_tag_index"], ["colorTagImage"])
        XCTAssertEqual(dict["whitebalance"], ["temperature", "tint"])
        XCTAssertEqual(dict["flip"], ["flippedRelativeRotationDegrees"])

        // The rotation entry rides the 9-entry inline array
        // (0x18282c).
        XCTAssertEqual(
            dict["rotation"],
            ["orientation", "flippedRelativeRotationDegrees",
             "rotationDegrees", "baseRotationDegrees", "absoluteCrop",
             "absoluteCropWidth", "absoluteCropHeight",
             "outputCropWidth", "outputCropHeight"])

        // The moire entry rides the 2-entry inline array
        // (0x1828c0).
        XCTAssertEqual(dict["moire"], ["moireAmount", "moireRadius"])
        XCTAssertEqual(dict["midtone"], ["midtoneX", "midtoneR",
                                         "midtoneG", "midtoneB"])
        XCTAssertEqual(dict["content_keywords"], ["appliedKeywords"])
        XCTAssertEqual(dict["lensIDGuid"], ["lensProfile", "lensCurves"])
        XCTAssertEqual(dict["lensTilt"], ["lensCurves"])
        XCTAssertEqual(dict["lensDistortion"],
                       ["distortionAmount", "distortionEnabled"])
        XCTAssertEqual(
            dict["lensVignetting"],
            ["vignettingAmount", "vignettingEnabled",
             "vignettingEnabledAmount", "vignettingMethod"])
        XCTAssertEqual(
            dict["geometryCanvasClipping"],
            ["clipDistortedEdges", "absoluteCrop", "absoluteCropWidth",
             "absoluteCropHeight", "outputCropWidth", "outputCropHeight"])
        XCTAssertEqual(dict["annotations"], ["isAnnotated"])
    }

    // MARK: - the processing and server key sets

    func testTheProcessingAndServerKeySets() {
        // The noProcessingKeys (0x68e1d0, the setWithObjects: at
        // 0x182674).
        XCTAssertEqual(
            MOVariant.noProcessingKeys(),
            ["absoluteCrop", "adjustmentLayer", "processCounter",
             "keystoneRawPoints", "cropOutsideImage"])

        // The imageServerKeys (0x68e1f8, the setWithObjects: at
        // 0x182d34).
        XCTAssertEqual(
            MOVariant.imageServerKeys(),
            ["crop", "rotation", "absoluteRotation", "rotationDegrees",
             "processCounter"])

        // The imageServerMetadataKeys (0x68e200, the
        // setWithObjects: at 0x182d80).
        XCTAssertEqual(
            MOVariant.imageServerMetadataKeys(),
            ["basic_rating", "color_tag_index", "isEditable",
             "displayName"])
    }

    // MARK: - the accessor one-liners (0x18368c..0x1836c8)

    func testTheAccessorSets() {
        // +globalKeys (0x183698): the eleven-key base - the
        // State-category metadataKeys union is the recorded
        // unported demand.
        XCTAssertEqual(
            MOVariant.globalKeys(),
            ["geometryCanvasClipping", "geometryKeystoneTiltX",
             "geometryKeystoneTiltY", "geometryKeystoneAmount",
             "geometryKeystoneSkew", "geometryKeystoneAspect",
             "geometryKeystoneFocalLength", "cropOutsideImage",
             "rotation", "crop", "flip"])

        // +localAdjustmentKeys (0x1836a4): the three measured
        // extras - the POLocalAdjLayer legacy-key dictionary is
        // the recorded unported demand.
        XCTAssertEqual(
            MOVariant.localAdjustmentKeys(),
            ["whitebalance", "temperature", "tint"])

        // +imageKeys (0x18368c): the twenty-entry constant array
        // (the __objc_arrayobj 0x602348) - the MOImage
        // imageKeyToModelCoreKeys base is the recorded unported
        // demand.
        let imageKeys = MOVariant.imageKeys()
        XCTAssertEqual(imageKeys.count, 20)
        XCTAssertTrue(imageKeys.contains("displayName"))
        XCTAssertTrue(imageKeys.contains("importDuplicateCheckState"))
        XCTAssertTrue(imageKeys.contains("vendor_whitebalance"))
        XCTAssertTrue(imageKeys.contains("isCloudOnly"))

        // +highresKeys (0x1836b0): the thirty-seven-key set.
        let highres = MOVariant.highresKeys()
        XCTAssertEqual(highres.count, 37)
        XCTAssertTrue(highres.contains("usmMethod"))
        XCTAssertTrue(highres.contains("lensDustRemovalEnabled"))
        XCTAssertTrue(highres.contains("retouchingEyeBrightBothScleraAmount"))

        // +synchronousKeys (0x1836bc): the fourteen-key set.
        XCTAssertEqual(
            MOVariant.synchronousKeys(),
            ["rotation", "flip", "lensDistortion", "lensIDGuid",
             "lensRevisionIDGuid", "geometryKeystoneTiltX",
             "geometryKeystoneTiltY", "geometryKeystoneAmount",
             "geometryKeystoneSkew", "geometryKeystoneAspect",
             "geometryKeystoneFocalLength", "geometryCanvasClipping",
             "lensShiftXY", "crop"])
    }

    // MARK: - the recorded unported demands

    func testTheUnportedClassDemandsRecord() {
        // The three +initialize unions ride unported clusters:
        // the State-category metadataKeys (0xf3a0c), the
        // POLocalAdjLayer legacy-key dictionary and the MOImage
        // imageKeyToModelCoreKeys. The one-time builds record
        // each demand exactly once.
        _ = MOVariant.globalKeys()
        _ = MOVariant.localAdjustmentKeys()
        _ = MOVariant.imageKeys()
        XCTAssertEqual(MOVariant.metadataKeysDemands, 1)
        XCTAssertEqual(MOVariant.layerKeyForLegacyKeyDictionaryDemands, 1)
        XCTAssertEqual(MOVariant.imageKeyToModelCoreKeysDemands, 1)
    }
}
