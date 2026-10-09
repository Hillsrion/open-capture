import CryptoKit
import Darwin
import Foundation
import XCTest
@testable import ImageCore

/// Genuine CDrawBuf::Refine pixels, not the distinct static CRefineMask::Run entry.
final class NativeDrawingMaskSparseRefineTests: XCTestCase {
    private struct Golden {
        let width: Int
        let height: Int
        let radius: Float
        let sha256: String

        var label: String { "\(width)x\(height) radius=\(radius)" }
    }

    // Original sparse oracle evidence: native-sparse-cases-wp2tsh5l/manifest.json.
    // Frozen here so offline tests do not depend on temporary files or Swift-derived goldens.
    private let goldens: [Golden] = [
        .init(width: 3, height: 5, radius: 1, sha256: "304c80c7540faafa94cbca964e7a988111f44aa3d671a66b9b61f5699c7809f0"),
        .init(width: 3, height: 5, radius: 8, sha256: "93106b64c491b524fdb3e052d47a034a650335acf6e56e59f370c878e309e443"),
        .init(width: 3, height: 5, radius: 16, sha256: "27dfe7619050c360569159cd031d5588aa7638aa33a7b74eab60faa37a5553d3"),
        .init(width: 3, height: 5, radius: 32, sha256: "e59fe8934b220b77aa2230040a301213fd2f0f5f1c14b0dcea7591b0d05a8542"),
        .init(width: 3, height: 5, radius: 100, sha256: "4219620f19acc9c8fbfeef11feb718e7d1e67fc9e1cb9304485f9bd313cbaeff"),
        .init(width: 3, height: 5, radius: 300, sha256: "5ab405594abe0983a43f7c17187f9e083057774b74a553755530541271ab48a3"),
        .init(width: 1, height: 17, radius: 1, sha256: "941bd164c621c1b6e290f08ff9f8b1b23217339371575671c3fc2aacfa044040"),
        .init(width: 1, height: 17, radius: 8, sha256: "d9d2f542ff40338ecc2eaff993c49ee5a718cc99d7b132e636b56bd6358f0b33"),
        .init(width: 1, height: 17, radius: 32, sha256: "0a88111852095cae045340ea1f0b279944b2a756a213d9b50107d7489771e159"),
        .init(width: 17, height: 1, radius: 1, sha256: "941bd164c621c1b6e290f08ff9f8b1b23217339371575671c3fc2aacfa044040"),
        .init(width: 17, height: 1, radius: 8, sha256: "d9d2f542ff40338ecc2eaff993c49ee5a718cc99d7b132e636b56bd6358f0b33"),
        .init(width: 17, height: 1, radius: 32, sha256: "0a88111852095cae045340ea1f0b279944b2a756a213d9b50107d7489771e159"),
        .init(width: 131, height: 137, radius: 5, sha256: "a7e08d85e8b3b1eb7c751abcd0d4c3ac3336d6e7d5b48c84c2bba942abdf6379"),
        .init(width: 257, height: 9, radius: 8, sha256: "04894290dc6e15a5cc2410454dd2b44b17bdb559c05cbbe542b6a235cf8d4a82"),
        .init(width: 513, height: 5, radius: 16, sha256: "7b16699f076c2f772b529b1dfaac82bc51963686957d8fffd9b0431f9bc7ad73"),
        .init(width: 1025, height: 3, radius: 32, sha256: "d87cd0bd7c80942696ce8a433e42596a5c9e6f341413589c6bb7cbca7b826055"),
        // Radius 63 selects the 1024 core; 1025 columns cross its boundary.
        .init(width: 1025, height: 3, radius: 63, sha256: "970e82d9e575029d10214d0f1662889649aed8100f9eb88d3c3373af90d3c29b"),
    ]

    func testSparseDrawingSmallAndDownsampledGoldens() throws {
        let mask = NativeMaskArchive.Raster(width: 9, height: 9, pixels: (0..<81).map {
            (3...5).contains($0 % 9) && (3...5).contains($0 / 9) ? 255 : 0
        })
        let guide = [UInt16](repeating: 8192, count: 81 * 3)
        let goldens: [(Float, String)] = [
            (0, "a2cb4b9280b6747f8cec623a13d53a67dbbaab8d252564559c1bb0b216383527"),
            (1, "e5a41694e33542cd043d959cd678bec13e42e9bf8d2c4dc922bca0adcab8e212"),
            (3, "98cca6bfc009e8b3a920566f3a6f2a984b80c6da2e40e300b794cd4ad97d5489"),
            (8, "6485285ed5203815c813a97f7f1362a30f019d836662e4a2399a4253613452f0"),
            (32, "64c1d9362a94e121088408448fa594889becc0235552c3e454bb03fda319b04e")
        ]
        for (radius, expected) in goldens {
            let actual = try NativeDrawingMaskRefine.refineDrawing(mask, guideRGB16: guide, radius: radius)
            XCTAssertEqual(digest(actual.pixels), expected, "sparse radius=\(radius)")
        }
    }

