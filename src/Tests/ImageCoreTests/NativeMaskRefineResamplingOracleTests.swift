import Foundation
import XCTest
@testable import ImageCore

/// Opt-in characterization of the original ICPP dispatcher, not just BASE/REF.
/// Compile resize.cpp separately with the original Frameworks directory as an
/// LC_RPATH. Set CAPTURE_NATIVE_RESIZE_REFERENCE to that executable and
/// CAPTURE_NATIVE_IMAGECORE to the UUID-inspected arm64 ImageCore library.
final class NativeMaskRefineResamplingOracleTests: XCTestCase {
    private typealias Kernel = NativeMaskRefineResampling

    private struct Geometry {
        let width: Int
        let height: Int
        let destinationWidth: Int
        let destinationHeight: Int

        init(_ width: Int, _ height: Int, _ destinationWidth: Int, _ destinationHeight: Int) {
            self.width = width
            self.height = height
            self.destinationWidth = destinationWidth
            self.destinationHeight = destinationHeight
        }

        var arguments: [String] { [width, height, destinationWidth, destinationHeight].map(String.init) }
        var label: String { "\(width)x\(height)->\(destinationWidth)x\(destinationHeight)" }
        var paddedCount: Int { (width + 2) * (height + 2) }
    }

    private struct Oracle {
        let executable: String
        let library: String
    }

    func testSignedFloatBitsAcrossIdentityShortcutOddDownsamplesAndUpscaleTails() throws {
        let oracle = try reference()
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        for width in 1...33 {
            for geometry in tailGeometries(width) {
                try compareFloat(floatSamples(geometry.paddedCount), geometry, oracle: oracle, root: root)
            }
        }
    }

    func testRGB16ExtremesAcrossIdentityShortcutOddDownsamplesAndUpscaleTails() throws {
        let oracle = try reference()
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        for width in 1...33 {
            for geometry in tailGeometries(width) {
                try compareRGB(rgbSamples(geometry.paddedCount * 3), geometry, oracle: oracle, root: root)
            }
        }
    }

    func testActualRefineRatiosAndDirectScalesTwoFourEight() throws {
        let oracle = try reference()
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let geometries = [
            Geometry(37, 29, 18, 14), Geometry(37, 29, 9, 7), Geometry(71, 65, 8, 8),
            Geometry(133, 125, 33, 31), Geometry(11, 9, 45, 37),
            Geometry(4, 4, 1, 1), Geometry(8, 8, 1, 1)
        ]
        for geometry in geometries {
            try compareFloat(floatSamples(geometry.paddedCount), geometry, oracle: oracle, root: root)
            try compareRGB(rgbSamples(geometry.paddedCount * 3), geometry, oracle: oracle, root: root)
        }
        let up = Geometry(11, 9, 45, 37)
        var haloSignal: [Float] = []
        for _ in -1...9 {
            for x in -1...11 { haloSignal.append(Float(4 * x)) }
        }
        try compareFloat(haloSignal, up, oracle: oracle, root: root)
    }

    func testRoundingAssociationsSignedZeroAndSubnormalsAgainstOriginal() throws {
        let oracle = try reference()
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let orderBits: [UInt32] = [
            0x47062203, 0x47880e2a, 0x46d2c2fa,
            0xc7808072, 0xc7af6660, 0x47bb76d7,
            0xc688ef58, 0x4561d0e7, 0xc7987ce2
        ]
        let general = Geometry(3, 3, 2, 2)
        var plane = [Float](repeating: 0, count: general.paddedCount)
        for y in 0..<3 {
            for x in 0..<3 { plane[(y + 1) * 5 + x + 1] = Float(bitPattern: orderBits[y * 3 + x]) }
        }
        try compareFloat(plane, general, oracle: oracle, root: root)
        let half = Geometry(2, 2, 1, 1)
        let halfFixtures: [[Float]] = [
            [1e20, 1, -1e20, 1], [Float](repeating: .leastNonzeroMagnitude, count: 4),
            [-Float.zero, -Float.zero, -Float.zero, -Float.zero]
        ]
        for values in halfFixtures {
            var padded = [Float](repeating: 0, count: half.paddedCount)
            for y in 0..<2 {
                for x in 0..<2 { padded[(y + 1) * 4 + x + 1] = values[y * 2 + x] }
            }
            try compareFloat(padded, half, oracle: oracle, root: root)
        }
        var tiedRGB = [UInt16](repeating: 0, count: general.paddedCount * 3)
        let samples: [UInt16] = [0, 2, 8, 0, 0, 8, 0, 0, 8]
        for y in 0..<3 {
            for x in 0..<3 {
                let index = ((y + 1) * 5 + x + 1) * 3
                tiedRGB[index] = samples[y * 3 + x]
                tiedRGB[index + 1] = samples[y * 3 + x] + 100
                tiedRGB[index + 2] = 65535
            }
        }
        try compareRGB(tiedRGB, general, oracle: oracle, root: root)
    }

