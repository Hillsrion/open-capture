import Foundation
import XCTest
@testable import ImageCore

final class NativeParametricMaskTests: XCTestCase {
    private let seed = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!

    func testAllOriginalProceduralArchivesRoundTripAndMatchEveryPixel() throws {
        XCTAssertEqual(NativeParametricMaskFixture.goldens.count, 14)
        for golden in NativeParametricMaskFixture.goldens {
            let archive = try NativeMaskArchive(data: golden.archive)
            XCTAssertEqual(archive.serialized(), golden.archive, golden.name)
            let raster = try archive.raster(for: seed)
            XCTAssertEqual(raster.width, golden.width, golden.name)
            XCTAssertEqual(raster.height, golden.height, golden.name)
            XCTAssertEqual(raster.pixels, golden.pixels, golden.name)
            let newID = UUID()
            let clone = try archive.cloningMaskIDs { newID }
            XCTAssertEqual(try clone.archive.raster(for: newID), raster, golden.name)
            XCTAssertEqual(archive.serialized(), golden.archive, golden.name)
        }
    }

    func testMalformedProceduralParametersFailBeforeAllocationOrNumericTraps() throws {
        let evaluate: [(Int, (Data) throws -> [UInt8])] = [
            (20, { try NativeParametricMaskRasterizer.linear(parameters: $0, width: 3, height: 2) }),
            (32, { try NativeParametricMaskRasterizer.radial(parameters: $0, width: 3, height: 2) }),
            (4, { try NativeParametricMaskRasterizer.constant(parameters: $0, width: 3, height: 2) })
        ]
        for (length, operation) in evaluate {
            for size in 0..<length { XCTAssertThrowsError(try operation(Data(repeating: 0, count: size))) }
            XCTAssertThrowsError(try operation(Data(repeating: 0, count: length + 1)))
            for value: UInt32 in [Float.nan.bitPattern, Float.infinity.bitPattern, (-Float.infinity).bitPattern] {
                var bytes = Data(repeating: 0, count: length)
                bytes.replaceSubrange(0..<4, with: words([value]))
                XCTAssertThrowsError(try operation(bytes))
            }
        }
        let parameters = NativeParametricMaskFixture.goldens[0].parameters
        XCTAssertThrowsError(try NativeParametricMaskRasterizer.linear(parameters: parameters, width: 3, height: 2, maximumPixels: 5))
        XCTAssertThrowsError(try NativeParametricMaskRasterizer.linear(parameters: parameters, width: 0, height: 2))
        XCTAssertThrowsError(try NativeParametricMaskRasterizer.linear(parameters: parameters, width: 3, height: 2, originX: Int.max))
        let archive = try NativeMaskArchive(data: NativeParametricMaskFixture.goldens[0].archive)
        XCTAssertThrowsError(try archive.raster(for: seed, maximumPixels: 220))
    }

    func testChangingProceduralCoverageMakesADrawingAndPreservesOtherRoots() throws {
        for golden in NativeParametricMaskFixture.goldens {
            let archive = try NativeMaskArchive(data: golden.archive)
            let original = try archive.raster(for: seed)
            XCTAssertEqual(try archive.settingDrawingMask(.init(id: seed, raster: original)).serialized(), golden.archive)
            var pixels = original.pixels
            pixels[0] ^= 255
            let changed = NativeMaskArchive.Raster(width: original.width, height: original.height, pixels: pixels)
            let converted = try archive.settingDrawingMask(.init(id: seed, raster: changed))
            XCTAssertEqual(try converted.raster(for: seed), changed, golden.name)
            let newID = UUID()
            let retained = try archive.settingDrawingMask(.init(id: newID, raster: changed))
            XCTAssertEqual(try retained.raster(for: seed), original, golden.name)
            XCTAssertEqual(try retained.raster(for: newID), changed, golden.name)
            XCTAssertEqual(archive.serialized(), golden.archive, golden.name)
        }
    }

