import CoreGraphics
import CoreML
import XCTest
@testable import ImageCore

final class MatchLookAnalyzerTests: XCTestCase {
    func testRecoveredAdjustmentFlagLayout() {
        XCTAssertEqual(MatchLookAdjustmentOptions.contrast.rawValue, 0x0002)
        XCTAssertEqual(MatchLookAdjustmentOptions.brightness.rawValue, 0x0004)
        XCTAssertEqual(MatchLookAdjustmentOptions.saturation.rawValue, 0x0008)
        XCTAssertEqual(MatchLookAdjustmentOptions.hdrWhiteBlack.rawValue, 0x0010)
        XCTAssertEqual(MatchLookAdjustmentOptions.basicColorEdits.rawValue, 0x0020)
        XCTAssertEqual(MatchLookAdjustmentOptions.lumaCurve.rawValue, 0x0040)
        XCTAssertEqual(MatchLookAdjustmentOptions.colorChannelCurves.rawValue, 0x0080)
        XCTAssertEqual(MatchLookAdjustmentOptions.colorBalanceHMS.rawValue, 0x0100)
        XCTAssertEqual(MatchLookAdjustmentOptions.blackAndWhite.rawValue, 0x0200)
        XCTAssertEqual(MatchLookAdjustmentOptions.exposure.rawValue, 0x0400)
        XCTAssertEqual(MatchLookAdjustmentOptions.whiteBalance.rawValue, 0x0800)
        XCTAssertEqual(MatchLookAdjustmentOptions.hdrHighlightShadow.rawValue, 0x1000)
        XCTAssertEqual(MatchLookAdjustmentOptions.targetLevels.rawValue, 0x2000)
        XCTAssertEqual(MatchLookAdjustmentOptions.colorBalanceMaster.rawValue, 0x4000)
        XCTAssertEqual(MatchLookAdjustmentOptions.all.rawValue, 0x7ffe)
    }

    func testPreprocessorUsesRecoveredRGBNCHWNormalization() throws {
        let image = try makeImage(
            rgba: [
                255, 0, 127, 255,
                0, 255, 255, 255
            ],
            width: 2,
            height: 1
        )

        let prepared = try MatchLookImagePreprocessor.prepareImage(cgImage: image, targetSize: 2)
        let values = prepared.input.dataPointer.assumingMemoryBound(to: Float.self)
        let planeSize = 4

        XCTAssertEqual(values[0], 1, accuracy: 0.001)
        XCTAssertEqual(values[1], -1, accuracy: 0.001)
        XCTAssertEqual(values[planeSize], -1, accuracy: 0.001)
        XCTAssertEqual(values[planeSize + 1], 1, accuracy: 0.001)
        XCTAssertEqual(values[planeSize * 2], -0.003_921_569, accuracy: 0.001)
        XCTAssertEqual(values[planeSize * 2 + 1], 1, accuracy: 0.001)
    }

    func testRecoveredOutputRangesAndColorSlices() throws {
        let colorOutput = (0..<68).map { Float($0) / 100 }
        let result = try MatchLookAnalyzer.decode(
            exposureOutput: [0, 0.5, 1],
            brightnessOutput: [0.25, 0.75],
            colorOutput: colorOutput,
            blackAndWhiteOutput: [0.7, 0, 0.25, 0.5, 0.75, 1, 0.4]
        )

        XCTAssertEqual(result.exposureWhiteBalance?.exposure, -4)
        XCTAssertEqual(result.exposureWhiteBalance?.temperature, 0)
        XCTAssertEqual(result.exposureWhiteBalance?.tint, 100)
        XCTAssertEqual(result.brightnessContrast?.brightness, -25)
        XCTAssertEqual(result.brightnessContrast?.contrast, 25)

        let color = try XCTUnwrap(result.color)
        XCTAssertEqual(color.unusedModelPrefix, [0, 0.01, 0.02, 0.03, 0.04])
        XCTAssertEqual(color.highlightsShadows[0], -90, accuracy: 0.001)
        XCTAssertEqual(color.whitesBlacks[1], -84, accuracy: 0.001)
        XCTAssertEqual(color.targetLevels, [0.09, 0.1])
        XCTAssertEqual(color.colorBalanceMaster, [0.61, 0.62, 0.63])
        XCTAssertEqual(color.colorBalanceHMS[0], 0.64, accuracy: 0.001)
        XCTAssertEqual(color.colorBalanceHMS[8], 0.72, accuracy: 0.001)
        XCTAssertEqual(color.saturation, -54, accuracy: 0.001)
        XCTAssertEqual(color.basicColorEdits.count, 8)
        XCTAssertEqual(color.basicColorEdits[0].hue, -15.6, accuracy: 0.001)
        XCTAssertEqual(color.basicColorEdits[0].saturation, -40, accuracy: 0.001)
        XCTAssertEqual(color.basicColorEdits[0].lightness, -2.4, accuracy: 0.001)
        XCTAssertEqual(color.lumaCurve, Array(colorOutput[48..<53]))
        XCTAssertEqual(color.colorChannelCurves, Array(colorOutput[53..<68]))

        let blackAndWhite = try XCTUnwrap(result.blackAndWhite)
        XCTAssertEqual(blackAndWhite.enabledProbability, 0.7)
        XCTAssertEqual(blackAndWhite.colorSensitivities[0], -100)
        XCTAssertEqual(blackAndWhite.colorSensitivities[5], -20, accuracy: 0.001)
    }

