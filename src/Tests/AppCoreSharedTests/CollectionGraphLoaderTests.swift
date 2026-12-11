import DataCore
import SQLite3
import XCTest
@testable import AppCoreShared

final class CollectionGraphLoaderTests: XCTestCase {
    func testMembershipRefreshUpdatesAlbumsNestedChildrenFavoritesAndRecentImportsInPlace() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("refresh-membership-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        let databaseURL = root.appendingPathComponent("Catalog.cocatalogdb")
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 1)
        let writer = DataCoreManager.shared.writer()
        let albumID = try writer.createUserCollection(
            uuid: "album", name: "Album", entity: 2, parentRowID: nil, criteriaXML: nil
        )
        let projectID = try writer.createUserCollection(
            uuid: "project", name: "Project", entity: 7, parentRowID: nil, criteriaXML: nil
        )
        let groupID = try writer.createUserCollection(
            uuid: "group", name: "Group", entity: 1, parentRowID: projectID, criteriaXML: nil
        )
        let nestedID = try writer.createUserCollection(
            uuid: "nested", name: "Nested", entity: 2, parentRowID: groupID, criteriaXML: nil
        )
        let favoriteID = try writer.createFolderFavorite(
            uuid: "favorite", name: "Favorite", path: root.appendingPathComponent("Favorite").path
        )
        let recentID = try writer.createUserCollection(
            uuid: "recent", name: "Recent Imports", entity: 6, parentRowID: nil, criteriaXML: nil
        )
        let reader = DataCoreManager.shared.reader()
        let rootID = try XCTUnwrap(reader.fetchSessionInfo()["ZROOTCOLLECTION"] as? Int)
        try DataCoreManager.shared.execute(query: """
            UPDATE ZCOLLECTION SET ZLASTIMPORTSCOLLECTION = \(recentID) WHERE Z_PK = \(rootID);
            """)
        var imageIDs: [String: Int] = [:]
        for uuid in ["old", "new"] {
            let imageID = try writer.registerImportedImage(
                uuid: "\(uuid)-image", path: root.appendingPathComponent("\(uuid).CR3").path,
                fileName: "\(uuid).CR3", copyIntoCatalog: false
            )
            imageIDs[uuid] = imageID
            try writer.createVariant(uuid: "\(uuid)-variant", imagePK: imageID)
        }
        let membershipIDs = [albumID, nestedID, favoriteID, recentID]
        for id in membershipIDs {
            try DataCoreManager.shared.execute(query: """
                INSERT INTO ZIMAGEINCOLLECTION (Z_ENT, ZCOLLECTION, ZIMAGE)
                    VALUES (0, \(id), \(try XCTUnwrap(imageIDs["old"])));
                """)
        }
        for uuid in ["album", "nested", "favorite", "recent"] {
            try writer.addVariantToCollection(variantUUID: "old-variant", collectionUUID: uuid)
        }
        let images = try DatabaseImageLoader.loadImages(reader: reader, databaseURL: databaseURL, context: nil)
        let graph = try CollectionGraphLoader.load(reader: reader, databaseURL: databaseURL,
                                                   context: nil, images: images)
        let album = try XCTUnwrap(graph.albums.first { $0.uuid == "album" })
        let project = try XCTUnwrap(graph.albums.first { $0.uuid == "project" })
        let group = try XCTUnwrap(project.children.first)
        let nested = try XCTUnwrap(group.children.first)
        let favorite = try XCTUnwrap(graph.favorites.first)
        let recent = try XCTUnwrap(graph.recentImports)
        let members = [album, nested, favorite, recent]
        let collections = graph.albums + graph.favorites + [recent]
        let oldImage = try XCTUnwrap(images.first { $0.imageUUID == "old-image" })
        let newImage = try XCTUnwrap(images.first { $0.imageUUID == "new-image" })
        let selectedCollection = nested
        for collection in members {
            XCTAssertEqual(collection.memberImageUUIDs, ["old-image"])
            XCTAssertEqual(collection.memberVariantUUIDs, ["old-variant"])
            XCTAssertEqual(collection.itemCount, 1)
        }

