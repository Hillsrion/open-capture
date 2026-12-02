import DataCore
import Foundation
import SQLite3
import XCTest
@testable import AppCoreShared

final class TrashManagerTests: XCTestCase {
    private var rootURL: URL!

    override func setUpWithError() throws {
        DataCoreManager.shared.closeDatabase()
        rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("TrashManagerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: rootURL)
    }

    /// The manager owns the post-deletion notification (the native deletion
    /// controllers surface it), so direct calls announce themselves like
    /// command-center calls.
    func testTrashStateChangePostsNotificationForEveryFlow() throws {
        let sourceURL = rootURL.appendingPathComponent("announce.nef")
        try writeFile(at: sourceURL)
        let (image, variant) = makeVariant(path: sourceURL.path)
        let session = makeSession(
            captureURL: rootURL.appendingPathComponent("Capture"),
            trashURL: rootURL.appendingPathComponent("Trash")
        )

        var postedUUIDs: [String] = []
        let observer = NotificationCenter.default.addObserver(
            forName: .COTrashStateDidChange, object: nil, queue: nil
        ) { notification in
            postedUUIDs += notification.userInfo?["imageUUIDs"] as? [String] ?? []
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)
        XCTAssertEqual(postedUUIDs, [image.imageUUID])
        try TrashManager.shared.restoreThrowing(variant: variant, session: session)
        XCTAssertEqual(postedUUIDs, [image.imageUUID, image.imageUUID])
        try TrashManager.shared.deleteFromDiskThrowing(variants: [variant])
        XCTAssertEqual(postedUUIDs, [image.imageUUID, image.imageUUID, image.imageUUID])
    }

    func testCatalogTrashIsVirtualAndRestorable() throws {
        let sourceURL = rootURL.appendingPathComponent("catalog.nef")
        try writeFile(at: sourceURL)
        let (image, variant) = makeVariant(path: sourceURL.path)
        let session = SessionBase(documentUUID: UUID().uuidString, type: 1, context: nil)

        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)

        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertTrue(image.isTrashed)
        XCTAssertTrue(variant.isReadOnly)
        XCTAssertTrue(TrashManager.shared.isTrashed(variant: variant))

        try TrashManager.shared.restoreThrowing(variant: variant, session: session)

        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertFalse(image.isTrashed)
        XCTAssertFalse(variant.isReadOnly)
        XCTAssertFalse(TrashManager.shared.isTrashed(variant: variant))
    }

    func testCatalogTrashStateIsPersistedInImageRow() throws {
        let databaseURL = rootURL.appendingPathComponent("catalog.cocatalogdb")
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 1)