    func testUnsupportedSeedsAndExtraSemanticsAreNotSilentlyIgnored() throws {
        let golden = NativeParametricMaskFixture.goldens[0]
        let name = Data("RandSeed".utf8)
        let nameEnd = try XCTUnwrap(golden.archive.range(of: name)).upperBound
        var badVersion = golden.archive
        // RandSeed flags/alignment/short length precede its eight-byte payload.
        badVersion[nameEnd + 3] = 2
        XCTAssertThrowsError(try NativeMaskArchive(data: badVersion).raster(for: seed))
        var unknown = golden.archive
        unknown.replaceSubrange((nameEnd - 8)..<nameEnd, with: Data("ZoneData".utf8))
        XCTAssertThrowsError(try NativeMaskArchive(data: unknown).raster(for: seed))
    }

    func testOptInOriginalOracleRandomizedRectanglesAndPointSamples() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let executable = environment["CAPTURE_NATIVE_PARAMETRIC_MASK_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_PARAMETRIC_MASK_REFERENCE for original parametric pixels")
        }
        let library = try XCTUnwrap(environment["CAPTURE_NATIVE_IMAGECORE"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NativeParametric-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        var state: UInt32 = 0x631adc51
        func random() -> Float {
            state ^= state << 13; state ^= state >> 17; state ^= state << 5
            return Float(state & 0xffff) / 65535
        }
        for index in 0..<64 {
            let requestedSeed: UInt32 = [0, 1, .max, 0x80000000, 7, 0x12345678][(index / 2) % 6]
            let type = index.isMultiple(of: 2) ? "linear" : "radial"
            let width = index == 0 ? 129 : 1 + Int(random() * 75)
            let height = index == 0 ? 70 : 1 + Int(random() * 55)
            let x = (random() * 1.5 - 0.25) * Float(width)
            let y = (random() * 1.5 - 0.25) * Float(height)
            let values: [Float]
            if type == "linear" {
                values = [x, y, random() * Float(width), random() * Float(height), random() * 1.4 - 0.2]
            } else {
                values = [x, y, random() * Float(width), (random() - 0.5) * Float(height),
                          (random() - 0.5) * Float(width), random() * Float(height), random() * 1.4 - 0.2]
            }
            var parameters = words(values.map(\.bitPattern))
            if type == "radial" { parameters.append(words([index.isMultiple(of: 3) ? 1 : 0])) }
            let input = root.appendingPathComponent("\(index).parameters")
            try parameters.write(to: input)
            for pointSamples in [false, true] {
                let label = "\(index)-\(pointSamples)"
                let archiveURL = root.appendingPathComponent("\(label).comask")
                let pixelsURL = root.appendingPathComponent("\(label).gray8")
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = [library, type, String(width), String(height), input.path, archiveURL.path, pixelsURL.path]
                    + (pointSamples ? ["samples"] : []) + ["seed=\(requestedSeed)"]
                process.standardOutput = FileHandle.nullDevice
                try process.run(); process.waitUntilExit()
                XCTAssertEqual(process.terminationStatus, 0, label)
                guard process.terminationStatus == 0 else { continue }
                let bytes = try Data(contentsOf: archiveURL)
                let expected = Array(try Data(contentsOf: pixelsURL))
                let archive = try NativeMaskArchive(data: bytes)
                if !pointSamples {
                    XCTAssertEqual(try archive.raster(for: seed).pixels, expected, label)
                } else {
                    // Canonical archive seed is independently read from original serialization.
                    var randomSeed: UInt32 = 0
                    if let end = bytes.range(of: Data("RandSeed".utf8))?.upperBound {
                        let seedBytes = Array(bytes[(end + 7)..<(end + 11)])
                        randomSeed = (0..<4).reduce(UInt32(0)) { $0 | UInt32(seedBytes[$1]) << ($1 * 8) }
                    }
                    XCTAssertEqual(randomSeed, requestedSeed)
                    let actual = type == "linear"
                        ? try NativeParametricMaskRasterizer.linear(parameters: parameters, width: width, height: height,
                                                                  randomSeed: randomSeed, sampling: .individualPixels)
                        : try NativeParametricMaskRasterizer.radial(parameters: parameters, width: width, height: height,
                                                                  randomSeed: randomSeed, sampling: .individualPixels)
                    XCTAssertEqual(actual, expected, label)
                }
                XCTAssertEqual(try Data(contentsOf: input), parameters)
            }
        }
    }

    private func words(_ values: [UInt32]) -> Data {
        Data(values.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } })
    }
}
