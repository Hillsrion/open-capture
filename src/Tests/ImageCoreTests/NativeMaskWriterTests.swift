import Foundation
import XCTest
@testable import ImageCore

final class NativeMaskWriterTests: XCTestCase {
    private let seed = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let second = UUID(uuidString: "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA")!

    func testNativeRLEEncoderUsesPreviousSampleAndRoundTripsAllRuns() throws {
        for length in [1, 2, 3, 4, 63, 64, 65, 66, 127, 128] {
            let pixels = (0..<4096).map { UInt8(truncatingIfNeeded: $0 / length) }
            // The candidate selection runs the RLE only for a level word in
            // 25...49; the save path passes 60 and skips straight to Delta.
            let rle = try NativeMaskTileEncoder.encode(pixels, level: 32)
            XCTAssertEqual(try NativeMaskTileDecoder.decode(rle), pixels)
            if length >= 4 { XCTAssertEqual(rle.first, 1) }
            let delta = try NativeMaskTileEncoder.encode(pixels)
            XCTAssertEqual(try NativeMaskTileDecoder.decode(delta), pixels)
            // Lengths 1 and 2 step each row by a constant 64/32: the rise
            // exceeds 31, the stalls keep category 15 and the literal flood
            // self-rejects past the 3072 limit - the raw block is native.
            XCTAssertEqual(delta.first, length >= 3 ? 2 : 0)
        }
        XCTAssertThrowsError(try NativeMaskTileEncoder.encode([0]))
    }

    func testUncompressibleTilesUseNativeRawNotLargerRLE() throws {
        let pixels = (0..<4096).map { UInt8(truncatingIfNeeded: $0 * 17) }
        let encoded = try NativeMaskTileEncoder.encode(pixels)
        XCTAssertEqual(encoded, Data([0] + pixels))
        XCTAssertEqual(try NativeMaskTileDecoder.decode(encoded), pixels)
    }

    func testNewDrawingPacksRoundTripConstantsPatternsNonsquareEdgesAndMetadata() throws {
        for (width, height) in [(8, 8), (128, 128), (65, 70), (1, 129)] {
            for kind in 0..<3 {
                let raster = makeRaster(width: width, height: height, kind: kind)
                let name = Data([0, 255, 31])
                let archive = try NativeMaskArchive.drawingMasks([
                    .init(id: seed, raster: raster, nameData: name), .init(id: second, raster: raster)
                ])
                XCTAssertEqual(archive.masks.map(\.id), [seed, second])
                XCTAssertEqual(try archive.raster(for: seed), raster)
                XCTAssertEqual(try archive.raster(for: second), raster)
                let reopened = try NativeMaskArchive(data: archive.serialized())
                XCTAssertEqual(reopened.serialized(), archive.serialized())
                XCTAssertEqual(try reopened.raster(for: seed), raster)
                XCTAssertNotNil(archive.serialized().range(of: name))
            }
        }
    }

    func testChangingOneRootPreservesOtherPixelsMetadataAndSourceArchive() throws {
        let old = makeRaster(width: 65, height: 70, kind: 2)
        let new = makeRaster(width: 65, height: 70, kind: 1)
        let name = Data("Opaque native type-1 metadata".utf8)
        let source = try NativeMaskArchive.drawingMasks([.init(id: seed, raster: old, nameData: name), .init(id: second, raster: old)])
        let bytes = source.serialized()
        let changed = try source.settingDrawingMask(.init(id: seed, raster: new, nameData: Data("DO NOT REPLACE".utf8)))
        XCTAssertEqual(try changed.raster(for: seed), new)
        XCTAssertEqual(try changed.raster(for: second), old)
        XCTAssertNotNil(changed.serialized().range(of: name))
        XCTAssertNil(changed.serialized().range(of: Data("DO NOT REPLACE".utf8)))
        XCTAssertEqual(source.serialized(), bytes)
        XCTAssertEqual(try source.raster(for: seed), old)
    }

    func testAddingNewDrawingToNativeDeltaPackDoesNotChangeOriginalPixelsOrUUID() throws {
        let source = try NativeMaskArchive(data: NativeMaskPatternFixture.data)
        let raster = makeRaster(width: 128, height: 128, kind: 1)
        let addition = try source.settingDrawingMask(.init(id: second, raster: raster))
        XCTAssertEqual(addition.masks.map(\.id), [seed, second])
        XCTAssertEqual(try addition.raster(for: seed), try source.raster(for: seed))
        XCTAssertEqual(try addition.raster(for: second), raster)
        XCTAssertEqual(source.serialized(), NativeMaskPatternFixture.data)
    }