    func testDiagnosticRejectsBadInputAndProtectsExistingOutput() throws {
        let oracle = try reference()
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("input")
        let output = root.appendingPathComponent("protected")
        let geometry = Geometry(2, 2, 1, 1)
        let source = encode(floatSamples(geometry.paddedCount))
        let sentinel = Data("Protected output".utf8)
        try source.write(to: input)
        try sentinel.write(to: output)
        let protected = try run(oracle, mode: "float", input: input, output: output, dimensions: geometry.arguments)
        XCTAssertNotEqual(protected.status, 0, protected.log)
        XCTAssertEqual(try Data(contentsOf: output), sentinel)
        XCTAssertEqual(try Data(contentsOf: input), source)

        for position in 0..<4 {
            for invalid in ["0", "-1", "1025", "nan", "1x", "", "99999999999999999999999"] {
                var dimensions = geometry.arguments
                dimensions[position] = invalid
                try assertRejected(oracle, root: root, mode: "float", input: input, dimensions: dimensions)
            }
        }
        for mode in ["", "Float", "unknown"] {
            try assertRejected(oracle, root: root, mode: mode, input: input, dimensions: geometry.arguments)
        }
        // Gate rejects a library without the inspected ImageCore identity.
        let wrongLibrary = Oracle(executable: oracle.executable, library: "/usr/lib/libSystem.B.dylib")
        try assertRejected(wrongLibrary, root: root, mode: "float", input: input, dimensions: geometry.arguments)

        var nonfinite = floatSamples(geometry.paddedCount)
        for value in [Float.nan, .infinity, -.infinity] {
            nonfinite[0] = value // Halo is validated, not just the nominal region.
            try encode(nonfinite).write(to: input)
            try assertRejected(oracle, root: root, mode: "float", input: input, dimensions: geometry.arguments)
        }
        for invalid in [Data(source.dropLast()), source + Data([0]), Data()] {
            try invalid.write(to: input)
            try assertRejected(oracle, root: root, mode: "float", input: input, dimensions: geometry.arguments)
        }
        let rgb = encode(rgbSamples(geometry.paddedCount * 3))
        for invalid in [Data(rgb.dropLast()), rgb + Data([0])] {
            try invalid.write(to: input)
            try assertRejected(oracle, root: root, mode: "rgb16", input: input, dimensions: geometry.arguments)
        }
    }

    private func tailGeometries(_ width: Int) -> [Geometry] {
        [
            Geometry(width, 5, width, 5), Geometry(2 * width, 10, width, 5),
            Geometry(4 * width + 1, 21, width, 5), Geometry(8 * width + 1, 41, width, 5),
            Geometry(max(1, width / 2 + 1), 3, width, 7)
        ]
    }

    private func compareFloat(_ source: [Float], _ geometry: Geometry, oracle: Oracle, root: URL) throws {
        let actual = try Kernel.resizeFloat(
            source, sourceWidth: geometry.width, sourceHeight: geometry.height,
            sourceStride: geometry.width + 2, sourceOffset: geometry.width + 3,
            destinationWidth: geometry.destinationWidth, destinationHeight: geometry.destinationHeight
        )
        try compare(encode(source), actual: encode(actual), mode: "float", geometry: geometry, oracle: oracle, root: root)
    }

