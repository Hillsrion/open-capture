import Foundation
import XCTest
@testable import ImageCore

/// A fresh zero-arrow native Cover is the measured original state of a new
/// Clone or Heal layer before its first stroke (COVER_NOTES layout).
final class NativeRepairCoverCreationTests: XCTestCase {
    private let id = UUID()

    private func emptyRaster(width: Int = 8, height: Int = 6) -> NativeMaskArchive.Raster {
        NativeMaskArchive.Raster(width: width, height: height,
                                 pixels: [UInt8](repeating: 0, count: width * height))
    }

    func testFreshCoverMatchesTheMeasuredZeroArrowLayout() throws {
        for coverType in [UInt32(1), UInt32(2)] {
            let archive = try NativeMaskArchive.drawingMasks([.init(id: id, raster: emptyRaster())],
                                                            coverType: coverType)
            let metadata = try XCTUnwrap(archive.coverMetadata(for: id))
            XCTAssertEqual(metadata.type, coverType)
            XCTAssertEqual(metadata.arrowCount, 0)
            XCTAssertTrue(metadata.arrows.isEmpty)
            XCTAssertFalse(metadata.hasZoneMap)
            XCTAssertTrue(metadata.cachedGains.isEmpty)
            // The container format round-trips the fresh Cover unchanged.
            let reloaded = try NativeMaskArchive(data: archive.serialized())
            XCTAssertEqual(try reloaded.coverMetadata(for: id), metadata)
            // The asset validates the zero-arrow state and its empty drawing.
            let asset = try NativeMaskAsset(archive: reloaded, id: id)
            XCTAssertEqual(asset.coverMetadata?.type, coverType)
            XCTAssertEqual(asset.raster, emptyRaster())
            // With no arrow there is nothing renderable yet, and the empty
            // Cover must not suppress a sibling repair in the stack.
            XCTAssertNil(asset.nativeRepair)
        }
    }

    func testFreshCoverRefusesUnsupportedTypesAndMultipleRoots() throws {
        XCTAssertThrowsError(try NativeMaskArchive.drawingMasks([.init(id: id, raster: emptyRaster())],
                                                                coverType: 0))
        XCTAssertThrowsError(try NativeMaskArchive.drawingMasks([.init(id: id, raster: emptyRaster())],
                                                                coverType: 3))
        XCTAssertThrowsError(try NativeMaskArchive.drawingMasks(
            [.init(id: id, raster: emptyRaster()), .init(id: UUID(), raster: emptyRaster())], coverType: 1))
    }

    func testFirstExplicitStrokeOnAFreshCoverCreatesItsArrowAndZone() throws {
        let archive = try NativeMaskArchive.drawingMasks(
            [.init(id: id, raster: emptyRaster(width: 24, height: 16))], coverType: 2)
        let source = NativeCoverArrow.Point(x: 4, y: 8)
        let destination = NativeCoverArrow.Point(x: 20, y: 12)
        let painted = try archive.paintingExplicitRepairStroke(for: id, samples: [
            .init(x: 20, y: 12, time: 0, size: 8, hardness: 50, opacity: 1, flow: 100)
        ], seed: 1, edit: .append(source: source, destination: destination))
        let cover = try XCTUnwrap(painted.coverMetadata(for: id))
        XCTAssertEqual(cover.type, 2)
        XCTAssertEqual(cover.arrowCount, 1)
        XCTAssertEqual(cover.arrows.first?.sourceX, source.x)
        XCTAssertEqual(cover.arrows.first?.destinationX, destination.x)
        XCTAssertNotNil(try painted.storedRepairZoneMap(for: id))
        guard case .heal? = try NativeMaskAsset(archive: painted, id: id).nativeRepair,
              try NativeMaskAsset(archive: painted, id: id).nativeRepair?.isRenderable == true else {
            return XCTFail("Expected the first stroke on a fresh Heal Cover to be renderable")
        }
    }

    func testFirstPlacedArrowOnAFreshCoverCommitsThroughTheInsertPath() throws {
        let archive = try NativeMaskArchive.drawingMasks([.init(id: id, raster: emptyRaster())], coverType: 1)
        let inserted = try archive.editingCoverArrows(for: id,
            .insert(rawType: 1, source: .init(x: 2, y: 1), destination: .init(x: 6, y: 3)))
        let cover = try XCTUnwrap(inserted.coverMetadata(for: id))
        XCTAssertEqual(cover.type, 1)
        XCTAssertEqual(cover.arrowCount, 1)
        XCTAssertEqual(cover.arrows.first?.sourceX, 2)
        // The drawing stays empty until a stroke; a placed single Clone with
        // no pending stroke keeps the simple unzoned render path. The bare
        // insert is an unpublished intermediate, not a renderable repair.
        XCTAssertFalse(cover.hasZoneMap)
        if case .unsupported? = try NativeMaskAsset(archive: inserted, id: id).nativeRepair {} else {
            XCTFail("Expected the unpainted placed arrow to stay unrenderable")
        }
    }
}
