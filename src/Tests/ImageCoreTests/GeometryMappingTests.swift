import CoreImage
import XCTest
@testable import ImageCore

final class GeometryMappingTests: XCTestCase {
    private let context = CIContext(options: [.useSoftwareRenderer: true])

    func testNormalizedEdgesKeepIntegerPixelsAndEncloseFractionalPixels() {
        let size = CGSize(width: 2560, height: 1440)
        let aligned = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        let expected = CGRect(x: 256, y: 144, width: 2048, height: 1152)
        XCTAssertEqual(ICGeometryMapping(sourceSize: size, cropRect: aligned).cropPixelRect, expected)
        let fractional = aligned.insetBy(dx: -0.25 / size.width, dy: -0.25 / size.height)
        XCTAssertEqual(ICGeometryMapping(sourceSize: size, cropRect: fractional).cropPixelRect,
                       expected.insetBy(dx: -1, dy: -1))
    }

    func testNormalizedCropProducesRebasedOutputPixels() {
        let input = makeImage(redValues: [
            0.1, 0.2, 0.3, 0.4,
            0.5, 0.6, 0.7, 0.8
        ], width: 4, height: 2)
        let mapping = ICGeometryMapping(
            sourceSize: input.extent.size,
            cropRect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        )

        let output = mapping.apply(to: input)
        let values = renderRed(output, width: 2, height: 2)

        XCTAssertEqual(output.extent, CGRect(x: 0, y: 0, width: 2, height: 2))
        XCTAssertEqual(values[0], 0.3, accuracy: 0.01)
        XCTAssertEqual(values[1], 0.4, accuracy: 0.01)
        XCTAssertEqual(values[2], 0.7, accuracy: 0.01)
        XCTAssertEqual(values[3], 0.8, accuracy: 0.01)
    }

    func testNativeOrientationRunsInRenderChainWithIndependentLegacyControls() throws {
        let input = makeImage(redValues: [0.1, 0.2, 0.3, 0.4, 0.5, 0.6], width: 3, height: 2)
        var settings = IC_ProcessSettings()
        settings.geometry.nativeCanvasOrientation = .init(rotation: 90, flip: .horizontal)
        let parameters = SImageOperationAllParameters(settings: settings, quality: .render, fullSize: input.extent.size)
        let operation = try XCTUnwrap(OperationChainBuilder().buildChain(parameters).first { $0 is GeometryOperation })
        let output = operation.execute(input: input, settings: settings, parameters: parameters)
        XCTAssertEqual(output.extent.size, CGSize(width: 2, height: 3))
        let rendered = renderRed(output, width: 2, height: 3)
        // Native +90 plus canvas X flip maps raw (x,y) to (y,x).
        // Bitmap rows are top-first, whereas both native axes here are bottom-up.
        for (actual, expected) in zip(rendered, [Float(0.6), 0.3, 0.5, 0.2, 0.4, 0.1]) {
            XCTAssertEqual(actual, expected, accuracy: 0.01)
        }
    }

    func testPositiveNinetyDegreeRotationIsClockwiseAndSwapsDimensions() throws {
        let mapping = ICGeometryMapping(
            sourceSize: CGSize(width: 3, height: 2),
            rotationDegrees: 90
        )

        XCTAssertEqual(mapping.outputSize.width, 2, accuracy: 0.000_001)
        XCTAssertEqual(mapping.outputSize.height, 3, accuracy: 0.000_001)
        let outputTopRight = try XCTUnwrap(mapping.outputNormalizedPoint(
            fromSourceNormalizedPoint: CGPoint(x: 0, y: 0)
        ))
        XCTAssertEqual(outputTopRight.x, 1, accuracy: 0.000_001)
        XCTAssertEqual(outputTopRight.y, 0, accuracy: 0.000_001)
    }

