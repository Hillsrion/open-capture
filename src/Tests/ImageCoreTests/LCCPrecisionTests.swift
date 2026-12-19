import Foundation
@testable import ImageCore
import RawSensorBridge
import XCTest

final class LCCPrecisionTests: XCTestCase {
    private let width = 6720, height = 4480
    private let gainCount = 53 * 36 * 2

    func testCalibrationPreservesStrideAndValidatesBothPassesBeforeExpansion() {
        let pitch = width + 5, count = pitch * height
        let gains = [UInt16](repeating: 40960, count: gainCount)
        var buffer = [UInt16](repeating: 513, count: count)
        let record: [UInt16] = [156, 58, 1, 1, 0, 0, 64, 64]
        let code: [UInt8] = [64]
        func apply(_ size: Int, _ words: Int, _ bytes: Int) -> Bool {
            OpenC1CalibrateEOSR16(&buffer, size, pitch, 2048, gains, gainCount,
                                  record, words, code, bytes)
        }
        XCTAssertFalse(apply(count - 6, 8, 1))
        XCTAssertFalse(apply(count, 7, 1))
        XCTAssertFalse(apply(count, 0, 1))
        XCTAssertFalse(apply(count, 8, 0))
        XCTAssertEqual(buffer[0], 513)
        buffer[width - 2] = 16383
        XCTAssertTrue(apply(count, 8, 1))
        XCTAssertEqual(buffer[0], 2058) // black + 4 * 1.25 * 2
        XCTAssertEqual(buffer[1], 2052)
        XCTAssertEqual(buffer[width - 2], 65535)
        XCTAssertEqual(buffer[count - 6], 2053)
        XCTAssertTrue((0..<height).allSatisfy { buffer[$0 * pitch + width] == 513 })
    }

    func testAutomaskAppliesUniformLightOnTheSensorGrid() throws {
        guard let directory = ProcessInfo.processInfo.environment["OPENC1_LCC_RECOVERY_FIXTURES"] else {
            throw XCTSkip("Set OPENC1_LCC_RECOVERY_FIXTURES to the detached EOS R and LCC directory.")
        }
        let root = URL(fileURLWithPath: directory)
        let model = try NativeLCCProfile(data: Data(contentsOf: root.appendingPathComponent("first.lcc"))).light
        func render(_ amount: Float) throws -> [UInt16] {
            var settings = IC_ProcessSettings()
            settings.lensCorrection.lccLightModel = model
            settings.lensCorrection.lccLightFalloffAmount = amount
            return try MaskRefineGuideRenderer.render(from: root.appendingPathComponent("target.CR3"),
                settings: settings, width: width, height: height, destination: .automask20).rgb16
        }
        let before = try autoreleasepool { try render(0) }
        let after = try autoreleasepool { try render(100) }
        var measured = 0, different = 0, tooFar = 0
        for y in stride(from: 12, to: height, by: 149) {
            var row = [Float](repeating: 0, count: width)
            XCTAssertTrue(OpenC1LCCLightTile(&row, width, 0, Int32(y), Int32(width), 1,
                                             model.words, model.words.count, Int32(model.columns), Int32(model.rows),
                                             Int32(model.step), Int32(model.left), Int32(model.top), 100))
            for x in stride(from: 15, to: width, by: 137) {
                let i = (y * width + x) * 3 + 1
                guard before[i] > 128, before[i] < UInt16.max else { continue }
                let predicted = min(65535, Float(before[i]) * row[x])
                measured += 1
                if before[i] != after[i] { different += 1 }
                // The neutral guide has already truncated its fractional code.
                if abs(predicted - Float(after[i])) > ceil(row[x]) + 1 { tooFar += 1 }
            }
        }
        print("Automask light samples", measured, "different", different, "outside rounding", tooFar)
        XCTAssertGreaterThan(different, 500)
        XCTAssertEqual(tooFar, 0)
    }

    func testDemosaicPreservesFractionalRedSamplesAndUnityIsNeutral() throws {
        guard let directory = ProcessInfo.processInfo.environment["CAPTURE_LENS_FIXTURES"] else {
            throw XCTSkip("Set CAPTURE_LENS_FIXTURES to the detached EOS R fixture directory.")
        }
        let root = URL(fileURLWithPath: directory)
        let count = width * height
        let target = root.appendingPathComponent("2420.CR3").path
        var plane = [UInt16](repeating: 0, count: count)
        var black: UInt16 = 0
        XCTAssertTrue(OpenC1ReadEOSRBayerMosaic(target, nil, 0, &plane, count, &black))
        // On this image all four channels have a black level of 2048.
        XCTAssertEqual(black, 8192)
        var result = [UInt16](repeating: 0, count: 4 * count)
        let gains = [UInt16](repeating: 40960, count: gainCount)
        XCTAssertTrue(OpenC1DevelopEOSRWithLCC(target, nil, 0, &result, 4 * count, gains, gainCount,
                                             nil, 0, nil, 0))
        var fractional = 0, mismatches = 0, maximum = 0
        // At red CFA sites AHD keeps the measured value. A gain of 5/4
        // turns each input code above black into exactly five 16-bit steps.
        for y in stride(from: 16, to: height - 16, by: 16) {
            for x in stride(from: 16, to: width - 16, by: 16) {
                let i = y * width + x
                let signal = (Int(plane[i]) - Int(black)) / 4
                guard signal > 0, signal < 11000, signal % 4 != 0 else { continue }
                fractional += 1
                let expanded = Int(Float(5 * signal) * (Float(65535) / Float(57340)))
                let expected = (expanded * 14335 + 8191) / 16383
                let delta = abs(expected - Int(result[4 * i]))
                if delta > 0 { mismatches += 1 }
                maximum = max(maximum, delta)
            }
        }
        print("EOS R red sites", fractional, "unequal", mismatches, "maximum", maximum)
        XCTAssertGreaterThan(fractional, 50000)
        XCTAssertEqual(mismatches, 0)
        XCTAssertEqual(maximum, 0)

        // This second sample has different pedestals on the four planes.
        let other = root.appendingPathComponent("2310.CR3").path
        var neutral = [UInt16](repeating: 0, count: 4 * count)
        XCTAssertTrue(OpenC1DevelopEOSRCameraRGB(other, nil, 0, &neutral, 4 * count))
        let unity = [UInt16](repeating: 32768, count: gainCount)
        let data = try Data(contentsOf: URL(fileURLWithPath: other))
        let ok = data.withUnsafeBytes { bytes in
            OpenC1DevelopEOSRWithLCC(nil, bytes.baseAddress, bytes.count, &result, 4 * count,
                                     unity, gainCount, nil, 0, nil, 0)
        }
        XCTAssertTrue(ok)
        XCTAssertTrue(neutral == result)
    }
}