    func testUnchangedNativeDrawingIsExactNoOpAndRepeatedSaveDoesNotAppendBlocks() throws {
        let source = try NativeMaskArchive(data: NativeMaskPatternFixture.edgeData)
        let raster = try source.raster(for: seed)
        XCTAssertEqual(try source.settingDrawingMask(.init(id: seed, raster: raster)).serialized(), source.serialized())
        let updated = try source.settingDrawingMask(.init(id: seed, raster: makeRaster(width: 65, height: 70, kind: 1)))
        XCTAssertEqual(try updated.settingDrawingMask(.init(id: seed, raster: try updated.raster(for: seed))).serialized(), updated.serialized())
    }

    func testBadDimensionsCountsDuplicateIdentitiesAndResizingRejectBeforeWriting() throws {
        for raster in [NativeMaskArchive.Raster(width: 0, height: 8, pixels: []),
                       .init(width: 8, height: 8, pixels: [0]), .init(width: Int.max, height: Int.max, pixels: [])] {
            XCTAssertThrowsError(try NativeMaskArchive.drawingMasks([.init(id: seed, raster: raster)]))
        }
        let small = makeRaster(width: 8, height: 8, kind: 1)
        XCTAssertThrowsError(try NativeMaskArchive.drawingMasks([]))
        XCTAssertThrowsError(try NativeMaskArchive.drawingMasks([.init(id: seed, raster: small)], maximumPixels: 63))
        XCTAssertThrowsError(try NativeMaskArchive.drawingMasks([.init(id: seed, raster: small), .init(id: seed, raster: small)]))
        let archive = try NativeMaskArchive.drawingMasks([.init(id: seed, raster: small)])
        XCTAssertThrowsError(try archive.settingDrawingMask(.init(id: seed, raster: makeRaster(width: 65, height: 70, kind: 2))))
        XCTAssertEqual(try archive.raster(for: seed), small)
    }

    func testOriginalEngineReadsSwiftWrittenDrawingPacksWhenOracleConfigured() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["CAPTURE_NATIVE_MASK_REFERENCE"] != nil || env["CAPTURE_NATIVE_IMAGECORE"] != nil else {
            throw XCTSkip("Optional original-engine oracle is not configured")
        }
        let oracle = try XCTUnwrap(env["CAPTURE_NATIVE_MASK_REFERENCE"])
        let framework = try XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NativeMaskWriter-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for mode in ["empty", "filled", "pattern", "edge"] {
            let width = mode == "edge" ? 65 : (mode == "pattern" ? 128 : 8)
            let height = mode == "edge" ? 70 : width
            let kind = mode == "empty" ? 0 : (mode == "filled" ? 1 : 2)
            let raster = makeRaster(width: width, height: height, kind: kind)
            let archive = try NativeMaskArchive.drawingMasks([.init(id: seed, raster: raster), .init(id: second, raster: raster)])
            let file = root.appendingPathComponent("\(mode).comask")
            try archive.serialized().write(to: file, options: .withoutOverwriting)
            try run(oracle, [framework, "check-\(mode)", file.path, seed.uuidString, second.uuidString])
            if mode == "pattern" || mode == "edge" {
                // Replace existing native Delta blocks with freshly written native raw/RLE
                // while the untouched native root still references its original blocks.
                let original = try NativeMaskArchive(data: mode == "pattern" ? NativeMaskPatternFixture.data : NativeMaskPatternFixture.edgeData)
                let changed = try original.settingDrawingMask(.init(id: second, raster: raster))
                let added = root.appendingPathComponent("added-\(mode).comask")
                try changed.serialized().write(to: added, options: .withoutOverwriting)
                try run(oracle, [framework, "check-\(mode)", added.path, seed.uuidString, second.uuidString])
            }
        }
    }

    private func makeRaster(width: Int, height: Int, kind: Int) -> NativeMaskArchive.Raster {
        .init(width: width, height: height, pixels: (0..<height).flatMap { y in
            (0..<width).map { x in kind == 0 ? 0 : (kind == 1 ? 255 : NativeMaskPatternFixture.pixel(x: x, y: y)) }
        })
    }

    private func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationReason, .exit)
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: bytes, as: UTF8.self))
    }
}
