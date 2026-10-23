import Foundation
import XCTest
@testable import ImageCore

final class NativeLumaRangeInteropTests: XCTestCase {
    func testOriginalCompleteLumaWithRawGuideAcrossScaleAndTileBoundaries() throws {
        try withOracle { oracle in
            let cases: [(Int, Int, Float, Float)] = [
                (1, 17, 3, 50), (17, 1, 8, 80), (17, 13, 7.5, 0.5), (17, 13, 15.5, 50),
                (17, 13, 31.5, 100), (17, 13, 100, 80), (17, 13, 300, 100),
                (65, 70, 3, 1), (65, 70, 16, 50), (65, 70, 300, 0),
                (257, 9, 8, 50), (513, 5, 16, 50), (17, 513, 32, 80), (513, 514, 3, 50)
            ]
            for (index, item) in cases.enumerated() {
                let (width, height, radius, sensitivity) = item
                let guide = rgb(width: width, height: height)
                let parameters = try NativeLumaRangeParameters(start: 60, end: 185, falloffStart: 10,
                    falloffEnd: 250, radius: radius, sensitivity: sensitivity, inverted: index % 2 == 0)
                let actual = try oracle.compute(guide: guide, width: width, height: height, parameters: parameters, complete: true)
                let expected = try NativeLumaRangeMask.computedMask(guideRGB16: guide, width: width, height: height, parameters: parameters)
                XCTAssertTrue(actual.pixels == expected.pixels,
                              "Native full Luma differs \(width)x\(height), radius=\(radius) sensitivity=\(sensitivity)")
                let id = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
                let cache = try XCTUnwrap(NativeMaskArchive(data: actual.archive).cachedLumaMask(for: id))
                XCTAssertEqual(cache.parameters, parameters)
                XCTAssertTrue(cache.raster.pixels == actual.pixels)
                let authored = try NativeMaskArchive.cachedLumaMasks([.init(id: id, raster: expected, parameters: parameters)])
                let reloaded = try oracle.compute(guide: [], width: width, height: height,
                    parameters: parameters, load: authored.serialized())
                XCTAssertTrue(reloaded.pixels == actual.pixels)
            }
        }
    }
    func testOriginalCompleteRasterStagesStartWithNativeBranchBoundaries() throws {
        try withOracle { oracle in
            for (radius, sensitivity): (Float, Float) in [
                (0, 50), (0.01, 50), (0.011, 50), (0.49, 50), (0.5, 50),
                (1, 0), (1, 0.499), (1, 0.5), (1, 50), (1, 100), (3, 50), (8, 80)
            ] {
                let guide = rgb(width: 7, height: 5)
                let parameters = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0,
                    falloffEnd: 255, radius: radius, sensitivity: sensitivity, inverted: true)
                let actual = try oracle.compute(guide: guide, width: 7, height: 5, parameters: parameters, complete: true)
                let expected = try NativeLumaRangeMask.computedMask(guideRGB16: guide, width: 7, height: 5, parameters: parameters)
                XCTAssertTrue(actual.pixels == expected.pixels,
                    "Native full Luma differs radius \(radius) sensitivity \(sensitivity): \(Array(zip(actual.pixels, expected.pixels).enumerated().filter { $0.element.0 != $0.element.1 }.prefix(12)))")
                let cache = try XCTUnwrap(NativeMaskArchive(data: actual.archive).cachedLumaMask(
                    for: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!))
                XCTAssertEqual(cache.parameters, parameters)
                XCTAssertTrue(cache.raster.pixels == actual.pixels)
            }
        }
    }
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
                        let archive = try NativeMaskArchive(data: actual.archive)
                        let mask = try XCTUnwrap(archive.cachedLumaMask(for: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!))
                        XCTAssertEqual(mask.parameters, parameters)
                        XCTAssertTrue(mask.raster.pixels == actual.pixels)
                        XCTAssertEqual(archive.serialized(), actual.archive)
                    }
                }
            }
        }
    }

    func testOriginalReloadsIndependentlyAuthoredLumaCachesAndRawPadding() throws {
        try withOracle { oracle in
            for (width, height) in [(3, 2), (8, 8), (65, 70), (259, 65)] {
                let guide = rgb(width: width, height: height)
                for inverted in [false, true] {
                    var data = try NativeLumaRangeParameters(start: 60, end: 190, falloffStart: 0,
                        falloffEnd: 255, radius: 7.25, sensitivity: 83, inverted: inverted).data
                    data.replaceSubrange(25..<28, with: [0x12, 0x34, 0x56])
                    let parameters = try NativeLumaRangeParameters(data: data)
                    let original = try oracle.compute(guide: guide, width: width, height: height, parameters: parameters)
                    let mask = try XCTUnwrap(NativeMaskArchive(data: original.archive).cachedLumaMask(
                        for: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!))
                    let authored = try NativeMaskArchive.cachedLumaMasks([mask])
                    let reloaded = try oracle.compute(guide: [], width: width, height: height, parameters: parameters, load: authored.serialized())
                    XCTAssertTrue(reloaded.pixels == original.pixels)
                    XCTAssertEqual(try NativeMaskArchive(data: reloaded.archive).cachedLumaMask(for: mask.id), mask)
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
                let sample = UInt16(value)
                return [sample, sample, sample, sample, 0, 0, 0, sample, 0, 0, 0, sample]
            }
            for inverted in [false, true] {
                let parameters = try NativeLumaRangeParameters(start: 63.625, end: 193.125, falloffStart: -0.25,
                                                               falloffEnd: 257.875, inverted: inverted)
                let expected = try NativeLumaRangeMask.thresholdMask(guideRGB16: guide, width: 1024, height: 256, parameters: parameters)
                XCTAssertTrue(try oracle.compute(guide: guide, width: 1024, height: 256, parameters: parameters).pixels == expected.pixels)
            }
        }
    }

    func testOriginalSelectsImmutableCopiedLumaRootInSharedPack() throws {
        try withOracle { oracle in
            let first = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
            let second = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
            let third = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
            let guide = rgb(width: 65, height: 70)
            let parameters = try NativeLumaRangeParameters(start: 40, end: 180, falloffStart: 0, falloffEnd: 255, inverted: true)
            let raster = try NativeLumaRangeMask.thresholdMask(guideRGB16: guide, width: 65, height: 70, parameters: parameters)
            let name = Data("{\"MaskGenerator\":\"AISubject\"}".utf8)
            let original = try NativeMaskArchive.cachedLumaMasks([
                .init(id: first, raster: .init(width: 65, height: 70, pixels: Array(repeating: 0, count: 65 * 70)),
                      parameters: NativeLumaRangeParameters(start: 0, end: 255, falloffStart: 0, falloffEnd: 255)),
                .init(id: second, raster: raster, parameters: parameters, nameData: name)
            ])
            let bytes = original.serialized()
            let copied = try original.copyingMask(second, to: third, nameData: Data([0, 255]))
            for (id, expected, params) in [(second, raster, parameters), (third, raster, parameters)] {
                let reloaded = try oracle.compute(guide: [], width: 65, height: 70, parameters: params,
                                                 load: copied.serialized(), selection: id)
                XCTAssertTrue(reloaded.pixels == expected.pixels)
                XCTAssertEqual(try NativeMaskArchive(data: reloaded.archive).cachedLumaMask(for: id), try copied.cachedLumaMask(for: id))
            }
            let firstParameters = try XCTUnwrap(original.lumaRangeParameters(for: first))
            let originalReload = try oracle.compute(guide: [], width: 65, height: 70, parameters: firstParameters,
                                                   load: copied.serialized(), selection: first)
            XCTAssertTrue(originalReload.pixels.allSatisfy { $0 == 0 })
            XCTAssertEqual(original.serialized(), bytes)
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

        func compute(guide: [UInt16], width: Int, height: Int, parameters: NativeLumaRangeParameters,
                     load: Data? = nil, selection: UUID? = nil, complete: Bool = false) throws -> (pixels: [UInt8], archive: Data) {
            let name = UUID().uuidString
            let source = root.appendingPathComponent(name + ".rgb16")
            let params = root.appendingPathComponent(name + ".params")
            let output = root.appendingPathComponent(name + ".comask")
            let gray8 = root.appendingPathComponent(name + ".gray8")
            let bytes = load ?? Data(guide.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] })
            try bytes.write(to: source)
            try parameters.data.write(to: params)
            for url in [source, params] { try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: url.path) }
            let process = Process(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = [library, load == nil ? (complete ? "compute" : "draw") : "load", source.path, "\(width)", "\(height)", params.path, output.path, gray8.path]
            if let selection { process.arguments?.append("uuid=\(selection.uuidString)") }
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
