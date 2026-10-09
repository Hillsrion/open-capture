import CoreImage
import XCTest
@testable import ImageCore

final class MaskRefineGuideRendererTests: XCTestCase {
    func testGuideOverridesPreserveDevelopmentAndEarlierLocalSettings() {
        var settings = IC_ProcessSettings()
        settings.exposure = 1.5
        settings.kelvin = 6200
        settings.tint = 8
        settings.geometry.rotation = 90
        settings.geometry.cropRect = CGRect(x: 0.2, y: 0.1, width: 0.5, height: 0.7)
        settings.geometry.keystoneTiltX = 12
        settings.geometry.keystoneAmount = 100
        settings.flipHorizontal = true
        settings.flipVertical = true
        settings.colorCorrectionList.count = 2
        settings.lensCorrection.distortion = 14
        settings.lensCorrection.lccProfileUUID = "keep-lcc"
        settings.sharpening.amount = 75
        settings.noiseReduction.luminance = 30
        settings.outputProfileID = "viewer profile"
        settings.isSoftProofingEnabled = true
        settings.proofingProfileID = "proof profile"
        settings.showGamutWarning = true
        settings.localAdjustments[0].maskData = [0.25, 0.75]
        settings.localAdjustments[0].maskWidth = 2
        settings.localAdjustments[0].maskHeight = 1
        settings.localAdjustments[0].settings.exposure = 2
        settings.localAdjustments[0].settings.sharpening.amount = 42
        let guide = MaskRefineGuideRenderer.guideSettings(from: settings)
        XCTAssertEqual(guide.exposure, 1.5)
        XCTAssertEqual(guide.kelvin, 6200)
        XCTAssertEqual(guide.tint, 8)
        XCTAssertEqual(guide.geometry.rotation, 0)
        XCTAssertEqual(guide.geometry.cropRect, .zero)
        XCTAssertEqual(guide.geometry.keystoneTiltX, 0)
        XCTAssertEqual(guide.geometry.keystoneAmount, 0)
        XCTAssertFalse(guide.flipHorizontal)
        XCTAssertFalse(guide.flipVertical)
        XCTAssertEqual(guide.colorCorrectionList.count, 0)
        XCTAssertEqual(guide.lensCorrection.distortion, 0)
        XCTAssertEqual(guide.lensCorrection.lccProfileUUID, "keep-lcc")
        XCTAssertEqual(guide.sharpening.amount, 0)
        XCTAssertEqual(guide.noiseReduction.luminance, 30)
        XCTAssertEqual(guide.localAdjustments[0].maskData, [0.25, 0.75])
        XCTAssertEqual(guide.localAdjustments[0].settings.exposure, 2)
        XCTAssertEqual(guide.localAdjustments[0].settings.sharpening.amount, 42)
        XCTAssertNil(guide.outputProfileID)
        XCTAssertFalse(guide.isSoftProofingEnabled)
        XCTAssertNil(guide.proofingProfileID)
        XCTAssertFalse(guide.showGamutWarning)
        XCTAssertEqual(settings.geometry.rotation, 90)
        XCTAssertEqual(settings.colorCorrectionList.count, 2)
        XCTAssertTrue(settings.isSoftProofingEnabled)
    }

    func testRGB16ReadbackUsesTopDownSourceRowsAndAllChannels() throws {
        let top = CIImage(color: CIColor(red: 1, green: 0, blue: 0))
            .cropped(to: CGRect(x: 0, y: 1, width: 3, height: 1))
        let bottom = CIImage(color: CIColor(red: 0, green: 0, blue: 1))
            .cropped(to: CGRect(x: 0, y: 0, width: 3, height: 1))
        let source = top.composited(over: bottom)
        let guide = try MaskRefineGuideRenderer.render(source: source, settings: linearSettings(),
                                                      width: 3, height: 2)
        XCTAssertEqual(guide.width, 3)
        XCTAssertEqual(guide.height, 2)
        XCTAssertEqual(guide.rgb16.count, 18)
        for column in 0..<3 {
            let topOffset = column * 3, bottomOffset = (3 + column) * 3
            XCTAssertGreaterThan(guide.rgb16[topOffset], 40000)
            XCTAssertLessThan(guide.rgb16[topOffset + 2], 1000)
            XCTAssertLessThan(guide.rgb16[bottomOffset], 1000)
            XCTAssertGreaterThan(guide.rgb16[bottomOffset + 2], 50000)
        }
    }

