import CoreML
import XCTest
@testable import ImageCore

final class SkinSegmentationTests: XCTestCase {
    func testSemanticMaskSoftmaxCombinesSelectedClasses() throws {
        let logits = try MLMultiArray(shape: [1, 3, 1, 2], dataType: .float32)
        let pointer = logits.dataPointer.assumingMemoryBound(to: Float.self)
        // Pixel 0 belongs to class 1; pixel 1 belongs to class 2.
        pointer[0] = 0
        pointer[1] = 0
        pointer[2] = 8
        pointer[3] = 0
        pointer[4] = 0
        pointer[5] = 8

        let classOne = SkinSegmentationEngine.semanticMask(
            from: logits,
            selectedChannels: [1],
            classCount: 3
        )
        let skinUnion = SkinSegmentationEngine.semanticMask(
            from: logits,
            selectedChannels: [1, 2],
            classCount: 3
        )

        XCTAssertGreaterThan(classOne[0], 0.99)
        XCTAssertLessThan(classOne[1], 0.01)
        XCTAssertGreaterThan(skinUnion[0], 0.99)
        XCTAssertGreaterThan(skinUnion[1], 0.99)
    }

    func testPixelSkinLikelihoodRespondsToSkinToneAndRejectsBlue() {
        let skin = SkinSegmentationEngine.skinLikelihood(red: 0.76, green: 0.55, blue: 0.45)
        let blue = SkinSegmentationEngine.skinLikelihood(red: 0.15, green: 0.3, blue: 0.9)

        XCTAssertGreaterThan(skin, 0.5)
        XCTAssertLessThan(blue, 0.05)
    }

    func testDefaultPeopleOptionsSelectOnlySkinGroups() {
        let options = SkinMaskingOptions()
        XCTAssertTrue(options.includeBodySkin)
        XCTAssertTrue(options.includeFaceSkin)
        XCTAssertFalse(options.includeHair)
        XCTAssertFalse(options.includeClothes)
    }

    func testFaceModelResourceCanBeResolvedWithoutForceUnwrap() {
        XCTAssertNotNil(FaceMaskingModel.urlOfModelInThisBundle)
    }

    func testRecoveredFaceModelAcceptsRealContractShapes() throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        let model = try FaceMaskingModel(configuration: configuration)
        let image = try MLMultiArray(shape: [1, 3, 513, 513], dataType: .float32)
        let rois = try MLMultiArray(shape: [1, 15], dataType: .float32)

        let output = try model.prediction(input: FaceMaskingModelInput(input: image, rois: rois))

        XCTAssertEqual(output.output.shape.map(\.intValue), [1, 14, 513, 513])
    }
}
