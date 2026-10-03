import DataCore
import Foundation
import XCTest
@testable import AppCoreShared

final class FolderDiscoveryTests: XCTestCase {
    private var root: URL!
    private var capture: URL!
    private var database: URL!

    override func setUpWithError() throws {
        DataCoreManager.shared.closeDatabase()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FolderDiscoveryTests-\(UUID().uuidString)")
        capture = root.appendingPathComponent("Capture")
        database = root.appendingPathComponent("Session.cosessiondb")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
    }

    func testDetachedScanReusesIdentifiersAndFiltersFilesWithoutWritingDatabase() throws {
        try write("frame2.NEF")
        try write("frame10.PNG")
        try write("frame1.IIQ")
        try write(".hidden.nef")
        try write("frame.xmp")
        try FileManager.default.createDirectory(at: capture.appendingPathComponent("folder.nef"), withIntermediateDirectories: true)
        let folder = makeFolder()
        try folder.syncWithFSContentsThrowing()
        let originals = folder.images
        XCTAssertEqual(originals.map { URL(fileURLWithPath: $0.path).lastPathComponent }, ["frame1.IIQ", "frame2.NEF", "frame10.PNG"])
        XCTAssertTrue(originals.allSatisfy { !$0.isInsideCatalog })
        try folder.syncWithFSContentsThrowing()
        XCTAssertEqual(folder.images.map(\.imageUUID), originals.map(\.imageUUID))
        for (before, after) in zip(originals, folder.images) { XCTAssertTrue(before === after) }
        XCTAssertEqual(folder.itemCount, 3)
        XCTAssertNil(DataCoreManager.shared.db)
    }

