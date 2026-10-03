import DataCore
import Foundation
import XCTest

final class FolderPathRelocationTests: XCTestCase {
    private var root: URL!
    private var database: URL!

    override func setUpWithError() throws {
        DataCoreManager.shared.closeDatabase()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FolderRelocation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        database = root.appendingPathComponent("Session.cosessiondb")
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
    }

    func testRebasesSharedLocationsAndSidecarsWithoutReplacingGraphOrSiblingPaths() throws {
        let writer = DataCoreManager.shared.writer()
        let capture = root.appendingPathComponent("Capture")
        let moved = root.appendingPathComponent("Renamed")
        _ = try writer.createFolderFavorite(uuid: "absolute", name: "Capture", path: capture.path)
        _ = try writer.createFolderFavorite(uuid: "relative", name: "Capture", path: "Capture")
        _ = try writer.createFolderFavorite(uuid: "nested", name: "Nested", path: "Capture/Nested")
        let imageID = try writer.registerImportedImage(uuid: "image", path: "Capture/Nested/frame.nef",
                                                       fileName: "frame.nef", copyIntoCatalog: false)
        try writer.createVariant(uuid: "variant", imagePK: imageID)
        try writer.applyStyleAdjustments(variantUUID: "variant", adjustments: ["ZEXPOSURE": 1.75])
        try DataCoreManager.shared.execute(query: """
            UPDATE ZIMAGE SET ZSIDECARPATH = 'Capture/CaptureOne/Settings/frame.cos';
            INSERT INTO ZPATHLOCATION (Z_PK, Z_ENT, ZMACROOT, ZRELATIVEPATH, ZISRELATIVE)
            VALUES (100, 38, '\(root.path)', 'Capture/Nested', 0),
                   (101, 38, '\(capture.path)', 'Nested', 0),
                   (102, 38, NULL, 'Capture-sibling', 1);
            UPDATE ZDOCUMENTCONTENT SET ZCAPTUREFOLDER = 'Capture', ZOUTPUTFOLDER = 'Capture/Nested';
            """)
        let reader = DataCoreManager.shared.reader()
        let originalIDs = try reader.fetchPathLocationRows().compactMap { $0["Z_PK"] as? Int }
        let layers = try reader.fetchVariantLayerRows().map(NSDictionary.init(dictionary:))
        let imageLinks = try reader.fetchImageCollectionRows().map(NSDictionary.init(dictionary:))
        let variantLinks = try reader.fetchVariantCollectionRows().map(NSDictionary.init(dictionary:))

        try writer.relocateFolderPaths(from: capture, to: moved)
        XCTAssertEqual(try reader.fetchPathLocationRows().compactMap { $0["Z_PK"] as? Int }, originalIDs)
        for row in try reader.fetchPathLocationRows() {
            let id = row["Z_PK"] as? Int
            let expected = id == 102 ? root.appendingPathComponent("Capture-sibling")
                : ((id == 100 || id == 101 || (row["ZRELATIVEPATH"] as? String)?.contains("Nested") == true)
                   ? moved.appendingPathComponent("Nested") : moved)
            XCTAssertEqual(PathLocationResolver.resolve(row, documentFolder: root)?.path, expected.path)
            if id == 101 {
                XCTAssertEqual(row["ZMACROOT"] as? String, moved.path)
                XCTAssertEqual(row["ZRELATIVEPATH"] as? String, "Nested")
            }
        }
        XCTAssertEqual(try reader.fetchImageSettings(uuid: "image")["ZSIDECARPATH"] as? String,
                       "Renamed/CaptureOne/Settings/frame.cos")
        XCTAssertEqual(try reader.fetchSessionInfo()["ZCAPTUREFOLDER"] as? String, "Renamed")
        XCTAssertEqual(try reader.fetchSessionInfo()["ZOUTPUTFOLDER"] as? String, "Renamed/Nested")
        XCTAssertEqual(try reader.fetchVariantLayerRows().map(NSDictionary.init(dictionary:)), layers)
        XCTAssertEqual(try reader.fetchImageCollectionRows().map(NSDictionary.init(dictionary:)), imageLinks)
        XCTAssertEqual(try reader.fetchVariantCollectionRows().map(NSDictionary.init(dictionary:)), variantLinks)
        XCTAssertEqual(try reader.fetchCollectionRows().filter { ($0["ZUUID"] as? String) != "nested" }
            .compactMap { $0["ZNAME"] as? String }.filter { $0 == "Renamed" }.count, 2)
    }

