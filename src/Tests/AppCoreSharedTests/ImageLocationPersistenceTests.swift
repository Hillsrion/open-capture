import DataCore
import Foundation
import XCTest
@testable import AppCoreShared

final class ImageLocationPersistenceTests: XCTestCase {
    private var root: URL!
    private var database: URL!

    override func setUpWithError() throws {
        DataCoreManager.shared.closeDatabase()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageLocationPersistenceTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        database = root.appendingPathComponent("Session.cosessiondb")
        try DataCoreManager.shared.createDatabase(at: database, for: 0)
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
    }

    func testImportWritesDocumentRelativeLocationsRegardlessOfInputStyle() throws {
        let absolute = root.appendingPathComponent("Capture/absolute.nef")
        let relative = root.appendingPathComponent("Originals/relative.nef")
        for url in [absolute, relative] { try writeFile(url) }
        let writer = DataCoreManager.shared.writer()
        _ = try writer.registerImportedImage(uuid: "absolute", path: absolute.path,
                                             fileName: absolute.lastPathComponent, copyIntoCatalog: false)
        _ = try writer.registerImportedImage(uuid: "relative", path: "Originals/relative.nef",
                                             fileName: relative.lastPathComponent, copyIntoCatalog: false)
        // Native links must be sufficient, independently of the compatibility mirror.
        try DataCoreManager.shared.execute(query: "UPDATE ZIMAGE SET ZSIDECARPATH = NULL;")
        try reopen()
        let loaded = try images()
        XCTAssertEqual(loaded.first { $0.imageUUID == "absolute" }?.path, absolute.path)
        XCTAssertEqual(loaded.first { $0.imageUUID == "relative" }?.path, relative.path)
        XCTAssertTrue(loaded.allSatisfy { !$0.isMissing })
        let reader = DataCoreManager.shared.reader()
        let absoluteRow = try reader.fetchImageSettings(uuid: "absolute")
        let relativeRow = try reader.fetchImageSettings(uuid: "relative")
        let locations = try reader.fetchPathLocationRows()
        let absoluteLocation = try XCTUnwrap(locations.first {
            ($0["Z_PK"] as? Int) == (absoluteRow["ZIMAGELOCATION"] as? Int)
        })
        XCTAssertEqual(absoluteLocation["ZISRELATIVE"] as? Int, 1)
        XCTAssertEqual(absoluteLocation["ZRELATIVEPATH"] as? String, "Capture")
        XCTAssertEqual(absoluteLocation["ZMACROOT"] as? String, "")
        XCTAssertEqual(absoluteLocation["ZVOLUME"] as? String, "")
        XCTAssertEqual(locations.first { ($0["Z_PK"] as? Int) == (relativeRow["ZIMAGELOCATION"] as? Int) }?["ZISRELATIVE"] as? Int, 1)
        XCTAssertTrue(locations.allSatisfy { ($0["Z_ENT"] as? Int) == 38 })
    }

    func testMoveAndRenameDoNotMutateSharedFolderLocations() throws {
        let folder = root.appendingPathComponent("Capture")
        let writer = DataCoreManager.shared.writer()
        let favoriteID = try writer.createFolderFavorite(uuid: "capture", name: "Capture", path: folder.path)
        for name in ["first.nef", "second.nef"] {
            let url = folder.appendingPathComponent(name)
            try writeFile(url)
            _ = try writer.registerImportedImage(uuid: name, path: url.path, fileName: name, copyIntoCatalog: false)
        }
        let reader = DataCoreManager.shared.reader()
        let originalLocation = try XCTUnwrap(reader.fetchImageSettings(uuid: "first.nef")["ZIMAGELOCATION"] as? Int)
        XCTAssertEqual(try reader.fetchImageSettings(uuid: "second.nef")["ZIMAGELOCATION"] as? Int, originalLocation)
        let renamed = root.appendingPathComponent("Selects/renamed.nef")
        try writeFile(renamed)

        try writer.updateImageName(uuid: "first.nef", displayName: "renamed", fileName: renamed.lastPathComponent, path: renamed.path)
        let moved = try reader.fetchImageSettings(uuid: "first.nef")
        XCTAssertNotEqual(moved["ZIMAGELOCATION"] as? Int, originalLocation)
        XCTAssertEqual(moved["ZIMAGEFILENAME"] as? String, "renamed.nef")
        XCTAssertEqual(try reader.fetchCollectionRows().first { ($0["Z_PK"] as? Int) == Int(favoriteID) }?["ZFOLDERLOCATION"] as? Int, originalLocation)
        XCTAssertEqual(try reader.fetchPathLocationRows().first { ($0["Z_PK"] as? Int) == originalLocation }?["ZRELATIVEPATH"] as? String, "Capture")
        try reopen()
        XCTAssertEqual(try images().first { $0.imageUUID == "first.nef" }?.path, renamed.path)
        XCTAssertEqual(try images().first { $0.imageUUID == "second.nef" }?.path, folder.appendingPathComponent("second.nef").path)
    }

