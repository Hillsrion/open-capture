import CoreGraphics
import CoreImage
import XCTest
@testable import ImageCore

final class NativeCloneRenderOperationTests: XCTestCase {
    private let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private lazy var context = CIContext(options: [.workingColorSpace: space, .workingFormat: CIFormat.RGBAf])

    func testPatchMatchesWorkingBufferWithVerticalReflectionAndPartialOpacity() throws {
        let width = 5, height = 4
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        var image = CIImage(color: .black).cropped(to: extent)
        var original = [Float]()
        for row in 0..<height {
            for column in 0..<width {
                let red = CGFloat(row * 5 + column) / 32
                let green = CGFloat(row) / 8
                let blue = CGFloat(column) / 8
                let color = try XCTUnwrap(CGColor(colorSpace: space, components: [red, green, blue, 1]))
                original += [Float(red), Float(green), Float(blue)]
                image = CIImage(color: CIColor(cgColor: color))
                    .cropped(to: CGRect(x: column, y: height - 1 - row, width: 1, height: 1))
                    .composited(over: image)
            }
        }
        var mask = [UInt8](repeating: 0, count: width * height)
        mask[0] = 255
        mask[1] = 64
        mask[width + 2] = 128
        let source = NativeCoverArrow.Point(x: -1.5, y: -1)
        let destination = NativeCoverArrow.Point(x: 0, y: 0)
        let clone = try XCTUnwrap(Self.makeClone(width: width, height: height, pixels: mask,
                                                source: source, destination: destination))
        let rendered = try XCTUnwrap(NativeSingleRepairRenderOperation.apply(input: image, repair: clone, opacity: 0.75))
        let expected = try XCTUnwrap(NativeSimpleClone.apply(base: original, coverage: mask, width: width,
            height: height, rgbRowStride: width * 3, maskRowStride: width, source: source,
            destination: destination, scale: 1, opacity: 0.75))
        XCTAssertEqual(rendered.extent, extent)
        for row in 0..<height {
            for column in 0..<width {
                let xy = CGRect(x: column, y: height - 1 - row, width: 1, height: 1)
                let pixel = value(rendered, at: xy)
                let start = (row * width + column) * 3
                for channel in 0..<3 { XCTAssertEqual(pixel[channel], expected[start + channel], accuracy: 1e-6) }
                XCTAssertEqual(pixel[3], 1)
            }
        }
    }

    func testRefusesWrongGridAndDoesNotChooseOneLayerFromAMixedRepairStack() throws {
        let clone = try XCTUnwrap(Self.makeClone(width: 2, height: 2, pixels: [0, 255, 0, 0],
            source: .init(x: 0, y: 0), destination: .init(x: 1, y: 0)))
        let proxy = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertNil(NativeSingleRepairRenderOperation.apply(input: proxy, repair: clone, opacity: 1))
        var settings = IC_ProcessSettings()
        settings.localAdjustments[0].nativeRepair = .clone(clone)
        XCTAssertEqual(settings.nativeRepairLayers.count, 1)
        settings.localAdjustments[1].nativeRepair = .unsupported
        XCTAssertTrue(settings.nativeRepairLayers.isEmpty)
        settings.localAdjustments[1].isVisible = false
        XCTAssertEqual(settings.nativeRepairLayers.count, 1)
        settings.localAdjustments[0].opacity = 0
        XCTAssertTrue(settings.nativeRepairLayers.isEmpty)
    }

    static func makeClone(width: Int, height: Int, pixels: [UInt8],
                          source: NativeCoverArrow.Point, destination: NativeCoverArrow.Point) -> NativeSingleRepairInput? {
        let arrow = NativeCoverArrow(rawType: 1, sourceXBits: source.xBits, sourceYBits: source.yBits,
            destinationXBits: destination.xBits, destinationYBits: destination.yBits, options: 16)
        return NativeSingleRepairInput(cover: .init(maskIndex: 0, type: 1, arrowCount: 1, arrows: [arrow]),
                                      raster: .init(width: width, height: height, pixels: pixels))
    }

    private func value(_ image: CIImage, at bounds: CGRect) -> [Float] {
        var rgba = [Float](repeating: 0, count: 4)
        rgba.withUnsafeMutableBytes {
            context.render(image, toBitmap: $0.baseAddress!, rowBytes: 16, bounds: bounds,
                           format: .RGBAf, colorSpace: space)
        }
        return rgba
    }
}
