import DataCore
import Foundation
import XCTest
@testable import AppCoreShared

final class CollectionOrderingTests: XCTestCase {
    private var root: URL!
    private var database: URL!

    override func setUpWithError() throws {
        DataCoreManager.shared.closeDatabase()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("CollectionOrderingTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        database = root.appendingPathComponent("Document.cosessiondb")
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
    }

    func testSessionSortsAlbumsAndFavoritesTogetherWhileKeepingFixedCollections() throws {
        let session = try makeSession(type: 0)
        let zulu = try session.addUserAlbum(name: "Zulu")
        try session.addUserFavourite(path: root.appendingPathComponent("Favorite 10").path)
        let alpha10 = try session.addUserAlbum(name: "Alpha 10")
        try session.addUserFavourite(path: root.appendingPathComponent("Favorite 2").path)
        let alpha2 = try session.addUserAlbum(name: "alpha 2")
        let writer = DataCoreManager.shared.writer()
        let fixed = try writer.createFolderFavorite(uuid: "capture", name: "Capture", path: root.appendingPathComponent("Capture").path)
        let rootID = try XCTUnwrap(DataCoreManager.shared.reader().fetchSessionInfo()["ZROOTCOLLECTION"] as? Int)
        try DataCoreManager.shared.execute(query: """
            UPDATE ZCOLLECTION SET ZCAPTURECOLLECTION = \(fixed) WHERE Z_PK = \(rootID);
            UPDATE ZCOLLECTION SET ZADDEDBYUSER = 0 WHERE Z_PK = \(fixed);
            """)
        let fixedIndex = try XCTUnwrap(indices()["capture"])
        // As in C1, the session action starts at the root even when invoked on an album.
        try session.sortUserCollectionsByName(in: zulu)
        XCTAssertEqual(session.arrangedUserAlbumCollections.map(\.uuid), [alpha2.uuid, alpha10.uuid, zulu.uuid])
        XCTAssertEqual(session.arrangedUserFavouriteCollections.map(\.name), ["Favorite 2", "Favorite 10"])
        XCTAssertTrue(session.arrangedUserAlbumCollections.last === zulu)
        XCTAssertEqual(try children(of: Int64(rootID)).map { $0["ZNAME"] as? String },
                       ["Capture", "alpha 2", "Alpha 10", "Favorite 2", "Favorite 10", "Zulu"])
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchCollectionRows().first { ($0["Z_PK"] as? Int) == rootID }?["ZCAPTURECOLLECTION"] as? Int,
                       Int(fixed))
        XCTAssertEqual(try indices()["capture"], fixedIndex)
        XCTAssertEqual(try indices()[alpha2.uuid], fixedIndex + 128)
        XCTAssertEqual(try indices()[alpha10.uuid], fixedIndex + 256)
        XCTAssertTrue(session.isDirty)
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: database)
        try session.synchronizeCollections(images: [])
        XCTAssertEqual(session.arrangedUserAlbumCollections.map(\.uuid), [alpha2.uuid, alpha10.uuid, zulu.uuid])
        XCTAssertEqual(session.arrangedUserFavouriteCollections.map(\.name), ["Favorite 2", "Favorite 10"])
    }

    func testCatalogSortRecursesOnlyIntoChosenSubtreeAndKeepsMembershipCriteriaAndObjects() throws {
        let session = try makeSession(type: 1)
        let target = try session.addUserCollection(name: "Zulu Project", type: 3)
        let other = try session.addUserCollection(name: "Alpha Project", type: 3)
        let group = try session.addUserCollection(name: "Group", type: 4, parent: target)
        let album10 = try session.addUserCollection(name: "Album 10", type: 1, parent: group)
        let album2 = try session.addUserCollection(name: "album 2", type: 1, parent: group)
        let smart = try session.addUserCollection(name: "Album 1", type: 2, parent: group)
        let otherZulu = try session.addUserCollection(name: "Zulu", type: 1, parent: other)
        let otherAlpha = try session.addUserCollection(name: "Alpha", type: 1, parent: other)
        let writer = DataCoreManager.shared.writer()
        let criteria = "<MatchOperator Operator=\"FutureC1Operator\"><Unknown/></MatchOperator>"
        try writer.updateSmartAlbumCriteria(uuid: smart.uuid, name: "Album 1", criteriaXML: criteria)
        let imageID = try writer.registerImportedImage(uuid: "image", path: root.appendingPathComponent("frame.nef").path,
                                                      fileName: "frame.nef", copyIntoCatalog: false)
        try writer.createVariant(uuid: "variant", imagePK: imageID)
        try writer.applyStyleAdjustments(variantUUID: "variant", adjustments: ["ZEXPOSURE": 1.5])
        _ = try writer.addVariantToCollection(variantUUID: "variant", collectionUUID: album10.uuid)
        let reader = DataCoreManager.shared.reader()
        let links = try reader.fetchVariantCollectionRows().map { NSDictionary(dictionary: $0) }
        let layerRows = try reader.fetchVariantLayerRows().map { NSDictionary(dictionary: $0) }
        let originalIndices = try indices()
        try session.sortUserCollectionsByName(in: target)
        XCTAssertEqual(session.arrangedUserAlbumCollections.map(\.uuid), [target.uuid, other.uuid])
        XCTAssertEqual(group.children.map(\.uuid), [smart.uuid, album2.uuid, album10.uuid])
        XCTAssertEqual(other.children.map(\.uuid), [otherZulu.uuid, otherAlpha.uuid])
        XCTAssertTrue(target.children.first === group)
        XCTAssertTrue(group.children.last === album10)
        XCTAssertTrue(album10.parent === group)
        XCTAssertEqual(try reader.fetchVariantCollectionRows().map { NSDictionary(dictionary: $0) }, links)
        XCTAssertEqual(try reader.fetchVariantLayerRows().map { NSDictionary(dictionary: $0) }, layerRows)
        XCTAssertEqual(try reader.fetchCollectionRows().first { ($0["ZUUID"] as? String) == smart.uuid }?["ZSMARTCRITERIA"] as? String, criteria)
        let after = try indices()
        for collection in [target, other, otherZulu, otherAlpha] {
            XCTAssertEqual(after[collection.uuid], originalIndices[collection.uuid])
        }
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: database)
        try session.synchronizeCollections(images: [])
        let reopenedGroup = try XCTUnwrap(session.arrangedUserAlbumCollections.first?.children.first)
        XCTAssertEqual(reopenedGroup.children.map(\.uuid), [smart.uuid, album2.uuid, album10.uuid])
        XCTAssertEqual(reopenedGroup.children.first?.smartCriteriaXML, criteria)
        XCTAssertFalse(try XCTUnwrap(reopenedGroup.children.first).isComplete)
    }

    func testOriginalComparatorUsesNumericCaseAndDiacriticInsensitiveComparisonWithStableTies() throws {
        let session = try makeSession(type: 1)
        let names = ["album 10", "\u{00e1}LBUM 2", "Album 2", "Album 1"]
        for name in names { _ = try session.addUserAlbum(name: name) }
        try session.sortUserCollectionsByName()
        XCTAssertEqual(session.arrangedUserAlbumCollections.compactMap(\.name),
                       ["Album 1", "\u{00e1}LBUM 2", "Album 2", "album 10"])
        let once = try indices()
        XCTAssertEqual(once.values.sorted(), [127, 255, 383, 511])
        try session.sortUserCollectionsByName()
        XCTAssertEqual(try indices(), once)
    }

    func testFailureRollsBackAllIndicesAndDoesNotReorderLiveObjects() throws {
        let session = try makeSession(type: 1)
        let project = try session.addUserCollection(name: "Project", type: 3)
        let zulu = try session.addUserCollection(name: "Zulu", type: 1, parent: project)
        let alpha = try session.addUserCollection(name: "Alpha", type: 1, parent: project)
        let originalIndices = try indices()
        session.isDirty = false
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER reject_collection_sort BEFORE UPDATE OF ZCOLLECTIONINDEX ON ZCOLLECTION
            WHEN NEW.ZUUID = '\(alpha.uuid)' BEGIN SELECT RAISE(ABORT, 'injected sorting failure'); END;
            """)
        XCTAssertThrowsError(try session.sortUserCollectionsByName())
        XCTAssertEqual(try indices(), originalIndices)
        XCTAssertEqual(project.children.map(\.uuid), [zulu.uuid, alpha.uuid])
        XCTAssertTrue(project.children.first === zulu)
        XCTAssertFalse(session.isDirty)
        try DataCoreManager.shared.execute(query: "DROP TRIGGER reject_collection_sort;")
        try session.sortUserCollectionsByName()
        XCTAssertEqual(project.children.map(\.uuid), [alpha.uuid, zulu.uuid])
    }

    func testReadOnlyForeignCollectionAndOpenTransactionCannotPublishSortedState() throws {
        let session = try makeSession(type: 1)
        let zulu = try session.addUserAlbum(name: "Zulu")
        let alpha = try session.addUserAlbum(name: "Alpha")
        session.isDirty = false
        let original = try indices()
        session.readOnly = true
        XCTAssertThrowsError(try session.sortUserCollectionsByName())
        session.readOnly = false
        let foreign = CollectionBase(uuid: zulu.uuid, context: nil)
        XCTAssertThrowsError(try session.sortUserCollectionsByName(in: foreign))
        XCTAssertThrowsError(try session.sortUserCollectionsByName(in: alpha))
        try DataCoreManager.shared.execute(query: "BEGIN IMMEDIATE TRANSACTION;")
        XCTAssertThrowsError(try session.sortUserCollectionsByName())
        try DataCoreManager.shared.execute(query: "ROLLBACK;")
        XCTAssertEqual(try indices(), original)
        XCTAssertEqual(session.arrangedUserAlbumCollections.map(\.uuid), [zulu.uuid, alpha.uuid])
        XCTAssertFalse(session.isDirty)
    }

    func testCycleIsRejectedBeforeAnyOrderingWrite() throws {
        let session = try makeSession(type: 1)
        let group = try session.addUserCollection(name: "Group", type: 4)
        let rootID = try XCTUnwrap(DataCoreManager.shared.reader().fetchSessionInfo()["ZROOTCOLLECTION"] as? Int)
        try DataCoreManager.shared.execute(query: "UPDATE ZCOLLECTION SET ZPARENT = \(try XCTUnwrap(group.databaseRowID)) WHERE Z_PK = \(rootID);")
        let original = try indices()
        XCTAssertThrowsError(try session.sortUserCollectionsByName())
        XCTAssertEqual(try indices(), original)
    }

    func testEmptyDocumentSortDoesNotCreateRootOrDirtyModel() throws {
        let session = try makeSession(type: 0)
        try session.sortUserCollectionsByName()
        XCTAssertFalse(session.isDirty)
        XCTAssertTrue(try DataCoreManager.shared.reader().fetchCollectionRows().isEmpty)
        XCTAssertNil(try DataCoreManager.shared.reader().fetchSessionInfo()["ZROOTCOLLECTION"])
    }

    func testSparseIndexOverflowRejectsSortingAndCreationWithoutPartialChanges() throws {
        let session = try makeSession(type: 1)
        let zulu = try session.addUserAlbum(name: "Zulu")
        let alpha = try session.addUserAlbum(name: "Alpha")
        let fixed = try DataCoreManager.shared.writer().createFolderFavorite(
            uuid: "fixed", name: "Fixed", path: root.appendingPathComponent("Fixed").path
        )
        try DataCoreManager.shared.execute(query: """
            UPDATE ZCOLLECTION SET ZADDEDBYUSER = 0, ZCOLLECTIONINDEX = \(Int64.max) WHERE Z_PK = \(fixed);
            """)
        let original = try indices()
        session.isDirty = false
        XCTAssertThrowsError(try session.sortUserCollectionsByName())
        XCTAssertThrowsError(try session.addUserAlbum(name: "Cannot Append"))
        XCTAssertEqual(try indices(), original)
        XCTAssertEqual(session.arrangedUserAlbumCollections.map(\.uuid), [zulu.uuid, alpha.uuid])
        XCTAssertFalse(session.isDirty)
    }

    func testCreatingCollectionAppendsAtNativeSparseIndex() throws {
        let session = try makeSession(type: 1)
        let first = try session.addUserAlbum(name: "First")
        let second = try session.addUserAlbum(name: "Second")
        XCTAssertEqual(try indices()[first.uuid], 127)
        XCTAssertEqual(try indices()[second.uuid], 255)
        try session.sortUserCollectionsByName()
        let third = try session.addUserAlbum(name: "Third")
        XCTAssertEqual(try indices()[third.uuid], 383)
    }

    func testOriginalSessionSchemaPersistsSortedOrderWithoutChangingSystemFolderReferences() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        try FileManager.default.copyItem(at: fixture, to: database)
        try DataCoreManager.shared.openDatabase(at: database)
        let reader = DataCoreManager.shared.reader()
        let session = SessionBase(dictionary: try reader.fetchSessionInfo(), context: nil)
        let rootID = try XCTUnwrap(reader.fetchSessionInfo()["ZROOTCOLLECTION"] as? Int)
        let fixed = try XCTUnwrap(reader.fetchCollectionRows().first { ($0["Z_PK"] as? Int) == rootID })
        try session.synchronizeCollections(images: [])
        _ = try session.addUserAlbum(name: "Album 10")
        _ = try session.addUserAlbum(name: "Album 2")
        let originalGraphCount = try reader.fetchVariantLayerRows().count
        try session.sortUserCollectionsByName()
        XCTAssertEqual(session.arrangedUserAlbumCollections.compactMap(\.name),
                       ["Album 2", "Album 10", "Cinq \u{00e9}toiles", "Toutes les images"])
        let savedRoot = try XCTUnwrap(reader.fetchCollectionRows().first { ($0["Z_PK"] as? Int) == rootID })
        for key in ["ZCAPTURECOLLECTION", "ZMOVETOCOLLECTION", "ZPROCESSCOLLECTION", "ZTRASHCOLLECTION"] {
            XCTAssertEqual(savedRoot[key] as? Int, fixed[key] as? Int)
        }
        XCTAssertEqual(try reader.fetchVariantLayerRows().count, originalGraphCount)
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: database)
        try session.synchronizeCollections(images: [])
        XCTAssertEqual(session.arrangedUserAlbumCollections.compactMap(\.name),
                       ["Album 2", "Album 10", "Cinq \u{00e9}toiles", "Toutes les images"])
    }

    private func makeSession(type: Int16) throws -> SessionBase {
        try DataCoreManager.shared.createDatabase(at: database, for: type)
        return SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(), context: nil)
    }

    private func indices() throws -> [String: Int] {
        Dictionary(uniqueKeysWithValues: try DataCoreManager.shared.reader().fetchCollectionRows().compactMap { row in
            guard let uuid = row["ZUUID"] as? String, let index = row["ZCOLLECTIONINDEX"] as? Int else { return nil }
            return (uuid, index)
        })
    }

    private func children(of parent: Int64) throws -> [[String: Any]] {
        try DataCoreManager.shared.reader().fetchCollectionRows()
            .filter { ($0["ZPARENT"] as? Int) == Int(parent) }
            .sorted { ($0["ZCOLLECTIONINDEX"] as? Int ?? Int.max) < ($1["ZCOLLECTIONINDEX"] as? Int ?? Int.max) }
    }
}
