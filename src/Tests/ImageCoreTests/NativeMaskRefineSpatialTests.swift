import CryptoKit
import Foundation
import XCTest
@testable import ImageCore

final class NativeMaskRefineSpatialTests: XCTestCase {
    private typealias Kernel = NativeMaskRefineSpatial

    func testOfflineOriginalSpatialGoldensIncludeRunningSumRounding() throws {
        let goldens: [(Float, String)] = [
            (1, "8c855d91a4d3f31aa411ace751dce7d5aece8413b641e41ed705d34e76c8221d"),
            (2, "5607f0b3edfd3d62449814cc6692676ea16e70270cec12f7a67dfe05f9875d36"),
            (3, "d6cf171f2d3e868d342c2e19f40c89ee365bb0e89f3ae330f0368f36345335f7"),
            (4, "32263862a9600ffd7d3a26f3b1c3ad57c9618ba6f549cab13d0b7ac08bc82dc7"),
            (5, "56207bb505ea8bcdef7f275e17f460247b8563540074ebe3d4ff601d95f914ac"),
            (7, "aecb0d9c835b1c94f0b5a8efd95ca87d7603952b559d8b65f5c73d72ebcbc2e4")
        ]
        for (radius, digest) in goldens {
            let plane = fixture(width: 17, height: 13, radius: radius)
            let output = try Kernel.box(plane, width: 17, height: 13, radius: radius)
            XCTAssertEqual(SHA256.hash(data: encode(output)).map { String(format: "%02x", $0) }.joined(), digest)
        }
    }

    func testCopyAndExplicitHaloAreNotSynthesizedOrModified() throws {
        let plane: [Float] = [1, -2, 3, 4, 5, 6]
        XCTAssertEqual(try Kernel.box(plane, width: 3, height: 2, radius: 0), plane)
        let padded = (0..<25).map(Float.init)
        XCTAssertEqual(try Kernel.box(padded, width: 3, height: 3, radius: 1),
                       [6, 7, 8, 11, 12, 13, 16, 17, 18])
        XCTAssertEqual(padded, (0..<25).map(Float.init))
    }

    func testInvalidInputsFailBeforeIntegerConversionOrIndexing() throws {
        for radius: Float in [.nan, .infinity, -1, 65] {
            XCTAssertThrowsError(try Kernel.box([0], width: 1, height: 1, radius: radius))
        }
        for width in [0, -1, Int.max] {
            XCTAssertThrowsError(try Kernel.box([], width: width, height: 1, radius: 1))
        }
        XCTAssertThrowsError(try Kernel.box([0], width: 3, height: 3, radius: 1))
        XCTAssertThrowsError(try Kernel.box([.nan], width: 1, height: 1, radius: 0))
        XCTAssertThrowsError(try Kernel.box([Float](repeating: .greatestFiniteMagnitude, count: 25),
                                          width: 3, height: 3, radius: 1))
    }