    func testUniformNonzeroMaskIsNotAValidSparseShortcut() throws {
        let mask = NativeMaskArchive.Raster(width: 9, height: 9, pixels: [UInt8](repeating: 113, count: 81))
        let guide = [UInt16](repeating: 8192, count: 81 * 3)
        let actual = try NativeDrawingMaskRefine.refineDrawing(mask, guideRGB16: guide, radius: 8)
        XCTAssertEqual(digest(actual.pixels), "1a8abb8be997eb7ebe079df0c31bf7d5c58039b0b563cb49fb5291de9c1fd8da")
        XCTAssertNotEqual(actual, mask)
    }

    func testAllSeventeenOriginalSparseGoldensOffline() throws {
        XCTAssertEqual(goldens.count, 17)
        for golden in goldens {
            let (mask, guide) = fixture(golden)
            let actual = try NativeDrawingMaskRefine.refineDrawing(mask, guideRGB16: guide, radius: golden.radius)
            XCTAssertEqual(actual.width, golden.width, golden.label)
            XCTAssertEqual(actual.height, golden.height, golden.label)
            XCTAssertEqual(actual.pixels.count, golden.width * golden.height, golden.label)
            XCTAssertEqual(digest(actual.pixels), golden.sha256, golden.label)
            let (originalMask, originalGuide) = fixture(golden)
            XCTAssertEqual(mask, originalMask, golden.label)
            XCTAssertEqual(guide, originalGuide, golden.label)
        }
    }

