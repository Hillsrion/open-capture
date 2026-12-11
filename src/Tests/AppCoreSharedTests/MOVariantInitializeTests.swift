import CryptoKit
import XCTest
@testable import AppCoreShared

/// The measured +[MOVariant initialize] laws (milestone 89 - the
/// 0x4c74-byte cluster at 0x17e2a0): the ten class-global tables
/// the one-time build constructs - the 202-entry
/// undoActionNameDict, the 30-entry triggerChangesDict, the
/// processing and server key sets, and the five accessor
/// one-liners and their native key registries.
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
        XCTAssertEqual(MOVariant.globalKeys().count, 49)
        XCTAssertEqual(MOVariant.localAdjustmentKeys().count, 59)
        XCTAssertEqual(MOVariant.imageKeys().count, 55)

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

    func testNativeMetadataRegistriesMatchTheBinary() {
        // Fingerprints of the sorted keys and key=value pairs returned by
        // the original class methods in an isolated AppCoreShared probe.
        XCTAssertEqual(fingerprint(MOVariant.metadataKeys),
                       "6bd742c0c9b94aa2f82dafea12c7b49393c46f8388a49fb54955d1afb1a79d15")
        XCTAssertEqual(fingerprint(MOVariant.globalKeys()),
                       "c92c341aea5e5621e73bbc3706c67be819a11fa9ab5f07fa9f855b1c2e8e9eaa")
        XCTAssertEqual(fingerprint(MOVariant.imageKeys()),
                       "003631e634bbbc5ba85221b5f6c2110763d973872f6034cb820757426cf100f1")
        XCTAssertEqual(fingerprint(MOVariant.localAdjustmentKeys()),
                       "de38bf7c6aee3d4d2f865e4f5e53c1632b3ac2e95a5c451d150d1bd02454ce1a")
        XCTAssertEqual(fingerprint(ImageBase.modelCoreKeysByLegacyKey.map { "\($0.key)=\($0.value)" }),
                       "08e8412a62029387c35abab6cc746a63e2ca3701e72fb62db90b0d37b12be2b2")
        XCTAssertEqual(fingerprint(LayerBase.modelCoreKeysByLegacyKey.map { "\($0.key)=\($0.value)" }),
                       "799b6cfe4ce0df5e3b87ab28ece21e5cac19b4cee7c60b1b83537653da4adfaa")
    }

    private func fingerprint(_ keys: some Sequence<String>) -> String {
        SHA256.hash(data: Data(keys.sorted().joined(separator: "\n").utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
}
