import DataCore
import Foundation
import XCTest
@testable import AppCoreShared

final class SessionPathPortabilityTests: XCTestCase {
    private var workspace: URL!
    private var root: URL!
    private var database: URL!

    override func setUpWithError() throws {
        DataCoreManager.shared.closeDatabase()
        workspace = FileManager.default.temporaryDirectory.appendingPathComponent("SessionPortability-\(UUID().uuidString)")
        root = workspace.appendingPathComponent("Session")
        database = root.appendingPathComponent("Session.cosessiondb")
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: workspace)
    }

    func testMovingWholeSessionKeepsSystemRolesFavoritesVariantsLayersAndMetadata() throws {
        let writer = DataCoreManager.shared.writer()
        let roles: [(DCSystemFolderRole, String)] = [
            (.capture, "Capture"), (.selects, "Selects"), (.output, "Output"), (.trash, "Trash")
        ]
        for (role, name) in roles {
            let path = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            _ = try writer.setSystemFolder(role: role, path: path.path, existingCollectionRowID: nil,
                                          newCollectionUUID: name, ensureFavorite: true)
        }
        let raw = root.appendingPathComponent("Capture/frame.nef")
        try Data("raw".utf8).write(to: raw)
        let imageID = try writer.registerImportedImage(uuid: "image", path: raw.path,
                                                       fileName: raw.lastPathComponent, copyIntoCatalog: false)
        for uuid in ["variant", "second-variant"] { try writer.createVariant(uuid: uuid, imagePK: imageID) }
        try writer.applyStyleAdjustments(variantUUID: "variant", adjustments: [
            "ZEXPOSURE": 1.25, "ZWHITEBALANCE": "2.1;1.0;1.43", "ZICCPROFILE": "Phase One/Generic"
        ])
        try writer.applyVariantMetadataOverrides(variantUUID: "variant", metadata: [
            "ZBASIC_RATING": 4, "ZCOLOR_TAG_INDEX": 2, "ZCONTENT_DESCRIPTION": "Preserved edit"
        ])
        let localIDs = try writer.synchronizeLocalLayers(variantUUID: "variant", layers: [
            LocalLayerRecord(rowID: nil, index: 1, name: "Subject", opacity: 0.65,
                             isVisible: true, maskUUID: "subject-mask")
        ], isModified: true)
        _ = try writer.createUserCollection(uuid: "album", name: "Edits", entity: 2,
                                            parentRowID: nil, criteriaXML: nil)
        for uuid in ["variant", "second-variant"] {
            _ = try writer.addVariantToCollection(variantUUID: uuid, collectionUUID: "album")
        }
        let reader = DataCoreManager.shared.reader()
        let locations = try reader.fetchPathLocationRows().map(NSDictionary.init(dictionary:))
        let collections = try reader.fetchCollectionRows().map(NSDictionary.init(dictionary:))
        let variants = try reader.fetchVariantRows().map(NSDictionary.init(dictionary:))
        let layers = try reader.fetchVariantLayerRows().map(NSDictionary.init(dictionary:))
        let metadata = try reader.fetchVariantMetadata(uuid: "variant")
        let links = try reader.fetchImageCollectionRows().map(NSDictionary.init(dictionary:))
        let variantLinks = try reader.fetchVariantCollectionRows().map(NSDictionary.init(dictionary:))
        XCTAssertEqual(try reader.fetchImageSettings(uuid: "image")["ZSIDECARPATH"] as? String, raw.path)

        try relocateWholeSession()

        let reopened = DataCoreManager.shared.reader()
        XCTAssertEqual(try reopened.fetchPathLocationRows().map(NSDictionary.init(dictionary:)), locations)
        XCTAssertEqual(try reopened.fetchCollectionRows().map(NSDictionary.init(dictionary:)), collections)
        XCTAssertEqual(try reopened.fetchVariantRows().map(NSDictionary.init(dictionary:)), variants)
        XCTAssertEqual(try reopened.fetchVariantLayerRows().map(NSDictionary.init(dictionary:)), layers)
        XCTAssertEqual(NSDictionary(dictionary: try reopened.fetchVariantMetadata(uuid: "variant")), NSDictionary(dictionary: metadata))
        XCTAssertEqual(try reopened.fetchImageCollectionRows().map(NSDictionary.init(dictionary:)), links)
        XCTAssertEqual(try reopened.fetchVariantCollectionRows().map(NSDictionary.init(dictionary:)), variantLinks)
        let images = try DatabaseImageLoader.loadImages(reader: reopened, databaseURL: database, context: nil)
        let image = try XCTUnwrap(images.first)
        XCTAssertEqual(image.path, root.appendingPathComponent("Capture/frame.nef").path)
        XCTAssertNotEqual(image.path, raw.path)
        XCTAssertFalse(image.isMissing)
        XCTAssertEqual(Set(image.variants.map(\.variantUUID)), ["variant", "second-variant"])
        let variant = try XCTUnwrap(image.variants.first { $0.variantUUID == "variant" })
        XCTAssertEqual(variant.rating, 4)
        let subject = try XCTUnwrap(variant.layers.first { $0.name == "Subject" })
        XCTAssertEqual(subject.databaseRowID, localIDs.first)
        XCTAssertEqual(subject.maskUUID, "subject-mask")
        XCTAssertEqual(subject.opacity, 0.65, accuracy: 0.000_001)
        let graph = try CollectionGraphLoader.load(reader: reopened, databaseURL: database,
                                                    context: nil, images: images)
        XCTAssertEqual(graph.favorites.count, 4)
        let capture = try XCTUnwrap(graph.favorites.first { $0.uuid == "Capture" })
        XCTAssertEqual(capture.folderPath, root.appendingPathComponent("Capture").path)
        XCTAssertEqual(capture.itemCount, 1)
        XCTAssertEqual(capture.memberImageUUIDs, ["image"])
        XCTAssertEqual(graph.albums.first { $0.uuid == "album" }?.memberVariantUUIDs,
                       ["variant", "second-variant"])
        let session = SessionBase(dictionary: try reopened.fetchSessionInfo(), context: nil)
        session.rootFolder = root.path
        for type in SessionFolderType.allCases {
            XCTAssertEqual(SessionFolderManager.shared.resolvePath(for: type, in: session)?.path,
                           root.appendingPathComponent(type.defaultName).path)
        }
    }

    func testExternalSiblingDoesNotMoveWithSessionAndLegacyAbsoluteRowIsNotRewritten() throws {
        let external = workspace.appendingPathComponent("Session-sibling/Capture/frame.nef")
        try FileManager.default.createDirectory(at: external.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("external".utf8).write(to: external)
        let writer = DataCoreManager.shared.writer()
        _ = try writer.createFolderFavorite(uuid: "external", name: "External", path: external.deletingLastPathComponent().path)
        _ = try writer.registerImportedImage(uuid: "external-image", path: external.path,
                                             fileName: external.lastPathComponent, copyIntoCatalog: false)
        let legacy = root.appendingPathComponent("Legacy/frame.nef")
        try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("legacy".utf8).write(to: legacy)
        let escapedFolder = legacy.deletingLastPathComponent().path.replacingOccurrences(of: "'", with: "''")
        try DataCoreManager.shared.execute(query: """
            INSERT INTO ZPATHLOCATION (Z_PK, Z_ENT, ZISRELATIVE, ZRELATIVEPATH)
            VALUES (100, 38, 0, '\(escapedFolder)');
            """)
        _ = try writer.registerImportedImage(uuid: "legacy", path: legacy.path,
                                             fileName: legacy.lastPathComponent, copyIntoCatalog: false)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageSettings(uuid: "legacy")["ZIMAGELOCATION"] as? Int, 100)
        let before = try DataCoreManager.shared.reader().fetchPathLocationRows().map(NSDictionary.init(dictionary:))

        try relocateWholeSession()

        let reader = DataCoreManager.shared.reader()
        XCTAssertEqual(try reader.fetchPathLocationRows().map(NSDictionary.init(dictionary:)), before)
        let images = try DatabaseImageLoader.loadImages(reader: reader, databaseURL: database, context: nil)
        let externalImage = try XCTUnwrap(images.first { $0.imageUUID == "external-image" })
        XCTAssertEqual(externalImage.path, external.path)
        XCTAssertFalse(externalImage.isMissing)
        let legacyImage = try XCTUnwrap(images.first { $0.imageUUID == "legacy" })
        // Native cache reuse intentionally preserves older absolute rows, even inside the
        // session. Moving the document does not silently rewrite those existing identities.
        XCTAssertEqual(legacyImage.path, legacy.path)
        XCTAssertTrue(legacyImage.isMissing)
        let graph = try CollectionGraphLoader.load(reader: reader, databaseURL: database, context: nil, images: images)
        XCTAssertEqual(graph.favorites.first?.folderPath, external.deletingLastPathComponent().path)
        XCTAssertEqual(graph.favorites.first?.itemCount, 1)
    }

    func testOriginalSessionCaptureLocationIsReusedAndSurvivesWholeSessionMove() throws {
        DataCoreManager.shared.closeDatabase()
        try FileManager.default.removeItem(at: database)
        let original = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        try FileManager.default.copyItem(at: original, to: database)
        try DataCoreManager.shared.openDatabase(at: database)
        let reader = DataCoreManager.shared.reader()
        let capture = root.appendingPathComponent("Capture")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        let raw = capture.appendingPathComponent("new.nef")
        try Data("raw".utf8).write(to: raw)
        let locations = try reader.fetchPathLocationRows().map(NSDictionary.init(dictionary:))
        let oldVariants = try reader.fetchVariantRows().map(NSDictionary.init(dictionary:))
        let oldLayers = try reader.fetchVariantLayerRows().map(NSDictionary.init(dictionary:))
        let nativeCaptureID = try XCTUnwrap(reader.fetchPathLocationRows().first {
            ($0["ZRELATIVEPATH"] as? String) == "Capture" && ($0["ZISRELATIVE"] as? Int) == 1
        }?["Z_PK"] as? Int)
        let imageID = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: "new-image", path: raw.path, fileName: raw.lastPathComponent, copyIntoCatalog: false
        )
        try DataCoreManager.shared.writer().createVariant(uuid: "new-variant", imagePK: imageID)
        XCTAssertEqual(try reader.fetchImageSettings(uuid: "new-image")["ZIMAGELOCATION"] as? Int, nativeCaptureID)
        XCTAssertEqual(try reader.fetchPathLocationRows().map(NSDictionary.init(dictionary:)), locations)

        try relocateWholeSession()

        let reopened = DataCoreManager.shared.reader()
        XCTAssertEqual(try reopened.fetchPathLocationRows().map(NSDictionary.init(dictionary:)), locations)
        XCTAssertEqual(try reopened.fetchVariantRows().filter { ($0["ZVARIANTUUID"] as? String) != "new-variant" }
            .map(NSDictionary.init(dictionary:)), oldVariants)
        let newVariantID = try XCTUnwrap(reopened.fetchVariantRows().first { ($0["ZVARIANTUUID"] as? String) == "new-variant" }?["Z_PK"] as? Int)
        XCTAssertEqual(try reopened.fetchVariantLayerRows().filter { ($0["ZVARIANT"] as? Int) != newVariantID }
            .map(NSDictionary.init(dictionary:)), oldLayers)
        let images = try DatabaseImageLoader.loadImages(reader: reopened, databaseURL: database, context: nil)
        let loaded = try XCTUnwrap(images.first { $0.imageUUID == "new-image" })
        XCTAssertEqual(loaded.path, root.appendingPathComponent("Capture/new.nef").path)
        XCTAssertFalse(loaded.isMissing)
        XCTAssertEqual(loaded.variants.first?.variantUUID, "new-variant")
        let session = SessionBase(dictionary: try reopened.fetchSessionInfo(), context: nil)
        session.rootFolder = root.path
        XCTAssertEqual(SessionFolderManager.shared.resolvePath(for: .capture, in: session)?.path,
                       root.appendingPathComponent("Capture").path)
    }

    private func relocateWholeSession() throws {
        DataCoreManager.shared.closeDatabase()
        let destination = workspace.appendingPathComponent("Relocated Session")
        try FileManager.default.moveItem(at: root, to: destination)
        root = destination
        database = root.appendingPathComponent("Session.cosessiondb")
        try DataCoreManager.shared.openDatabase(at: database)
    }
}
