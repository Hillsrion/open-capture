import Foundation
import XCTest
@testable import ImageCore

final class NativeDrawingMaskFeatherFastTests: XCTestCase {
    private let id = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!

    func testNativeHaloMappingIncludesLumaSecondPassRangeAndRoundedCopy() throws {
        for radius: Float in [0, 0.09, 0.1, 0.12] { XCTAssertEqual(try NativeDrawingMaskFeatherFast.halo(radius: radius), 0) }
        XCTAssertEqual(try NativeDrawingMaskFeatherFast.halo(radius: 1), 2)
        XCTAssertEqual(try NativeDrawingMaskFeatherFast.halo(radius: 300), 515)
        XCTAssertEqual(try NativeDrawingMaskFeatherFast.halo(radius: 375), 644)
        let raster = NativeMaskArchive.Raster(width: 3, height: 1, pixels: [0, 128, 255])
        XCTAssertEqual(try NativeDrawingMaskFeatherFast.feather(raster, radius: 0.12), raster)
    }

    func testInvalidInputsFailBeforeAllocationOrFloatConversion() throws {
        let raster = NativeMaskArchive.Raster(width: 1, height: 1, pixels: [255])
        for radius: Float in [-1, .nan, .infinity, 375.01] {
            XCTAssertThrowsError(try NativeDrawingMaskFeatherFast.feather(raster, radius: radius))
        }
        for raster in [NativeMaskArchive.Raster(width: 0, height: 1, pixels: []),
                       .init(width: Int.max, height: 2, pixels: []), .init(width: 2, height: 1, pixels: [0])] {
            XCTAssertThrowsError(try NativeDrawingMaskFeatherFast.feather(raster, radius: 0))
        }
    }

    func testFrozenOriginalLumaCacheFastGoldensWithoutFrameworkDependency() throws {
        // Actual original operations.cpp fast output on the frozen 3x2 Luma
        // cache, including two-pass truncation and one-reflection empty borders.
        let input = NativeMaskArchive.Raster(width: 3, height: 2, pixels: [161, 255, 255, 77, 255, 255])
        let goldens: [(Float, [UInt8])] = [
            (0.12, input.pixels), (0.25, [205, 205, 255, 214, 214, 255]),
            (0.5, [186, 199, 199, 186, 199, 199]), (1, [186, 199, 199, 186, 199, 199]),
            (3, [77, 80, 77, 77, 80, 77]), (16, [6, 6, 6, 6, 6, 6]),
            (100, [0, 0, 0, 0, 0, 0]), (300, [0, 0, 0, 0, 0, 0]), (375, [0, 0, 0, 0, 0, 0])
        ]
        for (radius, expected) in goldens {
            XCTAssertEqual(try NativeDrawingMaskFeatherFast.feather(input, radius: radius).pixels, expected, "radius \(radius)")
        }
    }

    func testFastIsNotOrdinaryGaussianAndReflectionDoesNotRepeat() throws {
        let impulse = NativeMaskArchive.Raster(width: 1, height: 1, pixels: [255])
        let fast = try NativeDrawingMaskFeatherFast.feather(impulse, radius: 3)
        XCTAssertLessThan(try XCTUnwrap(fast.pixels.first), 255)
        XCTAssertNotEqual(fast, try NativeDrawingMaskFeather.feather(impulse, radius: 3))
        XCTAssertEqual(try NativeDrawingMaskFeatherFast.feather(.init(width: 1, height: 1, pixels: [0]), radius: 375).pixels, [0])
    }

