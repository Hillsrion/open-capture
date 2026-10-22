import Foundation
import XCTest
@testable import ImageCore

final class NativeMaskOperationTests: XCTestCase {
    private typealias Parameters = NativeMaskArchive.ProceduralParameters
    private let id = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!

    func testInversionRetainsRawEndpointsAxesSeedAndNativeFlagNormalization() throws {
        for golden in NativeParametricMaskFixture.goldens {
            let original = try NativeMaskArchive(data: golden.archive)
            let parameters = try XCTUnwrap(original.proceduralParameters(for: id))
            let inverted = try parameters.inverted()
            XCTAssertEqual(inverted.kind, parameters.kind)
            XCTAssertEqual(inverted.randomSeed, parameters.randomSeed)
            switch parameters.kind {
            case .linear:
                XCTAssertEqual(inverted.data.prefix(8), parameters.data.dropFirst(8).prefix(8))
                XCTAssertEqual(inverted.data.dropFirst(8).prefix(8), parameters.data.prefix(8))
                XCTAssertEqual(word(inverted.data, 16), (Float(1) - Float(bitPattern: word(parameters.data, 16))).bitPattern)
            case .radial:
                XCTAssertEqual(inverted.data.prefix(28), parameters.data.prefix(28))
                XCTAssertEqual(word(inverted.data, 28), word(parameters.data, 28) == 0 ? 1 : 0)
            case .constant:
                XCTAssertEqual(word(inverted.data, 0), (Float(1) - Float(bitPattern: word(parameters.data, 0))).bitPattern)
            }
        }
        let raw = Parameters(kind: .radial, data: words([0, 0, Float(3).bitPattern, 0, 0, Float(2).bitPattern, 0, 7]), randomSeed: .max)
        XCTAssertEqual(word(try raw.inverted().data, 28), 0)
        XCTAssertEqual(word(try raw.inverted().inverted().data, 28), 1)
        let tiny = Parameters(kind: .constant, data: words([Float.leastNonzeroMagnitude.bitPattern]))
        // Native Float32 subtraction is deliberately NOT an exact raw-bit involution.
        XCTAssertEqual(word(try tiny.inverted().inverted().data, 0), 0)
    }

    func testMalformedAndNonFiniteParametersAreRejectedBeforeEditing() throws {
        for kind in [Parameters.Kind.constant, .linear, .radial] {
            XCTAssertThrowsError(try Parameters(kind: kind, data: Data()).inverted())
            let count = kind == .constant ? 1 : kind == .linear ? 5 : 8
            for bad in [Float.nan, .infinity, -.infinity] {
                var payload = [UInt32](repeating: 0, count: count)
                payload[0] = bad.bitPattern
                XCTAssertThrowsError(try Parameters(kind: kind, data: words(payload)).inverted())
            }
        }
    }

    func testOriginalProceduralInvertAndClearMatchEveryGoldenIncludingDegenerateMasks() throws {
        try withOracle { oracle in
            for golden in NativeParametricMaskFixture.goldens {
                let input = try NativeMaskArchive(data: golden.archive)
                let parameters = try XCTUnwrap(input.proceduralParameters(for: id))
                let inverse = try parameters.inverted()
                let actual = try oracle.run("invert", input: input, seed: parameters.randomSeed)
                let output = try XCTUnwrap(actual.archive)
                XCTAssertEqual(try output.proceduralParameters(for: id), inverse, golden.name)
                XCTAssertEqual(actual.pixels, try inverse.raster(width: golden.width, height: golden.height).pixels, golden.name)
                let cleared = try oracle.run("clear", input: input, seed: parameters.randomSeed)
                XCTAssertNil(try XCTUnwrap(cleared.archive).proceduralParameters(for: id), golden.name)
                XCTAssertEqual(cleared.pixels, Array(repeating: 0, count: golden.width * golden.height), golden.name)
                XCTAssertEqual(try cleared.archive?.raster(for: id).pixels, cleared.pixels)
            }
        }
    }

    func testOriginalRadialNonCanonicalFlagsAndSeedPropagationMatch() throws {
        try withOracle { oracle in
            let golden = try XCTUnwrap(NativeParametricMaskFixture.goldens.first { $0.name == "radial-inverted" })
            for flag: UInt32 in [0, 2, .max] {
                for seed: UInt32 in [0, 1, .max] {
                    var data = golden.parameters
                    data.replaceSubrange(28..<32, with: words([flag]))
                    let parameters = Parameters(kind: .radial, data: data, randomSeed: seed)
                    let input = try NativeMaskArchive.proceduralMasks([.init(id: id, width: 17, height: 13, parameters: parameters)])
                    let actual = try oracle.run("invert", input: input, seed: seed)
                    XCTAssertEqual(try actual.archive?.proceduralParameters(for: id), try parameters.inverted())
                    XCTAssertEqual(actual.pixels, try parameters.inverted().raster(width: 17, height: 13).pixels)
                }
            }
        }
    }

