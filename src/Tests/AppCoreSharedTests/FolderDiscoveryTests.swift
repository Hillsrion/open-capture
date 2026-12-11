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

    func testSessionDiscoveryHydratesAnAdjacentNativeCOSOnce() throws {
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
        try write("capture.nef")
        let directory = capture.appendingPathComponent("CaptureOne/Settings153", isDirectory: true)
        let lowerPriority = capture.appendingPathComponent("CaptureOne/Settings152", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: lowerPriority, withIntermediateDirectories: true)
        try "<IMG><VAR Engine=\"1\"/></IMG>".write(to: lowerPriority.appendingPathComponent("capture.nef.cos"),
                                                    atomically: true, encoding: .utf8)
        let settings = directory.appendingPathComponent("capture.nef.cos")
        let uuid = "2CF67A16-D19A-4C88-B758-709D2FC83051"
        try """
            <IMG><VAR Engine="1"><E K="UUID" V="\(uuid)"/>
            <DL><E K="Saturation" V="-18"/></DL>
            <AL><E K="Exposure" V="0.75"/><E K="Basic_Rating" V="3"/></AL>
            </VAR></IMG>
            """.write(to: settings, atomically: true, encoding: .utf8)
        let folder = makeFolder(persist: true)
        try folder.syncWithFSContentsThrowing()
        let initial = try XCTUnwrap(folder.images.first?.primaryVariant)
        XCTAssertEqual(initial.variantUUID, uuid)
        XCTAssertEqual(initial.rating, 3)
        XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: initial).exposure, 0.75)
        XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: initial).saturation, -18)

        try "<IMG/>".write(to: settings, atomically: true, encoding: .utf8)
        try folder.syncWithFSContentsThrowing()
        XCTAssertEqual(folder.images.first?.primaryVariant?.variantUUID, uuid)
        XCTAssertEqual(folder.images.first?.primaryVariant?.rating, 3)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchVariantRows().count, 1)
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

    func testAbsentOriginalLosesOnlyPhysicalMembershipAndReappearanceReusesEdits() throws {
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
        let writer = DataCoreManager.shared.writer()
        let favorite = try writer.createFolderFavorite(uuid: "capture", name: "Capture", path: capture.path)
        let album = try writer.createUserCollection(uuid: "album", name: "Album", entity: 2, parentRowID: nil, criteriaXML: nil)
        try write("original.nef")
        let folder = makeFolder(persist: true)
        try folder.syncWithFSContentsThrowing()
        let original = try XCTUnwrap(folder.images.first)
        let variant = try XCTUnwrap(original.primaryVariant)
        try writer.applyStyleAdjustments(variantUUID: variant.variantUUID, adjustments: ["ZEXPOSURE": 1.25])
        _ = try writer.addVariantToCollection(variantUUID: variant.variantUUID, collectionUUID: "album")
        try DataCoreManager.shared.execute(query: """
            INSERT INTO ZVARIANTINCOLLECTION (Z_ENT, ZCOLLECTION, ZVARIANT)
            SELECT 48, \(favorite), Z_PK FROM ZVARIANT;
            """)
        try FileManager.default.removeItem(at: capture.appendingPathComponent("original.nef"))
        try folder.syncWithFSContentsThrowing()
        XCTAssertTrue(folder.images.isEmpty)
        XCTAssertTrue(try DataCoreManager.shared.reader().fetchImageCollectionRows().isEmpty)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchVariantCollectionRows().compactMap { $0["ZCOLLECTION"] as? Int }, [Int(album)])
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageRows().count, 1)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchVariantLayerRows().count, 3)

        try write("original.nef")
        try folder.syncWithFSContentsThrowing()
        XCTAssertEqual(folder.images.first?.imageUUID, original.imageUUID)
        XCTAssertEqual(folder.images.first?.primaryVariant?.variantUUID, variant.variantUUID)
        XCTAssertEqual(folder.images.first?.primaryVariant?.mcVariant?.objectForKey("ZEXPOSURE") as? Double, 1.25)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageCollectionRows().compactMap { $0["ZCOLLECTION"] as? Int }, [Int(favorite)])
    }

    func testKnownPackagedOriginalRetainsPhysicalMembershipWhileEIPDiscoveryIsPending() throws {
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
        let writer = DataCoreManager.shared.writer()
        let favorite = try writer.createFolderFavorite(uuid: "capture", name: "Capture", path: capture.path)
        try write("existing.eip")
        let id = try writer.registerImportedImage(uuid: "eip", path: capture.appendingPathComponent("existing.eip").path,
                                                 fileName: "existing.eip", copyIntoCatalog: false)
        try writer.createVariant(uuid: "eip-variant", imagePK: id)
        try makeFolder(persist: true).syncWithFSContentsThrowing()
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageCollectionRows().compactMap { $0["ZCOLLECTION"] as? Int }, [Int(favorite)])
    }

    func testFailedMembershipReconciliationRollsBackDiscoveryAndRetainsDisplayedSnapshot() throws {
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
        _ = try DataCoreManager.shared.writer().createFolderFavorite(uuid: "capture", name: "Capture", path: capture.path)
        try write("old.nef")
        let folder = makeFolder(persist: true)
        try folder.syncWithFSContentsThrowing()
        let old = try XCTUnwrap(folder.images.first)
        try FileManager.default.removeItem(at: capture.appendingPathComponent("old.nef"))
        try write("new.nef")
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER reject_folder_unlink BEFORE DELETE ON ZIMAGEINCOLLECTION
            BEGIN SELECT RAISE(ABORT, 'injected unlink failure'); END;
            """)
        XCTAssertThrowsError(try folder.syncWithFSContentsThrowing())
        XCTAssertTrue(folder.images.first === old)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageRows().count, 1)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchVariantLayerRows().count, 3)
        try DataCoreManager.shared.execute(query: "DROP TRIGGER reject_folder_unlink;")
        try folder.syncWithFSContentsThrowing()
        XCTAssertEqual(folder.images.map { URL(fileURLWithPath: $0.path).lastPathComponent }, ["new.nef"])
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
