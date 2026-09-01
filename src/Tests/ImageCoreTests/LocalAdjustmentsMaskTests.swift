import CoreImage
import XCTest
@testable import ImageCore

final class LocalAdjustmentsMaskTests: XCTestCase {
    private let context = CIContext(options: [.useSoftwareRenderer: true])

    func testRectangularSingleChannelMaskTargetsOnlyCoveredPixels() throws {
        let extent = CGRect(x: 0, y: 0, width: 4, height: 2)
        let input = CIImage(color: CIColor(red: 0.25, green: 0.25, blue: 0.25, alpha: 1))
            .cropped(to: extent)
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].settings.exposure = 1
        settings.localAdjustments[0].maskData = [
            1, 1, 0, 0,
            1, 1, 0, 0
        ]
        settings.localAdjustments[0].maskWidth = 4
        settings.localAdjustments[0].maskHeight = 2
        let parameters = SImageOperationAllParameters(
            settings: settings,
            quality: .render,
            fullSize: extent.size
        )

        let output = LocalAdjustmentsOperation().execute(
            input: input,
            settings: settings,
            parameters: parameters
        )
        let pixels = try render(output, extent: extent)

        XCTAssertGreaterThan(red(pixels, x: 0, y: 0, width: 4), 0.33)
        XCTAssertEqual(red(pixels, x: 3, y: 0, width: 4), 0.25, accuracy: 0.03)
    }

    func testLayerOpacityScalesMaskInsteadOfBrighteningIt() throws {
        let extent = CGRect(x: 0, y: 0, width: 2, height: 1)
        let input = CIImage(color: CIColor(red: 0.25, green: 0.25, blue: 0.25, alpha: 1))
            .cropped(to: extent)
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].settings.exposure = 1
        settings.localAdjustments[0].opacity = 0.5
        settings.localAdjustments[0].maskData = [1, 0]
        settings.localAdjustments[0].maskWidth = 2
        settings.localAdjustments[0].maskHeight = 1
        let parameters = SImageOperationAllParameters(
            settings: settings,
            quality: .render,
            fullSize: extent.size
        )

        let output = LocalAdjustmentsOperation().execute(
            input: input,
            settings: settings,
            parameters: parameters
        )
        let pixels = try render(output, extent: extent)

        XCTAssertEqual(red(pixels, x: 0, y: 0, width: 2), 0.306, accuracy: 0.03)
        XCTAssertEqual(red(pixels, x: 1, y: 0, width: 2), 0.25, accuracy: 0.03)
    }

    func testExportTileSamplesItsGlobalMaskRegion() throws {
        let tileExtent = CGRect(x: 0, y: 0, width: 2, height: 1)
        let input = CIImage(color: CIColor(red: 0.25, green: 0.25, blue: 0.25, alpha: 1))
            .cropped(to: tileExtent)
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].settings.exposure = 1
        settings.localAdjustments[0].maskData = [1, 1, 0, 0]
        settings.localAdjustments[0].maskWidth = 4
        settings.localAdjustments[0].maskHeight = 1
        let parameters = SImageOperationAllParameters(
            settings: settings,
            quality: .export,
            fullSize: CGSize(width: 4, height: 1),
            tileRect: CGRect(x: 2, y: 0, width: 2, height: 1)
        )

        let output = LocalAdjustmentsOperation().execute(
            input: input,
            settings: settings,
            parameters: parameters
        )
        let pixels = try render(output, extent: tileExtent)

        XCTAssertEqual(red(pixels, x: 0, y: 0, width: 2), 0.25, accuracy: 0.03)
        XCTAssertEqual(red(pixels, x: 1, y: 0, width: 2), 0.25, accuracy: 0.03)
    }

    func testMaskWithoutValidDimensionsDoesNotApplySyntheticAdjustment() throws {
        let extent = CGRect(x: 0, y: 0, width: 2, height: 1)
        let input = CIImage(color: CIColor(red: 0.25, green: 0.25, blue: 0.25, alpha: 1))
            .cropped(to: extent)
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].settings.exposure = 1
        settings.localAdjustments[0].maskData = [1, 1]
        let parameters = SImageOperationAllParameters(
            settings: settings,
            quality: .render,
            fullSize: extent.size
        )

        let output = LocalAdjustmentsOperation().execute(
            input: input,
            settings: settings,
            parameters: parameters
        )
        let pixels = try render(output, extent: extent)

        XCTAssertEqual(red(pixels, x: 0, y: 0, width: 2), 0.25, accuracy: 0.03)
        XCTAssertEqual(red(pixels, x: 1, y: 0, width: 2), 0.25, accuracy: 0.03)
    }

    private func render(_ image: CIImage, extent: CGRect) throws -> [Float] {
        var pixels = [Float](repeating: 0, count: Int(extent.width * extent.height) * 4)
        context.render(
            image,
            toBitmap: &pixels,
            rowBytes: Int(extent.width) * 4 * MemoryLayout<Float>.size,
            bounds: extent,
            format: .RGBAf,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return pixels
    }

    private func red(_ pixels: [Float], x: Int, y: Int, width: Int) -> Float {
        pixels[(y * width + x) * 4]
    }
}
