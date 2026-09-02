import CoreImage
import XCTest
@testable import ImageCore

final class SoftProofingTests: XCTestCase {
    private let context = CIContext(options: [
        .useSoftwareRenderer: true,
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    ])

    func testDisplayChainIncludesSoftProofingInsteadOfExportConversion() {
        var settings = IC_ProcessSettings()
        settings.isSoftProofingEnabled = true
        settings.proofingProfileID = "sRGB"
        settings.outputProfileID = "AdobeRGB"
        let parameters = SImageOperationAllParameters(settings: settings, quality: .display)

        let chain = OperationChainBuilder().buildChain(parameters)

        XCTAssertTrue(chain.contains { $0 is SoftProofingOperation })
        XCTAssertFalse(chain.contains { $0 is ICCOutputOperation })
    }

    func testGamutWarningMarksExtendedColorButLeavesNormalColorUnmarked() {
        let input = makeImage([
            1.35, 0.02, 0.1, 1,
            0.2, 0.3, 0.4, 1
        ])
        var settings = IC_ProcessSettings()
        settings.isSoftProofingEnabled = true
        settings.proofingProfileID = "sRGB"
        settings.showGamutWarning = true

        let output = SoftProofingOperation().execute(
            input: input,
            settings: settings,
            parameters: SImageOperationAllParameters(settings: settings, quality: .display)
        )
        let pixels = render(output, width: 2)

        XCTAssertGreaterThan(pixels[0], 0.75)
        XCTAssertLessThan(pixels[1], 0.2)
        XCTAssertGreaterThan(pixels[2], 0.45)
        XCTAssertLessThan(pixels[6], 0.65)
    }

    func testBuiltInProfilesResolveByIdentifierAndDisplayName() {
        XCTAssertNotNil(ICCManager.shared.profile(for: "AdobeRGB")?.colorSpace)
        XCTAssertNotNil(ICCManager.shared.profile(for: "Adobe RGB (1998)")?.colorSpace)
        XCTAssertNotNil(ICCManager.shared.profile(for: "ProPhoto")?.colorSpace)
    }

    private func makeImage(_ pixels: [Float]) -> CIImage {
        CIImage(
            bitmapData: Data(bytes: pixels, count: pixels.count * MemoryLayout<Float>.size),
            bytesPerRow: 2 * 4 * MemoryLayout<Float>.size,
            size: CGSize(width: 2, height: 1),
            format: .RGBAf,
            colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        )
    }

    private func render(_ image: CIImage, width: Int) -> [Float] {
        var pixels = [Float](repeating: 0, count: width * 4)
        context.render(
            image,
            toBitmap: &pixels,
            rowBytes: width * 4 * MemoryLayout<Float>.size,
            bounds: CGRect(x: 0, y: 0, width: width, height: 1),
            format: .RGBAf,
            colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        )
        return pixels
    }
}