    func testOriginalFastAcrossQuantizationMirrorAnd512TileBoundaries() throws {
        try withOracle { oracle in
            let radii: [Float] = [0, 0.09, 0.12, 0.25, 0.499, 0.5, 1, 2, 3, 5, 8, 16, 50, 100, 300, 375]
            for (width, height, values) in [(1, 1, radii), (1, 17, radii), (17, 1, radii), (7, 5, radii),
                                           (65, 70, [Float(0.5), 1, 3, 8, 50, 300]),
                                           (511, 3, [Float(3)]), (512, 4, [Float(5)]), (513, 5, [Float(8)]),
                                           (17, 513, [Float(16)]), (513, 514, [Float(3)])] {
                let pixels = (0..<(width * height)).map { UInt8(truncatingIfNeeded: $0 * 37 + ($0 / width) * 19 + 173) }
                let raster = NativeMaskArchive.Raster(width: width, height: height, pixels: pixels)
                let archive = try NativeMaskArchive.drawingMasks([.init(id: id, raster: raster)])
                for radius in values {
                    let actual = try oracle.fast(archive, radius: radius)
                    let expected = try NativeDrawingMaskFeatherFast.feather(raster, radius: radius)
                    XCTAssertTrue(actual.pixels == expected.pixels,
                                  "Native Fast differs \(width)x\(height), radius \(radius): \(Array(zip(actual.pixels, expected.pixels).enumerated().filter { $0.element.0 != $0.element.1 }.prefix(8)))")
                }
            }
        }
    }

    func testOriginalFastReadsNativeLumaCacheAndSparseDrawingMasks() throws {
        try withOracle { oracle in
            for value: UInt8 in [0, 1, 127, 255] {
                let raster = NativeMaskArchive.Raster(width: 65, height: 70, pixels: Array(repeating: value, count: 65 * 70))
                let parameters = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255)
                let luma = try NativeMaskArchive.cachedLumaMasks([.init(id: id, raster: raster, parameters: parameters)])
                for radius: Float in [1, 3, 16, 300] {
                    let actual = try oracle.fast(luma, radius: radius)
                    let expected = try NativeDrawingMaskFeatherFast.feather(raster, radius: radius)
                    XCTAssertTrue(actual.pixels == expected.pixels, "Native luma Fast differs value \(value), radius \(radius)")
                }
            }
            var pixels = [UInt8](repeating: 0, count: 513 * 514)
            for index in [0, 64 * 513 + 63, 64 * 513 + 64, 511 * 513 + 511, pixels.count - 1] { pixels[index] = 255 }
            let sparse = NativeMaskArchive.Raster(width: 513, height: 514, pixels: pixels)
            let drawing = try NativeMaskArchive.drawingMasks([.init(id: id, raster: sparse)])
            for radius: Float in [1, 16, 100] {
                let actual = try oracle.fast(drawing, radius: radius)
                XCTAssertTrue(actual.pixels == (try NativeDrawingMaskFeatherFast.feather(sparse, radius: radius).pixels),
                              "Native sparse Fast differs radius \(radius)")
            }
        }
    }

    private func withOracle(_ body: (Oracle) throws -> Void) throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["CAPTURE_NATIVE_MASK_OPERATIONS_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_MASK_OPERATIONS_REFERENCE for original FeatherFast comparisons")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NativeFeatherFast-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(Oracle(executable: executable, library: XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"]), root: root))
    }

    private struct Oracle {
        let executable: String
        let library: String
        let root: URL
        func fast(_ input: NativeMaskArchive, radius: Float) throws -> NativeMaskArchive.Raster {
            let name = UUID().uuidString
            let source = root.appendingPathComponent(name + ".input.comask")
            let output = root.appendingPathComponent(name + ".output.comask")
            let gray = root.appendingPathComponent(name + ".gray8")
            let bytes = input.serialized()
            try bytes.write(to: source)
            try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: source.path)
            let process = Process(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = [library, "fast", source.path, output.path, gray.path, "radius=\(radius)"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            try process.run()
            let diagnostics = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, String(decoding: diagnostics, as: UTF8.self))
            XCTAssertEqual(try Data(contentsOf: source), bytes)
            let archive = try NativeMaskArchive(data: Data(contentsOf: output))
            let id = try XCTUnwrap(archive.masks.first?.id)
            // A rounded-copy branch can retain type 257; processed Fast is drawing.
            let raster = try archive.cachedLumaMask(for: id)?.raster ?? archive.raster(for: id)
            XCTAssertTrue(raster.pixels == Array(try Data(contentsOf: gray)))
            return raster
        }
    }
}
