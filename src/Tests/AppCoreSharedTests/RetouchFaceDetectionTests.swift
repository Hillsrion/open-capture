import CoreGraphics
import ImageCore
import XCTest
@testable import AppCoreShared

final class RetouchFaceDetectionTests: XCTestCase {
    func testCroppedPlacementReconstructsTheFullGridForAllExifPoses() {
        typealias Detector = CORetouchFaceDetectionManager
        let crop = CGRect(x: 2, y: 1, width: 2, height: 3)
        let size = CGSize(width: 8, height: 5)
        let patch = ICMaskResult(samples: [1, 2, 3, 4, 5, 6], width: 2, height: 3)
        var pixels = [Float](repeating: 0, count: 40)
        for i in patch.samples.indices { pixels[10 + (i / 2) * 8 + i % 2] = patch.samples[i] }
        let full = ICMaskResult(samples: pixels, width: 8, height: 5)
        for orientation in 1...8 {
            let frame = Detector.placement(crop, in: size, orientation: orientation)
            let raw = Detector.rawMask(patch, orientation: orientation)
            var actual = [Float](repeating: 0, count: frame.width * frame.height)
            for i in raw.samples.indices {
                let index = (frame.y + i / raw.width) * frame.width + frame.x + i % raw.width
                actual[index] = raw.samples[i]
            }
            XCTAssertEqual(actual, Detector.rawMask(full, orientation: orientation).samples)
        }
    }

    func testUprightFaceMaskReturnsToSensorAxesForAllExifPoses() {
        let mask = ICMaskResult(samples: [0, 1, 2, 3, 4, 5], width: 3, height: 2)
        let raw: [[Float]] = [
            [0, 1, 2, 3, 4, 5], [2, 1, 0, 5, 4, 3], [5, 4, 3, 2, 1, 0], [3, 4, 5, 0, 1, 2],
            [0, 3, 1, 4, 2, 5], [2, 5, 1, 4, 0, 3], [5, 2, 4, 1, 3, 0], [3, 0, 4, 1, 5, 2]
        ]
        for orientation in 1...8 {
            let result = CORetouchFaceDetectionManager.rawMask(mask, orientation: orientation)
            XCTAssertEqual(result.samples, raw[orientation - 1])
            XCTAssertEqual(result.width, orientation < 5 ? 3 : 2)
            XCTAssertEqual(result.height, orientation < 5 ? 2 : 3)
        }
    }

    func testVisionCoordinatesConvertToTopLeftMaskSpace() {
        let box = CGRect(x: 0.2, y: 0.3, width: 0.4, height: 0.5)

        let converted = CORetouchFaceDetectionManager.topLeftRect(fromVisionRect: box)
        XCTAssertEqual(converted.minX, 0.2, accuracy: 0.0001)
        XCTAssertEqual(converted.minY, 0.2, accuracy: 0.0001)
        XCTAssertEqual(converted.width, 0.4, accuracy: 0.0001)
        XCTAssertEqual(converted.height, 0.5, accuracy: 0.0001)
        let point = CORetouchFaceDetectionManager.topLeftPoint(
            CGPoint(x: 0.25, y: 0.8),
            faceBox: box
        )
        XCTAssertEqual(point.x, 0.3, accuracy: 0.0001)
        XCTAssertEqual(point.y, 0.3, accuracy: 0.0001)
    }

    func testBlemishDetectionUsesLocalPixelContrast() {
        let width = 100
        let height = 100
        var luma = [Float](repeating: 0.55, count: width * height)
        luma[45 * width + 40] = 0.08

        let candidates = CORetouchFaceDetectionManager.detectBlemishCandidates(
            luma: luma,
            width: width,
            height: height,
            faceRect: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6),
            excludedLandmarks: [],
            maximumCount: 4
        )