    func testDecodeRejectsChangedModelContract() {
        XCTAssertThrowsError(try MatchLookAnalyzer.decode(exposureOutput: [0, 1])) { error in
            guard case let MatchLookAnalyzerError.invalidOutput(model, expected, actual) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(model, .exposure)
            XCTAssertEqual(expected, 3)
            XCTAssertEqual(actual, 2)
        }
    }

    func testBundledExposureModelRunsWithRecoveredInputContract() throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        let model = try MatchLookModel(variant: .exposure, configuration: configuration)
        let image = try MLMultiArray(shape: [1, 3, 384, 384], dataType: .float32)

        let output = try model.prediction(input: MatchLookModelInput(input: image)).output

        XCTAssertEqual(output.shape.map(\.intValue), [1, 3])
        XCTAssertTrue((0..<output.count).allSatisfy { (0...1).contains(output[$0].floatValue) })
    }

    func testColorGradingEngineAnalyzesReferenceOnceAndEveryTarget() throws {
        let referenceAnalysis = MatchLookAnalysis(
            exposureWhiteBalance: .init(exposure: 1, temperature: 200, tint: 3),
            brightnessContrast: nil,
            color: nil,
            blackAndWhite: nil
        )
        let targetAnalysis = MatchLookAnalysis(
            exposureWhiteBalance: .init(exposure: -1, temperature: -100, tint: 1),
            brightnessContrast: nil,
            color: nil,
            blackAndWhite: nil
        )
        let analyzer = StubMatchLookAnalyzer(results: ["reference": referenceAnalysis, "target": targetAnalysis])
        let engine = COColorGradingEngine(
            analyzer: analyzer,
            queue: DispatchQueue(label: "MatchLookAnalyzerTests")
        )
        let expectation = expectation(description: "transfer")

        engine.transferGrade(
            from: StubColorGradingTarget(id: "reference", path: "/reference"),
            to: [StubColorGradingTarget(id: "target", path: "/target")],
            options: [.exposure, .whiteBalance],
            impact: 1.5
        ) { result in
            do {
                let transfers = try result.get()
                XCTAssertEqual(transfers.count, 1)
                XCTAssertEqual(transfers[0].referenceAnalysis, referenceAnalysis)
                XCTAssertEqual(transfers[0].targetAnalysis, targetAnalysis)
                XCTAssertEqual(transfers[0].impact, 1)
                XCTAssertEqual(analyzer.analyzedPaths, ["/reference", "/target"])
            } catch {
                XCTFail("Unexpected transfer error: \(error)")
            }
            expectation.fulfill()
        }

        waitForExpectations(timeout: 1)
    }

    private func makeImage(rgba: [UInt8], width: Int, height: Int) throws -> CGImage {
        let provider = try XCTUnwrap(CGDataProvider(data: Data(rgba) as CFData))
        return try XCTUnwrap(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
    }
}

private final class StubMatchLookAnalyzer: MatchLookAnalyzing {
    private let results: [String: MatchLookAnalysis]
    private(set) var analyzedPaths: [String] = []

    init(results: [String: MatchLookAnalysis]) {
        self.results = results
    }

    func analyze(imageURL: URL, options: MatchLookAdjustmentOptions) throws -> MatchLookAnalysis {
        analyzedPaths.append(imageURL.path)
        guard let result = results[imageURL.lastPathComponent] else {
            throw MatchLookAnalyzerError.invalidImage
        }
        return result
    }

    func analyze(cgImage: CGImage, options: MatchLookAdjustmentOptions) throws -> MatchLookAnalysis {
        throw MatchLookAnalyzerError.invalidImage
    }
}

private struct StubColorGradingTarget: ColorGradingTarget {
    let variantUUID: String
    let colorGradingImage: CGImage? = nil
    let colorGradingImageURL: URL?

    init(id: String, path: String?) {
        variantUUID = id
        colorGradingImageURL = path.map { URL(fileURLWithPath: $0) }
    }
}
