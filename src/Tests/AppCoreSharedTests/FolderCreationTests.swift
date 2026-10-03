import DataCore
import Foundation
import XCTest
@testable import AppCoreShared

final class FolderCreationTests: XCTestCase {
    private var root: URL!
    private var session: SessionBase!

    override func setUpWithError() throws {
        DataCoreManager.shared.closeDatabase()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FolderCreation-\(UUID().uuidString)")
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("Session.cosessiondb"), for: 0)
        session = SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(), context: nil)
        session.rootFolder = root.path
        try SessionFolderManager.shared.createDefaultFolders(at: session)
        session.isDirty = false
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
        session = nil
    }

    func testSuggestedNameUsesNativeSpaceSuffixBeforeExtensionAndIncludesFileCollisions() throws {
        let manager = FolderCreationManager.shared
        XCTAssertEqual(try manager.suggestedName(inside: root), "untitled folder")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("untitled folder"), withIntermediateDirectories: false)
        try Data("file".utf8).write(to: root.appendingPathComponent("untitled folder 1"))
        XCTAssertEqual(try manager.suggestedName(inside: root), "untitled folder 2")
        for name in ["Day.photos", "Day 1.photos"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: false)
        }
        XCTAssertEqual(try manager.suggestedName(inside: root, baseName: "Day.photos"), "Day 2.photos")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Day 2.photos").path))
    }

    func testCreatingFolderPostsNativeChangeWithoutAddingFavoriteOrImportingImages() throws {
        let before = try DataCoreManager.shared.reader().fetchCollectionRows().map(NSDictionary.init(dictionary:))
        let changed = expectation(forNotification: .POFolderDidChange, object: session) {
            ($0.userInfo?["POFolderDidChangeNotifFoldersListKey"] as? [String]) == [self.root.appendingPathComponent("Day 1").path]
        }
        let folder = try FolderCreationManager.shared.createFolder(inside: root, named: "Day 1", in: session)
        wait(for: [changed], timeout: 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        XCTAssertTrue(session.arrangedUserFavouriteCollections.isEmpty)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchCollectionRows().map(NSDictionary.init(dictionary:)), before)
        XCTAssertTrue(try DataCoreManager.shared.reader().fetchImageRows().isEmpty)
        XCTAssertFalse(session.isDirty)
    }

    func testNativeFolderNamePreservesWhitespaceAndSupportsNestedCreation() throws {
        let manager = FolderCreationManager.shared
        let folder = try manager.createFolder(inside: root, named: "Day 1/Scene 2", in: session)
        XCTAssertEqual(folder.path, root.appendingPathComponent("Day 1/Scene 2").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        let literal = try manager.createFolder(inside: root, named: "  Day|Night  ", in: session)
        XCTAssertEqual(literal.lastPathComponent, "  Day|Night  ")
    }

    func testManualCollisionsInvalidParentsReadOnlyAndForeignDocumentsDoNotCreateDirectories() throws {
        let manager = FolderCreationManager.shared
        for name in ["", ".", "..", "../Outside", "invalid\0name", "Capture"] {
            XCTAssertThrowsError(try manager.createFolder(inside: root, named: name, in: session))
        }
        XCTAssertThrowsError(try manager.createFolder(inside: root.appendingPathComponent("Absent"), named: "New", in: session))
        let file = root.appendingPathComponent("file.txt")
        try Data().write(to: file)
        XCTAssertThrowsError(try manager.createFolder(inside: file, named: "New", in: session))
        session.readOnly = true
        XCTAssertThrowsError(try manager.createFolder(inside: root, named: "New", in: session))
        session.readOnly = false
        let foreign = SessionBase(documentUUID: "foreign", type: 0, context: nil)
        XCTAssertThrowsError(try manager.createFolder(inside: root, named: "New", in: foreign))
        DataCoreManager.shared.closeDatabase()
        XCTAssertThrowsError(try manager.createFolder(inside: root, named: "New", in: session))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("New").path))
    }

    func testNewSystemFolderCreatesSiblingPersistsRoleAndFavoriteThenRenamesPhysically() throws {
        let capture = root.appendingPathComponent("Capture")
        let raw = capture.appendingPathComponent("original.nef")
        try Data("raw".utf8).write(to: raw)
        let favorite = try FolderCreationManager.shared.createSystemFolder(type: .capture, in: session)
        XCTAssertEqual(favorite.folderPath, root.appendingPathComponent("Capture 1").path)
        XCTAssertEqual(session.captureFolder, favorite.folderPath)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: favorite.folderPath!).isEmpty)
        XCTAssertEqual(try Data(contentsOf: raw), Data("raw".utf8))
        XCTAssertTrue(session.arrangedUserFavouriteCollections.first === favorite)
        let rowID = try XCTUnwrap(favorite.databaseRowID)
        let rows = try DataCoreManager.shared.reader().fetchCollectionRows()
        let rootID = try XCTUnwrap(DataCoreManager.shared.reader().fetchSessionInfo()["ZROOTCOLLECTION"] as? Int)
        XCTAssertEqual(rows.first { ($0["Z_PK"] as? Int) == rootID }?["ZCAPTURECOLLECTION"] as? Int, Int(rowID))
        XCTAssertEqual(rows.first { Int64($0["Z_PK"] as? Int ?? 0) == rowID }?["ZADDEDBYUSER"] as? Int, 1)
        let renamed = try FolderRenameManager.shared.rename(folder: URL(fileURLWithPath: favorite.folderPath!), to: "Next Shoot", in: session)
        XCTAssertEqual(session.captureFolder, renamed.path)
        XCTAssertTrue(session.arrangedUserFavouriteCollections.first === favorite)
        XCTAssertEqual(favorite.name, "Next Shoot")
        let database = try XCTUnwrap(DataCoreManager.shared.documentURL)
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: database)
        let reloaded = SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(), context: nil)
        reloaded.rootFolder = root.path
        try reloaded.synchronizeCollections(images: [])
        XCTAssertEqual(SessionFolderManager.shared.resolvePath(for: .capture, in: reloaded)?.path, renamed.path)
        XCTAssertEqual(reloaded.arrangedUserFavouriteCollections.first?.uuid, favorite.uuid)
    }

    func testMissingDefaultFolderGetsAssignedAndFavoritedRatherThanReturningEarly() throws {
        try FileManager.default.removeItem(at: root.appendingPathComponent("Capture"))
        let favorite = try FolderCreationManager.shared.createSystemFolder(type: .capture, in: session)
        XCTAssertEqual(favorite.folderPath, root.appendingPathComponent("Capture").path)
        XCTAssertNotNil(favorite.databaseRowID)
        XCTAssertEqual(session.arrangedUserFavouriteCollections.count, 1)
        XCTAssertNotNil(try DataCoreManager.shared.reader().fetchSessionInfo()["ZROOTCOLLECTION"])
    }

    func testReusePreviouslyMissingNativeFolderRowRetainsIdentityAndMakesFavorite() throws {
        let writer = DataCoreManager.shared.writer()
        let reserved = root.appendingPathComponent("Capture 1")
        let oldID = try writer.createFolderFavorite(uuid: "existing-native-folder", name: "Capture 1", path: reserved.path)
        try DataCoreManager.shared.execute(query: "UPDATE ZCOLLECTION SET ZADDEDBYUSER = 0 WHERE Z_PK = \(oldID);")
        let before = try DataCoreManager.shared.reader().fetchCollectionRows().count
        let favorite = try FolderCreationManager.shared.createSystemFolder(type: .capture, in: session)
        XCTAssertEqual(favorite.uuid, "existing-native-folder")
        XCTAssertEqual(favorite.databaseRowID, oldID)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchCollectionRows().count, before)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchCollectionRows()
            .first { Int64($0["Z_PK"] as? Int ?? 0) == oldID }?["ZADDEDBYUSER"] as? Int, 1)
    }

    func testOriginalSessionNewCaptureKeepsNativeRootAndDestinationLinksAcrossReopen() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        let native = root.appendingPathComponent("Native.cosessiondb")
        try FileManager.default.copyItem(at: fixture, to: native)
        try DataCoreManager.shared.openDatabase(at: native)
        session = SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(), context: nil)
        session.rootFolder = root.path
        let before = try DataCoreManager.shared.reader().fetchCollectionRows().count
        let favorite = try FolderCreationManager.shared.createSystemFolder(type: .capture, in: session)
        let id = Int(try XCTUnwrap(favorite.databaseRowID))
        let rows = try DataCoreManager.shared.reader().fetchCollectionRows()
        let rootRow = try XCTUnwrap(rows.first { ($0["Z_PK"] as? Int) == 1 })
        let folderRow = try XCTUnwrap(rows.first { ($0["Z_PK"] as? Int) == id })
        XCTAssertEqual(rows.count, before + 1)
        XCTAssertEqual(folderRow["Z_ENT"] as? Int, 3)
        XCTAssertEqual(rootRow["ZCAPTURECOLLECTION"] as? Int, id)
        XCTAssertEqual(rootRow["ZCAPTUREDESTINATIONLOCATION"] as? Int, folderRow["ZFOLDERLOCATION"] as? Int)
        XCTAssertEqual(rootRow["ZTRASHCOLLECTION"] as? Int, 5)
        XCTAssertTrue(rows.contains { ($0["Z_PK"] as? Int) == 2 })
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: native)
        let reloaded = SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(), context: nil)
        reloaded.rootFolder = root.path
        try reloaded.synchronizeCollections(images: [])
        XCTAssertEqual(reloaded.arrangedUserFavouriteCollections.first?.uuid, favorite.uuid)
        XCTAssertEqual(SessionFolderManager.shared.resolvePath(for: .capture, in: reloaded)?.path, favorite.folderPath)
    }

    func testPersistenceFailureRemovesOnlyNewFolderAndPreservesOldRoleAndGraph() throws {
        let reader = DataCoreManager.shared.reader()
        let before = try reader.fetchCollectionRows().map(NSDictionary.init(dictionary:))
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER reject_new_role BEFORE UPDATE OF ZCAPTURECOLLECTION ON ZCOLLECTION
            BEGIN SELECT RAISE(ABORT, 'injected creation failure'); END;
            """)
        XCTAssertThrowsError(try FolderCreationManager.shared.createSystemFolder(type: .capture, in: session)) {
            XCTAssertTrue($0.localizedDescription.contains("injected creation failure"))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Capture").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Capture 1").path))
        XCTAssertEqual(try reader.fetchCollectionRows().map(NSDictionary.init(dictionary:)), before)
        XCTAssertTrue(session.arrangedUserFavouriteCollections.isEmpty)
        XCTAssertNil(session.captureFolder)
        XCTAssertFalse(session.isDirty)
    }

    func testFailedCleanupReportsBothFailuresAndPreservesUnexpectedFiles() throws {
        let files = FolderCleanupFileManager()
        files.leaveContent = true
        let folder = root.appendingPathComponent("Capture 1")
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER reject_new_role BEFORE UPDATE OF ZCAPTURECOLLECTION ON ZCOLLECTION
            BEGIN SELECT RAISE(ABORT, 'injected creation failure'); END;
            """)
        XCTAssertThrowsError(try FolderCreationManager(fileManager: files).createSystemFolder(type: .capture, in: session)) {
            XCTAssertTrue($0.localizedDescription.contains("injected creation failure"))
            XCTAssertTrue($0.localizedDescription.contains("contents were preserved"))
            XCTAssertTrue($0.localizedDescription.contains(folder.path))
        }
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("external.txt")), Data("preserve".utf8))
        XCTAssertNil(session.captureFolder)
        XCTAssertTrue(session.arrangedUserFavouriteCollections.isEmpty)
    }

    func testCleanupRefusesFilesArrivingAfterEmptyDirectoryInspection() throws {
        let folder = root.appendingPathComponent("Capture 1")
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER reject_new_role BEFORE UPDATE OF ZCAPTURECOLLECTION ON ZCOLLECTION
            BEGIN SELECT RAISE(ABORT, 'injected creation failure'); END;
            """)
        let manager = FolderCreationManager(removeEmptyDirectory: { url in
            try Data("preserve".utf8).write(to: url.appendingPathComponent("late.txt"))
            guard rmdir(url.path) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [
                    NSLocalizedDescriptionKey: "Directory gained contents during cleanup."
                ])
            }
        })
        XCTAssertThrowsError(try manager.createSystemFolder(type: .capture, in: session)) {
            XCTAssertTrue($0.localizedDescription.contains("injected creation failure"))
            XCTAssertTrue($0.localizedDescription.contains("Directory gained contents"))
        }
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("late.txt")), Data("preserve".utf8))
        XCTAssertNil(session.captureFolder)
    }

    func testSystemFolderCreationRejectsCatalogsAndOuterTransactionsBeforeCreatingDirectory() throws {
        session.documentType = 1
        XCTAssertThrowsError(try FolderCreationManager.shared.createSystemFolder(type: .capture, in: session))
        session.documentType = 0
        try DataCoreManager.shared.execute(query: "BEGIN TRANSACTION;")
        defer { try? DataCoreManager.shared.execute(query: "ROLLBACK;") }
        XCTAssertThrowsError(try FolderCreationManager.shared.createSystemFolder(type: .capture, in: session))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Capture 1").path))
    }
}

private final class FolderCleanupFileManager: FileManager, @unchecked Sendable {
    var leaveContent = false
    override func contentsOfDirectory(atPath path: String) throws -> [String] {
        if leaveContent {
            try Data("preserve".utf8).write(to: URL(fileURLWithPath: path).appendingPathComponent("external.txt"))
        }
        return try super.contentsOfDirectory(atPath: path)
    }
}