    func testCropRotationAndFlipsRoundTripViewerCoordinates() throws {
        let mapping = ICGeometryMapping(
            sourceSize: CGSize(width: 6000, height: 4000),
            rotationDegrees: 17.5,
            cropRect: CGRect(x: 0.12, y: 0.18, width: 0.7, height: 0.6),
            flipHorizontal: true,
            flipVertical: true
        )
        let outputPoint = CGPoint(x: 0.37, y: 0.62)

        let sourcePoint = try XCTUnwrap(mapping.sourceNormalizedPoint(
            fromOutputNormalizedPoint: outputPoint
        ))
        let roundTrip = try XCTUnwrap(mapping.outputNormalizedPoint(
            fromSourceNormalizedPoint: sourcePoint
        ))

        XCTAssertEqual(roundTrip.x, outputPoint.x, accuracy: 0.000_001)
        XCTAssertEqual(roundTrip.y, outputPoint.y, accuracy: 0.000_001)
    }

    func testKeystoneProjectionRendersAndRoundTripsViewerCoordinates() throws {
        let input = makeImage(
            redValues: [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8],
            width: 4,
            height: 2
        )
        let mapping = ICGeometryMapping(
            sourceSize: input.extent.size,
            keystoneTiltX: 18,
            keystoneTiltY: -9,
            keystoneAmount: 80,
            keystoneAspect: 12,
            keystoneSkew: 6,
            keystoneFocalLength: 35
        )
        let sourcePoint = CGPoint(x: 0.42, y: 0.57)

        let outputPoint = try XCTUnwrap(mapping.outputNormalizedPoint(
            fromSourceNormalizedPoint: sourcePoint
        ))
        let roundTrip = try XCTUnwrap(mapping.sourceNormalizedPoint(
            fromOutputNormalizedPoint: outputPoint
        ))
        let output = mapping.apply(to: input)

        XCTAssertEqual(roundTrip.x, sourcePoint.x, accuracy: 0.000_01)
        XCTAssertEqual(roundTrip.y, sourcePoint.y, accuracy: 0.000_01)
        XCTAssertEqual(output.extent.origin, .zero)
        XCTAssertEqual(output.extent.size.width, mapping.outputSize.width, accuracy: 0.000_01)
        XCTAssertEqual(output.extent.size.height, mapping.outputSize.height, accuracy: 0.000_01)
        XCTAssertNotEqual(mapping.outputSize, input.extent.size)
    }

