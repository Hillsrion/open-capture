import XCTest
@testable import ImageCore

/// Byte parity for the repair-layer erase stroke (brush modes 1, 3, 5, 7)
/// against the frozen native capture pairs in NativeHealArchive.
final class NativeHealEraseTests: XCTestCase {
    private let id = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!

    /// The erase stroke subtracts from the Gray8 drawing with the same
    /// deposit pipeline as the draw modes. Seeds are the drawing revisions
    /// the native captured at BeginPath for these fixture pairs, matching
    /// the draw-stroke convention of NativeHealStrokeZoneTests.
    func testEraseStrokesMatchTheCapturedArchives() throws {
        let cases: [(String, [UInt32], Int32, Int32, Float, Float)] = [
            ("partial", [13, 115], 160, 144, 8, 50),
            ("full-second", [30, 132], 184, 156, 26, 100)
        ]
        for (name, seeds, x, y, size, hardness) in cases {
            for edge in [0, 1] {
                let base = try NativeHealArchiveTests.read("erase-\(name)-base-\(edge)")
                let after = try NativeHealArchiveTests.read("erase-\(name)-after-\(edge)")
                let samples = [NativeCoverBrushStroke.Sample(x: x, y: y, time: 100, size: size,
                                                             hardness: hardness, opacity: 100, flow: 100)]
                let erased = try base.erasingExplicitRepairStroke(for: id, samples: samples, seed: seeds[edge])
                XCTAssertEqual(try erased.coveredDrawingRaster(for: id), try after.coveredDrawingRaster(for: id),
                               "\(name) edge \(edge) Gray8")
                XCTAssertEqual(try erased.coverMetadata(for: id)?.arrows, try after.coverMetadata(for: id)?.arrows,
                               "\(name) edge \(edge) Vecs")
                XCTAssertTrue(try after.coverMetadata(for: id)?.cachedGains.isEmpty == true,
                              "captured \(name) edge \(edge) must be unfitted")
                XCTAssertTrue(try erased.coverMetadata(for: id)?.cachedGains.isEmpty == true,
                              "\(name) edge \(edge) gains")
                let expected = try XCTUnwrap(after.storedRepairZoneMap(for: id))
                let actual = try XCTUnwrap(erased.storedRepairZoneMap(for: id))
                XCTAssertEqual(actual.boxes, expected.boxes, "\(name) edge \(edge) boxes")
                XCTAssertTrue(actual.tiles == expected.tiles, "\(name) edge \(edge) tiles")
                XCTAssertEqual(actual.tiles, try XCTUnwrap(base.storedRepairZoneMap(for: id)).tiles,
                               "\(name) edge \(edge) keeps the original ownership map")
                guard case .zonedHeal? = try NativeMaskAsset(archive: erased, id: id).nativeRepair else {
                    return XCTFail("Expected the erased Heal to stay renderable from its zone map")
                }
            }
        }
    }

    /// A no-coverage erase leaves drawing, Vecs and ownership map alone and
    /// still invalidates every fitted gain.
    func testEmptyEraseClearsOnlyTheFittedGains() throws {
        for edge in [0, 1] {
            let base = try NativeHealArchiveTests.read("erase-empty-base-\(edge)")
            let after = try NativeHealArchiveTests.read("erase-empty-after-\(edge)")
            let samples = [NativeCoverBrushStroke.Sample(x: 40, y: 40, time: 100, size: 8,
                                                         hardness: 50, opacity: 100, flow: 100)]
            let erased = try base.erasingExplicitRepairStroke(for: id, samples: samples, seed: 7)
            XCTAssertEqual(try erased.coveredDrawingRaster(for: id), try base.coveredDrawingRaster(for: id),
                           "edge \(edge) drawing")
            XCTAssertEqual(try erased.coverMetadata(for: id)?.arrows, try after.coverMetadata(for: id)?.arrows)
            XCTAssertTrue(try erased.coverMetadata(for: id)?.cachedGains.isEmpty == true, "edge \(edge) gains")
            XCTAssertTrue(try base.coverMetadata(for: id)?.cachedGains.isEmpty == false)
            XCTAssertEqual(try erased.storedRepairZoneMap(for: id)?.tiles,
                           try after.storedRepairZoneMap(for: id)?.tiles, "edge \(edge) tiles")
            guard case .zonedHeal? = try NativeMaskAsset(archive: erased, id: id).nativeRepair else {
                return XCTFail("Expected the erased Heal to stay renderable from its zone map")
            }
        }
    }

    /// Kernel semantics from BlendDither16's erase branch: a full deposit
    /// removes existing coverage and never creates any.
    func testEraseBlendRemovesCoverageWithoutCreatingIt() throws {
        let filled = NativeMaskArchive.Raster(width: 64, height: 64, pixels: .init(repeating: 255, count: 64 * 64))
        let empty = NativeMaskArchive.Raster(width: 64, height: 64, pixels: .init(repeating: 0, count: 64 * 64))
        let dab = NativeCoverBrushDab(x: 32, y: 32, size: 8, hardness: 50, opacity: 100, flow: 100)
        let erasedFilled = try dab.erasing(from: filled, seed: 1)
        let erasedEmpty = try dab.erasing(from: empty, seed: 1)
        XCTAssertEqual(erasedFilled.pixels[32 * 64 + 32], 0, "full deposit clears the center")
        XCTAssertEqual(erasedFilled.pixels[4 * 64 + 4], 255, "untouched pixels keep their coverage")
        XCTAssertEqual(erasedEmpty.pixels.filter { $0 != 0 }.count, 0, "erase never deposits")
    }
}
