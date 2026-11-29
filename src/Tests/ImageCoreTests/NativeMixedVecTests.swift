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
    }
}
