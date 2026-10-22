import Foundation
import XCTest
@testable import ImageCore

/// Original IC_MaskRasterize output, not a procedural full-rectangle preview.
final class NativeMaskRasterizationInteropTests: XCTestCase {
    private typealias Parameters = NativeMaskArchive.ProceduralParameters
    private let id = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!

    func testOriginalRasterizesEveryProceduralGoldenIntoDrawingWithIdenticalPixels() throws {
        try withOracle { oracle in
            for golden in NativeParametricMaskFixture.goldens {
                let input = try NativeMaskArchive(data: golden.archive)
                let parameters = try XCTUnwrap(input.proceduralParameters(for: id))
                let expected = try parameters.rasterized(width: golden.width, height: golden.height)
                let actual = try oracle.rasterize(input, seed: parameters.randomSeed)
                XCTAssertNil(try actual.proceduralParameters(for: id), golden.name)
                XCTAssertEqual(try actual.raster(for: id), expected, golden.name)
                let authored = try NativeMaskArchive.drawingMasks([.init(id: id, raster: expected, zeroPadEdges: true)])
                XCTAssertEqual(try authored.drawingAllocation(for: id), try actual.drawingAllocation(for: id))
                XCTAssertEqual(try oracle.rasterize(authored).raster(for: id), expected)
                XCTAssertEqual(input.serialized(), golden.archive)
            }
        }
    }

    func testOriginalRasterizeSeededRequestsAndClippedStorageAcross512Boundaries() throws {
        try withOracle { oracle in
            for (width, height) in [(1, 1), (7, 5), (511, 3), (512, 4), (513, 5), (17, 513), (513, 514)] {
                for seed: UInt32 in [0, 7, .max] {
                    let linear = Parameters(kind: .linear, data: floats([-29.25, 1.125, 521.75, 519.25, 0.37]), randomSeed: seed)
                    let radial = Parameters(kind: .radial,
                        data: floats([239.25, 257.5, 399.75, 81.125, -39.25, 193.75, 0.45]) + words([7]), randomSeed: seed)
                    for parameters in [linear, radial] {
                        let input = try NativeMaskArchive.proceduralMasks([.init(id: id, width: width, height: height, parameters: parameters)])
                        let actual = try oracle.rasterize(input, seed: seed)
                        let expected = try parameters.rasterized(width: width, height: height)
                        XCTAssertTrue(try actual.raster(for: id) == expected,
                                      "\(parameters.kind) \(width)x\(height) seed \(seed): native rasterized pixels differ")
                        XCTAssertNil(try actual.proceduralParameters(for: id))
                    }
                }
            }
        }
    }

    func testOriginalLinearBoundsAcrossDirectionsCornerPartitionsAndWholeTileOffsets() throws {
        try withOracle { oracle in
            let endpoints: [[Float]] = [
                [700, 0, 1000, 0], [700, 0, 400, 0], [0, 700, 0, 1000], [0, 700, 0, 400],
                [0, 0, 0, 0], [-512, -512, -256, -256], [1100, 1100, 1400, 1400],
                [1100, 1100, 700, 700], [1000, -10, 1100, -10], [-10, -10, -100, -100],
                [513.25, 257.125, 813.75, 557.5], [513.25, 257.125, 213.75, -42.5],
                [513.25, 257.125, 813.75, -42.5], [513.25, 257.125, 213.75, 557.5],
                [512.001, 256, 512.002, 556], [512, 256.001, 812, 256.002]
            ]
            for (index, points) in endpoints.enumerated() {
                let parameters = Parameters(kind: .linear, data: floats(points + [index % 2 == 0 ? -1 : 2]), randomSeed: index % 3 == 0 ? 0 : 7)
                let input = try NativeMaskArchive.proceduralMasks([.init(id: id, width: 1025, height: 513, parameters: parameters)])
                let actual = try oracle.rasterize(input, seed: parameters.randomSeed)
                let expected = try parameters.rasterized(width: 1025, height: 513)
                XCTAssertTrue(try actual.raster(for: id) == expected, "Native linear BoundRect case \(index) differs")
            }
        }
    }

    func testOriginalRasterizeZeroAndConstantPartialEdgeStorageDiffersFromEmptyDrawingFill() throws {
        try withOracle { oracle in
            for value: Float in [0, 1, 0.5, -0.25, 1.25] {
                let parameters = Parameters(kind: .constant, data: floats([value]))
                for (width, height) in [(8, 8), (64, 64), (65, 70)] {
                    let input = try NativeMaskArchive.proceduralMasks([.init(id: id, width: width, height: height, parameters: parameters)])
                    let actual = try oracle.rasterize(input)
                    let expected = try parameters.rasterized(width: width, height: height)
                    let authored = try NativeMaskArchive.drawingMasks([.init(id: id, raster: expected, zeroPadEdges: true)])
                    XCTAssertEqual(try actual.raster(for: id), expected)
                    // Re-reading the authored DRAWING through native CopyLocked
                    // proves its stored map/blocks, not just the Swift decoder.
                    XCTAssertEqual(try oracle.rasterize(authored).raster(for: id), expected)
                    XCTAssertEqual(try actual.drawingAllocation(for: id), try authored.drawingAllocation(for: id))
                    if width == 8, value == 1 {
                        XCTAssertGreaterThan(actual.serialized().count, 327, "Rasterize stores a padded edge block, not Fill's constant Map")
                        XCTAssertGreaterThan(authored.serialized().count, 327)
                    }
                }
            }
        }
    }

    private func withOracle(_ body: (Oracle) throws -> Void) throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["CAPTURE_NATIVE_MASK_OPERATIONS_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_MASK_OPERATIONS_REFERENCE for original Rasterize comparisons")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NativeRasterize-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(Oracle(executable: executable, library: XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"]), root: root))
    }

    private struct Oracle {
        let executable: String
        let library: String
        let root: URL

        func rasterize(_ input: NativeMaskArchive, seed: UInt32? = nil) throws -> NativeMaskArchive {
            let name = UUID().uuidString
            let source = root.appendingPathComponent(name + ".input.comask")
            let output = root.appendingPathComponent(name + ".output.comask")
            let pixels = root.appendingPathComponent(name + ".gray8")
            let bytes = input.serialized()
            try bytes.write(to: source)
            try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: source.path)
            let process = Process(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = [library, "rasterize", source.path, output.path, pixels.path]
            if let seed { process.arguments?.append("seed=\(seed)") }
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            try process.run()
            let diagnostics = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, String(decoding: diagnostics, as: UTF8.self))
            XCTAssertEqual(try Data(contentsOf: source), bytes)
            let archive = try NativeMaskArchive(data: Data(contentsOf: output))
            let id = try XCTUnwrap(archive.masks.first?.id)
            XCTAssertTrue(try archive.raster(for: id).pixels == Array(Data(contentsOf: pixels)))
            return archive
        }
    }

    private func words(_ values: [UInt32]) -> Data {
        Data(values.flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } })
    }
    private func floats(_ values: [Float]) -> Data { words(values.map(\.bitPattern)) }
}
