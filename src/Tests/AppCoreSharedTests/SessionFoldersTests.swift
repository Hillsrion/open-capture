import XCTest
import DataCore
@testable import AppCoreShared

class SessionFoldersTests: XCTestCase {
    
    var dbURL: URL!
    var sessionRoot: URL!
    var session: SessionBase!
    
    override func setUp() {
        super.setUp()
        
        // Setup Temporary Session Environment
        sessionRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: sessionRoot, withIntermediateDirectories: true)
        
        dbURL = sessionRoot.appendingPathComponent("test_session.cosessiondb")
        try? DataCoreManager.shared.createDatabase(at: dbURL, for: 0)
        
        session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: ObjectContext())
        session.rootFolder = sessionRoot.path
    }
    
    override func tearDown() {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: sessionRoot)
        super.tearDown()
    }
    
    func testDefaultFoldersCreation() {
        let manager = SessionFolderManager.shared
        try? manager.createDefaultFolders(at: session)
        
        for type in SessionFolderType.allCases {
            let path = manager.resolvePath(for: type, in: session)
            XCTAssertNotNil(path)
            XCTAssertTrue(FileManager.default.fileExists(atPath: path!.path))
        }
    }
    
    func testMoveToSelects() {
        try? SessionFolderManager.shared.createDefaultFolders(at: session)
        
        // 1. Create a dummy image in Capture
        let captureDir = sessionRoot.appendingPathComponent(kDefaultCaptureFolderName)
        let imageURL = captureDir.appendingPathComponent("shoot.jpg")
        try? "dummy_data".write(to: imageURL, atomically: true, encoding: .utf8)
        let sidecarURL = captureDir.appendingPathComponent("shoot.xmp")
        try? "xmp".write(to: sidecarURL, atomically: true, encoding: .utf8)
        
        let image = ImageBase(imageUUID: "image-uuid", path: imageURL.path, context: nil)
        let variant = VariantBase(variantUUID: "variant-uuid", image: image, context: nil)
        
        // Register in DB first
        let writer = DataCoreManager.shared.writer()
        _ = try? writer.registerImportedImage(uuid: image.imageUUID, path: image.path,
                                              fileName: image.imageFileName, copyIntoCatalog: false)
        
        // 2. Move to Selects
        do {
            try SessionFolderManager.shared.move(variant: variant, to: .selects, in: session)
            
            // 3. Verify Disk
            let expectedPath = sessionRoot.appendingPathComponent(kDefaultMoveToFolderName).appendingPathComponent("shoot.jpg")
            XCTAssertTrue(FileManager.default.fileExists(atPath: expectedPath.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: imageURL.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath:
                sessionRoot.appendingPathComponent("Selects/shoot.xmp").path))
            
            // 4. Verify Model
            XCTAssertEqual(image.path, expectedPath.path)
            
            // 5. Verify DB
            let imageRow = try DataCoreManager.shared.reader().fetchImageSettings(uuid: image.imageUUID)
            XCTAssertEqual(imageRow["ZSIDECARPATH"] as? String, expectedPath.path)
            XCTAssertEqual(imageRow["ZISTRASHED"] as? Int ?? 0, 0)
        } catch {
            XCTFail("Move to selects failed: \(error)")
        }
    }

    func testMoveToTrashUsesAtomicSidecarAndDatabasePath() throws {
        try SessionFolderManager.shared.createDefaultFolders(at: session)
        let capture = sessionRoot.appendingPathComponent("Capture")
        let source = capture.appendingPathComponent("portrait.nef")
        let sidecar = capture.appendingPathComponent("portrait.xmp")
        try "raw".write(to: source, atomically: true, encoding: .utf8)
        try "metadata".write(to: sidecar, atomically: true, encoding: .utf8)
        let image = ImageBase(imageUUID: "trash-image", path: source.path, context: nil)
        let variant = VariantBase(variantUUID: "trash-variant", image: image, context: nil)
        image.variants = [variant]
        _ = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: image.imageUUID, path: source.path, fileName: source.lastPathComponent,
            copyIntoCatalog: false
        )

        try SessionFolderManager.shared.move(variant: variant, to: .trash, in: session)
        let trash = sessionRoot.appendingPathComponent("Trash")
        XCTAssertEqual(image.path, trash.appendingPathComponent("portrait.nef").path)
        XCTAssertTrue(image.isTrashed)
        XCTAssertTrue(variant.isReadOnly)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trash.appendingPathComponent("portrait.xmp").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        let persisted = try DataCoreManager.shared.reader().fetchImageSettings(uuid: image.imageUUID)
        XCTAssertEqual(persisted["ZISTRASHED"] as? Int, 1)
        XCTAssertEqual(persisted["ZSIDECARPATH"] as? String, image.path)
    }

    func testMoveToTrashRollsBackFilesWhenImageRowIsMissing() throws {
        try SessionFolderManager.shared.createDefaultFolders(at: session)
        let source = sessionRoot.appendingPathComponent("Capture/unregistered.nef")
        try "raw".write(to: source, atomically: true, encoding: .utf8)
        let image = ImageBase(imageUUID: "missing-image", path: source.path, context: nil)
        let variant = VariantBase(variantUUID: "missing-variant", image: image, context: nil)

        XCTAssertThrowsError(try SessionFolderManager.shared.move(variant: variant, to: .trash, in: session))
        XCTAssertEqual(image.path, source.path)
        XCTAssertFalse(image.isTrashed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:
            sessionRoot.appendingPathComponent("Trash/unregistered.nef").path))
    }

    func testMoveFromTrashToSelectsRestoresDatabaseAndSidecarState() throws {
        try SessionFolderManager.shared.createDefaultFolders(at: session)
        let source = sessionRoot.appendingPathComponent("Capture/restore.nef")
        let sidecar = sessionRoot.appendingPathComponent("Capture/restore.xmp")
        try "raw".write(to: source, atomically: true, encoding: .utf8)
        try "xmp".write(to: sidecar, atomically: true, encoding: .utf8)
        let image = ImageBase(imageUUID: "restore-image", path: source.path, context: nil)
        let variant = VariantBase(variantUUID: "restore-variant", image: image, context: nil)
        image.variants = [variant]
        _ = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: image.imageUUID, path: source.path, fileName: source.lastPathComponent,
            copyIntoCatalog: false
        )

        try SessionFolderManager.shared.move(variant: variant, to: .trash, in: session)
        try SessionFolderManager.shared.move(variant: variant, to: .selects, in: session)
        XCTAssertEqual(image.path, sessionRoot.appendingPathComponent("Selects/restore.nef").path)
        XCTAssertFalse(image.isTrashed)
        XCTAssertFalse(variant.isReadOnly)
        XCTAssertTrue(FileManager.default.fileExists(atPath:
            sessionRoot.appendingPathComponent("Selects/restore.xmp").path))
        let imageRow = try DataCoreManager.shared.reader().fetchImageSettings(uuid: image.imageUUID)
        XCTAssertEqual(imageRow["ZISTRASHED"] as? Int, 0)
        XCTAssertEqual(imageRow["ZSIDECARPATH"] as? String, image.path)
    }

    func testMoveToFavoriteRollsBackWhenDatabaseImageIsMissing() throws {
        let capture = sessionRoot.appendingPathComponent("Capture")
        let favoriteURL = sessionRoot.appendingPathComponent("Favorite")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: favoriteURL, withIntermediateDirectories: true)
        let source = capture.appendingPathComponent("unregistered.nef")
        try "raw".write(to: source, atomically: true, encoding: .utf8)
        let image = ImageBase(imageUUID: "unregistered", path: source.path, context: nil)
        let variant = VariantBase(variantUUID: "unregistered-variant", image: image, context: nil)
        let favorite = CollectionBase(uuid: "favorite", context: nil)
        favorite.folderPath = favoriteURL.path

        XCTAssertThrowsError(try SessionFolderManager.shared.moveToFavorite(
            variant: variant, favorite: favorite
        ))
        XCTAssertEqual(image.path, source.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:
            favoriteURL.appendingPathComponent(source.lastPathComponent).path))
    }
    
    func testSetAsCaptureFolder() {
        let newCaptureURL = sessionRoot.appendingPathComponent("CustomCapture")
        try? FileManager.default.createDirectory(at: newCaptureURL, withIntermediateDirectories: true)
        
        XCTAssertNoThrow(try SessionFolderManager.shared.setAsSystemFolder(
            url: newCaptureURL, type: .capture, in: session
        ))
        
        XCTAssertEqual(session.captureFolder, newCaptureURL.path)
        XCTAssertTrue(session.isDirty)
        
        let resolved = SessionFolderManager.shared.resolvePath(for: .capture, in: session)
        XCTAssertEqual(resolved?.path, newCaptureURL.path)
        let info = try? DataCoreManager.shared.reader().fetchSessionInfo()
        XCTAssertEqual(info?["ZCAPTUREFOLDER"] as? String, "CustomCapture")
        XCTAssertEqual(session.arrangedUserFavouriteCollections.first?.folderPath, newCaptureURL.path)
    }

    func testReusingSavedFavoriteDoesNotCreateAnotherFolderCollection() throws {
        let folder = sessionRoot.appendingPathComponent("Favorite")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try session.addUserFavourite(path: folder.path)
        let favorite = try XCTUnwrap(session.arrangedUserFavouriteCollections.first)
        let before = try DataCoreManager.shared.reader().fetchCollectionRows().count
        try SessionFolderManager.shared.setAsSystemFolder(url: folder, type: .output, in: session)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchCollectionRows().count, before)
        let rootID = try XCTUnwrap(DataCoreManager.shared.reader().fetchSessionInfo()["ZROOTCOLLECTION"] as? Int)
        let root = try XCTUnwrap(DataCoreManager.shared.reader().fetchCollectionRows()
            .first { ($0["Z_PK"] as? Int) == rootID })
        XCTAssertEqual(root["ZPROCESSCOLLECTION"] as? Int, Int(try XCTUnwrap(favorite.databaseRowID)))
    }

    func testOriginalSessionSystemFolderReferenceSurvivesReload() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        let originalCopy = sessionRoot.appendingPathComponent("Original.cosessiondb")
        try FileManager.default.copyItem(at: source, to: originalCopy)
        try DataCoreManager.shared.openDatabase(at: originalCopy)
        let info = try DataCoreManager.shared.reader().fetchSessionInfo()
        let loaded = SessionBase(dictionary: info, context: nil)
        loaded.rootFolder = sessionRoot.path
        XCTAssertEqual(SessionFolderManager.shared.resolvePath(for: .capture, in: loaded)?.path,
                       sessionRoot.appendingPathComponent("Capture").path)
        let custom = sessionRoot.appendingPathComponent("CustomCapture")
        try FileManager.default.createDirectory(at: custom, withIntermediateDirectories: true)
        try SessionFolderManager.shared.setAsSystemFolder(url: custom, type: .capture, in: loaded)

        let root = try XCTUnwrap(DataCoreManager.shared.reader().fetchCollectionRows()
            .first { ($0["Z_PK"] as? Int) == 1 })
        let newCollectionID = try XCTUnwrap(root["ZCAPTURECOLLECTION"] as? Int)
        XCTAssertNotEqual(newCollectionID, 2)
        let newCollection = try XCTUnwrap(DataCoreManager.shared.reader().fetchCollectionRows()
            .first { ($0["Z_PK"] as? Int) == newCollectionID })
        XCTAssertEqual(root["ZCAPTUREDESTINATIONLOCATION"] as? Int,
                       newCollection["ZFOLDERLOCATION"] as? Int)
        let reloadedInfo = try DataCoreManager.shared.reader().fetchSessionInfo()
        XCTAssertEqual(reloadedInfo["ZCAPTUREFOLDER"] as? String, "CustomCapture")
        let reloadedSession = SessionBase(dictionary: reloadedInfo, context: nil)
        reloadedSession.rootFolder = sessionRoot.path
        XCTAssertEqual(SessionFolderManager.shared.resolvePath(for: .capture, in: reloadedSession)?.path, custom.path)
        let images = try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(), databaseURL: originalCopy, context: nil
        )
        let graph = try CollectionGraphLoader.load(
            reader: DataCoreManager.shared.reader(), databaseURL: originalCopy,
            context: nil, images: images
        )
        XCTAssertEqual(graph.favorites.map(\.folderPath), [custom.path])
    }

    func testMissingFolderDoesNotChangeSystemAssignment() throws {
        let missing = sessionRoot.appendingPathComponent("Absent")
        XCTAssertThrowsError(try SessionFolderManager.shared.setAsSystemFolder(
            url: missing, type: .capture, in: session
        ))
        XCTAssertNil(session.captureFolder)
        XCTAssertNil(try DataCoreManager.shared.reader().fetchSessionInfo()["ZROOTCOLLECTION"])
    }
}
