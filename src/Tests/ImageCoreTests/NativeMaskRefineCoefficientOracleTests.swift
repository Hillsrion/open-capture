import Foundation
import XCTest
@testable import ImageCore

final class NativeMaskRefineCoefficientOracleTests: XCTestCase {
    private typealias Kernel = NativeMaskRefineCoefficients

    func testIndependentFloat32FitMatchesOriginalBitsAcrossScalarVectorLanesAndTails() throws {
        let oracle = try reference()
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        for count in [1, 3, 4, 5, 7, 8, 9, 17, 33] {
            let rows = moments(count: count)
            let input = root.appendingPathComponent("\(count).moments")
            let output = root.appendingPathComponent("\(count).coefficients")
            let source = encode((0..<13).map { field in rows.map { $0[field] } })
            try source.write(to: input)
            XCTAssertEqual(try run(oracle, input: input, output: output, count: String(count)), 0)
            XCTAssertEqual(try Data(contentsOf: input), source)
            let expected = try Data(contentsOf: output)
            XCTAssertEqual(expected.count, count * 4 * MemoryLayout<Float>.size)
            let coefficients = try rows.map { values in
                try Kernel.fit(.init(meanRed: values[0], meanGreen: values[1], meanBlue: values[2], meanMask: values[3],
                                     meanRedRed: values[4], meanGreenGreen: values[5], meanBlueBlue: values[6],
                                     meanRedGreen: values[7], meanRedBlue: values[8], meanGreenBlue: values[9],
                                     meanRedMask: values[10], meanGreenMask: values[11], meanBlueMask: values[12]))
            }
            let actual = encode([coefficients.map(\.red), coefficients.map(\.green),
                                 coefficients.map(\.blue), coefficients.map(\.intercept)])
            // Compare all Float32 bits, not an epsilon or only fitted mask samples.
            XCTAssertEqual(actual, expected, "Native coefficient bits differ for count=\(count)")
            if count >= 4 {
                let vectorOutput = root.appendingPathComponent("\(count).simd-coefficients")
                XCTAssertEqual(try run(oracle, input: input, output: vectorOutput,
                                       count: String(count), mode: "coefficients-simd"), 0)
                XCTAssertEqual(try Data(contentsOf: vectorOutput), actual,
                               "Native SIMD coefficient bits differ for count=\(count)")
                XCTAssertEqual(try Data(contentsOf: input), source)
            }
        }
    }

    func testDiagnosticRejectsBadInputsAndNeverOverwritesExistingOutput() throws {
        let oracle = try reference()
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("moments")
        let output = root.appendingPathComponent("existing")
        let source = encode(moments(count: 1)[0].map { [$0] })
        let sentinel = Data("Protected output".utf8)
        try source.write(to: input)
        try sentinel.write(to: output)
        XCTAssertNotEqual(try run(oracle, input: input, output: output, count: "1"), 0)
        XCTAssertEqual(try Data(contentsOf: output), sentinel)
        XCTAssertEqual(try Data(contentsOf: input), source)
        for count in ["0", "1025", "nan", "1x", "99999999999999999999999"] {
            let destination = root.appendingPathComponent("bad-\(count)")
            XCTAssertNotEqual(try run(oracle, input: input, output: destination, count: count), 0)
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        }
        for invalid in [Data(source.dropLast()), source + Data([0]), encode([[Float.nan]] + [[Float]](repeating: [0], count: 12))] {
            try invalid.write(to: input)
            let destination = root.appendingPathComponent("invalid-\(UUID().uuidString)")
            XCTAssertNotEqual(try run(oracle, input: input, output: destination, count: "1"), 0)
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            XCTAssertEqual(try Data(contentsOf: input), invalid)
        }
    }

    private func moments(count: Int) -> [[Float]] {
        var seed: UInt32 = 0x51f7a20c
        func random() -> UInt32 {
            seed = seed &* 1664525 &+ 1013904223
            return seed
        }
        return (0..<count).map { point in
            var sums = [Float](repeating: 0, count: 13)
            for _ in 0..<16 {
                let divisor: UInt32 = point % 3 == 0 ? 256 : 1
                let r = point == 0 ? Float(8192) : Float((random() >> 16) / divisor)
                let g = point == 0 ? Float(16384) : Float((random() >> 16) / divisor)
                let b = point == 0 ? Float(32768) : Float((random() >> 16) / divisor)
                let p = point == 0 ? Float(128) : Float(random() >> 24)
                let raw = [r, g, b, p, r * r, g * g, b * b,
                           r * g, r * b, g * b, r * p, g * p, b * p]
                for field in sums.indices { sums[field] += raw[field] }
            }
            return sums.map { $0 / 16 }
        }
    }

    private func encode(_ planes: [[Float]]) -> Data {
        var data = Data()
        for plane in planes {
            for value in plane {
                var bits = value.bitPattern.littleEndian
                withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
            }
        }
        return data
    }

    private func reference() throws -> (String, String) {
        let environment = ProcessInfo.processInfo.environment
        guard let executable = environment["CAPTURE_NATIVE_REFINE_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_REFINE_REFERENCE for isolated original coefficient comparisons")
        }
        return (executable, try XCTUnwrap(environment["CAPTURE_NATIVE_IMAGECORE"]))
    }

    private func workspace() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NativeRefineFit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func run(_ oracle: (String, String), input: URL, output: URL, count: String,
                     mode: String = "coefficients") throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: oracle.0)
        process.arguments = [oracle.1, mode, input.path, output.path, count]
        let log = Pipe()
        process.standardOutput = log
        process.standardError = log
        try process.run()
        process.waitUntilExit()
        _ = log.fileHandleForReading.readDataToEndOfFile()
        return process.terminationStatus
    }
}