    func testGuideConvertsToAdobeRGBInsteadOfScreenOrProofProfile() throws {
        let adobe = try XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998))
        // An opaque Adobe RGB bitmap avoids assuming the platform's sRGB->Adobe
        // matrix coefficients while checking profile choice and 16-bit precision.
        var pixels: [UInt16] = [12001, 23003, 34007, 65535]
        let data = pixels.withUnsafeBytes { Data($0) }
        let source = CIImage(bitmapData: data, bytesPerRow: 8, size: CGSize(width: 1, height: 1),
                             format: .RGBA16, colorSpace: adobe)
        var settings = linearSettings()
        settings.outputProfileID = "missing-output-profile.icc"
        settings.isSoftProofingEnabled = true
        settings.proofingProfileID = "missing-proof-profile.icc"
        settings.showGamutWarning = true
        let result = try MaskRefineGuideRenderer.render(source: source, settings: settings, width: 1, height: 1)
        for index in 0..<3 {
            XCTAssertEqual(Double(result.rgb16[index]), Double(pixels[index]), accuracy: 8)
        }
        let baseline = try MaskRefineGuideRenderer.render(source: source, settings: linearSettings(), width: 1, height: 1)
        XCTAssertEqual(result.rgb16, baseline.rgb16)
        pixels[0] = 60000
        XCTAssertNotEqual(result.rgb16[0], pixels[0])
    }

    func testIgnoresViewerGeometryWithoutResizingGuide() throws {
        let source = CIImage(color: CIColor(red: 0.1, green: 0.4, blue: 0.7))
            .cropped(to: CGRect(x: 0, y: 0, width: 7, height: 3))
        var settings = linearSettings()
        settings.geometry.cropRect = CGRect(x: 0.4, y: 0.3, width: 0.2, height: 0.3)
        settings.geometry.rotation = 90
        settings.geometry.keystoneTiltX = 40
        settings.geometry.keystoneAmount = 100
        settings.flipHorizontal = true
        let expected = try MaskRefineGuideRenderer.render(source: source, settings: linearSettings(), width: 7, height: 3)
        let actual = try MaskRefineGuideRenderer.render(source: source, settings: settings, width: 7, height: 3)
        XCTAssertEqual(actual.rgb16, expected.rgb16)
    }

    func testRejectsMismatchedGridInsteadOfScalingOrCropping() {
        let source = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 5, height: 3))
        XCTAssertThrowsError(try MaskRefineGuideRenderer.render(source: source, settings: linearSettings(), width: 3, height: 5)) {
            XCTAssertEqual($0 as? MaskRefineGuideRenderer.Failure, .sourceDimensionsMismatch)
        }
        for dimensions in [(0, 3), (-1, 3), (16385, 1), (16384, 16384)] {
            XCTAssertThrowsError(try MaskRefineGuideRenderer.render(source: source, settings: linearSettings(),
                                                                  width: dimensions.0, height: dimensions.1)) {
                XCTAssertEqual($0 as? MaskRefineGuideRenderer.Failure, .invalidGeometry)
            }
        }
    }

    func testStrictGuideCannotUsePlaceholderForMissingSource() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID()).nef")
        let source = MaskRefineGuideRenderer.Source(url: url, width: 9, height: 5, settings: linearSettings())
        for _ in 0..<2 {
            XCTAssertThrowsError(try source.load()) {
                XCTAssertEqual($0 as? FullResolutionImageSource.LoadError, .missingFile(url))
            }
        }
    }

    private func linearSettings() -> IC_ProcessSettings {
        var settings = IC_ProcessSettings()
        settings.toneCurveID = "Linear"
        settings.sharpening.amount = 0
        settings.noiseReduction.luminance = 0
        settings.noiseReduction.color = 0
        return settings
    }
}
