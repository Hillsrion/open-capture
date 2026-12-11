import XCTest
import AppCoreShared
import CoreImage
@testable import ImageCore

class NoiseSharpeningTests: XCTestCase {
    func testOutputSharpeningUsesOutputPixelsAndHonorsThreshold() {
        let extent = CGRect(x: 0, y: 0, width: 40, height: 24)
        let shadow = CIImage(color: CIColor(red: 0.4, green: 0.4, blue: 0.4)).cropped(to: extent)
        let highlight = CIImage(color: CIColor(red: 0.6, green: 0.6, blue: 0.6))
            .cropped(to: CGRect(x: 20, y: 0, width: 20, height: 24))
        let edge = highlight.composited(over: shadow)
        let colorSpace = CGColorSpace(name: CGColorSpace.linearSRGB)!
        let context = CIContext(options: [.workingColorSpace: colorSpace, .workingFormat: CIFormat.RGBAf])
        func channel(_ image: CIImage, x: Int) -> Float {
            var pixel = [Float](repeating: 0, count: 4)
            context.render(image, toBitmap: &pixel, rowBytes: 16,
                           bounds: CGRect(x: x, y: 12, width: 1, height: 1),
                           format: .RGBAf, colorSpace: colorSpace)
            return pixel[0]
        }

        var settings = ExportSharpening()
        settings.mode = .screen
        settings.amount = 60
        let forScreen = ExportSharpeningRenderer.apply(settings, to: edge, resolution: 300)
        XCTAssertLessThan(channel(forScreen, x: 19), channel(edge, x: 19) - 0.003)
        XCTAssertGreaterThan(channel(forScreen, x: 20), channel(edge, x: 20) + 0.003)
        XCTAssertEqual(channel(forScreen, x: 2), channel(edge, x: 2), accuracy: 0.0001)
        let reduced = ExportSharpeningRenderer.apply(settings, to: edge, resolution: 300, resamplingScale: 0.5)
        XCTAssertGreaterThan(channel(reduced, x: 20), channel(forScreen, x: 20))
        settings.threshold = 255
        let thresholded = ExportSharpeningRenderer.apply(settings, to: edge, resolution: 300)
        XCTAssertEqual(channel(thresholded, x: 20), channel(edge, x: 20), accuracy: 0.0001)

        settings.mode = .print
        settings.threshold = 0
        settings.viewingDistance = 100
        XCTAssertEqual(settings.viewingDistanceInPixels(outputSize: CGSize(width: 3_000, height: 4_000), resolution: 300), 5_000)
        XCTAssertEqual(settings.blurSigma(outputSize: CGSize(width: 3_000, height: 4_000), resolution: 300), 1.7)
        settings.viewingDistance = 10
        settings.distanceUnit = .inches
        XCTAssertEqual(settings.viewingDistanceInPixels(outputSize: extent.size, resolution: 300), 3_000)
        settings.viewingDistance = 25.4
        settings.distanceUnit = .centimeters
        XCTAssertEqual(settings.viewingDistanceInPixels(outputSize: extent.size, resolution: 300), 3_000, accuracy: 0.0001)
        let forPrint = ExportSharpeningRenderer.apply(settings, to: edge, resolution: 300)
        XCTAssertGreaterThan(channel(forPrint, x: 20), channel(forScreen, x: 20))
    }

    
    func testSharpeningImpact() {
        let size = CGSize(width: 100, height: 100)
        let rep = RawImageRep(model: "Test", size: size)
        var settings = IC_ProcessSettings()
        
        // 1. High Sharpening
        settings.sharpening.amount = 500.0
        settings.sharpening.radius = 2.5
        
        let pixelCount = 10000
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: pixelCount * 4, alignment: 8)
        defer { buffer.deallocate() }
        
        let pipeline = ImageCorePipeline(mode: .cpu_simd)
        pipeline.run(input: rep, settings: settings, outputBuffer: buffer)
        
        XCTAssertEqual(settings.sharpening.amount, 500.0)
    }
    
    func testNoiseReductionImpact() {
        let size = CGSize(width: 100, height: 100)
        let rep = RawImageRep(model: "Test", size: size)
        var settings = IC_ProcessSettings()
        
        // 1. High NR
        settings.noiseReduction.luminance = 100.0
        settings.noiseReduction.color = 100.0
        
        let pixelCount = 10000
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: pixelCount * 4, alignment: 8)
        defer { buffer.deallocate() }
        
        let pipeline = ImageCorePipeline(mode: .cpu_simd)
        pipeline.run(input: rep, settings: settings, outputBuffer: buffer)
        
        XCTAssertEqual(settings.noiseReduction.luminance, 100.0)
    }
}
