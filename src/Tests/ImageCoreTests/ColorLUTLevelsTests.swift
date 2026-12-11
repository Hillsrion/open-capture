import CoreImage
import XCTest
@testable import ImageCore

final class ColorLUTLevelsTests: XCTestCase {
    private let context = CIContext(options: [.useSoftwareRenderer: true])

    func testColorCurveIsAppliedOnFirstRender() throws {
        let extent = CGRect(x: 0, y: 0, width: 1, height: 1)
        let input = CIImage(color: CIColor(red: 0.25, green: 0.25, blue: 0.25, alpha: 1))
            .cropped(to: extent)
        var settings = IC_ProcessSettings()
        var points = Array(repeating: ICCurvePoint(), count: 16)
        points[1] = ICCurvePoint(x: 0.25, y: 0.62)
        points[2] = ICCurvePoint(x: 1, y: 1)
        settings.gradationCurves.curveX.points = points
        settings.gradationCurves.curveX.count = 3
        let parameters = SImageOperationAllParameters(settings: settings, quality: .render)
        let operation = ColorLUTOperation()

        let first = try render(operation.execute(input: input, settings: settings, parameters: parameters), extent: extent)
        let repeated = try render(operation.execute(input: input, settings: settings, parameters: parameters), extent: extent)
        let original = try render(input, extent: extent)

        XCTAssertGreaterThan(first[0], original[0] + 0.1)
        XCTAssertEqual(first, repeated)
    }

    func testGlobalLevelsAreAppliedByColorLUTOperation() throws {
        let extent = CGRect(x: 0, y: 0, width: 1, height: 1)
        let input = CIImage(color: CIColor(red: 0.25, green: 0.25, blue: 0.25, alpha: 1))
            .cropped(to: extent)
        var settings = IC_ProcessSettings()
        settings.levels.levelsRGB.midtone = 2
        let parameters = SImageOperationAllParameters(
            settings: settings,
            quality: .render,
            fullSize: extent.size
        )

        let output = ColorLUTOperation().execute(
            input: input,
            settings: settings,
            parameters: parameters
        )
        let pixel = try render(output, extent: extent)

        XCTAssertGreaterThan(pixel[0], 0.42)
    }

    func testLevelsParticipateInLUTCacheIdentity() throws {
        let extent = CGRect(x: 0, y: 0, width: 1, height: 1)
        let input = CIImage(color: CIColor(red: 0.25, green: 0.25, blue: 0.25, alpha: 1))
            .cropped(to: extent)
        var brighter = IC_ProcessSettings()
        brighter.levels.levelsRGB.midtone = 2
        var darker = IC_ProcessSettings()
        darker.levels.levelsRGB.midtone = 0.5

        let brightOutput = ColorLUTOperation().execute(
            input: input,
            settings: brighter,
            parameters: SImageOperationAllParameters(settings: brighter, quality: .render)
        )
        let darkOutput = ColorLUTOperation().execute(
            input: input,
            settings: darker,
            parameters: SImageOperationAllParameters(settings: darker, quality: .render)
        )

        let brightPixel = try render(brightOutput, extent: extent)
        let darkPixel = try render(darkOutput, extent: extent)
        XCTAssertGreaterThan(brightPixel[0], darkPixel[0] + 0.25)
    }

    private func render(_ image: CIImage, extent: CGRect) throws -> [Float] {
        var pixels = [Float](repeating: 0, count: 4)
        context.render(
            image,
            toBitmap: &pixels,
            rowBytes: 4 * MemoryLayout<Float>.size,
            bounds: extent,
            format: .RGBAf,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return pixels
    }
}