    private func compareRGB(_ source: [UInt16], _ geometry: Geometry, oracle: Oracle, root: URL) throws {
        let actual = try Kernel.resizeRGB16(
            source, sourceWidth: geometry.width, sourceHeight: geometry.height,
            sourceStride: (geometry.width + 2) * 3, sourceOffset: (geometry.width + 3) * 3,
            destinationWidth: geometry.destinationWidth, destinationHeight: geometry.destinationHeight
        )
        try compare(encode(source), actual: encode(actual), mode: "rgb16", geometry: geometry, oracle: oracle, root: root)
    }

    private func compare(_ source: Data, actual: Data, mode: String, geometry: Geometry, oracle: Oracle, root: URL) throws {
        let identifier = UUID().uuidString
        let input = root.appendingPathComponent(identifier + ".input")
        let output = root.appendingPathComponent(identifier + ".output")
        try source.write(to: input)
        let result = try run(oracle, mode: mode, input: input, output: output, dimensions: geometry.arguments)
        XCTAssertEqual(result.status, 0, "\(mode) \(geometry.label): \(result.log)")
        XCTAssertEqual(try Data(contentsOf: input), source)
        guard result.status == 0 else { return }
        XCTAssertTrue(result.log.contains("input=unchanged guards=unchanged"), result.log)
        let expected = try Data(contentsOf: output)
        XCTAssertEqual(actual, expected, "All scalar bits: \(mode) \(geometry.label); \(result.log)")
    }

    private func assertRejected(_ oracle: Oracle, root: URL, mode: String, input: URL, dimensions: [String]) throws {
        let output = root.appendingPathComponent("rejected-" + UUID().uuidString)
        let source = try Data(contentsOf: input)
        let result = try run(oracle, mode: mode, input: input, output: output, dimensions: dimensions)
        XCTAssertNotEqual(result.status, 0, result.log)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertEqual(try Data(contentsOf: input), source)
    }

    private func floatSamples(_ count: Int) -> [Float] {
        var seed: UInt32 = 0x51f7a20c
        let divisors: [Float] = [1, 32, 128, 1024]
        return (0..<count).map { index in
            seed = seed &* 1664525 &+ 1013904223
            let signed = Float(Int32(bitPattern: seed))
            return signed / divisors[index % divisors.count]
        }
    }

    private func rgbSamples(_ count: Int) -> [UInt16] {
        var seed: UInt32 = 0xf17e203c
        let extremes: [UInt16] = [0, 1, 2, 32767, 32768, 65534, 65535]
        return (0..<count).map { index in
            seed = seed &* 1664525 &+ 1013904223
            return index.isMultiple(of: 2) ? UInt16(truncatingIfNeeded: seed >> 8) : extremes[index % extremes.count]
        }
    }

    private func encode(_ samples: [Float]) -> Data {
        var data = Data()
        for sample in samples {
            var bits = sample.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }
        return data
    }

    private func encode(_ samples: [UInt16]) -> Data {
        var data = Data()
        for sample in samples {
            var bits = sample.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }
        return data
    }

    private func reference() throws -> Oracle {
        let environment = ProcessInfo.processInfo.environment
        guard let executable = environment["CAPTURE_NATIVE_RESIZE_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_RESIZE_REFERENCE for isolated native resize comparisons")
        }
        return Oracle(executable: executable, library: try XCTUnwrap(environment["CAPTURE_NATIVE_IMAGECORE"]))
    }

    private func workspace() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NativeResize-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func run(_ oracle: Oracle, mode: String, input: URL, output: URL, dimensions: [String]) throws -> (status: Int32, log: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: oracle.executable)
        process.arguments = [oracle.library, mode, input.path, output.path] + dimensions
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let outputData = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: outputData, encoding: .utf8) ?? "")
    }
}