    func testOptInOriginalSparseOracleMatchesEveryByteAndPreservesBothInputFiles() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let executable = environment["CAPTURE_NATIVE_SPARSE_REFINE_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_SPARSE_REFINE_REFERENCE for the original sparse oracle")
        }
        let library = try XCTUnwrap(environment["CAPTURE_NATIVE_IMAGECORE"])
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("NativeSparseRefine-\(UUID().uuidString)")
        // A newly created private directory owns every input/output; never reuse a caller's output path.
        try manager.createDirectory(at: root, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: root) }

        for (index, golden) in goldens.enumerated() {
            let (mask, guide) = fixture(golden)
            let maskBytes = Data(mask.pixels)
            var rgbBytes = Data()
            for channel in guide {
                rgbBytes.append(UInt8(truncatingIfNeeded: channel))
                rgbBytes.append(UInt8(truncatingIfNeeded: channel >> 8))
            }
            let input = root.appendingPathComponent("\(index).gray")
            let rgb = root.appendingPathComponent("\(index).rgb16le")
            let output = root.appendingPathComponent("\(index).out.gray")
            try maskBytes.write(to: input, options: .withoutOverwriting)
            try rgbBytes.write(to: rgb, options: .withoutOverwriting)
            XCTAssertFalse(manager.fileExists(atPath: output.path), golden.label)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = [library, "sparse", rgb.path, input.path, output.path,
                                 String(golden.width), String(golden.height), String(golden.radius)]
            // No pipe that could fill and deadlock the bounded child process.
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            let deadline = ProcessInfo.processInfo.systemUptime + 60
            while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            let timedOut = process.isRunning
            if timedOut {
                process.terminate()
                _ = Darwin.kill(process.processIdentifier, SIGKILL)
            }
            process.waitUntilExit()
            XCTAssertEqual(try Data(contentsOf: input), maskBytes, "Gray8 input mutated: \(golden.label)")
            XCTAssertEqual(try Data(contentsOf: rgb), rgbBytes, "RGB16 input mutated: \(golden.label)")
            XCTAssertFalse(timedOut, "Sparse oracle exceeded 60 seconds: \(golden.label)")
            guard !timedOut else { return }
            XCTAssertEqual(process.terminationReason, .exit, golden.label)
            XCTAssertEqual(process.terminationStatus, 0, golden.label)
            guard process.terminationReason == .exit, process.terminationStatus == 0 else { continue }

            let expected = try Data(contentsOf: output)
            XCTAssertEqual(expected.count, golden.width * golden.height, golden.label)
            XCTAssertEqual(digest(Array(expected)), golden.sha256, "Original oracle drift: \(golden.label)")
            let actual = try NativeDrawingMaskRefine.refineDrawing(mask, guideRGB16: guide, radius: golden.radius)
            XCTAssertEqual(actual.width, golden.width, golden.label)
            XCTAssertEqual(actual.height, golden.height, golden.label)
            // Data equality checks length AND every byte, unlike a truncated zip comparison.
            XCTAssertEqual(Data(actual.pixels), expected, golden.label)
        }
    }

    func testInvalidGeometryRejectsEvenOnTheCopyBranch() {
        let invalid: [NativeMaskArchive.Raster] = [
            .init(width: 0, height: 1, pixels: []),
            .init(width: 1, height: 0, pixels: []),
            .init(width: -1, height: 1, pixels: []),
            .init(width: 1, height: -1, pixels: []),
            .init(width: 2, height: 1, pixels: [13]),
            .init(width: 1, height: 1, pixels: [13, 201]),
            .init(width: Int.max, height: 2, pixels: []),
            .init(width: 2, height: Int.max, pixels: []),
            .init(width: 16385, height: 1, pixels: []),
            .init(width: 16384, height: 4097, pixels: [])
        ]
        for mask in invalid {
            for radius: Float in [0, 1] {
                XCTAssertThrowsError(try NativeDrawingMaskRefine.refineDrawing(mask, guideRGB16: [], radius: radius)) {
                    XCTAssertEqual($0 as? NativeDrawingMaskRefine.Failure, .invalidGeometry)
                }
            }
        }
    }

    func testInvalidGuideRejectsIncludingForAnAllZeroMask() {
        for pixels: [UInt8] in [[13, 201], [0, 0]] {
            let mask = NativeMaskArchive.Raster(width: 2, height: 1, pixels: pixels)
            for count in [0, 5, 7] {
                let guide = [UInt16](repeating: 8192, count: count)
                XCTAssertThrowsError(try NativeDrawingMaskRefine.refineDrawing(mask, guideRGB16: guide, radius: 1)) {
                    XCTAssertEqual($0 as? NativeDrawingMaskRefine.Failure, .invalidGuide)
                }
            }
        }
    }

    func testNaNAndOtherInvalidRadiiRejectBeforeGuideValidation() {
        let mask = NativeMaskArchive.Raster(width: 2, height: 1, pixels: [13, 201])
        for radius: Float in [.nan, .infinity, -.infinity, -1, 300.01, .greatestFiniteMagnitude] {
            XCTAssertThrowsError(try NativeDrawingMaskRefine.refineDrawing(mask, guideRGB16: [], radius: radius)) {
                XCTAssertEqual($0 as? NativeDrawingMaskRefine.Failure, .invalidRadius)
            }
        }
    }

    func testRadiusRoundedToZeroCopiesWithoutAGuide() throws {
        let mask = NativeMaskArchive.Raster(width: 2, height: 1, pixels: [13, 201])
        for radius: Float in [0, Float.leastNonzeroMagnitude, 0.49, Float(0.5).nextDown] {
            XCTAssertEqual(try NativeDrawingMaskRefine.refineDrawing(mask, guideRGB16: [], radius: radius), mask)
        }
        XCTAssertThrowsError(try NativeDrawingMaskRefine.refineDrawing(mask, guideRGB16: [], radius: 0.5)) {
            XCTAssertEqual($0 as? NativeDrawingMaskRefine.Failure, .invalidGuide)
        }
    }

    func testAllZeroMaskRemainsEmptyAcrossSparseScales() throws {
        let mask = NativeMaskArchive.Raster(width: 3, height: 5, pixels: [UInt8](repeating: 0, count: 15))
        let (_, guide) = fixture(goldens[0])
        for radius: Float in [1, 8, 16, 32, 100, 300] {
            XCTAssertEqual(try NativeDrawingMaskRefine.refineDrawing(mask, guideRGB16: guide, radius: radius), mask)
        }
    }

    private func fixture(_ golden: Golden) -> (NativeMaskArchive.Raster, [UInt16]) {
        // Reset for EVERY case. Consume all Gray8 draws before any RGB16 draw.
        var seed: UInt32 = 0x956fea31
        func random() -> UInt32 {
            seed = seed &* 1664525 &+ 1013904223
            return seed
        }
        let count = golden.width * golden.height
        let pixels = (0..<count).map { _ in UInt8(random() >> 24) }
        let guide = (0..<(count * 3)).map { _ in UInt16(random() >> 16) }
        return (.init(width: golden.width, height: golden.height, pixels: pixels), guide)
    }

    private func digest(_ pixels: [UInt8]) -> String {
        SHA256.hash(data: Data(pixels)).map { String(format: "%02x", $0) }.joined()
    }
}
