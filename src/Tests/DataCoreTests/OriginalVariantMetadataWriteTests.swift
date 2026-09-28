import AppCoreShared
import DataCore
import XCTest

final class OriginalVariantMetadataWriteTests: XCTestCase {
    func testRatingAndColorWriteThroughOriginalLayerMetadataRelationship() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("variant-metadata-\(UUID().uuidString).cosessiondb")
        try FileManager.default.copyItem(at: source, to: destination)
        defer {
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: destination)
        }
        try DataCoreManager.shared.openDatabase(at: destination)
        let variant = try XCTUnwrap(DataCoreManager.shared.reader().fetchVariantRows().first)
        let uuid = try XCTUnwrap(variant["ZVARIANTUUID"] as? String)

        try DataCoreManager.shared.writer().updateVariantMetadata(uuid: uuid, rating: 5, colorTag: 4)
        let metadata = try DataCoreManager.shared.reader().fetchVariantMetadata(uuid: uuid)
        XCTAssertEqual(metadata["ZBASIC_RATING"] as? Int, 5)
        XCTAssertEqual(metadata["ZCOLOR_TAG_INDEX"] as? Int, 4)
        let savedVariant = try XCTUnwrap(DataCoreManager.shared.reader().fetchVariantRows()
            .first { ($0["ZVARIANTUUID"] as? String) == uuid })
        XCTAssertEqual(savedVariant["ZISMODIFIED"] as? Int, 1)

        XCTAssertThrowsError(try DataCoreManager.shared.writer().updateVariantMetadata(
            uuid: "missing-variant", rating: 3, colorTag: 1
        ))
        let afterFailure = try DataCoreManager.shared.reader().fetchVariantMetadata(uuid: uuid)
        XCTAssertEqual(afterFailure["ZBASIC_RATING"] as? Int, 5)
    }
}