    func testManagedCatalogImportUsesRelativeOriginalsLocationAndManagedFlag() throws {
        DataCoreManager.shared.closeDatabase()
        try FileManager.default.removeItem(at: database)
        try DataCoreManager.shared.createDatabase(at: database, for: 1)
        let raw = root.appendingPathComponent("External/managed.nef")
        try writeFile(raw)
        _ = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: "managed", path: raw.path, fileName: raw.lastPathComponent, copyIntoCatalog: true
        )
        try reopen()
        let loaded = try XCTUnwrap(images().first)
        XCTAssertEqual(loaded.path, root.appendingPathComponent("Originals/managed.nef").path)
        XCTAssertTrue(loaded.isInsideCatalog)
        XCTAssertFalse(loaded.isMissing)
        let row = try DataCoreManager.shared.reader().fetchImageSettings(uuid: "managed")
        let location = try XCTUnwrap(DataCoreManager.shared.reader().fetchPathLocationRows().first {
            ($0["Z_PK"] as? Int) == (row["ZIMAGELOCATION"] as? Int)
        })
        XCTAssertEqual(location["ZISRELATIVE"] as? Int, 1)
        XCTAssertEqual(location["ZRELATIVEPATH"] as? String, "Originals")
    }

    func testBrokenNativeLocationDoesNotLoadSettingsSidecarAsOriginal() throws {
        let raw = root.appendingPathComponent("frame.nef")
        try writeFile(raw)
        _ = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: "broken", path: raw.path, fileName: raw.lastPathComponent, copyIntoCatalog: false
        )
        try DataCoreManager.shared.execute(query: """
            UPDATE ZIMAGE SET ZIMAGELOCATION = 999, ZSIDECARPATH = 'Capture/Settings/frame.cos';
            """)
        XCTAssertEqual(try images().first?.path, raw.path)
    }

    func testNativePathTakesPrecedenceOverActualSidecarAndPreservesSidecarField() throws {
        let raw = root.appendingPathComponent("Capture/frame.nef")
        let moved = root.appendingPathComponent("Selects/frame.nef")
        try writeFile(raw)
        try writeFile(moved)
        let writer = DataCoreManager.shared.writer()
        _ = try writer.registerImportedImage(uuid: "sidecar", path: raw.path, fileName: raw.lastPathComponent, copyIntoCatalog: false)
        try DataCoreManager.shared.execute(query: "UPDATE ZIMAGE SET ZSIDECARPATH = 'Capture/Settings/frame.cos';")
        XCTAssertEqual(try images().first?.path, raw.path)

        try writer.updateImagePath(imageUUID: "sidecar", newPath: moved.path)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageSettings(uuid: "sidecar")["ZSIDECARPATH"] as? String, "Capture/Settings/frame.cos")
        try reopen()
        XCTAssertEqual(try images().first?.path, moved.path)
    }

    func testFailedPathWriteRollsBackNewLocationAndImageFields() throws {
        let raw = root.appendingPathComponent("Capture/frame.nef")
        let writer = DataCoreManager.shared.writer()
        _ = try writer.registerImportedImage(uuid: "failure", path: raw.path, fileName: raw.lastPathComponent, copyIntoCatalog: false)
        let reader = DataCoreManager.shared.reader()
        let original = try reader.fetchImageSettings(uuid: "failure")
        let locationCount = try reader.fetchPathLocationRows().count
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER fail_path BEFORE UPDATE ON ZIMAGE
            BEGIN SELECT RAISE(ABORT, 'injected path failure'); END;
            """)
        XCTAssertThrowsError(try writer.updateImageLocation(imageUUID: "failure", path: root.appendingPathComponent("Trash/frame 1.nef").path, isTrashed: true))
        let retained = try reader.fetchImageSettings(uuid: "failure")
        for key in ["ZIMAGELOCATION", "ZIMAGEFILENAME", "ZSIDECARPATH"] {
            XCTAssertEqual(String(describing: retained[key]), String(describing: original[key]), key)
        }
        XCTAssertEqual(try reader.fetchPathLocationRows().count, locationCount)
    }

    func testOriginalSessionMovePersistsNativePathWithoutOverwritingSharedLocation() throws {
        DataCoreManager.shared.closeDatabase()
        try FileManager.default.removeItem(at: database)
        let original = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        try FileManager.default.copyItem(at: original, to: database)
        try DataCoreManager.shared.openDatabase(at: database)
        let reader = DataCoreManager.shared.reader()
        let oldImage = try XCTUnwrap(reader.fetchImageRows().first)
        let uuid = try XCTUnwrap(oldImage["ZIMAGEUUID"] as? String)
        let locationID = try XCTUnwrap(oldImage["ZIMAGELOCATION"] as? Int)
        let oldLocation = try XCTUnwrap(reader.fetchPathLocationRows().first { ($0["Z_PK"] as? Int) == locationID })
        let moved = root.appendingPathComponent("Trash/original 1.CR3")
        try writeFile(moved)

        try DataCoreManager.shared.writer().updateImageLocation(imageUUID: uuid, path: moved.path, isTrashed: true)
        let row = try reader.fetchImageSettings(uuid: uuid)
        XCTAssertEqual(row["ZIMAGEFILENAME"] as? String, moved.lastPathComponent)
        XCTAssertNotEqual(row["ZIMAGELOCATION"] as? Int, locationID)
        XCTAssertNil(row["ZSIDECARPATH"])
        let preservedLocation = try XCTUnwrap(reader.fetchPathLocationRows().first { ($0["Z_PK"] as? Int) == locationID })
        XCTAssertEqual(preservedLocation["ZRELATIVEPATH"] as? String, oldLocation["ZRELATIVEPATH"] as? String)
        try reopen()
        let reloaded = try XCTUnwrap(images().first { $0.imageUUID == uuid })
        XCTAssertEqual(reloaded.path, moved.path)
        XCTAssertTrue(reloaded.isTrashed)
        XCTAssertFalse(reloaded.isMissing)
    }

    private func images() throws -> [ImageBase] {
        try DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(), databaseURL: database, context: nil)
    }

    private func reopen() throws {
        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: database)
    }

    private func writeFile(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("raw".utf8).write(to: url)
    }
}