    func testOriginalDrawingCommandsMatchEveryByteAcrossTileAndInversionChunkEdges() throws {
        try withOracle { oracle in
            for (width, height) in [(1, 1), (65, 70), (513, 514)] {
                let pixels = (0..<(width * height)).map { UInt8(truncatingIfNeeded: $0 * 37 + $0 / width) }
                let input = try NativeMaskArchive.drawingMasks([.init(id: id, raster: .init(width: width, height: height, pixels: pixels),
                                                                     nameData: Data([0, 255, 7]))])
                for operation in ["invert", "fill", "clear"] {
                    let actual = try oracle.run(operation, input: input)
                    let expected: [UInt8]
                    switch operation {
                    case "invert": expected = pixels.map { 255 - $0 }
                    case "fill": expected = try NativeMaskArchive.Raster(width: width, height: height, pixels: pixels).fillingHoles().pixels
                    default: expected = Array(repeating: 0, count: pixels.count)
                    }
                    XCTAssertTrue(actual.pixels == expected, "\(operation) \(width)x\(height): native Gray8 pixels differ")
                    XCTAssertNil(try XCTUnwrap(actual.archive).proceduralParameters(for: id))
                    XCTAssertTrue(try actual.archive?.raster(for: id).pixels == expected)
                    XCTAssertNotNil(actual.archive?.serialized().range(of: Data([0, 255, 7])))
                }
            }
        }
    }

    func testFillClosedContoursPreservesOutsideAndSoftCoverageWithEightConnectedLeaks() throws {
        var ring = Array(repeating: UInt8(0), count: 81)
        for y in 2...6 { for x in 2...6 where y == 2 || y == 6 || x == 2 || x == 6 { ring[y * 9 + x] = 200 } }
        let closed = try NativeMaskArchive.Raster(width: 9, height: 9, pixels: ring).fillingHoles()
        XCTAssertEqual(closed.pixels[4 * 9 + 4], 200)
        XCTAssertEqual(closed.pixels[0], 0)
        ring[2 * 9 + 2] = 0 // A diagonal opening leaks with native eight-connectivity.
        XCTAssertEqual(try NativeMaskArchive.Raster(width: 9, height: 9, pixels: ring).fillingHoles().pixels, ring)
        XCTAssertThrowsError(try NativeMaskArchive.Raster(width: 0, height: 1, pixels: []).fillingHoles())
        XCTAssertThrowsError(try NativeMaskArchive.Raster(width: 9, height: 9, pixels: ring).fillingHoles(maximumPixels: 80))
    }

    func testOriginalFillMatchesSoftContoursSubblockBoundsNarrowImagesAndSixSweepLimit() throws {
        try withOracle { oracle in
            var cases: [NativeMaskArchive.Raster] = []
            for (width, height) in [(1, 7), (2, 9), (65, 70), (193, 137)] {
                cases.append(.init(width: width, height: height, pixels: Array(repeating: 0, count: width * height)))
                var pixels = Array(repeating: UInt8(0), count: width * height)
                if width < 3 { pixels[pixels.count / 2] = 127 }
                else {
                    let x0 = width > 100 ? 70 : 3, x1 = width > 100 ? 122 : width - 4
                    let y0 = height > 100 ? 68 : 3, y1 = height > 100 ? 120 : height - 4
                    for y in y0...y1 { for x in x0...x1 where y == y0 || y == y1 || x == x0 || x == x1 {
                        pixels[y * width + x] = UInt8(64 + (x * 13 + y * 7) % 192)
                    } }
                }
                cases.append(.init(width: width, height: height, pixels: pixels))
            }
            let width = 97, height = 97
            var maze = Array(repeating: UInt8(255), count: width * height)
            for x in 0..<width { maze[x] = 0; maze[(height - 1) * width + x] = 0 }
            for y in 0..<height { maze[y * width] = 0; maze[y * width + width - 1] = 0 }
            maze[width + 2] = 0
            maze[2 * width + 2] = 0
            for column in 0..<22 {
                let x = 2 + column * 4
                for y in 3..<(height - 3) { maze[y * width + x] = 0 }
                let connector = column % 2 == 0 ? height - 4 : 3
                if column < 21 { for offset in 1...4 { maze[connector * width + x + offset] = 0 } }
            }
            let mazeRaster = NativeMaskArchive.Raster(width: width, height: height, pixels: maze)
            // Connected-to-exterior channels can remain filled after the native
            // six-sweep cap. A generic unlimited flood-fill is NOT equivalent.
            XCTAssertTrue(try mazeRaster.fillingHoles().pixels != maze)
            cases.append(mazeRaster)
            var seed: UInt32 = 731
            for n in 0..<12 {
                let w = 5 + n * 2, h = 7 + n
                let pixels = (0..<(w * h)).map { _ -> UInt8 in
                    seed = seed &* 1664525 &+ 1013904223
                    return UInt8(truncatingIfNeeded: seed >> 24)
                }
                cases.append(.init(width: w, height: h, pixels: pixels))
            }
            for source in cases {
                let input = try NativeMaskArchive.drawingMasks([.init(id: id, raster: source)])
                let actual = try oracle.run("fill", input: input)
                let expected = try source.fillingHoles()
                XCTAssertTrue(actual.pixels == expected.pixels, "Fill \(source.width)x\(source.height) differs from native")
                XCTAssertTrue(try actual.archive?.raster(for: id) == expected)
            }
        }
    }

