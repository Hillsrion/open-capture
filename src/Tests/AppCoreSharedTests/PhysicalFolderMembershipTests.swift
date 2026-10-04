import DataCore
import Foundation
import XCTest
@testable import AppCoreShared

final class PhysicalFolderMembershipTests: XCTestCase {
    private var root: URL!
    private var database: URL!

    override func setUpWithError() throws {
        DataCoreManager.shared.closeDatabase()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhysicalFolderMembershipTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        database = root.appendingPathComponent("Session.cosessiondb")
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
    }

    func testImportLinksMatchingAbsoluteAndRelativeCollectionsExactlyOnce() throws {
        let writer = DataCoreManager.shared.writer()
        let capture = root.appendingPathComponent("Capture")
        let absolute = try writer.createFolderFavorite(uuid: "absolute", name: "Absolute", path: capture.path)
        let relative = try writer.createFolderFavorite(uuid: "relative", name: "Relative", path: "Capture")
        let nested = try writer.createFolderFavorite(uuid: "nested", name: "Nested", path: capture.appendingPathComponent("Nested").path)
        let (image, _, imageID) = try register(path: capture.appendingPathComponent("frame.nef"))

        XCTAssertEqual(try imageLinks(imageID: imageID), [absolute, relative])
        let collections = try DataCoreManager.shared.reader().fetchCollectionRows()
        let absoluteLocation = try XCTUnwrap(collections.first { ($0["Z_PK"] as? Int) == Int(absolute) }?["ZFOLDERLOCATION"] as? Int)
        XCTAssertEqual(collections.first { ($0["Z_PK"] as? Int) == Int(relative) }?["ZFOLDERLOCATION"] as? Int, absoluteLocation)
        XCTAssertFalse(try imageLinks(imageID: imageID).contains(nested))
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageSettings(uuid: image.imageUUID)["Z_PK"] as? Int, imageID)
        try writer.updateImagePath(imageUUID: image.imageUUID, newPath: image.path)
        try writer.updateImageName(uuid: image.imageUUID, displayName: "frame", fileName: "frame.nef", path: image.path)
        XCTAssertEqual(try linkRows(imageID: imageID).count, 2)
        XCTAssertTrue(try linkRows(imageID: imageID).allSatisfy { ($0["Z_ENT"] as? Int) == 47 })
    }

    func testAddingFavoritePopulatesExistingImagesButNotDescendantFolders() throws {
        let capture = root.appendingPathComponent("Capture")
        let (first, _, firstID) = try register(path: capture.appendingPathComponent("first.nef"))
        let (_, _, secondID) = try register(path: capture.appendingPathComponent("second.nef"))
        let (_, _, nestedID) = try register(path: capture.appendingPathComponent("Nested/third.nef"))
        let writer = DataCoreManager.shared.writer()
        let favoriteID = try writer.createFolderFavorite(uuid: "favorite", name: "Capture", path: capture.path)
        XCTAssertEqual(try imageLinks(imageID: firstID), [favoriteID])
        XCTAssertEqual(try imageLinks(imageID: secondID), [favoriteID])
        XCTAssertTrue(try imageLinks(imageID: nestedID).isEmpty)
        let reader = DataCoreManager.shared.reader()
        XCTAssertEqual(try reader.fetchCollectionRows().first { ($0["Z_PK"] as? Int) == Int(favoriteID) }?["ZFOLDERLOCATION"] as? Int,
                       try reader.fetchImageSettings(uuid: first.imageUUID)["ZIMAGELOCATION"] as? Int)
        let graph = try CollectionGraphLoader.load(reader: reader, databaseURL: database, context: nil,
                                                   images: DatabaseImageLoader.loadImages(reader: reader, databaseURL: database, context: nil))
        XCTAssertEqual(graph.favorites.first?.itemCount, 2)
    }

    func testMoveRelinksFoldersAndPreservesAlbumMembershipForAllVariants() throws {
        let writer = DataCoreManager.shared.writer()
        let source = try writer.createFolderFavorite(uuid: "capture", name: "Capture", path: root.appendingPathComponent("Capture").path)
        let target = try writer.createFolderFavorite(uuid: "selects", name: "Selects", path: root.appendingPathComponent("Selects").path)
        let albumID = try writer.createUserCollection(uuid: "album", name: "Album", entity: 2, parentRowID: nil, criteriaXML: nil)
        let (image, variant, imageID) = try register(path: root.appendingPathComponent("Capture/frame.nef"))
        let sibling = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        image.variants.append(sibling)
        try writer.createVariant(uuid: sibling.variantUUID, imagePK: imageID)
        for uuid in [variant.variantUUID, sibling.variantUUID] {
            _ = try writer.addVariantToCollection(variantUUID: uuid, collectionUUID: "album")
        }
        try DataCoreManager.shared.execute(query: """
            INSERT INTO ZVARIANTINCOLLECTION (Z_ENT, ZCOLLECTION, ZVARIANT)
                SELECT 48, \(source), Z_PK FROM ZVARIANT WHERE ZIMAGE = \(imageID);
            """)

        try TrashManager.shared.moveToFolderThrowing(variant: variant, folder: root.appendingPathComponent("Selects"))
        XCTAssertEqual(try imageLinks(imageID: imageID), [target])
        let memberships = try DataCoreManager.shared.reader().fetchVariantCollectionRows()
        XCTAssertEqual(Set(memberships.compactMap { $0["ZCOLLECTION"] as? Int }), [Int(albumID)])
        XCTAssertEqual(memberships.count, 2)
        try DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: database)
        XCTAssertEqual(try imageLinks(imageID: imageID), [target])
        let loaded = try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: database, context: nil)
        XCTAssertEqual(loaded.first?.path, root.appendingPathComponent("Selects/frame.nef").path)
        XCTAssertEqual(loaded.first?.variants.count, 2)
    }

    func testSessionTrashKeepsPhysicalTrashFavoriteEvenWithoutRootTrashReference() throws {
        let writer = DataCoreManager.shared.writer()
        let captureID = try writer.createFolderFavorite(uuid: "capture", name: "Capture", path: root.appendingPathComponent("Capture").path)
        let trashID = try writer.createFolderFavorite(uuid: "trash", name: "Trash", path: root.appendingPathComponent("Trash").path)
        let (image, variant, imageID) = try register(path: root.appendingPathComponent("Capture/frame.nef"))
        _ = try writer.createUserCollection(uuid: "album", name: "Album", entity: 2, parentRowID: nil, criteriaXML: nil)
        _ = try writer.addVariantToCollection(variantUUID: variant.variantUUID, collectionUUID: "album")
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        session.rootFolder = root.path
        session.trashFolder = root.appendingPathComponent("Trash").path

        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)
        XCTAssertEqual(try imageLinks(imageID: imageID), [trashID])
        XCTAssertTrue(try DataCoreManager.shared.reader().fetchVariantCollectionRows().isEmpty)
        try TrashManager.shared.restoreThrowing(variant: variant, session: session)
        XCTAssertEqual(try imageLinks(imageID: imageID), [captureID])
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchVariantCollectionRows().count, 1)
        XCTAssertFalse(image.isTrashed)
    }

    func testFolderLinkFailureRollsBackPathMembershipAndFilesystemTogether() throws {
        let writer = DataCoreManager.shared.writer()
        let captureID = try writer.createFolderFavorite(uuid: "capture", name: "Capture", path: root.appendingPathComponent("Capture").path)
        let selectsID = try writer.createFolderFavorite(uuid: "selects", name: "Selects", path: root.appendingPathComponent("Selects").path)
        let (image, variant, imageID) = try register(path: root.appendingPathComponent("Capture/frame.nef"))
        let source = image.path
        let originalLocation = try DataCoreManager.shared.reader().fetchImageSettings(uuid: image.imageUUID)["ZIMAGELOCATION"] as? Int
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER fail_folder_link BEFORE INSERT ON ZIMAGEINCOLLECTION
            WHEN NEW.ZCOLLECTION = \(selectsID) BEGIN SELECT RAISE(ABORT, 'injected folder failure'); END;
            """)

        XCTAssertThrowsError(try TrashManager.shared.moveToFolderThrowing(variant: variant, folder: root.appendingPathComponent("Selects")))
        XCTAssertEqual(image.path, source)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Selects/frame.nef").path))
        XCTAssertEqual(try imageLinks(imageID: imageID), [captureID])
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageSettings(uuid: image.imageUUID)["ZIMAGELOCATION"] as? Int, originalLocation)
    }

    func testFavoritePopulationFailureRollsBackCollectionAndLocationCreation() throws {
        _ = try register(path: root.appendingPathComponent("Capture/frame.nef"))
        let reader = DataCoreManager.shared.reader()
        let collectionCount = try reader.fetchCollectionRows().count
        let locationCount = try reader.fetchPathLocationRows().count
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER fail_folder_population BEFORE INSERT ON ZIMAGEINCOLLECTION
            BEGIN SELECT RAISE(ABORT, 'injected population failure'); END;
            """)
        XCTAssertThrowsError(try DataCoreManager.shared.writer().createFolderFavorite(uuid: "failed", name: "Capture", path: root.appendingPathComponent("Capture").path))
        XCTAssertEqual(try reader.fetchCollectionRows().count, collectionCount)
        XCTAssertEqual(try reader.fetchPathLocationRows().count, locationCount)
        XCTAssertTrue(try reader.fetchImageCollectionRows().isEmpty)
    }

    func testOriginalSessionRelinksRelativeSystemFoldersAfterMoveAndRestore() throws {
        DataCoreManager.shared.closeDatabase()
        try FileManager.default.removeItem(at: database)
        let original = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        try FileManager.default.copyItem(at: original, to: database)
        try DataCoreManager.shared.openDatabase(at: database)
        let reader = DataCoreManager.shared.reader()
        let row = try XCTUnwrap(reader.fetchVariantRows().first)
        let imageID = try XCTUnwrap(row["ZIMAGE"] as? Int)
        let imageRow = try XCTUnwrap(reader.fetchImageRows().first { ($0["Z_PK"] as? Int) == imageID })
        let imageUUID = try XCTUnwrap(imageRow["ZIMAGEUUID"] as? String)
        let source = root.appendingPathComponent("Capture/original.CR3")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("raw".utf8).write(to: source)
        try DataCoreManager.shared.writer().updateImagePath(imageUUID: imageUUID, newPath: source.path)
        let image = ImageBase(imageUUID: imageUUID, path: source.path, context: nil)
        let variant = VariantBase(variantUUID: try XCTUnwrap(row["ZVARIANTUUID"] as? String), image: image, context: nil)
        image.variants = [variant]
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        session.rootFolder = root.path
        XCTAssertEqual(try imageLinks(imageID: imageID), [2])

        try SessionFolderManager.shared.move(variant: variant, to: .selects, in: session)
        XCTAssertEqual(try imageLinks(imageID: imageID), [3])
        try SessionFolderManager.shared.move(variant: variant, to: .trash, in: session)
        XCTAssertEqual(try imageLinks(imageID: imageID), [5])
        try TrashManager.shared.restoreThrowing(variant: variant, session: session)
        XCTAssertEqual(try imageLinks(imageID: imageID), [3])
        XCTAssertEqual(image.path, root.appendingPathComponent("Selects/original.CR3").path)
    }

    private func register(path: URL) throws -> (ImageBase, VariantBase, Int) {
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("raw".utf8).write(to: path)
        let image = ImageBase(imageUUID: UUID().uuidString, path: path.path, context: nil)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        image.variants = [variant]
        let writer = DataCoreManager.shared.writer()
        let id = try writer.registerImportedImage(uuid: image.imageUUID, path: path.path,
                                                 fileName: path.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: variant.variantUUID, imagePK: id)
        return (image, variant, id)
    }

    private func linkRows(imageID: Int) throws -> [[String: Any]] {
        try DataCoreManager.shared.reader().fetchImageCollectionRows().filter { ($0["ZIMAGE"] as? Int) == imageID }
    }

    private func imageLinks(imageID: Int) throws -> Set<Int64> {
        Set(try linkRows(imageID: imageID).compactMap { ($0["ZCOLLECTION"] as? Int).map(Int64.init) })
    }
}
