import CoreImage
import XCTest
@testable import ImageCore

final class LensDistortionRenderTests: XCTestCase {
    func testCoordinateRasterAgreesWithBrushProjectionAndCrop() throws {
        let w = 672, h = 448
        var pixels = [SIMD4<Float>]()
        for row in 0..<h {
            for x in 0..<w {
                pixels.append(SIMD4(Float(x) + 0.5, Float(h - row) - 0.5, 0, 1))
            }
        }
        let source = CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: w * 16,
                             size: CGSize(width: w, height: h), format: .RGBAf, colorSpace: nil)
        let context = CIContext(options: [.workingFormat: CIFormat.RGBAf, .workingColorSpace: NSNull()])
        for lens in LensDistortionProfile.allCases {
            for angle: Float in [0, -90, 180] {
                for clip in [true, false] {
                    var settings = IC_ProcessSettings()
                    settings.geometry.nativeCanvasOrientation = .init(rotation: angle, flip: angle == 180 ? .horizontal : .none)
                    settings.lensCorrection.distortionProfile = lens
                    settings.lensCorrection.distortion = 100
                    settings.lensCorrection.hideDistortedAreas = clip
                    let map = ICGeometryMapping(sourceSize: source.extent.size, settings: settings)
                    XCTAssertFalse(map.mapsPixelAxes)
                    let parameters = SImageOperationAllParameters(settings: settings, quality: .render,
                                                                  fullSize: source.extent.size)
                    let chain = OperationChainBuilder().buildChain(parameters)
                    let op = try XCTUnwrap(chain.first { $0 is GeometryOperation })
                    let output = op.execute(input: source, settings: settings, parameters: parameters)
                    let width = Int(map.outputSize.width), height = Int(map.outputSize.height)
                    XCTAssertEqual(output.extent, CGRect(origin: .zero, size: map.outputSize))
                    guard output.extent.size == map.outputSize else { return }
                    var result = [SIMD4<Float>](repeating: .zero, count: width * height)
                    result.withUnsafeMutableBytes { bytes in
                        context.render(output, toBitmap: bytes.baseAddress!, rowBytes: width * 16,
                                       bounds: output.extent, format: .RGBAf, colorSpace: nil)
                    }
                    var maximum = 0.0, count = 0
                    for y in stride(from: 4, to: height - 4, by: 13) {
                        for x in stride(from: 4, to: width - 4, by: 17) {
                            let point = CGPoint(x: (Double(x) + 0.5) / Double(width), y: (Double(y) + 0.5) / Double(height))
                            let raw = try XCTUnwrap(map.unclippedRawPoint(fromOutputNormalizedPoint: point))
                            if !source.extent.insetBy(dx: 2, dy: 2).contains(raw) { continue }
                            let back = try XCTUnwrap(map.unclippedOutputNormalizedPoint(fromRawPoint: raw))
                            XCTAssertEqual(back.x, point.x, accuracy: 1e-8)
                            XCTAssertEqual(back.y, point.y, accuracy: 1e-8)
                            let pixel = result[y * width + x]
                            maximum = max(maximum, abs(Double(pixel.x) - raw.x), abs(Double(pixel.y) - raw.y))
                            count += 1
                        }
                    }
                    print("Lens raster", lens, angle, clip, count, "max error", maximum)
                    XCTAssertGreaterThan(count, 1000)
                    XCTAssertLessThan(maximum, 0.02, "\(lens) angle \(angle) hide \(clip)")
                }
            }
        }
    }

    func testProfileChangesCanvasAndMaskGuideRemainsOnSensor() throws {
        var settings = IC_ProcessSettings()
        settings.lensCorrection.distortionProfile = .rf85Macro
        settings.lensCorrection.distortion = 100
        let size = CGSize(width: 6720, height: 4480)
        XCTAssertEqual(ICGeometryMapping(sourceSize: size, settings: settings).outputSize,
                       CGSize(width: 6581, height: 4387))
        settings.lensCorrection.hideDistortedAreas = false
        XCTAssertEqual(ICGeometryMapping(sourceSize: size, settings: settings).outputSize,
                       CGSize(width: 6609, height: 4442))
        let neutral = MaskRefineGuideRenderer.guideSettings(from: settings)
        XCTAssertEqual(ICGeometryMapping(sourceSize: size, settings: neutral).outputSize, size)
        settings.geometry.cropRect = CGRect(x: 0.12, y: 0.17, width: 0.72, height: 0.61)
        let crop = ICGeometryMapping(sourceSize: size, settings: settings)
        let point = CGPoint(x: 0.81, y: 0.54)
        let original = try XCTUnwrap(crop.sourceNormalizedPoint(fromOutputNormalizedPoint: point))
        let mapped = try XCTUnwrap(crop.outputNormalizedPoint(fromSourceNormalizedPoint: original))
        XCTAssertEqual(mapped.x, point.x, accuracy: 1e-9)
        XCTAssertEqual(mapped.y, point.y, accuracy: 1e-9)
    }
}
