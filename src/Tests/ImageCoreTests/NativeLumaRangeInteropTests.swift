import Foundation
import XCTest
@testable import ImageCore

final class NativeLumaRangeInteropTests: XCTestCase {
    func testOriginalRGB16ThresholdsAcrossTileEdgesAndInversion() throws {
        try withOracle { oracle in
            let handles: [[Float]] = [
                [0, 255, 0, 255], [64, 192, 0, 255], [100, 100, 100, 100],
                [64, 192, 63.9, 192.1], [64, 192, 63.89, 192.11],
                [200, 30, 240, -12], [-100, 320, -120, 350],
                [127.5, 255, -127.5, 510]
            ]
            for (width, height) in [(1, 1), (3, 5), (4, 2), (7, 3), (255, 63), (256, 64), (257, 65), (259, 66), (260, 67), (513, 129)] {
                let guide = rgb(width: width, height: height)
                for (index, values) in handles.enumerated() {
                    for inverted in [false, true] {
                        let parameters = try NativeLumaRangeParameters(start: values[0], end: values[1],
                            falloffStart: values[2], falloffEnd: values[3], radius: Float(index),
                            sensitivity: Float(index * 12), inverted: inverted)
                        let expected = try NativeLumaRangeMask.thresholdMask(guideRGB16: guide, width: width, height: height, parameters: parameters)
                        let actual = try oracle.compute(guide: guide, width: width, height: height, parameters: parameters)
                        XCTAssertTrue(actual.pixels == expected.pixels, "Native mismatch \(width)x\(height) handles=\(index) inverted=\(inverted)")
                    }
                }
            }
        }
    }

    func testOriginalHalfIntegerInversionDistinguishesSIMDAndScalarTiles() throws {
        try withOracle { oracle in
            let parameters = try NativeLumaRangeParameters(start: 127.5, end: 255, falloffStart: -127.5,
                                                           falloffEnd: 510, inverted: true)
            for width in [1, 3, 4, 7, 256, 257, 258, 259, 260, 513] {
                let guide = [UInt16](repeating: 0, count: width * 3)
                let expected = try NativeLumaRangeMask.thresholdMask(guideRGB16: guide, width: width, height: 1, parameters: parameters)
                XCTAssertEqual(try oracle.compute(guide: guide, width: width, height: 1, parameters: parameters).pixels, expected.pixels)
            }
        }
    }

    func testOriginalEveryGray16AndChromaticSample() throws {
        try withOracle { oracle in
            let guide: [UInt16] = (0..<65536).flatMap { value in
                switch value % 4 {
                case 0: return [UInt16(value), UInt16(value), UInt16(value)]
                case 1: return [UInt16(value), 0, 0]
                case 2: return [0, UInt16(value), 0]
                default: return [0, 0, UInt16(value)]
                }
            }
            for inverted in [false, true] {
                let parameters = try NativeLumaRangeParameters(start: 63.625, end: 193.125, falloffStart: -0.25,
                                                               falloffEnd: 257.875, inverted: inverted)
                let expected = try NativeLumaRangeMask.thresholdMask(guideRGB16: guide, width: 1024, height: 64, parameters: parameters)
                XCTAssertTrue(try oracle.compute(guide: guide, width: 1024, height: 64, parameters: parameters).pixels == expected.pixels)
            }
        }
    }

    private func rgb(width: Int, height: Int) -> [UInt16] {
        (0..<(width * height)).flatMap { index -> [UInt16] in
            if index % 17 == 0 { return [0, 0, 0] }
            if index % 19 == 0 { return [65535, 65535, 65535] }
            return (0..<3).map { channel in UInt16(truncatingIfNeeded: index * 8191 + channel * 19997 + (index / width) * 173) }
        }
    }

    private func withOracle(_ body: (Oracle) throws -> Void) throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["CAPTURE_NATIVE_LUMA_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_LUMA_REFERENCE for original Luma Range comparisons")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NativeLuma-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(Oracle(executable: executable, library: XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"]), root: root))
    }

    private struct Oracle {
        let executable: String
        let library: String
        let root: URL

        func compute(guide: [UInt16], width: Int, height: Int, parameters: NativeLumaRangeParameters) throws -> (pixels: [UInt8], archive: Data) {
            let name = UUID().uuidString
            let source = root.appendingPathComponent(name + ".rgb16")
            let params = root.appendingPathComponent(name + ".params")
            let output = root.appendingPathComponent(name + ".comask")
            let gray8 = root.appendingPathComponent(name + ".gray8")
            let bytes = Data(guide.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] })
            try bytes.write(to: source)
            try parameters.data.write(to: params)
            for url in [source, params] { try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: url.path) }
            let process = Process(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = [library, "draw", source.path, "\(width)", "\(height)", params.path, output.path, gray8.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            try process.run()
            let diagnostics = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, String(decoding: diagnostics, as: UTF8.self))
            XCTAssertEqual(try Data(contentsOf: source), bytes)
            XCTAssertEqual(try Data(contentsOf: params), parameters.data)
            let pixels = Array(try Data(contentsOf: gray8))
            XCTAssertEqual(pixels.count, width * height)
            return (pixels, try Data(contentsOf: output))
        }
    }
}