    func testOriginalFillDistinguishesReferencedAllZeroBlockAndCanonicalizesItsAllocation() throws {
        // Synthetic RLE zero block, verified by native Load/Fill/Save. A Map
        // reference allocates this block even though every decoded pixel is zero.
        let bytes = Data(base64Encoded: "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8YAQAAAEAAAABAAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTExMTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+IQNNYXAAAAMJAAD+C/5CY/5DVgNCbGsAIgD/A0hkcgAi/xABAAAAAAAAAAAAAAAAAAAA/hn//wNJZHgAIv8CQgD+CwNkYXQAAEFCAQB/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39/f39+/kFL/kF+/kZN")!
        let input = try NativeMaskArchive(data: bytes)
        let raster = try input.raster(for: id)
        let allocation = try input.drawingAllocation(for: id)
        XCTAssertEqual(raster.pixels, Array(repeating: 0, count: 4096))
        XCTAssertEqual(allocation, .bounds(x: 0, y: 0, width: 64, height: 64))
        XCTAssertEqual(try raster.fillingHoles(allocation: allocation), raster)
        XCTAssertEqual(try raster.fillingHoles().pixels, Array(repeating: 255, count: 4096))
        try withOracle { oracle in
            let first = try oracle.run("fill", input: input)
            XCTAssertEqual(first.pixels, raster.pixels)
            let output = try XCTUnwrap(first.archive)
            XCTAssertEqual(try output.drawingAllocation(for: id), .empty)
            let second = try oracle.run("fill", input: output)
            XCTAssertEqual(second.pixels, Array(repeating: 255, count: 4096))
        }
    }

    func testOriginalRefusesFillOnProceduralRootsInsteadOfSilentlyRasterizing() throws {
        try withOracle { oracle in
            for golden in NativeParametricMaskFixture.goldens {
                _ = try oracle.run("fill", input: NativeMaskArchive(data: golden.archive), expectedError: 202)
            }
        }
    }

    private func withOracle(_ body: (Oracle) throws -> Void) throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["CAPTURE_NATIVE_MASK_OPERATIONS_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_MASK_OPERATIONS_REFERENCE for original mask command comparisons")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NativeMaskOperations-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(Oracle(executable: executable, library: XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"]), root: root))
    }

    private struct Oracle {
        let executable: String
        let library: String
        let root: URL

        func run(_ operation: String, input: NativeMaskArchive, seed: UInt32? = nil, expectedError: Int? = nil) throws
            -> (archive: NativeMaskArchive?, pixels: [UInt8]) {
            let name = UUID().uuidString
            let source = root.appendingPathComponent(name + ".input.comask")
            let output = root.appendingPathComponent(name + ".output.comask")
            let pixels = root.appendingPathComponent(name + ".gray8")
            let original = input.serialized()
            try original.write(to: source)
            try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: source.path)
            let process = Process()
            let errors = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = [library, operation, source.path, output.path, pixels.path]
            if let seed { process.arguments?.append("seed=\(seed)") }
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            try process.run()
            let errorBytes = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(try Data(contentsOf: source), original, "Oracle must never modify input")
            if let expectedError {
                XCTAssertNotEqual(process.terminationStatus, 0)
                XCTAssertTrue(String(decoding: errorBytes, as: UTF8.self).contains("failed: \(expectedError)"))
                XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
                XCTAssertFalse(FileManager.default.fileExists(atPath: pixels.path))
                return (nil, [])
            }
            XCTAssertEqual(process.terminationStatus, 0, String(decoding: errorBytes, as: UTF8.self))
            return (try NativeMaskArchive(data: Data(contentsOf: output)), Array(try Data(contentsOf: pixels)))
        }
    }

    private func word(_ data: Data, _ offset: Int) -> UInt32 {
        data.dropFirst(offset).prefix(4).enumerated().reduce(0) { $0 | UInt32($1.element) << ($1.offset * 8) }
    }
    private func words(_ values: [UInt32]) -> Data {
        Data(values.flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } })
    }
}