    func testNormalizedImageBridgeRoundTripsRawScanlinePixels() throws {
        let geometry = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 100, rawHeight: 100))
        // The raw pixel is the Cover's top-down scanline space: (10, 25)
        // raw is (0.10, 0.25) normalized on the identity canvas.
        let normalized = try XCTUnwrap(geometry.normalizedImagePoint(fromRawPixel: .init(x: 10, y: 25)))
        XCTAssertEqual(normalized.x, 0.10, accuracy: 1e-6)
        XCTAssertEqual(normalized.y, 0.25, accuracy: 1e-6)
        let roundTrip = try XCTUnwrap(geometry.rawPixel(fromNormalizedImagePoint: normalized))
        XCTAssertEqual(roundTrip.x, 10, accuracy: 1e-4)
        XCTAssertEqual(roundTrip.y, 25, accuracy: 1e-4)
        XCTAssertNil(geometry.normalizedImagePoint(fromRawPixel: .init(x: .infinity, y: 0)))
        XCTAssertNil(geometry.rawPixel(fromNormalizedImagePoint: CGPoint(x: CGFloat.nan, y: 0.5)))
    }

    func testZeroKeystoneAmountKeepsIdentityGeometry() {
        let mapping = ICGeometryMapping(
            sourceSize: CGSize(width: 600, height: 400),
            keystoneTiltX: 25,
            keystoneTiltY: -10,
            keystoneAmount: 0,
            keystoneAspect: 20,
            keystoneSkew: 15
        )

        XCTAssertEqual(mapping.outputSize, CGSize(width: 600, height: 400))
        XCTAssertFalse(ICGeometryMapping.hasEffectiveKeystone(
            tiltX: 25,
            tiltY: -10,
            amount: 0,
            aspect: 20,
            skew: 15
        ))
    }

    func testAutoKeystoneTransformUsesDetectedGuideAngles() {
        var lines = IC_AutoKeystoneLines()
        lines.vertical = [
            IC_Line(start: CGPoint(x: 0.2, y: 0.1), end: CGPoint(x: 0.3, y: 0.9)),
            IC_Line(start: CGPoint(x: 0.8, y: 0.1), end: CGPoint(x: 0.7, y: 0.9))
        ]
        lines.horizontal = [
            IC_Line(start: CGPoint(x: 0.1, y: 0.2), end: CGPoint(x: 0.9, y: 0.3)),
            IC_Line(start: CGPoint(x: 0.1, y: 0.8), end: CGPoint(x: 0.9, y: 0.7))
        ]
        var settings = IC_ProcessSettings()

        KeystoneEngine.calculateTransform(from: lines, settings: &settings)

        XCTAssertEqual(settings.geometry.keystoneTiltX, 7.125, accuracy: 0.01)
        XCTAssertEqual(settings.geometry.keystoneTiltY, 7.125, accuracy: 0.01)
        XCTAssertEqual(settings.geometry.keystoneAmount, 100)
    }

    func testOperationChainCompositesSourceSpaceLayersBeforeGeometry() {
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].settings.exposure = 1
        settings.localAdjustments[0].maskData = [1]
        settings.localAdjustments[0].maskWidth = 1
        settings.localAdjustments[0].maskHeight = 1
        settings.geometry.rotation = 5
        let parameters = SImageOperationAllParameters(settings: settings, quality: .render)

        let chain = OperationChainBuilder().buildChain(parameters)
        let localIndex = chain.firstIndex { $0 is LocalAdjustmentsOperation }
        let geometryIndex = chain.firstIndex { $0 is GeometryOperation }

        XCTAssertNotNil(localIndex)
        XCTAssertNotNil(geometryIndex)
        XCTAssertLessThan(try XCTUnwrap(localIndex), try XCTUnwrap(geometryIndex))
    }

    func testSourceMaskRemainsAlignedAfterFlipAndCrop() {
        let input = makeImage(redValues: [0.25, 0.25, 0.25, 0.25], width: 4, height: 1)
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].settings.exposure = 1
        settings.localAdjustments[0].maskData = [1, 0, 0, 0]
        settings.localAdjustments[0].maskWidth = 4
        settings.localAdjustments[0].maskHeight = 1
        settings.flipHorizontal = true
        settings.geometry.cropRect = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        let parameters = SImageOperationAllParameters(
            settings: settings,
            quality: .display,
            fullSize: input.extent.size
        )

        let output = OperationChainBuilder().buildChain(parameters).reduce(input) { image, operation in
            operation.execute(input: image, settings: settings, parameters: parameters)
        }
        let values = renderRed(output, width: 2, height: 1)

        XCTAssertEqual(values[0], 0.25, accuracy: 0.03)
        XCTAssertGreaterThan(values[1], 0.3)
    }

    private func makeImage(redValues: [Float], width: Int, height: Int) -> CIImage {
        var pixels: [Float] = []
        for red in redValues { pixels.append(contentsOf: [red, red, red, 1]) }
        return CIImage(
            bitmapData: Data(bytes: pixels, count: pixels.count * MemoryLayout<Float>.size),
            bytesPerRow: width * 4 * MemoryLayout<Float>.size,
            size: CGSize(width: width, height: height),
            format: .RGBAf,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
    }

    private func renderRed(_ image: CIImage, width: Int, height: Int) -> [Float] {
        var pixels = [Float](repeating: 0, count: width * height * 4)
        context.render(
            image,
            toBitmap: &pixels,
            rowBytes: width * 4 * MemoryLayout<Float>.size,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBAf,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] }
    }
}
