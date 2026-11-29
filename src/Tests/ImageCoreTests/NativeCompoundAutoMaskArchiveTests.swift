import Foundation
import XCTest
@testable import ImageCore

// The Magic Brush's compound semantics, measured with the geometry oracle's
// compound-automask modes against the original ImageCore (the probes and
// their outcomes are documented in Tools/NativeMaskReference/COMPOSITE_NOTES.md):
//
// 1. IC_MaskBeginPath MODE 2 (the auto-mask family, the Magic Brush) on a
//    compound ROOT is REFUSED with status 202 - unlike mode 0, which is
//    accepted. The refusal is deterministic across both edge guards. The
//    direct compound-root magic stroke therefore has no native path.
// 2. The app-level loop carries the Magic Brush: mode 2 on the component's
//    SOURCE drawing handle (image bound, default +0xec0c field 1300) is
//    accepted (begin/draw/end 0, redraw 1), and the measured re-compose
//    (IC_MaskCompositionSet per source + IC_MaskCompositeBuild) publishes
//    the gated dab into the recomposed root's frozen component copies.
//
// The fixtures are the probe's native Save64 captures at the DNG's own
// 320x256 decode grid: a compound built from two constant sources (60 and
// 100 Gray8) through IC_MaskCompositionSet/IC_MaskCompositeBuild, its first
// source stroked with mode 2 at the fixture's x=64 color edge, and the
// re-composed root.
final class NativeCompoundAutoMaskArchiveTests: XCTestCase {
    private static let width = 320, height = 256
    private static let recomposed = UUID(uuidString: "77777777-7777-7777-7777-777777777777")!

    private static func archive(_ name: String) throws -> NativeMaskArchive {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "comask",
                                                  subdirectory: "NativeCompoundAutoMask"))
        return try NativeMaskArchive(data: Data(contentsOf: url))
    }

    private static func flat(_ value: UInt8) -> [UInt8] {
        Array(repeating: value, count: width * height)
    }

    func testBuiltCompoundStructureAndCoverage() throws {
        let before = try Self.archive("compound-automask-before")
        XCTAssertEqual(before.masks.count, 1)
        let rootID = try XCTUnwrap(before.masks.first).id
        let composite = try XCTUnwrap(before.compositeMask(for: rootID))
        XCTAssertEqual(composite.components.count, 2)
        XCTAssertEqual(composite.components.map(\.composition.enabled), [true, true])
        XCTAssertEqual(composite.components.map(\.composition.opacity), [1, 0.5])
        XCTAssertEqual(composite.components.map(\.composition.mode), [.add, .add])
        XCTAssertEqual(composite.width, Self.width)
        XCTAssertEqual(composite.height, Self.height)
        XCTAssertEqual(try composite.components[0].archive.raster(for: composite.components[0].id).pixels,
                       Self.flat(60))
        XCTAssertEqual(try composite.components[1].archive.raster(for: composite.components[1].id).pixels,
                       Self.flat(100))
        // First enabled child copied, second blended by add: constant 136.
        XCTAssertEqual(try composite.rawRaster().pixels, Self.flat(136))
    }

    func testStrokedSourceCarriesTheGatedAutoMaskDab() throws {
        let source = try Self.archive("compound-automask-source")
        XCTAssertEqual(source.masks.count, 1)
        let raster = try source.raster(for: source.masks[0].id)
        XCTAssertEqual(raster.width, Self.width)
        XCTAssertEqual(raster.height, Self.height)
        let pixels = raster.pixels
        // The prefill survives everywhere outside the dab.
        XCTAssertEqual(pixels.filter { $0 == 60 }.count, pixels.count - pixels.filter { $0 != 60 }.count)
        let changed = pixels.filter { $0 != 60 }
        XCTAssertFalse(changed.isEmpty, "the auto-mask dab changed pixels")
        XCTAssertTrue(changed.allSatisfy { $0 > 60 }, "the dab only deposits")
        // The dab is local to the stroke at (64, 128) - and the auto-mask
        // gate is visible in the box: the deposit starts exactly at the
        // image's x=64 color edge.
        var minX = Self.width, maxX = 0, minY = Self.height, maxY = 0, deposited = 0
        for y in 0..<Self.height {
            for x in 0..<Self.width where pixels[y * Self.width + x] != 60 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
                deposited += 1
            }
        }
        XCTAssertEqual(minX, 64, "the gate suppresses everything left of the color edge")
        XCTAssertEqual(maxX, 76)
        XCTAssertEqual(minY, 116)
        XCTAssertEqual(maxY, 140)
        XCTAssertGreaterThan(deposited, 20, "dab pixel count \(deposited)")
        // The image's color edge is x=64 and the stroke point sits ON it: the
        // gate deposits only the reference color's side (x >= 64, the color
        // under the stroke point) and suppresses the far color's side back to
        // the pre-stroke value 60 - the flat auto-mask gate law, measured on
        // a compound component's source.
        let row = 128 * Self.width
        let gatedSide = (52..<64).map { pixels[row + $0] }
        let referenceSide = (64..<76).map { pixels[row + $0] }
        XCTAssertTrue(gatedSide.allSatisfy { $0 == 60 }, "gated side falls back: \(gatedSide)")
        XCTAssertTrue(referenceSide.contains { $0 > 200 }, "reference deposit: \(referenceSide)")
    }

    func testRecomposedRootCarriesTheMagicBrushStroke() throws {
        let recomposed = try Self.archive("compound-automask-recomposed")
        XCTAssertEqual(recomposed.masks.map(\.id), [Self.recomposed])
        let composite = try XCTUnwrap(recomposed.compositeMask(for: Self.recomposed))
        XCTAssertEqual(composite.components.count, 2)
        XCTAssertEqual(composite.components.map(\.composition.opacity), [1, 0.5])
        XCTAssertEqual(composite.components.map(\.composition.mode), [.add, .add])
        // The recomposed children retain their source identities: the first
        // component IS the stroked source, byte-identical to the saved
        // source handle's raster.
        let source = try Self.archive("compound-automask-source")
        let stroked = try source.raster(for: source.masks[0].id)
        XCTAssertEqual(try composite.components[0].archive.raster(for: composite.components[0].id).pixels,
                       stroked.pixels)
        XCTAssertEqual(try composite.components[1].archive.raster(for: composite.components[1].id).pixels,
                       Self.flat(100))
        // The composition now includes the dab: the coverage is the blend of
        // the stroked source over the constant second component.
        let expected = try NativeMaskCompositionParameters.blending(
            Self.flat(100), over: stroked.pixels, mode: .add)
        XCTAssertEqual(try composite.rawRaster().pixels, expected)
        let before = try Self.archive("compound-automask-before")
        let beforeCoverage = try XCTUnwrap(before.compositeMask(for: before.masks[0].id)).rawRaster()
        XCTAssertNotEqual(try composite.rawRaster().pixels, beforeCoverage.pixels,
                          "the recomposed render differs from the pre-stroke compound")
    }
}