    func testSessionDiscoveryPersistsNativeGraphAndDoesNotDuplicateOnRescan() throws {
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
        let favorite = try DataCoreManager.shared.writer().createFolderFavorite(uuid: "capture", name: "Capture", path: capture.path)
        try write("first.nef")
        try write("second.jpg")
        let folder = makeFolder(persist: true)
        try folder.syncWithFSContentsThrowing()
        let reader = DataCoreManager.shared.reader()
        let imageUUIDs = folder.images.map(\.imageUUID)
        let variantUUIDs = folder.images.compactMap { $0.primaryVariant?.variantUUID }
        XCTAssertEqual(try reader.fetchImageRows().count, 2)
        XCTAssertEqual(try reader.fetchVariantRows().count, 2)
        XCTAssertEqual(try reader.fetchVariantLayerRows().count, 6)
        XCTAssertTrue(folder.images.allSatisfy { $0.primaryVariant?.hasLoadedPersistedLayers == true })
        XCTAssertTrue(try reader.fetchImageCollectionRows().allSatisfy { ($0["ZCOLLECTION"] as? Int) == Int(favorite) })
        XCTAssertEqual(try reader.fetchImageCollectionRows().count, 2)

        try folder.syncWithFSContentsThrowing()
        XCTAssertEqual(folder.images.map(\.imageUUID), imageUUIDs)
        XCTAssertEqual(folder.images.compactMap { $0.primaryVariant?.variantUUID }, variantUUIDs)
        XCTAssertEqual(try reader.fetchVariantLayerRows().count, 6)
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: database)
        let reopenedFolder = makeFolder(persist: true)
        try reopenedFolder.syncWithFSContentsThrowing()
        XCTAssertEqual(reopenedFolder.images.map(\.imageUUID), imageUUIDs)
        XCTAssertEqual(reopenedFolder.images.compactMap { $0.primaryVariant?.variantUUID }, variantUUIDs)
        let variant = try XCTUnwrap(reopenedFolder.images.first?.primaryVariant)
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        session.rootFolder = root.path
        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)
        XCTAssertTrue(variant.image?.isTrashed == true)
    }

    func testDiscoveryPreservesExistingVariantsAndAdjustments() throws {
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
        try write("existing.nef")
        let writer = DataCoreManager.shared.writer()
        let imageID = try writer.registerImportedImage(uuid: "existing-image", path: capture.appendingPathComponent("existing.nef").path,
                                                      fileName: "existing.nef", copyIntoCatalog: false)
        for uuid in ["first-variant", "second-variant"] {
            try writer.createVariant(uuid: uuid, imagePK: imageID)
            try writer.applyStyleAdjustments(variantUUID: uuid, adjustments: ["ZEXPOSURE": 1.5])
        }
        let folder = makeFolder(persist: true)
        try folder.syncWithFSContentsThrowing()
        XCTAssertEqual(folder.images.first?.imageUUID, "existing-image")
        let variants = try XCTUnwrap(folder.images.first?.variants)
        XCTAssertEqual(Set(variants.map(\.variantUUID)), ["first-variant", "second-variant"])
        XCTAssertTrue(variants.allSatisfy { ($0.mcVariant?.objectForKey("ZEXPOSURE") as? Double) == 1.5 })
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchVariantRows().count, 2)
    }

    func testDiscoveryRepairsImageRowWithNoVariantWithoutDuplicatingImage() throws {
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
        try write("orphan.nef")
        _ = try DataCoreManager.shared.writer().registerImportedImage(uuid: "orphan", path: capture.appendingPathComponent("orphan.nef").path,
                                                                     fileName: "orphan.nef", copyIntoCatalog: false)
        let folder = makeFolder(persist: true)
        try folder.syncWithFSContentsThrowing()
        XCTAssertEqual(folder.images.first?.imageUUID, "orphan")
        XCTAssertEqual(folder.images.first?.variants.count, 1)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageRows().count, 1)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchVariantLayerRows().count, 3)
    }

    func testFailedDiscoveryRollsBackEntireBatchAndRetainsPreviousDisplayedImages() throws {
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
        try write("existing.nef")
        let folder = makeFolder(persist: true)
        try folder.syncWithFSContentsThrowing()
        let originalUUIDs = folder.images.map(\.imageUUID)
        try write("new1.nef")
        try write("new2.nef")
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER fail_discovery BEFORE INSERT ON ZVARIANT
            WHEN (SELECT ZIMAGEFILENAME FROM ZIMAGE WHERE Z_PK = NEW.ZIMAGE) = 'new2.nef'
            BEGIN SELECT RAISE(ABORT, 'injected discovery failure'); END;
            """)
        XCTAssertThrowsError(try folder.syncWithFSContentsThrowing())
        XCTAssertEqual(folder.images.map(\.imageUUID), originalUUIDs)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageRows().count, 1)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchVariantRows().count, 1)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchVariantLayerRows().count, 3)
        try DataCoreManager.shared.execute(query: "DROP TRIGGER fail_discovery;")
        try folder.syncWithFSContentsThrowing()
        XCTAssertEqual(folder.images.count, 3)
    }

    func testCatalogBrowsingDoesNotSilentlyImportExternalPhotos() throws {
        try DataCoreManager.shared.createDatabase(at: database, for: 1)
        try write("external.nef")
        let folder = makeFolder()
        try folder.syncWithFSContentsThrowing()
        XCTAssertEqual(folder.images.count, 1)
        XCTAssertTrue(try DataCoreManager.shared.reader().fetchImageRows().isEmpty)
        folder.persistDiscoveredImages = true
        XCTAssertThrowsError(try folder.syncWithFSContentsThrowing())
        XCTAssertTrue(try DataCoreManager.shared.reader().fetchImageRows().isEmpty)
    }

    func testDiscoveryInSessionTrashPersistsTrashAndReadOnlyState() throws {
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
        try write("trashed.nef")
        let folder = makeFolder(persist: true)
        folder.discoveredImagesAreTrashed = true
        try folder.syncWithFSContentsThrowing()
        XCTAssertTrue(folder.images.first?.isTrashed == true)
        XCTAssertTrue(folder.images.first?.primaryVariant?.isReadOnly == true)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageRows().first?["ZISTRASHED"] as? Int, 1)
    }

    func testExistingDiscoveredImageTrashFlagFollowsSelectedSessionFolderWithoutChangingIdentifiers() throws {
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
        try write("existing.nef")
        let writer = DataCoreManager.shared.writer()
        let id = try writer.registerImportedImage(uuid: "existing", path: capture.appendingPathComponent("existing.nef").path,
                                                 fileName: "existing.nef", copyIntoCatalog: false)
        try writer.createVariant(uuid: "existing-variant", imagePK: id)
        let folder = makeFolder(persist: true)
        folder.discoveredImagesAreTrashed = true
        try folder.syncWithFSContentsThrowing()
        XCTAssertEqual(folder.images.first?.primaryVariant?.variantUUID, "existing-variant")
        XCTAssertTrue(folder.images.first?.isTrashed == true)
        XCTAssertTrue(folder.images.first?.primaryVariant?.isReadOnly == true)
        folder.discoveredImagesAreTrashed = false
        try folder.syncWithFSContentsThrowing()
        XCTAssertFalse(try XCTUnwrap(folder.images.first).isTrashed)
        XCTAssertFalse(try XCTUnwrap(folder.images.first?.primaryVariant).isReadOnly)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageRows().count, 1)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchVariantRows().count, 1)
    }

    private func makeFolder(persist: Bool = false) -> MOFolderCollection {
        let folder = MOFolderCollection(uuid: UUID().uuidString, context: nil)
        folder.folderPath = capture.path
        folder.persistDiscoveredImages = persist
        return folder
    }

    private func write(_ name: String) throws {
        try Data("fixture".utf8).write(to: capture.appendingPathComponent(name))
    }
}
