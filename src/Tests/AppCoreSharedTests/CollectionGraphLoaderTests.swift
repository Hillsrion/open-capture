import DataCore
import SQLite3
import XCTest
@testable import AppCoreShared

final class CollectionGraphLoaderTests: XCTestCase {
    func testOriginalSessionRestoresSmartCollectionsAndFolderLinks() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        var database: OpaquePointer?
        guard sqlite3_open_v2(fixture.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let database else {
            XCTFail("Original session database is unavailable")
            return
        }
        defer { sqlite3_close(database) }
        let reader = DatabaseReader(database: database)
        let images = try DatabaseImageLoader.loadImages(reader: reader, databaseURL: fixture, context: nil)
        let graph = try CollectionGraphLoader.load(reader: reader, databaseURL: fixture,
                                                   context: nil, images: images)

        XCTAssertEqual(graph.albums.map(\.name), ["Cinq étoiles", "Toutes les images"])
        XCTAssertTrue(graph.favorites.isEmpty)
        let rated = try XCTUnwrap(graph.albums[0] as? SmartAlbum)
        XCTAssertEqual(rated.predicate?.minRating, 5)
        XCTAssertEqual(rated.predicate?.maxRating, 5)
        XCTAssertEqual(rated.itemCount, 0)
        XCTAssertEqual(graph.albums[1].itemCount, 92)
        let links = try reader.fetchImageCollectionRows()
        XCTAssertEqual(links.count, 92)
        XCTAssertEqual(links.filter { ($0["ZCOLLECTION"] as? Int) == 2 }.count, 69)
        XCTAssertEqual(links.filter { ($0["ZCOLLECTION"] as? Int) == 3 }.count, 14)
        XCTAssertEqual(links.filter { ($0["ZCOLLECTION"] as? Int) == 4 }.count, 9)
    }

    func testNestedAlbumRestoresVariantMembership() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("collection-graph-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        let databaseURL = root.appendingPathComponent("Session.cosessiondb")
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let writer = DataCoreManager.shared.writer()
        let imagePK = try writer.registerImportedImage(
            uuid: "image-1", path: root.appendingPathComponent("photo.CR3").path,
            fileName: "photo.CR3", copyIntoCatalog: false
        )
        try writer.createVariant(uuid: "variant-1", imagePK: imagePK)
        try DataCoreManager.shared.execute(query: """
            INSERT INTO ZCOLLECTION (Z_ENT, Z_PK, ZUUID, ZNAME) VALUES (7, 1, 'root-1', 'root');
            INSERT INTO ZCOLLECTION (Z_ENT, Z_PK, ZUUID, ZNAME, ZPARENT)
                VALUES (7, 2, 'project-1', 'Project', 1);
            INSERT INTO ZCOLLECTION (Z_ENT, Z_PK, ZUUID, ZNAME, ZPARENT)
                VALUES (2, 3, 'album-1', 'Album', 2);
            UPDATE ZDOCUMENTCONTENT SET ZROOTCOLLECTION = 1;
            """)
        try writer.addVariantToCollection(variantUUID: "variant-1", collectionUUID: "album-1")
        let reader = DataCoreManager.shared.reader()
        let images = try DatabaseImageLoader.loadImages(reader: reader, databaseURL: databaseURL, context: nil)
        let graph = try CollectionGraphLoader.load(reader: reader, databaseURL: databaseURL,
                                                   context: nil, images: images)

        XCTAssertEqual(graph.albums.map(\.name), ["Project"])
        let album = try XCTUnwrap(graph.albums[0].children.first)
        XCTAssertEqual(album.name, "Album")
        XCTAssertEqual(album.parent?.uuid, "project-1")
        XCTAssertEqual(album.memberVariantUUIDs, ["variant-1"])
        XCTAssertEqual(album.itemCount, 1)
        XCTAssertEqual(graph.albums[0].itemCount, 1)
        XCTAssertTrue(CollectionGraphLoader.contains(try XCTUnwrap(images.first), in: graph.albums[0]))
        XCTAssertEqual(try reader.fetchVariantCollectionRows().first?["Z_ENT"] as? Int, 48)
    }
}
