import XCTest
@testable import ImageCore

/// The mixed-Vec probe parity (the `mixed-vec-dng` oracle scenario):
/// a Clone arrow inserted into a Heal cover and the mirror. The
/// native ACCEPTS the foreign arrow (the cover keeps its own type,
/// the foreign record carries the requested type with OPTIONS 0 -
/// the cover-typed arrows' 0x10 belongs to explicit placements), the
/// weighted mode-102 stroke against the foreign arrow succeeds, the
/// fit regenerates the zone map over the MIXED arrows, and the save
/// is asymmetric: the mixed HEAL cover fails with status 60 until
/// the fit (the zone-map arrow count mismatch), while the mixed
/// CLONE cover saves immediately. The gains attach to the HEAL-typed
/// arrows regardless of the cover's own type (the mixed Clone cover
/// caches the gain at the foreign Heal arrow's ordinal; the mixed
/// Heal cover at its own arrow's).
final class NativeMixedVecTests: XCTestCase {
    static let heal = UUID(uuidString: "88888888-8888-4888-8888-888888888888")!
    static let clone = UUID(uuidString: "99999999-9999-4999-8999-999999999999")!

    private func read(_ name: String) throws -> NativeMaskArchive {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "comask",
                                                  subdirectory: "NativeHealArchive"))
        return try NativeMaskArchive(data: Data(contentsOf: url))
    }

    /// The insert replays byte-exactly through the authoring API: the
    /// foreign record keeps the requested type with options 0 and the
    /// cover metadata is otherwise untouched.
    func testMixedInsertMatchesNative() throws {
        for edge in 0...1 {
            let base = try read("mixed-clone-base-\(edge)")
            let inserted = try base.editingCoverArrows(for: Self.clone, .insert(
                rawType: 2, source: .init(x: 250, y: 46), destination: .init(x: 184, y: 156)))
            let expected = try NativeMaskAsset(archive: try read("mixed-clone-insert-\(edge)"), id: Self.clone)
            let result = try NativeMaskAsset(archive: inserted, id: Self.clone)
            XCTAssertEqual(result.data, expected.data)
            XCTAssertEqual(result.coverMetadata?.type, 1)
            XCTAssertEqual(result.coverMetadata?.arrows.map(\.rawType), [1, 2])
            XCTAssertEqual(result.coverMetadata?.arrows.map(\.options), [16, 0])
            XCTAssertEqual(result.coverMetadata?.hasZoneMap, false)
        }
    }

    /// The fitted mixed covers parse and carry the decoded zone/gain
    /// state: the zone map spans the mixed arrow pair, and the cached
    /// gains sit at the HEAL-typed arrows' ordinals.
    func testMixedFittedZoneAndGains() throws {
        let heal = try NativeMaskAsset(archive: try read("mixed-heal-fitted-0"), id: Self.heal)
        XCTAssertEqual(heal.coverMetadata?.type, 2)
        XCTAssertEqual(heal.coverMetadata?.arrows.map(\.rawType), [2, 1])
        XCTAssertEqual(Array(heal.coverMetadata!.cachedGains.keys), [0])
        XCTAssertEqual(try heal.archive.storedRepairZoneMap(for: Self.heal)?.boxes,
                       [.init(128, 192, 112, 176), .init(164, 208, 136, 180)])

        let clone = try NativeMaskAsset(archive: try read("mixed-clone-fitted-0"), id: Self.clone)
        XCTAssertEqual(clone.coverMetadata?.type, 1)
        XCTAssertEqual(clone.coverMetadata?.arrows.map(\.rawType), [1, 2])
        XCTAssertEqual(Array(clone.coverMetadata!.cachedGains.keys), [1])
        XCTAssertEqual(try clone.archive.storedRepairZoneMap(for: Self.clone)?.boxes,
                       [.init(128, 208, 112, 180), .init(164, 208, 136, 180)])

        let healInput = try XCTUnwrap(heal.nativeRepair)
        let cloneInput = try XCTUnwrap(clone.nativeRepair)
        XCTAssertEqual(healInput.zoned?.arrows.compactMap { $0?.kind }, [.heal, .clone])
        XCTAssertEqual(cloneInput.zoned?.arrows.compactMap { $0?.kind }, [.clone, .heal])
        XCTAssertTrue(healInput.requiresHealBasis)
        XCTAssertTrue(cloneInput.requiresHealBasis)
    }

    /// The mode-102 weighted stroke against the foreign Heal arrow of the
    /// mixed CLONE cover (drawPath x=184 y=156, brush 22/25/100/100) is the
    /// PLAIN COVER-BRUSH DAB at the sample position - the earlier "probe x+8"
    /// reading was the base square masking the dab's left half, not a shift.
    /// The feather's rounding term (BlendDither16's `65 + (s & 127)` band)
    /// makes even old=0 pixels seed-dependent; the solved drawing revisions
    /// are 18 (edge 0) and 40 (edge 1). The record state stays untouched: no
    /// appended Vec, no zone map - the raw-only extend IS the native stroke.
    func testMixedCloneDabReplaysThePlainBrushDeposit() throws {
        for edge in 0...1 {
            let seed: UInt32 = edge == 0 ? 18 : 40
            let before = try NativeMaskAsset(archive: try read("mixed-clone-insert-\(edge)"), id: Self.clone)
            let after = try NativeMaskAsset(archive: try read("mixed-clone-dab-\(edge)"), id: Self.clone)
            let dab = NativeCoverBrushDab(x: 184, y: 156, size: 22, hardness: 25, opacity: 100, flow: 100)
            let drawn = try dab.applying(to: before.raster, seed: seed)
            XCTAssertEqual(drawn, after.raster, "The mixed Clone dab is the plain brush deposit, edge \(edge)")

            let saved = try before.archive.extendingCoveredStroke(for: Self.clone, raster: drawn, index: 1)
            let replayed = try NativeMaskAsset(archive: saved, id: Self.clone)
            XCTAssertEqual(replayed.coverMetadata?.arrows, after.coverMetadata?.arrows)
            XCTAssertEqual(replayed.coverMetadata?.cachedGains, after.coverMetadata?.cachedGains)
            XCTAssertNil(try replayed.archive.storedRepairZoneMap(for: Self.clone))
            XCTAssertNil(try after.archive.storedRepairZoneMap(for: Self.clone))
            XCTAssertEqual(replayed.raster, after.raster)

            // The native save REBUILDS the drawing block table from the Map:
            // the unchanged tile's block is reused byte-identically and the
            // replaced tile's old block is dropped (2 -> 3, not 2 -> 4). With
            // the method-2 Delta encoder and the proven-only compaction the
            // whole serialized archive is byte-identical to the native save.
            let inserted = try before.archive.rasterBlocks(), native = try after.archive.rasterBlocks()
            XCTAssertEqual(inserted.count, 2)
            XCTAssertEqual(native.count, 3)
            XCTAssertEqual(native[0], inserted[0], "The unchanged tile keeps its block")
            XCTAssertEqual(try saved.rasterBlocks(), native, "The rebuilt block table is native, edge \(edge)")
            XCTAssertEqual(saved.serialized(), after.archive.serialized(), "Full archive byte parity, edge \(edge)")
        }
    }
}
