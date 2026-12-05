import DataCore
import Foundation
import XCTest
@testable import AppCoreShared

final class FolderRenameTests: XCTestCase {
    private var root: URL!
    private var capture: URL!
    private var session: SessionBase!
    private var images: [ImageBase] = []

    override func setUpWithError() throws {
        DataCoreManager.shared.closeDatabase()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FolderRename-\(UUID().uuidString)")
        capture = root.appendingPathComponent("Capture")
        try FileManager.default.createDirectory(at: capture.appendingPathComponent("Nested"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Capture-sibling"), withIntermediateDirectories: true)
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("Session.cosessiondb"), for: 0)
        session = SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(), context: nil)
        session.rootFolder = root.path
        for path in ["Capture/frame.nef", "Capture/Nested/inner.nef", "Capture-sibling/other.nef"] {
            let url = root.appendingPathComponent(path)
            try Data("raw".utf8).write(to: url)
            let id = try DataCoreManager.shared.writer().registerImportedImage(
                uuid: path, path: url.path, fileName: url.lastPathComponent, copyIntoCatalog: false
            )
            try DataCoreManager.shared.writer().createVariant(uuid: "variant-\(path)", imagePK: id)
        }
        try session.addUserFavourite(path: capture.path)
        try session.addUserFavourite(path: capture.appendingPathComponent("Nested").path)
        images = try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(),
                                                   databaseURL: DataCoreManager.shared.documentURL!, context: nil)
        session.isDirty = false
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
        images = []
        session = nil
    }

    func testPhysicalSubtreeAndSidecarsFollowRenameWhileLiveEditsAndIdentitySurviveReopen() throws {
        let image = try XCTUnwrap(images.first { $0.imageUUID == "Capture/frame.nef" })
        let variant = try XCTUnwrap(image.primaryVariant)
        let layer = try XCTUnwrap(variant.layers.first)
        variant.mcVariant?.setObject(2.25, forKey: "ZEXPOSURE")
        let favorite = try XCTUnwrap(session.arrangedUserFavouriteCollections.first)
        let settings = capture.appendingPathComponent("CaptureOne/Settings/frame.cos")
        try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("opaque-sidecar".utf8).write(to: settings)
        try Data("xmp".utf8).write(to: capture.appendingPathComponent("frame.xmp"))
        try DataCoreManager.shared.execute(query: """
            UPDATE ZIMAGE SET ZSIDECARPATH = 'Capture/CaptureOne/Settings/frame.cos'
            WHERE ZIMAGEUUID = 'Capture/frame.nef';
            """)
        image.mcImage?.settings["ZSIDECARPATH"] = "Capture/CaptureOne/Settings/frame.cos"
        session.importFolder = "Capture/Nested"
        // The cached folders are the measured MOTempFolderCollection
        // rows now - the tree children, not the stored path strings.
        for path in [capture.path, "Capture/Nested", "Capture-sibling"] {
            let cached = MOTempFolderCollection(uuid: UUID().uuidString, context: nil)
            cached.folderPath = path
            session.sessionRootCollection?.children.append(cached)
        }
        let oldLocations = try DataCoreManager.shared.reader().fetchPathLocationRows().compactMap { $0["Z_PK"] as? Int }
        let moved = try FolderRenameManager.shared.rename(folder: capture, to: "  Shoot  ", in: session,
                                                         liveImages: images + [image])
        XCTAssertEqual(moved.path, root.appendingPathComponent("Shoot").path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: capture.path))
        XCTAssertEqual(try Data(contentsOf: moved.appendingPathComponent("CaptureOne/Settings/frame.cos")), Data("opaque-sidecar".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.appendingPathComponent("frame.xmp").path))
        XCTAssertEqual(image.path, moved.appendingPathComponent("frame.nef").path)
        XCTAssertTrue(image.primaryVariant === variant)
        XCTAssertTrue(variant.layers.first === layer)
        XCTAssertEqual((variant.mcVariant?.objectForKey("ZEXPOSURE") as? NSNumber)?.doubleValue, 2.25)
        XCTAssertEqual(image.mcImage?.settings["ZSIDECARPATH"] as? String, "Shoot/CaptureOne/Settings/frame.cos")
        XCTAssertTrue(session.arrangedUserFavouriteCollections.first === favorite)
        XCTAssertEqual(favorite.name, "Shoot")
        XCTAssertEqual(session.arrangedUserFavouriteCollections.last?.folderPath, moved.appendingPathComponent("Nested").path)
        XCTAssertEqual(session.captureFolder, moved.path)
        XCTAssertEqual(session.importFolder, "Shoot/Nested")
        XCTAssertEqual(session.arrangedUserCachedFolderCollections.map { $0.folderPath },
                       [moved.path, "Shoot/Nested", "Capture-sibling"])
        XCTAssertEqual(images.first { $0.imageUUID == "Capture-sibling/other.nef" }?.path,
                       root.appendingPathComponent("Capture-sibling/other.nef").path)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchPathLocationRows().compactMap { $0["Z_PK"] as? Int }, oldLocations)
        let database = try XCTUnwrap(DataCoreManager.shared.documentURL)
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: database)
        let reloaded = SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(), context: nil)
        reloaded.rootFolder = root.path
        XCTAssertEqual(SessionFolderManager.shared.resolvePath(for: .capture, in: reloaded)?.path, moved.path)
        let loaded = try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: database, context: nil)
        XCTAssertEqual(loaded.first { $0.imageUUID == image.imageUUID }?.path, image.path)
        XCTAssertEqual(loaded.count, 3)
    }

    func testInvalidNamesCollisionsReadOnlyAndFilesLeaveEverythingUntouched() throws {
        let manager = FolderRenameManager.shared
        for name in ["", "   ", ".", "..", "bad|name", "null\0name", "Capture-sibling"] {
            XCTAssertThrowsError(try manager.rename(folder: capture, to: name, in: session, liveImages: images))
        }
        session.readOnly = true
        XCTAssertThrowsError(try manager.rename(folder: capture, to: "Shoot", in: session))
        session.readOnly = false
        XCTAssertThrowsError(try manager.rename(folder: capture.appendingPathComponent("frame.nef"), to: "Other", in: session))
        XCTAssertThrowsError(try manager.rename(folder: root.appendingPathComponent("Absent"), to: "Other", in: session))
        XCTAssertEqual(try manager.rename(folder: capture, to: "Capture", in: session).path, capture.path)
        XCTAssertFalse(session.isDirty)
        XCTAssertEqual(session.arrangedUserFavouriteCollections.first?.folderPath, capture.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: images[0].path))
    }

    func testSlashEscapingMatchesNativeSingleComponentName() throws {
        let moved = try FolderRenameManager.shared.rename(folder: capture, to: "Shoot/Day 1", in: session, liveImages: images)
        XCTAssertEqual(moved.lastPathComponent, "Shoot:Day 1")
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.appendingPathComponent("frame.nef").path))
    }

    func testCaseOnlyAndUnicodeRenamesKeepNativePathsReadable() throws {
        let lower = try FolderRenameManager.shared.rename(folder: capture, to: "capture", in: session, liveImages: images)
        XCTAssertEqual(lower.lastPathComponent, "capture")
        let accentedName = "S\u{00E9}ance"
        let moved = try FolderRenameManager.shared.rename(folder: lower, to: accentedName, in: session, liveImages: images)
        XCTAssertEqual(moved.lastPathComponent, accentedName)
        let loaded = try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(),
                                                       databaseURL: DataCoreManager.shared.documentURL!, context: nil)
        XCTAssertTrue(loaded.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertEqual(session.arrangedUserFavouriteCollections.first?.name, accentedName)
    }

    func testForeignSessionAndClosedDatabaseCannotRenameFiles() throws {
        let foreign = SessionBase(documentUUID: "not-this-document", type: 0, context: nil)
        foreign.rootFolder = root.path
        XCTAssertThrowsError(try FolderRenameManager.shared.rename(folder: capture, to: "Shoot", in: foreign))
        DataCoreManager.shared.closeDatabase()
        XCTAssertThrowsError(try FolderRenameManager.shared.rename(folder: capture, to: "Shoot", in: session))
        XCTAssertTrue(FileManager.default.fileExists(atPath: capture.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Shoot").path))
    }

    func testProtectsCurrentAndOtherOpenDocumentsIncludingSymlinkAliases() throws {
        XCTAssertThrowsError(try FolderRenameManager.shared.rename(folder: root, to: "Elsewhere", in: session))
        let document = capture.appendingPathComponent("Open.cosessiondb")
        XCTAssertThrowsError(try FolderRenameManager.shared.rename(folder: capture, to: "Shoot", in: session,
                                                                 openDocumentURLs: [document]))
        let alias = root.appendingPathComponent("Alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: capture)
        XCTAssertThrowsError(try FolderRenameManager.shared.rename(folder: capture, to: "Shoot", in: session,
                                                                 openDocumentURLs: [alias.appendingPathComponent("Open.cosessiondb")]))
        // A textual prefix sibling must not be treated as an open document in Capture.
        XCTAssertNoThrow(try FolderRenameManager.shared.rename(folder: capture, to: "Shoot", in: session,
                                                              openDocumentURLs: [root.appendingPathComponent("Capture-sibling/Open.cosessiondb")]))
    }

    func testPersistenceFailureRollsBackDirectoryDatabaseAndModels() throws {
        let paths = images.map(\.path)
        try rejectWrites()
        XCTAssertThrowsError(try FolderRenameManager.shared.rename(folder: capture, to: "Shoot", in: session, liveImages: images))
        XCTAssertEqual(images.map(\.path), paths)
        XCTAssertFalse(session.isDirty)
        XCTAssertNil(session.captureFolder)
        XCTAssertEqual(session.arrangedUserFavouriteCollections.first?.folderPath, capture.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: capture.appendingPathComponent("frame.nef").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Shoot").path))
        XCTAssertTrue(try DataCoreManager.shared.reader().fetchPathLocationRows().contains {
            PathLocationResolver.resolve($0, documentFolder: root)?.path == capture.path
        })
    }

    func testFailedFilesystemRollbackReportsBothFailuresAndRetainsSurvivingLivePaths() throws {
        let files = RollbackFailingFileManager()
        let moved = root.appendingPathComponent("Shoot")
        files.failSource = moved.path
        try rejectWrites()
        let manager = FolderRenameManager(fileManager: files)
        XCTAssertThrowsError(try manager.rename(folder: capture, to: "Shoot", in: session, liveImages: images)) {
            XCTAssertTrue($0.localizedDescription.contains("injected database failure"))
            XCTAssertTrue($0.localizedDescription.contains("rollback failed"))
            XCTAssertTrue($0.localizedDescription.contains("injected filesystem failure"))
        }
        XCTAssertEqual(session.captureFolder, moved.path)
        XCTAssertEqual(session.arrangedUserFavouriteCollections.first?.folderPath, moved.path)
        XCTAssertEqual(images.first { $0.imageUUID == "Capture/frame.nef" }?.path, moved.appendingPathComponent("frame.nef").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.appendingPathComponent("frame.nef").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: capture.path))
    }

    func testOuterTransactionIsRejectedBeforeFilesystemChanges() throws {
        try DataCoreManager.shared.execute(query: "BEGIN TRANSACTION;")
        defer { try? DataCoreManager.shared.execute(query: "ROLLBACK;") }
        XCTAssertThrowsError(try FolderRenameManager.shared.rename(folder: capture, to: "Shoot", in: session)) {
            XCTAssertTrue($0.localizedDescription.contains("existing database transaction"))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: capture.path))
        XCTAssertFalse(session.isDirty)
    }

    func testTrashRestorationFollowsRenamedOriginalAndTrashDirectories() throws {
        let trashManager = TrashManager()
        let renameManager = FolderRenameManager(trashManager: trashManager)
        let image = try XCTUnwrap(images.first { $0.imageUUID == "Capture/frame.nef" })
        let variant = try XCTUnwrap(image.primaryVariant)
        try Data("xmp".utf8).write(to: capture.appendingPathComponent("frame.xmp"))
        try trashManager.moveToTrashThrowing(variants: [variant], session: session)
        let renamedCapture = try renameManager.rename(folder: capture, to: "Shoot", in: session, liveImages: images)
        let renamedTrash = try renameManager.rename(folder: root.appendingPathComponent("Trash"), to: "Bin", in: session, liveImages: images)
        XCTAssertEqual(image.path, renamedTrash.appendingPathComponent("frame.nef").path)
        try trashManager.restoreThrowing(variant: variant, session: session)
        XCTAssertEqual(image.path, renamedCapture.appendingPathComponent("frame.nef").path)
        XCTAssertFalse(image.isTrashed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamedCapture.appendingPathComponent("frame.xmp").path))
    }

    private func rejectWrites() throws {
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER reject_relocation BEFORE UPDATE OF ZRELATIVEPATH ON ZPATHLOCATION
            BEGIN SELECT RAISE(ABORT, 'injected database failure'); END;
            """)
    }
}

private final class RollbackFailingFileManager: FileManager, @unchecked Sendable {
    var failSource: String?
    override func moveItem(at srcURL: URL, to dstURL: URL) throws {
        if srcURL.path == failSource {
            throw NSError(domain: "FolderRenameTests", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "injected filesystem failure"])
        }
        try super.moveItem(at: srcURL, to: dstURL)
    }
}
