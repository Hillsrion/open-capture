import DataCore
import XCTest
@testable import AppCoreShared

final class ImageRenameTests: XCTestCase {
    func testRenameMovesSidecarsAndUpdatesDatabaseAndModel() throws {
        let root = try makeRoot()
        defer { cleanup(root) }
        let databaseURL = root.appendingPathComponent("Session.cosessiondb")
        try DataCoreManager.shared.createDatabase(at: databaseURL, for: 0)
        let source = root.appendingPathComponent("original.nef")
        try "raw".write(to: source, atomically: true, encoding: .utf8)
        try "xmp".write(to: root.appendingPathComponent("original.xmp"),
                        atomically: true, encoding: .utf8)
        // Different-basename files are not sidecar-group members (measured
        // _auxilliariesForFileAtPath: law) and stay untouched by the rename.
        try "appended".write(to: root.appendingPathComponent("original.nef.xmp"),
                             atomically: true, encoding: .utf8)
        let image = ImageBase(imageUUID: "rename-image", path: source.path, context: nil)
        image.displayName = "original"
        image.imageFileName = source.lastPathComponent
        _ = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: image.imageUUID, path: source.path, fileName: source.lastPathComponent,
            copyIntoCatalog: false
        )

        try image.renameFile(to: "renamed.nef")
        XCTAssertEqual(image.path, root.appendingPathComponent("renamed.nef").path)
        XCTAssertEqual(image.displayName, "renamed")
        XCTAssertEqual(image.imageFileName, "renamed.nef")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("renamed.xmp").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("renamed.nef.xmp").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("original.nef.xmp").path))
        let row = try DataCoreManager.shared.reader().fetchImageSettings(uuid: image.imageUUID)
        XCTAssertEqual(row["ZSIDECARPATH"] as? String, image.path)
        XCTAssertEqual(row["ZIMAGEFILENAME"] as? String, "renamed.nef")
        XCTAssertEqual(row["ZDISPLAYNAME"] as? String, "renamed")
    }

    func testRenameCollisionAndMissingDatabaseRowLeaveFilesUntouched() throws {
        let root = try makeRoot()
        defer { cleanup(root) }
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("Session.cosessiondb"), for: 0)
        let source = root.appendingPathComponent("original.nef")
        let existing = root.appendingPathComponent("taken.nef")
        try "raw".write(to: source, atomically: true, encoding: .utf8)
        try "existing".write(to: existing, atomically: true, encoding: .utf8)
        let image = ImageBase(imageUUID: "unregistered", path: source.path, context: nil)

        XCTAssertThrowsError(try image.renameFile(to: "taken"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "existing")
        XCTAssertThrowsError(try image.renameFile(to: "new-name"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("new-name.nef").path))
        XCTAssertEqual(image.path, source.path)
    }

    func testOriginalSessionImageRowAcceptsAtomicRename() throws {
        let root = try makeRoot()
        defer { cleanup(root) }
        let sourceDB = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        let databaseURL = root.appendingPathComponent("Original.cosessiondb")
        try FileManager.default.copyItem(at: sourceDB, to: databaseURL)
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        let originalRow = try XCTUnwrap(DataCoreManager.shared.reader().fetchImageRows().first)
        let uuid = try XCTUnwrap(originalRow["ZIMAGEUUID"] as? String)
        let source = root.appendingPathComponent("original.IIQ")
        try "raw".write(to: source, atomically: true, encoding: .utf8)
        try DataCoreManager.shared.writer().updateImagePath(imageUUID: uuid, newPath: source.path)
        let image = ImageBase(imageUUID: uuid, path: source.path, context: nil)
        image.displayName = "original"
        image.imageFileName = source.lastPathComponent

        try image.renameFile(to: "original-renamed")
        let row = try DataCoreManager.shared.reader().fetchImageSettings(uuid: uuid)
        XCTAssertNil(row["ZSIDECARPATH"])
        XCTAssertNotNil(row["ZIMAGELOCATION"])
        XCTAssertEqual(row["ZIMAGEFILENAME"] as? String, "original-renamed.IIQ")
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("image-rename-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func cleanup(_ root: URL) {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
    }
}