        let sourceURL = rootURL.appendingPathComponent("persisted.nef")
        try writeFile(at: sourceURL)
        let (image, variant) = makeVariant(path: sourceURL.path)
        _ = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: image.imageUUID,
            path: sourceURL.path,
            fileName: sourceURL.lastPathComponent,
            copyIntoCatalog: false
        )
        let session = SessionBase(documentUUID: UUID().uuidString, type: 1, context: nil)

        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)
        XCTAssertEqual(try persistedTrashState(imageUUID: image.imageUUID), 1)

        try TrashManager.shared.restoreThrowing(variant: variant, session: session)
        XCTAssertEqual(try persistedTrashState(imageUUID: image.imageUUID), 0)
    }

    func testSessionTrashMovesOriginalAndSidecarsThenRestoresThem() throws {
        let captureURL = rootURL.appendingPathComponent("Capture", isDirectory: true)
        let trashURL = rootURL.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: captureURL, withIntermediateDirectories: true)

        let sourceURL = captureURL.appendingPathComponent("portrait.nef")
        let xmpURL = captureURL.appendingPathComponent("portrait.xmp")
        // Measured law: only same-basename .xmp siblings belong to the sidecar group;
        // "portrait.nef.xmp" has a different basename and stays behind.
        let appendedXMPURL = captureURL.appendingPathComponent("portrait.nef.xmp")
        try writeFile(at: sourceURL)
        try writeFile(at: xmpURL)
        try writeFile(at: appendedXMPURL)

        let (image, variant) = makeVariant(path: sourceURL.path)
        image.variants = [variant]
        let session = makeSession(captureURL: captureURL, trashURL: trashURL)

        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)

        XCTAssertEqual(image.path, trashURL.appendingPathComponent("portrait.nef").path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashURL.appendingPathComponent("portrait.nef").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashURL.appendingPathComponent("portrait.xmp").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: appendedXMPURL.path))
        XCTAssertTrue(image.isTrashed)
        XCTAssertTrue(variant.isReadOnly)

        try TrashManager.shared.restoreThrowing(variant: variant, session: session)

        XCTAssertEqual(image.path, sourceURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: xmpURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: appendedXMPURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashURL.appendingPathComponent("portrait.nef").path))
        XCTAssertFalse(image.isTrashed)
        XCTAssertFalse(variant.isReadOnly)
    }

    func testSessionTrashUsesOriginalSpaceNumberCollisionConvention() throws {
        let captureURL = rootURL.appendingPathComponent("Capture", isDirectory: true)
        let trashURL = rootURL.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: captureURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trashURL, withIntermediateDirectories: true)

        let sourceURL = captureURL.appendingPathComponent("duplicate.cr3")
        try writeFile(at: sourceURL)
        try writeFile(at: trashURL.appendingPathComponent("duplicate.cr3"))

        let (image, variant) = makeVariant(path: sourceURL.path)
        let session = makeSession(captureURL: captureURL, trashURL: trashURL)

        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)

        XCTAssertEqual(image.path, trashURL.appendingPathComponent("duplicate 1.cr3").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.path))
    }

    func testSessionTrashBatchRollsBackFilesModelsAndDatabaseOnLaterFailure() throws {
        let captureURL = rootURL.appendingPathComponent("Capture", isDirectory: true)
        let trashURL = rootURL.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: captureURL, withIntermediateDirectories: true)
        let firstURL = captureURL.appendingPathComponent("first.nef")
        let firstSidecar = captureURL.appendingPathComponent("first.xmp")
        let secondURL = captureURL.appendingPathComponent("second.nef")
        for url in [firstURL, firstSidecar, secondURL] { try writeFile(at: url) }
        try DataCoreManager.shared.createDatabase(
            at: rootURL.appendingPathComponent("Session.cosessiondb"), for: 0
        )
        let (firstImage, firstVariant) = makeVariant(path: firstURL.path)
        let (secondImage, secondVariant) = makeVariant(path: secondURL.path)
        _ = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: firstImage.imageUUID, path: firstURL.path,
            fileName: firstURL.lastPathComponent, copyIntoCatalog: false
        )

        XCTAssertThrowsError(try TrashManager.shared.moveToTrashThrowing(
            variants: [firstVariant, secondVariant],
            session: makeSession(captureURL: captureURL, trashURL: trashURL)
        ))
        for url in [firstURL, firstSidecar, secondURL] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.path)
        }
        XCTAssertEqual(firstImage.path, firstURL.path)
        XCTAssertEqual(secondImage.path, secondURL.path)
        XCTAssertFalse(firstImage.isTrashed)
        XCTAssertFalse(secondImage.isTrashed)
        XCTAssertFalse(firstVariant.isReadOnly)
        XCTAssertFalse(secondVariant.isReadOnly)
        XCTAssertEqual(try persistedTrashState(imageUUID: firstImage.imageUUID), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashURL.appendingPathComponent("first.nef").path))
    }

    func testCatalogTrashBatchRollsBackEarlierImageOnLaterFailure() throws {
        try DataCoreManager.shared.createDatabase(
            at: rootURL.appendingPathComponent("Catalog.cocatalogdb"), for: 1
        )
        let (firstImage, firstVariant) = makeVariant(path: rootURL.appendingPathComponent("first.nef").path)
        let (secondImage, secondVariant) = makeVariant(path: rootURL.appendingPathComponent("second.nef").path)
        _ = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: firstImage.imageUUID, path: firstImage.path,
            fileName: "first.nef", copyIntoCatalog: false
        )
        let session = SessionBase(documentUUID: UUID().uuidString, type: 1, context: nil)

        XCTAssertThrowsError(try TrashManager.shared.moveToTrashThrowing(
            variants: [firstVariant, secondVariant], session: session
        ))
        XCTAssertFalse(firstImage.isTrashed)
        XCTAssertFalse(secondImage.isTrashed)
        XCTAssertFalse(firstVariant.isReadOnly)
        XCTAssertFalse(secondVariant.isReadOnly)
        XCTAssertEqual(try persistedTrashState(imageUUID: firstImage.imageUUID), 0)
    }

    func testSessionTrashBatchRejectsAnOuterDatabaseTransaction() throws {
        let captureURL = rootURL.appendingPathComponent("Capture", isDirectory: true)
        let trashURL = rootURL.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: captureURL, withIntermediateDirectories: true)
        let sourceURL = captureURL.appendingPathComponent("transaction.nef")
        try writeFile(at: sourceURL)
        try DataCoreManager.shared.createDatabase(
            at: rootURL.appendingPathComponent("Session.cosessiondb"), for: 0
        )
        let (image, variant) = makeVariant(path: sourceURL.path)
        _ = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: image.imageUUID, path: sourceURL.path,
            fileName: sourceURL.lastPathComponent, copyIntoCatalog: false
        )
        let session = makeSession(captureURL: captureURL, trashURL: trashURL)
        try DataCoreManager.shared.writer().performTransaction {
            XCTAssertThrowsError(try TrashManager.shared.moveToTrashThrowing(
                variants: [variant], session: session
            ))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertFalse(image.isTrashed)
        XCTAssertEqual(try persistedTrashState(imageUUID: image.imageUUID), 0)
    }

    func testSessionTrashBatchAssignsDistinctNamesForSameFilename() throws {
        let firstFolder = rootURL.appendingPathComponent("Capture", isDirectory: true)
        let secondFolder = rootURL.appendingPathComponent("Selects", isDirectory: true)
        let trashFolder = rootURL.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: firstFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondFolder, withIntermediateDirectories: true)
        let firstURL = firstFolder.appendingPathComponent("same.nef")
        let secondURL = secondFolder.appendingPathComponent("same.nef")
        try writeFile(at: firstURL)
        try writeFile(at: secondURL)
        let (firstImage, firstVariant) = makeVariant(path: firstURL.path)
        let (secondImage, secondVariant) = makeVariant(path: secondURL.path)
        let session = makeSession(captureURL: firstFolder, trashURL: trashFolder)

        try TrashManager.shared.moveToTrashThrowing(variants: [firstVariant, secondVariant], session: session)

        XCTAssertEqual(firstImage.path, trashFolder.appendingPathComponent("same.nef").path)
        XCTAssertEqual(secondImage.path, trashFolder.appendingPathComponent("same 1.nef").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstImage.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondImage.path))
    }

    func testMoveFailureLeavesModelAndSourceUnchanged() throws {
        let missingURL = rootURL.appendingPathComponent("Capture/missing.arw")
        let trashURL = rootURL.appendingPathComponent("Trash", isDirectory: true)
        let (image, variant) = makeVariant(path: missingURL.path)
        let session = makeSession(captureURL: missingURL.deletingLastPathComponent(), trashURL: trashURL)

        XCTAssertThrowsError(
            try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)
        ) { error in
            XCTAssertEqual(error as? TrashManager.TrashError, .sourceDoesNotExist(missingURL.path))
        }
        XCTAssertEqual(image.path, missingURL.path)
        XCTAssertFalse(image.isTrashed)
        XCTAssertFalse(variant.isReadOnly)
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashURL.appendingPathComponent("missing.arw").path))
    }

    func testSessionWithoutRootOrTrashFolderReportsFailure() {
        let sourceURL = rootURL.appendingPathComponent("orphan.raf")
        let (_, variant) = makeVariant(path: sourceURL.path)
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)

        XCTAssertThrowsError(
            try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)
        ) { error in
            XCTAssertEqual(error as? TrashManager.TrashError, .missingTrashFolder)
        }
    }

    func testRestoreWithoutRecordedSessionMoveReportsFailure() throws {
        let sourceURL = rootURL.appendingPathComponent("untracked.iiq")
        try writeFile(at: sourceURL)
        let (_, variant) = makeVariant(path: sourceURL.path)
        let session = makeSession(
            captureURL: rootURL.appendingPathComponent("Capture"),
            trashURL: rootURL.appendingPathComponent("Trash")
        )

        XCTAssertThrowsError(
            try TrashManager.shared.restoreThrowing(variant: variant, session: session)
        ) { error in
            guard case .missingRestoreLocation = error as? TrashManager.TrashError else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testPermanentDeleteRemovesOriginalAndXmpSidecarOnly() throws {
        // Measured law: the includesSideCars group takes same-basename .xmp siblings
        // only; other same-basename files are document-bundle assets the native
        // resolves through ImagePathUtilities, never through directory enumeration.
        let sourceURL = rootURL.appendingPathComponent("delete-me.dng")
        let xmpURL = rootURL.appendingPathComponent("delete-me.xmp")
        let settingsURL = rootURL.appendingPathComponent("delete-me.cos")
        let foreignXmpURL = rootURL.appendingPathComponent("other.xmp")
        try writeFile(at: sourceURL)
        try writeFile(at: xmpURL)
        try writeFile(at: settingsURL)
        try writeFile(at: foreignXmpURL)
        let (_, variant) = makeVariant(path: sourceURL.path)

        try TrashManager.shared.deleteFromDiskThrowing(variants: [variant])

        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: xmpURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: settingsURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: foreignXmpURL.path))
    }

    func testPermanentDeleteMissingSourceReportsFailure() {
        let sourceURL = rootURL.appendingPathComponent("already-gone.orf")
        let (_, variant) = makeVariant(path: sourceURL.path)

        XCTAssertThrowsError(try TrashManager.shared.deleteFromDiskThrowing(variants: [variant])) { error in
            XCTAssertEqual(error as? TrashManager.TrashError, .sourceDoesNotExist(sourceURL.path))
        }
    }

    func testPermanentDeletePrunesDatabaseGraphAndSidecars() throws {
        try DataCoreManager.shared.createDatabase(
            at: rootURL.appendingPathComponent("Session.cosessiondb"), for: 0
        )
        let sourceURL = rootURL.appendingPathComponent("graph.nef")
        let sidecarURL = rootURL.appendingPathComponent("graph.xmp")
        try writeFile(at: sourceURL)
        try writeFile(at: sidecarURL)
        let (image, variant) = makeVariant(path: sourceURL.path)
        image.variants = [variant]
        let imageID = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: image.imageUUID, path: sourceURL.path,
            fileName: sourceURL.lastPathComponent, copyIntoCatalog: false
        )
        try DataCoreManager.shared.writer().createVariant(uuid: variant.variantUUID, imagePK: imageID)
        let variantID = try XCTUnwrap(DataCoreManager.shared.reader().fetchVariantRows().first?["Z_PK"] as? Int)
        try DataCoreManager.shared.execute(query: """
            INSERT INTO ZVARIANTLAYER (Z_ENT, Z_PK, ZVARIANT) VALUES (16, 101, \(variantID));
            INSERT INTO ZVARIANTMETADATA (Z_ENT, Z_PK, ZLAYER) VALUES (17, 102, 101);
            INSERT INTO ZIMAGEINCOLLECTION (Z_ENT, ZCOLLECTION, ZIMAGE) VALUES (1, 1, \(imageID));
            INSERT INTO ZVARIANTINCOLLECTION (Z_ENT, ZCOLLECTION, ZVARIANT) VALUES (1, 1, \(variantID));
            INSERT INTO ZSIDECAR (Z_ENT, ZIMAGE, ZPATH) VALUES (1, \(imageID), 'graph.xmp');
            INSERT INTO ZMETADATA (Z_ENT, ZIMAGE, ZVARIANT) VALUES (1, \(imageID), \(variantID));
            """)

        try TrashManager.shared.deleteFromDiskThrowing(variants: [variant])

        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sidecarURL.path))
        for table in ["ZIMAGE", "ZVARIANT", "ZVARIANTLAYER", "ZVARIANTMETADATA",
                      "ZIMAGEINCOLLECTION", "ZVARIANTINCOLLECTION", "ZSIDECAR", "ZMETADATA"] {
            XCTAssertEqual(DataCoreManager.shared.reader().countEntities(in: table), 0, table)
        }
    }

    func testPermanentDeleteDatabaseFailureRestoresWholeBatch() throws {
        try DataCoreManager.shared.createDatabase(
            at: rootURL.appendingPathComponent("Session.cosessiondb"), for: 0
        )
        let firstURL = rootURL.appendingPathComponent("first.nef")
        let secondURL = rootURL.appendingPathComponent("second.nef")
        try writeFile(at: firstURL)
        try writeFile(at: secondURL)
        let (firstImage, firstVariant) = makeVariant(path: firstURL.path)
        let (_, secondVariant) = makeVariant(path: secondURL.path)
        _ = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: firstImage.imageUUID, path: firstURL.path,
            fileName: firstURL.lastPathComponent, copyIntoCatalog: false
        )

        XCTAssertThrowsError(try TrashManager.shared.deleteFromDiskThrowing(
            variants: [firstVariant, secondVariant]
        ))
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondURL.path))
        XCTAssertEqual(DataCoreManager.shared.reader().countEntities(in: "ZIMAGE"), 1)
    }

    func testPermanentDeleteRejectsAnOuterDatabaseTransaction() throws {
        try DataCoreManager.shared.createDatabase(
            at: rootURL.appendingPathComponent("Session.cosessiondb"), for: 0
        )
        let sourceURL = rootURL.appendingPathComponent("transaction.nef")
        try writeFile(at: sourceURL)
        let (image, variant) = makeVariant(path: sourceURL.path)
        _ = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: image.imageUUID, path: sourceURL.path,
            fileName: sourceURL.lastPathComponent, copyIntoCatalog: false
        )
        try DataCoreManager.shared.writer().performTransaction {
            XCTAssertThrowsError(try TrashManager.shared.deleteFromDiskThrowing(variants: [variant]))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertEqual(DataCoreManager.shared.reader().countEntities(in: "ZIMAGE"), 1)
    }

    func testPermanentDeleteWorksOnOriginalSessionSchema() throws {
        let sourceDB = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        let databaseURL = rootURL.appendingPathComponent("Original.cosessiondb")
        try FileManager.default.copyItem(at: sourceDB, to: databaseURL)
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        let variantRow = try XCTUnwrap(DataCoreManager.shared.reader().fetchVariantRows().first)
        let imageID = try XCTUnwrap(variantRow["ZIMAGE"] as? Int)
        let imageRow = try XCTUnwrap(DataCoreManager.shared.reader().fetchImageRows()
            .first { ($0["Z_PK"] as? Int) == imageID })
        let imageUUID = try XCTUnwrap(imageRow["ZIMAGEUUID"] as? String)
        let variantUUID = try XCTUnwrap(variantRow["ZVARIANTUUID"] as? String)
        let sourceURL = rootURL.appendingPathComponent("original.IIQ")
        try writeFile(at: sourceURL)
        try DataCoreManager.shared.writer().updateImagePath(imageUUID: imageUUID, newPath: sourceURL.path)
        let image = ImageBase(imageUUID: imageUUID, path: sourceURL.path, context: nil)
        let variant = VariantBase(variantUUID: variantUUID, image: image, context: nil)

        try TrashManager.shared.deleteFromDiskThrowing(variants: [variant])

        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertFalse(try DataCoreManager.shared.reader().fetchImageRows()
            .contains { ($0["ZIMAGEUUID"] as? String) == imageUUID })
        XCTAssertFalse(try DataCoreManager.shared.reader().fetchVariantRows()
            .contains { ($0["ZVARIANTUUID"] as? String) == variantUUID })
    }

    private func makeSession(captureURL: URL, trashURL: URL) -> SessionBase {
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        session.rootFolder = rootURL.path
        session.captureFolder = captureURL.path
        session.trashFolder = trashURL.path
        return session
    }

    private func makeVariant(path: String) -> (ImageBase, VariantBase) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: path, context: nil)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        return (image, variant)
    }

    private func writeFile(at url: URL) throws {
        try Data("fixture".utf8).write(to: url)
    }

    private func persistedTrashState(imageUUID: String) throws -> Int32 {
        guard let database = DataCoreManager.shared.db else {
            throw NSError(domain: "TrashManagerTests", code: 1)
        }
        var statement: OpaquePointer?
        let query = "SELECT ZISTRASHED FROM ZIMAGE WHERE ZIMAGEUUID = ?;"
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw NSError(domain: "TrashManagerTests", code: 2)
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, (imageUUID as NSString).utf8String, -1, nil)
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw NSError(domain: "TrashManagerTests", code: 3)
        }
        return sqlite3_column_int(statement, 0)
    }
}
