import CoreImage
import XCTest
@testable import ImageCore

final class RetouchRenderingTests: XCTestCase {
    private let context = CIContext(options: [.useSoftwareRenderer: true])

    func testCloneCopiesSourcePatchToDestination() {
        let input = makeImage(redValues: [0.1, 0.2, 0.3, 0.4, 0.8, 0.8, 0.8, 0.8])
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].repairArrows = [IC_RepairArrow(
            source: CGPoint(x: 0.25, y: 0.5),
            destination: CGPoint(x: 0.75, y: 0.5),
            kind: .clone,
            radius: 0.2,
            hardness: 1,
            opacity: 1
        )]

        let output = RepairOperation().execute(
            input: input,
            settings: settings,
            parameters: SImageOperationAllParameters(settings: settings, quality: .render)
        )
        let values = renderRed(output, width: 8)

        XCTAssertEqual(values[0], 0.1, accuracy: 0.03)
        XCTAssertLessThan(values[6], 0.55)
        XCTAssertGreaterThan(abs(values[6] - 0.8), 0.15)
    }

    func testHealTransfersDetailWithoutUsingSyntheticNoOp() {
        let input = makeImage(redValues: [0.1, 0.9, 0.1, 0.9, 0.6, 0.6, 0.6, 0.6])
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].repairArrows = [IC_RepairArrow(
            source: CGPoint(x: 0.25, y: 0.5),
            destination: CGPoint(x: 0.75, y: 0.5),
            kind: .heal,
            radius: 0.22,
            hardness: 1,
            opacity: 1
        )]

        let output = RepairOperation().execute(
            input: input,
            settings: settings,
            parameters: SImageOperationAllParameters(settings: settings, quality: .render)
        )
        let values = renderRed(output, width: 8)

        XCTAssertEqual(values[0], 0.1, accuracy: 0.03)
        XCTAssertGreaterThan(abs(values[6] - 0.6), 0.03)
    }

    private func makeImage(redValues: [Float]) -> CIImage {
        var pixels: [Float] = []
        for red in redValues { pixels.append(contentsOf: [red, red, red, 1]) }
        return CIImage(
            bitmapData: Data(bytes: pixels, count: pixels.count * MemoryLayout<Float>.size),
            bytesPerRow: redValues.count * 4 * MemoryLayout<Float>.size,
            size: CGSize(width: redValues.count, height: 1),
            format: .RGBAf,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
    }

    private func renderRed(_ image: CIImage, width: Int) -> [Float] {
        var pixels = [Float](repeating: 0, count: width * 4)
        context.render(
            image,
            toBitmap: &pixels,
            rowBytes: width * 4 * MemoryLayout<Float>.size,
            bounds: CGRect(x: 0, y: 0, width: width, height: 1),
            format: .RGBAf,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] }
    }
}