    func testNativeSessionFolderRolesKeepTheirRelationshipIDsAcrossReopen() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        DataCoreManager.shared.closeDatabase()
        try FileManager.default.removeItem(at: database)
        try FileManager.default.copyItem(at: source, to: database)
        try DataCoreManager.shared.openDatabase(at: database)
        let reader = DataCoreManager.shared.reader()
        let collections = try reader.fetchCollectionRows()
        let initialRoot = try XCTUnwrap(collections.first { ($0["Z_PK"] as? Int) == 1 })
        try DataCoreManager.shared.writer().relocateFolderPaths(
            from: root.appendingPathComponent("Capture"), to: root.appendingPathComponent("Shoot")
        )
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: database)
        let updatedRoot = try XCTUnwrap(DataCoreManager.shared.reader().fetchCollectionRows()
            .first { ($0["Z_PK"] as? Int) == 1 })
        for key in ["ZCAPTURECOLLECTION", "ZCAPTUREDESTINATIONLOCATION", "ZTRASHCOLLECTION"] {
            XCTAssertEqual(updatedRoot[key] as? Int, initialRoot[key] as? Int)
        }
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchSessionInfo()["ZCAPTUREFOLDER"] as? String, "Shoot")
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchCollectionRows().count, collections.count)
    }

    func testLateWriteFailureRollsBackAllLocationAndNameChanges() throws {
        let writer = DataCoreManager.shared.writer()
        _ = try writer.createFolderFavorite(uuid: "folder", name: "Capture", path: "Capture")
        _ = try writer.registerImportedImage(uuid: "image", path: "Capture/frame.nef",
                                            fileName: "frame.nef", copyIntoCatalog: false)
        let reader = DataCoreManager.shared.reader()
        let locations = try reader.fetchPathLocationRows().map(NSDictionary.init(dictionary:))
        let collections = try reader.fetchCollectionRows().map(NSDictionary.init(dictionary:))
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER reject_sidecar BEFORE UPDATE OF ZSIDECARPATH ON ZIMAGE
            BEGIN SELECT RAISE(ABORT, 'injected relocation failure'); END;
            """)
        XCTAssertThrowsError(try writer.relocateFolderPaths(from: root.appendingPathComponent("Capture"),
                                                         to: root.appendingPathComponent("Shoot")))
        XCTAssertEqual(try reader.fetchPathLocationRows().map(NSDictionary.init(dictionary:)), locations)
        XCTAssertEqual(try reader.fetchCollectionRows().map(NSDictionary.init(dictionary:)), collections)
        XCTAssertEqual(try reader.fetchImageSettings(uuid: "image")["ZSIDECARPATH"] as? String, "Capture/frame.nef")
    }

    func testPathBoundaryAndRelativeParentTraversal() {
        let relocation = FolderPathRelocation(source: root.appendingPathComponent("Capture"),
                                              destination: root.appendingPathComponent("Shoot"))
        XCTAssertNil(relocation.relocate(root.appendingPathComponent("Capture-old/frame.nef")))
        XCTAssertEqual(relocation.relocateStoredPath("../Capture/frame.nef", relativeTo: root.appendingPathComponent("Other")),
                       "../Shoot/frame.nef")
        XCTAssertNil(relocation.relocateStoredPath("", relativeTo: root))
    }
}