    func testIndependentFilterMatchesOriginalFloatBits() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let executable = environment["CAPTURE_NATIVE_REFINE_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_REFINE_REFERENCE for original spatial comparisons")
        }
        let library = try XCTUnwrap(environment["CAPTURE_NATIVE_IMAGECORE"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RefineSpatial-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (width, height) in [(1, 1), (3, 5), (4, 5), (17, 1), (17, 3), (17, 13), (24, 7), (25, 6), (37, 29), (510, 5)] {
            for radius: Float in [0, 0.0000005, 0.5, 1, 1.25, 1.9999995, 2, 3, 4, 4.5, 5, 7, 37.5, 64] {
                let plane = fixture(width: width, height: height, radius: radius)
                let input = root.appendingPathComponent("\(width)-\(height)-\(radius).in")
                let output = root.appendingPathComponent("\(width)-\(height)-\(radius).out")
                let source = encode(plane)
                try source.write(to: input)
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = [library, "box", input.path, output.path, String(width), String(height), String(radius)]
                let log = Pipe()
                process.standardOutput = log
                process.standardError = log
                try process.run()
                process.waitUntilExit()
                let message = String(data: log.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                XCTAssertEqual(process.terminationStatus, 0, message)
                guard process.terminationStatus == 0 else { continue }
                XCTAssertEqual(try Data(contentsOf: input), source)
                let actual = try Kernel.box(plane, width: width, height: height, radius: radius)
                XCTAssertEqual(encode(actual), try Data(contentsOf: output), "\(width)x\(height), radius=\(radius)")
            }
        }
    }

    func testPhysicalStrideAndOriginMatchNativeSecondPass() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let executable = environment["CAPTURE_NATIVE_REFINE_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_REFINE_REFERENCE for original layout comparisons")
        }
        let library = try XCTUnwrap(environment["CAPTURE_NATIVE_IMAGECORE"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RefineLayout-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (width, height) in [(17, 13), (25, 6), (500, 11)] {
            for radius: Float in [1, 2, 3, 5, 7, 37.5] {
                let halo = Int(radius.rounded(.up))
                let stride = width + 4 * halo
                let offset = 2 * halo * (stride + 1)
                var seed: UInt32 = 0x7ace5341
                let plane: [Float] = (0..<(stride * (3 * halo + height))).map { _ in
                    seed = seed &* 1664525 &+ 1013904223
                    return Float(Int32(bitPattern: seed)) / 65536
                }
                let input = root.appendingPathComponent("\(width)-\(radius).in")
                let output = root.appendingPathComponent("\(width)-\(radius).out")
                let source = encode(plane)
                try source.write(to: input)
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = [library, "box", input.path, output.path, String(width), String(height),
                                     String(radius), String(stride), String(offset)]
                let log = Pipe()
                process.standardOutput = log
                process.standardError = log
                try process.run()
                process.waitUntilExit()
                _ = log.fileHandleForReading.readDataToEndOfFile()
                XCTAssertEqual(process.terminationStatus, 0)
                guard process.terminationStatus == 0 else { continue }
                XCTAssertEqual(try Data(contentsOf: input), source)
                let actual = try Kernel.box(plane, width: width, height: height, radius: radius,
                                            stride: stride, offset: offset)
                XCTAssertEqual(encode(actual), try Data(contentsOf: output), "stride=\(stride), radius=\(radius)")
            }
        }
    }

    func testIndependentScratchAlignmentsMatchOriginalBits() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let executable = environment["CAPTURE_NATIVE_REFINE_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_REFINE_REFERENCE for scratch alignment comparisons")
        }
        let library = try XCTUnwrap(environment["CAPTURE_NATIVE_IMAGECORE"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RefineAlignment-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for radius: Float in [5, 5.5] {
            let halo = Int(radius.rounded(.up)), stride = 17 + 2 * halo
            let offset = halo * (stride + 1)
            let plane = fixture(width: 17, height: 13, radius: radius)
            let source = encode(plane)
            let input = root.appendingPathComponent("\(radius).in")
            try source.write(to: input)
            for lower in 0..<4 {
                for upper in 0..<4 {
                    let output = root.appendingPathComponent("\(radius)-\(lower)-\(upper).out")
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: executable)
                    process.arguments = [library, "box", input.path, output.path, "17", "13", String(radius),
                                         String(stride), String(offset), String(lower), String(upper)]
                    let log = Pipe()
                    process.standardOutput = log
                    process.standardError = log
                    try process.run()
                    process.waitUntilExit()
                    let message = String(data: log.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    XCTAssertEqual(process.terminationStatus, 0, message)
                    guard process.terminationStatus == 0 else { continue }
                    let actual = try Kernel.box(plane, width: 17, height: 13, radius: radius,
                                                stride: stride, offset: offset,
                                                destinationAlignment: (offset + lower) % 4,
                                                upperDestinationAlignment: (offset + upper) % 4)
                    XCTAssertEqual(encode(actual), try Data(contentsOf: output),
                                   "radius=\(radius), scratch shifts=\(lower),\(upper)")
                    XCTAssertEqual(try Data(contentsOf: input), source)
                }
            }
        }
    }

    private func fixture(width: Int, height: Int, radius: Float) -> [Float] {
        let halo = Int(radius.rounded(.up))
        var seed: UInt32 = 0x12345678
        return (0..<((width + 2 * halo) * (height + 2 * halo))).map { _ in
            seed = seed &* 1664525 &+ 1013904223
            return Float(seed >> 8) / 256
        }
    }

    private func encode(_ plane: [Float]) -> Data {
        var result = Data()
        for value in plane {
            var bits = value.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { result.append(contentsOf: $0) }
        }
        return result
    }
}