        XCTAssertTrue(candidates.contains {
            hypot($0.x - 0.4, $0.y - 0.45) < 0.025
        })
    }

    func testFlatFaceProducesNoSyntheticBlemishes() {
        let candidates = CORetouchFaceDetectionManager.detectBlemishCandidates(
            luma: [Float](repeating: 0.5, count: 64 * 64),
            width: 64,
            height: 64,
            faceRect: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6),
            excludedLandmarks: []
        )
        XCTAssertTrue(candidates.isEmpty)
    }

    func testEyeMaskFollowsDetectedEyeCoordinatesAndImageAspect() {
        let face = makeFace()
        let mask = CORetouchFaceDetectionManager.makeEyeMask(
            width: 200,
            height: 100,
            faces: [face]
        )

        XCTAssertEqual(mask.count, 20_000)
        XCTAssertGreaterThan(mask[40 * 200 + 60], 0.8)
        XCTAssertGreaterThan(mask[40 * 200 + 100], 0.8)
        XCTAssertEqual(mask[80 * 200 + 100], 0, accuracy: 0.001)
    }

    func testGeneratedFeatureMasksRemainSpatiallySeparated() {
        let face = makeFace()
        let darkCircles = CORetouchFaceDetectionManager.makeDarkCirclesMask(
            width: 200,
            height: 100,
            faces: [face]
        )
        let teeth = CORetouchFaceDetectionManager.makeTeethMask(
            width: 200,
            height: 100,
            faces: [face]
        )

        XCTAssertGreaterThan(darkCircles[43 * 200 + 60], 0.2)
        XCTAssertEqual(darkCircles[62 * 200 + 80], 0, accuracy: 0.001)
        XCTAssertGreaterThan(teeth[62 * 200 + 80], 0.8)
        XCTAssertEqual(teeth[40 * 200 + 60], 0, accuracy: 0.001)
    }

    func testInstallingFeatureLayersIsIdempotentAndCarriesRoles() {
        let variant = VariantBase(
            variantUUID: UUID().uuidString,
            image: nil,
            context: ObjectContext()
        )
        variant.mcVariant = MCVariant(dictionary: [:])
        let skin = ICMaskResult(samples: [Float](repeating: 1, count: 200 * 100), width: 200, height: 100)

        CORetouchFaceDetectionManager.shared.installFeatureLayers(
            for: variant,
            faces: [makeFace()],
            skinResult: skin
        )
        CORetouchFaceDetectionManager.shared.installFeatureLayers(
            for: variant,
            faces: [makeFace()],
            skinResult: skin
        )

        let featureLayers = variant.layers.filter {
            $0.mcLayer?.objectForKey(CORetouchFaceDetectionManager.featureRoleKey) != nil
        }
        XCTAssertEqual(featureLayers.count, CORetouchFaceDetectionManager.FeatureRole.allCases.count)
        XCTAssertEqual(Set(featureLayers.compactMap {
            $0.mcLayer?.objectForKey(CORetouchFaceDetectionManager.featureRoleKey) as? String
        }), Set(CORetouchFaceDetectionManager.FeatureRole.allCases.map(\.rawValue)))
        XCTAssertTrue(featureLayers.allSatisfy { $0.mask?.count == 20_000 })
    }

    func testInstallingFeatureLayersWritesPerFaceRetouchingRecords() throws {
        // Measured (POVariantSettingsFiller.fillRetouchingLayerProcessSettings,
        // AppCoreShared 0x119b4): the variant carries ONE RETOUCHING-LAYER
        // RECORD PER FACE (the "RetouchingLayers" complex value, ModelCore
        // VariantKey 4; one ZRETOUCHINGLAYER row per face on disk) - the
        // face rect plus the per-feature {maskUUID, maskCrop} records. The
        // old invented GLOBAL pairs are gone: the masks are referenced from
        // the per-face records.
        let variant = VariantBase(
            variantUUID: UUID().uuidString,
            image: nil,
            context: ObjectContext()
        )
        variant.mcVariant = MCVariant(dictionary: [:])
        let skin = ICMaskResult(samples: [Float](repeating: 1, count: 200 * 100), width: 200, height: 100)
        let face = makeFace()
        let secondFace = CORetouchFaceDetectionManager.FaceLandmarks(
            faceRect: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3),
            leftEye: CGPoint(x: 0.2, y: 0.2),
            rightEye: CGPoint(x: 0.3, y: 0.2),
            nose: CGPoint(x: 0.25, y: 0.25),
            mouth: CGPoint(x: 0.25, y: 0.3),
            blemishes: []
        )

        CORetouchFaceDetectionManager.shared.installFeatureLayers(
            for: variant,
            faces: [face, secondFace],
            skinResult: skin
        )

        let keys = CORetouchFaceDetectionManager.SettingsKeys.self
        let records = try XCTUnwrap(
            variant.mcVariant?.objectForKey(keys.retouchingLayers) as? [[String: Any]]
        )
        XCTAssertEqual(records.count, 2)
        let first = try XCTUnwrap(records.first)
        XCTAssertEqual(first[keys.face] as? CGRect, face.faceRect)
        XCTAssertEqual(records.last?[keys.face] as? CGRect, secondFace.faceRect)
        // The record's Face complex value's fifth field (the faceSizeRatio,
        // read into the per-face struct's +0x10 faceScale): the port writes
        // the face rect's normalized height (the approximation of the
        // engine's own face-size measure).
        XCTAssertEqual(first[keys.faceSizeRatio] as? CGFloat, face.faceRect.height)
        XCTAssertEqual(records.last?[keys.faceSizeRatio] as? CGFloat, secondFace.faceRect.height)
        // Every record references the same generated feature masks (the
        // port's rasters are shared across faces) with the full-frame crop.
        for record in records {
            XCTAssertEqual(record[keys.blemishRemovalMaskUUID] as? String, first[keys.blemishRemovalMaskUUID] as? String)
            XCTAssertEqual(record[keys.skinEveningMaskUUID] as? String, first[keys.skinEveningMaskUUID] as? String)
            XCTAssertEqual(record[keys.teethWhiteningMaskUUID] as? String, first[keys.teethWhiteningMaskUUID] as? String)
            XCTAssertEqual(
                record[keys.blemishRemovalMaskCrop] as? CGRect,
                CGRect(x: 0, y: 0, width: 200, height: 100)
            )
        }
        // The invented pre-re-scope GLOBAL pairs are gone from the variant.
        XCTAssertNil(variant.mcVariant?.objectForKey(keys.blemishRemovalMaskUUID))
        XCTAssertNil(variant.mcVariant?.objectForKey(keys.teethWhiteningMaskUUID))
    }

    func testInstallingFeatureLayersSnapshotsTheVariantAmountsIntoTheRecords() throws {
        // THE MEASURED DERIVED-STATE LAW: each per-face record snapshots
        // the variant's current amounts + neck flags (the RetouchingFace
        // Swift struct's fields); the slider commits refresh them.
        let keys = CORetouchFaceDetectionManager.SettingsKeys.self
        let variant = VariantBase(
            variantUUID: UUID().uuidString,
            image: nil,
            context: ObjectContext()
        )
        variant.mcVariant = MCVariant(dictionary: [
            keys.blemishRemovalAmount: 40.0,
            keys.opacity: 60.0,
            keys.skinEveningAmount: 55.0,
            keys.includeNeckInSkinEvening: true
        ])
        let skin = ICMaskResult(samples: [Float](repeating: 1, count: 200 * 100), width: 200, height: 100)

        CORetouchFaceDetectionManager.shared.installFeatureLayers(
            for: variant,
            faces: [makeFace()],
            skinResult: skin
        )

        let records = try XCTUnwrap(
            variant.mcVariant?.objectForKey(keys.retouchingLayers) as? [[String: Any]]
        )
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record[keys.FaceRecord.blemishRemovalAmount] as? Double, 40)
        XCTAssertEqual(record[keys.FaceRecord.opacity] as? Double, 60)
        XCTAssertEqual(record[keys.FaceRecord.skinEveningAmount] as? Double, 55)
        XCTAssertEqual(record[keys.FaceRecord.includeNeckInSkinEvening] as? Bool, true)
        // Mirrors the variant never set stay absent from the record.
        XCTAssertNil(record[keys.FaceRecord.teethWhiteningBrightness])
        XCTAssertNil(record[keys.FaceRecord.includeNeckInBlemishRemoval])
    }

    func testSettingsKeysMatchMeasuredNativeKeyList() {
        // Pins the measured AppCoreShared key registry (COMPOSITE_NOTES.md
        // "The RetouchFaceSkinInspectorTool and the retouch settings model").
        let keys = CORetouchFaceDetectionManager.SettingsKeys.self
        XCTAssertEqual(keys.blemishRemovalAmount, "ZRETOUCHINGBLEMISHREMOVALAMOUNT")
        XCTAssertEqual(keys.darkCirclesReductionAmount, "ZRETOUCHINGDARKCIRCLESREDUCTIONAMOUNT")
        XCTAssertEqual(keys.faceSculptingContouring, "ZRETOUCHINGFACESCULPTINGCONTOURING")
        XCTAssertEqual(keys.opacity, "ZRETOUCHINGOPACITY")
        XCTAssertEqual(keys.skinEveningAmount, "ZRETOUCHINGSKINEVENINGAMOUNT")
        XCTAssertEqual(keys.skinEveningTexture, "ZRETOUCHINGSKINEVENINGTEXTURE")
        XCTAssertEqual(keys.teethWhiteningBrightness, "ZRETOUCHINGTEETHWHITENINGBRIGHTNESS")
        XCTAssertEqual(keys.teethWhiteningDesaturation, "ZRETOUCHINGTEETHWHITENINGDESATURATION")
        XCTAssertEqual(keys.eyeBrightLeftIrisAmount, "ZRETOUCHINGEYEBRIGHTLEFTIRISAMOUNT")
        XCTAssertEqual(keys.eyeBrightLeftScleraAmount, "ZRETOUCHINGEYEBRIGHTLEFTSCLERAAMOUNT")
        XCTAssertEqual(keys.eyeBrightRightIrisAmount, "ZRETOUCHINGEYEBRIGHTRIGHTIRISAMOUNT")
        XCTAssertEqual(keys.eyeBrightRightScleraAmount, "ZRETOUCHINGEYEBRIGHTRIGHTSCLERAAMOUNT")
        XCTAssertEqual(keys.eyeBrightBothIrisAmount, "ZRETOUCHINGEYEBRIGHTBOTHIRISAMOUNT")
        XCTAssertEqual(keys.eyeBrightBothScleraAmount, "ZRETOUCHINGEYEBRIGHTBOTHSCLERAAMOUNT")
        XCTAssertEqual(keys.blemishProtectionMaskUUID, "ZRETOUCHINGBLEMISHPROTECTIONMASKUUID")
        XCTAssertEqual(keys.includeNeckInBlemishRemoval, "ZRETOUCHINGINCLUDENECKINBLEMISHREMOVAL")
        XCTAssertEqual(keys.includeNeckInSkinEvening, "ZRETOUCHINGINCLUDENECKINSKINEVENING")
        XCTAssertEqual(keys.blemishRemovalMaskUUID, "ZBLEMISHREMOVALMASKUUID")
        XCTAssertEqual(keys.blemishRemovalMaskCrop, "ZBLEMISHREMOVALMASKCROP")
        XCTAssertEqual(keys.darkCirclesReductionMaskUUID, "ZDARKCIRCLESREDUCTIONMASKUUID")
        XCTAssertEqual(keys.darkCirclesReductionMaskCrop, "ZDARKCIRCLESREDUCTIONMASKCROP")
        XCTAssertEqual(keys.skinEveningMaskUUID, "ZSKINEVENINGMASKUUID")
        XCTAssertEqual(keys.skinEveningMaskCrop, "ZSKINEVENINGMASKCROP")
        XCTAssertEqual(keys.faceSculptingMaskUUID, "ZFACESCULPTINGMASKUUID")
        XCTAssertEqual(keys.faceSculptingMaskCrop, "ZFACESCULPTINGMASKCROP")
        XCTAssertEqual(keys.faceSculptingHighlighting, "ZFACESCULPTINGHIGHLIGHTING")
        XCTAssertEqual(keys.teethWhiteningMaskUUID, "ZTEETHWHITENINGMASKUUID")
        XCTAssertEqual(keys.teethWhiteningMaskCrop, "ZTEETHWHITENINGMASKCROP")
        XCTAssertEqual(keys.eyeBrightLeftScleraMaskUUID, "ZEYEBRIGHTLEFTSCLERAMASKUUID")
        XCTAssertEqual(keys.eyeBrightLeftScleraMaskCrop, "ZEYEBRIGHTLEFTSCLERAMASKCROP")
        XCTAssertEqual(keys.eyeBrightRightScleraMaskUUID, "ZEYEBRIGHTRIGHTSCLERAMASKUUID")
        XCTAssertEqual(keys.eyeBrightRightScleraMaskCrop, "ZEYEBRIGHTRIGHTSCLERAMASKCROP")
        XCTAssertEqual(keys.eyeBrightLeftIrisMaskUUID, "ZEYEBRIGHTLEFTIRISMASKUUID")
        XCTAssertEqual(keys.eyeBrightLeftIrisMaskCrop, "ZEYEBRIGHTLEFTIRISMASKCROP")
        XCTAssertEqual(keys.eyeBrightRightIrisMaskUUID, "ZEYEBRIGHTRIGHTIRISMASKUUID")
        XCTAssertEqual(keys.eyeBrightRightIrisMaskCrop, "ZEYEBRIGHTRIGHTIRISMASKCROP")
        XCTAssertEqual(keys.retouchingLayer, "ZRETOUCHINGLAYER")
        XCTAssertEqual(keys.surfaceSmoothnessAmount, "ZSURFACESMOOTHNESSAMOUNT")
    }

    func testInstallingFeatureLayersWritesPerFeatureMaskReferences() throws {
        let variant = VariantBase(
            variantUUID: UUID().uuidString,
            image: nil,
            context: ObjectContext()
        )
        variant.mcVariant = MCVariant(dictionary: [:])
        let skin = ICMaskResult(samples: [Float](repeating: 1, count: 200 * 100), width: 200, height: 100)

        CORetouchFaceDetectionManager.shared.installFeatureLayers(
            for: variant,
            faces: [makeFace()],
            skinResult: skin
        )

        let keys = CORetouchFaceDetectionManager.SettingsKeys.self
        func featureLayer(_ role: CORetouchFaceDetectionManager.FeatureRole) -> LayerBase? {
            variant.layers.first {
                $0.mcLayer?.objectForKey(CORetouchFaceDetectionManager.featureRoleKey) as? String == role.rawValue
            }
        }
        let faceSkin = featureLayer(.faceSkin)
        let darkCircles = featureLayer(.darkCircles)
        let teeth = featureLayer(.teeth)
        let leftEye = featureLayer(.leftEye)
        let rightEye = featureLayer(.rightEye)

        // The per-feature {maskUUID, maskCrop} references live INSIDE the
        // per-face records (the "RetouchingLayers" complex value), not on
        // the variant's top level - the native stores one retouching-layer
        // dictionary PER FACE (ModelCore VariantKey 4).
        let records = try XCTUnwrap(
            variant.mcVariant?.objectForKey(keys.retouchingLayers) as? [[String: Any]]
        )
        XCTAssertEqual(records.count, 1)
        let record = try XCTUnwrap(records.first)

        // The face-skin mask serves both blemish removal and skin evening.
        XCTAssertEqual(record[keys.blemishRemovalMaskUUID] as? String, faceSkin?.maskUUID)
        XCTAssertEqual(record[keys.skinEveningMaskUUID] as? String, faceSkin?.maskUUID)
        XCTAssertEqual(record[keys.darkCirclesReductionMaskUUID] as? String, darkCircles?.maskUUID)
        XCTAssertEqual(record[keys.teethWhiteningMaskUUID] as? String, teeth?.maskUUID)
        XCTAssertEqual(record[keys.eyeBrightLeftScleraMaskUUID] as? String, leftEye?.maskUUID)
        XCTAssertEqual(record[keys.eyeBrightRightScleraMaskUUID] as? String, rightEye?.maskUUID)
        // The neck has no mask key: native models it via the include-neck flags.
        XCTAssertNil(record["ZNECKMASKUUID"])
        // The crop is the mask bitmap's bounds rect; the port's feature
        // masks are full-frame rasters, so every feature crops to the
        // full rect.
        let fullFrame = CGRect(x: 0, y: 0, width: 200, height: 100)
        for key in [
            keys.blemishRemovalMaskCrop,
            keys.skinEveningMaskCrop,
            keys.darkCirclesReductionMaskCrop,
            keys.teethWhiteningMaskCrop,
            keys.eyeBrightLeftScleraMaskCrop,
            keys.eyeBrightRightScleraMaskCrop
        ] {
            XCTAssertEqual(record[key] as? CGRect, fullFrame)
        }
        // The referenced UUIDs are distinct masks.
        var referenced = Set<String>()
        for key in [
            keys.blemishRemovalMaskUUID,
            keys.skinEveningMaskUUID,
            keys.darkCirclesReductionMaskUUID,
            keys.teethWhiteningMaskUUID,
            keys.eyeBrightLeftScleraMaskUUID,
            keys.eyeBrightRightScleraMaskUUID
        ] {
            if let uuid = record[key] as? String { referenced.insert(uuid) }
        }
        XCTAssertEqual(referenced.count, 5)
        // The invented pre-re-scope GLOBAL pairs are gone from the variant.
        XCTAssertNil(variant.mcVariant?.objectForKey(keys.blemishRemovalMaskUUID))
        XCTAssertNil(variant.mcVariant?.objectForKey(keys.darkCirclesReductionMaskUUID))
    }

    private func makeFace() -> CORetouchFaceDetectionManager.FaceLandmarks {
        CORetouchFaceDetectionManager.FaceLandmarks(
            faceRect: CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.5),
            leftEye: CGPoint(x: 0.3, y: 0.4),
            rightEye: CGPoint(x: 0.5, y: 0.4),
            nose: CGPoint(x: 0.4, y: 0.5),
            mouth: CGPoint(x: 0.4, y: 0.62),
            blemishes: []
        )
    }
}
