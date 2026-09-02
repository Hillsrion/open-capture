import CoreGraphics
import ImageCore
import XCTest
@testable import AppCoreShared

final class RetouchFaceDetectionTests: XCTestCase {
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
