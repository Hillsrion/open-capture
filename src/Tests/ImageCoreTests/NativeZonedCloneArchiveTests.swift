import Foundation
import XCTest
@testable import ImageCore

final class NativeZonedCloneArchiveTests: XCTestCase {
    static func read(_ name: String) throws -> NativeMaskArchive {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "comask",
                                                  subdirectory: "NativeCloneArchive"))
        return try NativeMaskArchive(data: Data(contentsOf: url))
    }

    func testOriginalSingleCloneUsesNoMapButSecondArrowCreatesWeightedZonesWithoutGains() throws {
        let single = try Self.read("single-clone-updated")
        let id = try XCTUnwrap(single.masks.first?.id)
        let initial = try XCTUnwrap(single.coverMetadata(for: id))
        XCTAssertEqual(initial.type, 1)
        XCTAssertEqual(initial.arrows.map(\.rawType), [1])
        XCTAssertNil(try single.storedRepairZoneMap(for: id))
        XCTAssertTrue(initial.cachedGains.isEmpty)

        let pairs: [(String, [SIMD4<Int32>])] = [
            ("disjoint-clone", [.init(128, 300, 112, 176), .init(256, 300, 124, 168)]),
            ("overlapping-clone", [.init(128, 208, 112, 180), .init(164, 208, 136, 180)])
        ]
        for (name, boxes) in pairs {
            let archive = try Self.read(name)
            let cover = try XCTUnwrap(archive.coverMetadata(for: id))
            XCTAssertEqual(cover.type, 1)
            XCTAssertEqual(cover.arrows.map(\.rawType), [1, 1])
            XCTAssertEqual(cover.arrows.first, initial.arrows.first)
            XCTAssertEqual(cover.arrows.map(\.options), [16, 0])
            XCTAssertTrue(cover.cachedGains.isEmpty)
            let zone = try XCTUnwrap(archive.storedRepairZoneMap(for: id))
            XCTAssertEqual(zone.boxes, boxes)
            XCTAssertTrue(zone.tiles.contains { tile in
                tile?.cells.contains { $0.ids[1] != 0 && $0.ids[2] != 0 } == true
            }, "Even the distant stroke has mixed weights on its soft edge after bootstrap")
        }
    }
}
