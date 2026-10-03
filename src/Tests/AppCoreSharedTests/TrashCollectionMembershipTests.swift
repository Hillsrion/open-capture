import DataCore
import Foundation
import XCTest
@testable import AppCoreShared

final class TrashCollectionMembershipTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        DataCoreManager.shared.closeDatabase()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TrashCollectionMembershipTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
    }

    func testCatalogTrashRemovesUserLinksButPreservesSmartSystemAndRootLinks() throws {
        let (image, variant, session) = try fixture(catalog: true)
        let imageLinks = try DataCoreManager.shared.reader().fetchImageCollectionRows()
        let variantLinks = try DataCoreManager.shared.reader().fetchVariantCollectionRows()

        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)

        XCTAssertEqual(try imageCollectionIDs(), [100, 101, 103, 104])
        XCTAssertEqual(try variantCollectionIDs(), [100, 103])
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.path))
        XCTAssertTrue(image.isTrashed)
        // Repeated trash must not overwrite the original membership snapshot.
        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)
        try TrashManager.shared.restoreThrowing(variant: variant, session: session)

        XCTAssertEqual(try imageCollectionIDs(), ids(imageLinks))
        XCTAssertEqual(try variantCollectionIDs(), ids(variantLinks))
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageCollectionRows().count, imageLinks.count)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchVariantCollectionRows().count, variantLinks.count)
        XCTAssertFalse(image.isTrashed)
        XCTAssertTrue(image.variants.allSatisfy { !$0.isReadOnly })
    }

    func testSessionTrashRestoresEveryVariantMembershipAndPhysicalFolderLink() throws {
        let (image, variant, session) = try fixture(catalog: false)
        let source = image.path
        let originalImages = try imageCollectionIDs()
        let originalVariants = try variantCollectionIDs()

        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)
        XCTAssertEqual(try imageCollectionIDs(), [100, 101, 103])
        XCTAssertEqual(try variantCollectionIDs(), [100, 103])
        XCTAssertFalse(FileManager.default.fileExists(atPath: source))
        XCTAssertTrue(image.variants.allSatisfy(\.isReadOnly))

        try TrashManager.shared.restoreThrowing(variant: variant, session: session)
        XCTAssertEqual(image.path, source)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source))
        XCTAssertEqual(try imageCollectionIDs(), originalImages)
        XCTAssertEqual(try variantCollectionIDs(), originalVariants)
    }

    func testTrashMembershipWriteFailureRollsBackFilesFlagsAndAllLinks() throws {
        let (image, variant, session) = try fixture(catalog: false)
        let source = image.path
        let originalImages = try imageCollectionIDs()
        let originalVariants = try variantCollectionIDs()
        let originalTrashFlag = try DataCoreManager.shared.reader().fetchImageRows().first?["ZISTRASHED"] as? Int
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER fail_trash_link BEFORE INSERT ON ZIMAGEINCOLLECTION
            WHEN NEW.ZCOLLECTION = 101 BEGIN SELECT RAISE(ABORT, 'injected trash failure'); END;
            """)

        XCTAssertThrowsError(try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session))
        XCTAssertEqual(image.path, source)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source))
        XCTAssertFalse(image.isTrashed)
        XCTAssertTrue(image.variants.allSatisfy { !$0.isReadOnly })
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageRows().first?["ZISTRASHED"] as? Int, originalTrashFlag)
        XCTAssertEqual(try imageCollectionIDs(), originalImages)
        XCTAssertEqual(try variantCollectionIDs(), originalVariants)
    }

    func testRestoreMembershipFailureKeepsTrashAndCanBeRetried() throws {
        for catalog in [false, true] {
            let (image, variant, session) = try fixture(catalog: catalog)
            let source = image.path
            try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)
            let trashedPath = image.path
            let trashImages = try imageCollectionIDs()
            let trashVariants = try variantCollectionIDs()
            try DataCoreManager.shared.execute(query: """
                CREATE TRIGGER fail_restore BEFORE INSERT ON ZVARIANTINCOLLECTION
                WHEN NEW.ZCOLLECTION = 102 BEGIN SELECT RAISE(ABORT, 'injected restore failure'); END;
                """)

            XCTAssertThrowsError(try TrashManager.shared.restoreThrowing(variant: variant, session: session))
            XCTAssertEqual(image.path, trashedPath)
            XCTAssertTrue(FileManager.default.fileExists(atPath: trashedPath))
            XCTAssertTrue(image.isTrashed)
            XCTAssertTrue(image.variants.allSatisfy(\.isReadOnly))
            XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageRows().first?["ZISTRASHED"] as? Int, 1)
            XCTAssertEqual(try imageCollectionIDs(), trashImages)
            XCTAssertEqual(try variantCollectionIDs(), trashVariants)

            try DataCoreManager.shared.execute(query: "DROP TRIGGER fail_restore;")
            try TrashManager.shared.restoreThrowing(variant: variant, session: session)
            XCTAssertEqual(image.path, source)
            XCTAssertFalse(image.isTrashed)
            XCTAssertTrue(try variantCollectionIDs().contains(102))
            DataCoreManager.shared.closeDatabase()
        }
    }

    func testRestoreSkipsDeletedAlbumsWithoutCreatingOrphanMemberships() throws {
        let (_, variant, session) = try fixture(catalog: true)
        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)
        try DataCoreManager.shared.execute(query: "DELETE FROM ZCOLLECTION WHERE Z_PK = 102;")

        try TrashManager.shared.restoreThrowing(variant: variant, session: session)
        XCTAssertFalse(try imageCollectionIDs().contains(102))
        XCTAssertFalse(try variantCollectionIDs().contains(102))
        XCTAssertTrue(try variantCollectionIDs().contains(105))
    }

    func testCatalogRestoreWithoutProcessSnapshotClearsTrashLink() throws {
        let (image, variant, session) = try fixture(catalog: true)
        let writer = DataCoreManager.shared.writer()
        _ = try writer.moveImageToTrashCollections(uuid: image.imageUUID, userCollectionsOnly: true)
        try writer.updateImageLocation(imageUUID: image.imageUUID, path: image.path, isTrashed: true)
        image.isTrashed = true
        variant.isReadOnly = true

        try TrashManager.shared.restoreThrowing(variant: variant, session: session)
        XCTAssertFalse(try imageCollectionIDs().contains(101))
        XCTAssertFalse(image.isTrashed)
        // Without an undo snapshot, restoration must not invent former album memberships.
        XCTAssertFalse(try imageCollectionIDs().contains(102))
    }

    func testManualMoveOutOfTrashClearsTrashLinkWithoutRestoringFormerAlbums() throws {
        let (image, variant, session) = try fixture(catalog: false)
        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)

        try TrashManager.shared.moveToFolderThrowing(variant: variant, folder: root.appendingPathComponent("Selects"))
        XCTAssertFalse(image.isTrashed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.path))
        XCTAssertFalse(try imageCollectionIDs().contains(101))
        XCTAssertFalse(try imageCollectionIDs().contains(102))
        XCTAssertFalse(try variantCollectionIDs().contains(102))
    }

    func testTrashMembershipsWorkWithOriginalSessionDatabase() throws {
        let original = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        let database = root.appendingPathComponent("Original.cosessiondb")
        try FileManager.default.copyItem(at: original, to: database)
        try DataCoreManager.shared.openDatabase(at: database)
        let reader = DataCoreManager.shared.reader()
        let row = try XCTUnwrap(reader.fetchVariantRows().first)
        let imageID = try XCTUnwrap(row["ZIMAGE"] as? Int)
        let imageRow = try XCTUnwrap(reader.fetchImageRows().first { ($0["Z_PK"] as? Int) == imageID })
        let uuid = try XCTUnwrap(imageRow["ZIMAGEUUID"] as? String)
        let variantUUID = try XCTUnwrap(row["ZVARIANTUUID"] as? String)
        let source = root.appendingPathComponent("Capture/original.IIQ")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("raw fixture".utf8).write(to: source)
        try DataCoreManager.shared.writer().updateImagePath(imageUUID: uuid, newPath: source.path)
        let image = ImageBase(imageUUID: uuid, path: source.path, context: nil)
        let variant = VariantBase(variantUUID: variantUUID, image: image, context: nil)
        image.variants = [variant]
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        session.trashFolder = root.appendingPathComponent("Trash").path
        let originalLinks = try reader.fetchImageCollectionRows().filter { ($0["ZIMAGE"] as? Int) == imageID }
        XCTAssertFalse(originalLinks.isEmpty)

        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)
        XCTAssertEqual(ids(try reader.fetchImageCollectionRows().filter { ($0["ZIMAGE"] as? Int) == imageID }), [5])
        try TrashManager.shared.restoreThrowing(variant: variant, session: session)
        XCTAssertEqual(ids(try reader.fetchImageCollectionRows().filter { ($0["ZIMAGE"] as? Int) == imageID }), ids(originalLinks))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    private func fixture(catalog: Bool) throws -> (ImageBase, VariantBase, SessionBase) {
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("\(UUID().uuidString).db"), for: catalog ? 1 : 0)
        try DataCoreManager.shared.execute(query: """
            INSERT INTO ZCOLLECTION (Z_PK, Z_ENT, ZUUID, ZNAME, ZTRASHCOLLECTION) VALUES
                (100, 7, 'root', 'root', 101), (101, \(catalog ? 11 : 3), 'trash', 'Trash', NULL),
                (102, 2, 'album', 'Album', NULL), (103, 5, 'smart', 'Smart', NULL),
                (104, 3, 'capture', 'Capture', NULL), (105, 7, 'project', 'Project', NULL);
            UPDATE ZDOCUMENTCONTENT SET ZROOTCOLLECTION = 100;
            """)
        let source = root.appendingPathComponent("\(UUID().uuidString).nef")
        try Data("raw fixture".utf8).write(to: source)
        let image = ImageBase(imageUUID: UUID().uuidString, path: source.path, context: nil)
        let variants = (0..<2).map { _ in VariantBase(variantUUID: UUID().uuidString, image: image, context: nil) }
        image.variants = variants
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(uuid: image.imageUUID, path: image.path,
                                                      fileName: source.lastPathComponent, copyIntoCatalog: false)
        for variant in variants { try writer.createVariant(uuid: variant.variantUUID, imagePK: imageID) }
        try DataCoreManager.shared.execute(query: """
            UPDATE ZCOLLECTION SET ZFOLDERLOCATION = (
                SELECT ZIMAGELOCATION FROM ZIMAGE WHERE Z_PK = \(imageID)
            ) WHERE Z_PK = 104;
            INSERT INTO ZPATHLOCATION (Z_PK, Z_ENT, ZRELATIVEPATH, ZISRELATIVE)
                VALUES (201, 38, '\(root.appendingPathComponent("Trash").path)', 0);
            UPDATE ZCOLLECTION SET ZFOLDERLOCATION = 201 WHERE Z_PK = 101;
            INSERT INTO ZIMAGEINCOLLECTION (Z_ENT, ZCOLLECTION, ZIMAGE) VALUES
                (47, 100, \(imageID)), (47, 102, \(imageID)), (47, 103, \(imageID)), (47, 104, \(imageID));
            INSERT INTO ZVARIANTINCOLLECTION (Z_ENT, ZCOLLECTION, ZVARIANT)
                SELECT 48, c.Z_PK, v.Z_PK FROM ZVARIANT v CROSS JOIN ZCOLLECTION c
                WHERE c.Z_PK IN (100, 102, 103, 105);
            """)
        let session = SessionBase(documentUUID: UUID().uuidString, type: catalog ? 1 : 0, context: nil)
        session.rootFolder = root.path
        session.captureFolder = root.path
        session.trashFolder = root.appendingPathComponent("Trash").path
        return (image, variants[0], session)
    }

    private func ids(_ rows: [[String: Any]]) -> Set<Int> {
        Set(rows.compactMap { $0["ZCOLLECTION"] as? Int })
    }

    private func imageCollectionIDs() throws -> Set<Int> {
        ids(try DataCoreManager.shared.reader().fetchImageCollectionRows())
    }

    private func variantCollectionIDs() throws -> Set<Int> {
        ids(try DataCoreManager.shared.reader().fetchVariantCollectionRows())
    }
}