        // Removed links must stay absent even if the image is later moved out of Trash.
        try DataCoreManager.shared.execute(query: """
            DELETE FROM ZIMAGEINCOLLECTION;
            DELETE FROM ZVARIANTINCOLLECTION;
            """)
        try CollectionGraphLoader.refreshMembership(in: collections, reader: reader)
        CollectionGraphLoader.refreshCounts(in: collections, images: images)
        XCTAssertFalse(oldImage.isTrashed)
        for collection in members + [group, project] {
            XCTAssertTrue(collection.memberImageUUIDs.isEmpty)
            XCTAssertTrue(collection.memberVariantUUIDs.isEmpty)
            XCTAssertEqual(collection.itemCount, 0)
            XCTAssertFalse(CollectionGraphLoader.contains(oldImage, in: collection))
        }

        for id in membershipIDs {
            try DataCoreManager.shared.execute(query: """
                INSERT INTO ZIMAGEINCOLLECTION (Z_ENT, ZCOLLECTION, ZIMAGE)
                    VALUES (0, \(id), \(try XCTUnwrap(imageIDs["new"])));
                """)
        }
        for uuid in ["album", "nested", "favorite", "recent"] {
            try writer.addVariantToCollection(variantUUID: "new-variant", collectionUUID: uuid)
        }
        try CollectionGraphLoader.refreshMembership(in: collections, reader: reader)
        CollectionGraphLoader.refreshCounts(in: collections, images: images)
        for collection in members {
            XCTAssertEqual(collection.memberImageUUIDs, ["new-image"])
            XCTAssertEqual(collection.memberVariantUUIDs, ["new-variant"])
            XCTAssertEqual(collection.itemCount, 1)
        }
        for collection in members + [group, project] {
            XCTAssertFalse(CollectionGraphLoader.contains(oldImage, in: collection))
            XCTAssertTrue(CollectionGraphLoader.contains(newImage, in: collection))
            XCTAssertEqual(collection.itemCount, 1)
        }
        XCTAssertTrue(graph.albums.first { $0.uuid == "album" } === album)
        XCTAssertTrue(graph.albums.first { $0.uuid == "project" } === project)
        XCTAssertTrue(project.children.first === group)
        XCTAssertTrue(group.children.first === selectedCollection)
        XCTAssertTrue(nested.parent === group)
        XCTAssertTrue(group.parent === project)
        XCTAssertTrue(graph.favorites.first === favorite)
        XCTAssertTrue(graph.recentImports === recent)
    }

    func testMembershipRefreshPreservesAllMembersWhenReaderFails() throws {
        let parent = CollectionBase(uuid: "parent", context: nil)
        let child = CollectionBase(uuid: "child", context: nil)
        let recent = CollectionBase(uuid: "recent", context: nil)
        parent.children = [child]
        child.parent = parent
        for (index, collection) in [parent, child, recent].enumerated() {
            collection.databaseRowID = Int64(index + 1)
            collection.memberImageUUIDs = ["saved-image"]
            collection.memberVariantUUIDs = ["saved-variant"]
            collection.itemCount = 1
        }
        XCTAssertThrowsError(try CollectionGraphLoader.refreshMembership(
            in: [parent, recent], reader: DatabaseReader(database: nil)
        ))

        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(":memory:", &database), SQLITE_OK)
        let db = try XCTUnwrap(database)
        defer { sqlite3_close(db) }
        // Image membership reads succeed with empty results; the final variant-link read fails.
        let schema = """
            CREATE TABLE ZIMAGE (Z_PK INTEGER, ZINDEX INTEGER, ZIMAGEUUID TEXT);
            CREATE TABLE ZVARIANT (Z_PK INTEGER, ZINDEX INTEGER, ZIMAGE INTEGER, ZVARIANTUUID TEXT);
            CREATE TABLE ZIMAGEINCOLLECTION (Z_PK INTEGER, ZCOLLECTION INTEGER, ZIMAGE INTEGER);
            CREATE TABLE ZVARIANTINCOLLECTION (ZCOLLECTION INTEGER, ZVARIANT INTEGER);
            """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)
        XCTAssertThrowsError(try CollectionGraphLoader.refreshMembership(
            in: [parent, recent], reader: DatabaseReader(database: db)
        ))
        for collection in [parent, child, recent] {
            XCTAssertEqual(collection.memberImageUUIDs, ["saved-image"])
            XCTAssertEqual(collection.memberVariantUUIDs, ["saved-variant"])
            XCTAssertEqual(collection.itemCount, 1)
        }
        XCTAssertTrue(parent.children.first === child)
        XCTAssertTrue(child.parent === parent)
    }

    func testSmartCriteriaXMLRoundTripsOnlyVerifiedConditions() {
        let rating = COFilterPredicate(minRating: 5, maxRating: 5)
        let ratingXML = CaptureOneSmartCriteriaParser.xml(from: rating)
        XCTAssertEqual(CaptureOneSmartCriteriaParser.predicate(from: ratingXML)?.minRating, 5)
        XCTAssertEqual(CaptureOneSmartCriteriaParser.predicate(from: ratingXML)?.maxRating, 5)

        let color = COFilterPredicate(colorTags: [3])
        let colorXML = CaptureOneSmartCriteriaParser.xml(from: color)
        XCTAssertEqual(CaptureOneSmartCriteriaParser.predicate(from: colorXML)?.colorTags, [3])
        XCTAssertEqual(CaptureOneSmartCriteriaParser.xml(from: COFilterPredicate()), "")
        XCTAssertNil(CaptureOneSmartCriteriaParser.xml(from: COFilterPredicate(minRating: 3)))
        XCTAssertNil(CaptureOneSmartCriteriaParser.xml(from: COFilterPredicate(searchText: "portrait")))
    }

    func testNativeSmartAlbumGroupsRoundTripAndMatchTheReopenedCatalog() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: directory)
        }
        let url = directory.appendingPathComponent("Smart.cocatalogdb")
        try DataCoreManager.shared.createDatabase(at: url, for: 1)
        let writer = DataCoreManager.shared.writer()
        let reader = DataCoreManager.shared.reader()
        let session = SessionBase(documentUUID: "smart-test", type: 1, context: nil)
        let smart = try session.addUserAlbum(name: "Selected", isSmart: true)
        let criteria = SmartAlbumCriteria(join: .any, groups: [
            .init(join: .all, rules: [
                .init(field: .rating, comparison: .atLeast, value: "4"),
                .init(field: .colorTag, value: "4"),
                .init(field: .rating, value: "0", enabled: false),
            ]),
            .init(join: .all, rules: [.init(field: .imageName, comparison: .contains, value: "créme & sucre")]),
        ])
        let xml = try XCTUnwrap(CaptureOneSmartCriteriaParser.xml(from: criteria))
        let decoded = try XCTUnwrap(CaptureOneSmartCriteriaParser.criteria(from: xml))
        XCTAssertEqual(CaptureOneSmartCriteriaParser.xml(from: decoded), xml)
        XCTAssertEqual(decoded.groups[0].rules[2].enabled, false)
        XCTAssertTrue(xml.contains("&amp;"))
        try writer.updateSmartAlbumCriteria(uuid: smart.uuid, name: "Selected", criteriaXML: xml)

        func addImage(_ name: String, rating: Int, tag: Int) throws {
            let image = try writer.registerImportedImage(uuid: name, path: directory.appendingPathComponent(name).path,
                                                         fileName: name, copyIntoCatalog: false)
            try writer.createVariant(uuid: "\(name)-variant", imagePK: image)
            try writer.updateVariantMetadata(uuid: "\(name)-variant", rating: rating, colorTag: tag)
        }
        try addImage("Green.jpg", rating: 5, tag: 4)
        try addImage("Rated.jpg", rating: 4, tag: 0)
        try addImage("Creme & Sucre.jpg", rating: 1, tag: 0)
        try addImage("Neither.jpg", rating: 0, tag: 4)

        let images = try DatabaseImageLoader.loadImages(reader: reader, databaseURL: url, context: nil)
        let reopened = SessionBase(documentUUID: "smart-test", type: 1, context: nil)
        try reopened.synchronizeCollections(images: images)
        let saved = try XCTUnwrap(reopened.libraryUserCollections.first as? MOSmartCollection)
        XCTAssertTrue(saved.isComplete)
        XCTAssertEqual(saved.itemCount, 2)
        XCTAssertEqual(Set(images.filter { CollectionGraphLoader.contains($0, in: saved) }.map(\.imageUUID)),
                       ["Green.jpg", "Creme & Sucre.jpg"])
        XCTAssertEqual(Set(try saved.fetchVariants()), ["Green.jpg-variant", "Creme & Sucre.jpg-variant"])

        try writer.updateVariantMetadata(uuid: "Rated.jpg-variant", rating: 4, colorTag: 4)
        let refreshed = try DatabaseImageLoader.loadImages(reader: reader, databaseURL: url, context: nil)
        CollectionGraphLoader.refreshCounts(in: [saved], images: refreshed)
        XCTAssertEqual(saved.itemCount, 3)
    }

    func testUnknownConditionsNeverSilentlyBecomeAllImages() {
        let xml = """
        <MatchOperator Kind="OR"><MatchOperator Kind="AND">
          <Condition Enabled="YES"><Key>Unknown</Key><Operator>0</Operator><Criterion>1</Criterion></Condition>
        </MatchOperator></MatchOperator>
        """
        let smart = MOSmartCollection(uuid: "unsupported", context: nil)
        smart.loadAlbumCriteria(xml: xml)
        XCTAssertNil(smart.albumCriteria)
        XCTAssertFalse(smart.isComplete)
        XCTAssertEqual(smart.smartCriteriaXML, xml)
    }

    func testMOSmartCollectionUpdateWritesOriginalCriteriaColumn() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("smart-album-\(UUID().uuidString).cosessiondb")
        try FileManager.default.copyItem(at: source, to: destination)
        defer {
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: destination)
        }
        try DataCoreManager.shared.openDatabase(at: destination)
        let original = try XCTUnwrap(DataCoreManager.shared.reader().fetchCollectionRows()
            .first { ($0["ZNAME"] as? String) == "Cinq étoiles" })
        XCTAssertEqual(original["ZSMARTCRITERIA"] as? String,
                       CaptureOneSmartCriteriaParser.xml(from: COFilterPredicate(minRating: 5, maxRating: 5)))
        let uuid = try XCTUnwrap(original["ZUUID"] as? String)
        let xml = try XCTUnwrap(CaptureOneSmartCriteriaParser.xml(
            from: COFilterPredicate(colorTags: [2])
        ))
        try DataCoreManager.shared.writer().updateSmartAlbumCriteria(
            uuid: uuid, name: "Orange", criteriaXML: xml
        )
        let updated = try XCTUnwrap(DataCoreManager.shared.reader().fetchCollectionRows()
            .first { ($0["ZUUID"] as? String) == uuid })
        XCTAssertEqual(updated["ZNAME"] as? String, "Orange")
        XCTAssertEqual(updated["ZSMARTCRITERIA"] as? String, xml)
        XCTAssertEqual(CaptureOneSmartCriteriaParser.predicate(
            from: updated["ZSMARTCRITERIA"] as? String
        )?.colorTags, [2])
        XCTAssertThrowsError(try DataCoreManager.shared.writer().updateSmartAlbumCriteria(
            uuid: "missing", name: "Missing", criteriaXML: xml
        ))
    }

    func testOriginalSessionAcceptsCreatedCollectionsAndFavorites() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("original-collections-\(UUID().uuidString).cosessiondb")
        try FileManager.default.copyItem(at: source, to: destination)
        defer {
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: destination)
        }
        try DataCoreManager.shared.openDatabase(at: destination)
        let info = try DataCoreManager.shared.reader().fetchSessionInfo()
        let session = SessionBase(dictionary: info, context: nil)
        let project = try session.addUserCollection(name: "New Project", type: 3)
        let album = try session.addUserCollection(name: "New Album", type: 1, parent: project)
        try session.addUserFavourite(path: destination.deletingLastPathComponent().path)
        let favorite = try XCTUnwrap(session.arrangedUserFavouriteCollections.first)
        let rows = try DataCoreManager.shared.reader().fetchCollectionRows()
        XCTAssertEqual(rows.first { ($0["ZUUID"] as? String) == album.uuid }?["ZPARENT"] as? Int,
                       Int(try XCTUnwrap(project.databaseRowID)))
        XCTAssertNotNil(rows.first { ($0["ZUUID"] as? String) == favorite.uuid }?["ZFOLDERLOCATION"])
        try session.removeUserAlbum(uuid: project.uuid)
        try session.removeUserFavourite(uuid: favorite.uuid)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchCollectionRows().count, 7)
    }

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
        let rated = try XCTUnwrap(graph.albums[0] as? MOSmartCollection)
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
        XCTAssertTrue(try writer.addVariantToCollection(variantUUID: "variant-1", collectionUUID: "album-1"))
        XCTAssertFalse(try writer.addVariantToCollection(variantUUID: "variant-1", collectionUUID: "album-1"))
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

    func testCreatedCollectionHierarchyPersistsAcrossReload() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("new-collections-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        let databaseURL = root.appendingPathComponent("Catalog.cocatalogdb")
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 1)
        let session = SessionBase(documentUUID: "test-collections", type: 1, context: nil)
        let project = try session.addUserCollection(name: "Project", type: 3)
        let album = try session.addUserCollection(name: "Album", type: 1, parent: project)
        let smart = try session.addUserCollection(name: "Smart", type: 2, parent: project)
        let group = try session.addUserCollection(name: "Group", type: 4)
        XCTAssertEqual(session.libraryUserCollections.map(\.uuid), [project.uuid, group.uuid])
        XCTAssertTrue(smart is MOSmartCollection)
        XCTAssertNotNil(project.databaseRowID)
        XCTAssertNotNil(album.databaseRowID)
        XCTAssertNotNil(group.databaseRowID)
        try DataCoreManager.shared.writer().updateCollectionName(uuid: album.uuid, name: "Renamed")

        let rows = try DataCoreManager.shared.reader().fetchCollectionRows()
        XCTAssertEqual(rows.count, 5) // root plus four user collections
        let info = try DataCoreManager.shared.reader().fetchSessionInfo()
        XCTAssertNotNil(info["ZROOTCOLLECTION"])
        let graph = try CollectionGraphLoader.load(
            reader: DataCoreManager.shared.reader(), databaseURL: databaseURL,
            context: nil, images: []
        )
        XCTAssertEqual(graph.albums.map(\.name), ["Project", "Group"])
        XCTAssertEqual(graph.albums[0].children.map(\.name), ["Renamed", "Smart"])
        XCTAssertTrue(graph.albums[0].children[1] is MOSmartCollection)
        XCTAssertEqual((graph.albums[0].children[1] as? MOSmartCollection)?.smartCriteriaXML, "")
        let reopened = SessionBase(documentUUID: "test-collections", type: 1, context: nil)
        try reopened.synchronizeCollections(images: [])
        XCTAssertEqual(reopened.libraryUserCollections.map(\.uuid), [project.uuid, group.uuid])
        XCTAssertEqual(reopened.libraryUserCollections.first?.children.map(\.name), ["Renamed", "Smart"])

        let writer = DataCoreManager.shared.writer()
        let imagePK = try writer.registerImportedImage(
            uuid: "delete-image", path: root.appendingPathComponent("photo.CR3").path,
            fileName: "photo.CR3", copyIntoCatalog: false
        )
        try writer.createVariant(uuid: "delete-variant", imagePK: imagePK)
        try writer.createVariant(uuid: "delete-variant-2", imagePK: imagePK)
        let image = ImageBase(imageUUID: "delete-image", path: root.appendingPathComponent("photo.CR3").path,
                              context: nil)
        let first = VariantBase(variantUUID: "delete-variant", image: image, context: nil)
        let second = VariantBase(variantUUID: "delete-variant-2", image: image, context: nil)
        image.variants = [first, second]
        try SessionFolderManager.shared.addToAlbum(variant: first, album: album)
        try SessionFolderManager.shared.addToAlbum(variant: second, album: album)
        XCTAssertEqual(album.itemCount, 1)
        XCTAssertEqual(project.itemCount, 1)
        let sibling = try session.addUserCollection(name: "Sibling", type: 1, parent: project)
        try SessionFolderManager.shared.addToAlbum(variant: second, album: sibling)
        try SessionFolderManager.shared.addToAlbum(variant: second, album: sibling)
        XCTAssertEqual(sibling.itemCount, 1)
        XCTAssertEqual(project.itemCount, 1)
        try session.removeUserAlbum(uuid: project.uuid)
        XCTAssertEqual(session.arrangedUserAlbumCollections.map(\.name), ["Group"])
        XCTAssertTrue(try DataCoreManager.shared.reader().fetchVariantCollectionRows().isEmpty)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchCollectionRows().count, 2)
        let rootUUID = try XCTUnwrap(try DataCoreManager.shared.reader().fetchCollectionRows()
            .first { ($0["ZNAME"] as? String) == "root" }?["ZUUID"] as? String)
        XCTAssertThrowsError(try writer.deleteUserCollection(uuid: rootUUID))
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchCollectionRows().count, 2)

        let favoritePath = root.appendingPathComponent("Favorites").path
        try session.addUserFavourite(path: favoritePath)
        let favorite = try XCTUnwrap(session.arrangedUserFavouriteCollections.first)
        let refreshed = try CollectionGraphLoader.load(
            reader: DataCoreManager.shared.reader(), databaseURL: databaseURL,
            context: nil, images: []
        )
        XCTAssertEqual(refreshed.favorites.map(\.folderPath), [favoritePath])
        XCTAssertEqual(refreshed.favorites.map(\.uuid), [favorite.uuid])
        try session.removeUserFavourite(uuid: favorite.uuid)
        XCTAssertTrue(session.arrangedUserFavouriteCollections.isEmpty)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchCollectionRows().count, 2)
    }

    func testCatalogRecentImportsUsesRootReferenceAndSavedMembership() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("recent-imports-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        let databaseURL = root.appendingPathComponent("Catalog.cocatalogdb")
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 1)
        let writer = DataCoreManager.shared.writer()
        let albumID = try writer.createUserCollection(
            uuid: "ordinary-album", name: "Ordinary", entity: 2,
            parentRowID: nil, criteriaXML: nil
        )
        let recentID = try writer.createUserCollection(
            uuid: "recent-imports", name: "Recent Imports", entity: 6,
            parentRowID: nil, criteriaXML: nil
        )
        let rootID = try XCTUnwrap(DataCoreManager.shared.reader().fetchSessionInfo()["ZROOTCOLLECTION"] as? Int)
        try DataCoreManager.shared.execute(query: """
            UPDATE ZCOLLECTION SET ZLASTIMPORTSCOLLECTION = \(recentID) WHERE Z_PK = \(rootID);
            """)
        let imagePK = try writer.registerImportedImage(
            uuid: "recent-image", path: root.appendingPathComponent("recent.CR3").path,
            fileName: "recent.CR3", copyIntoCatalog: false
        )
        try writer.createVariant(uuid: "recent-variant", imagePK: imagePK)
        try writer.addVariantToCollection(variantUUID: "recent-variant", collectionUUID: "recent-imports")

        let images = try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: nil
        )
        let graph = try CollectionGraphLoader.load(
            reader: DataCoreManager.shared.reader(), databaseURL: databaseURL,
            context: nil, images: images
        )
        XCTAssertEqual(graph.albums.map(\.name), ["Ordinary"])
        XCTAssertEqual(graph.albums.first?.databaseRowID, albumID)
        XCTAssertEqual(graph.recentImports?.memberVariantUUIDs, ["recent-variant"])
        XCTAssertEqual(graph.recentImports?.itemCount, 1)
        XCTAssertThrowsError(try writer.deleteUserCollection(uuid: "recent-imports"))
    }
}
