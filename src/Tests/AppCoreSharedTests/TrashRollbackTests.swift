import DataCore
import Foundation
import XCTest
@testable import AppCoreShared

final class TrashRollbackTests: XCTestCase {
    private var root: URL!
    private var files: FailingMoveFileManager!
    private var manager: TrashManager!
    private var image: ImageBase!
    private var variant: VariantBase!

    override func setUpWithError() throws {
        DataCoreManager.shared.closeDatabase()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TrashRollbackTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        files = FailingMoveFileManager()
        manager = TrashManager(fileManager: files)
        let source = root.appendingPathComponent("original.nef")
        try Data("raw".utf8).write(to: source)
        image = ImageBase(imageUUID: UUID().uuidString, path: source.path, context: nil)
        variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        image.variants = [variant]
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("Session.cosessiondb"), for: 0)
        _ = try DataCoreManager.shared.writer().registerImportedImage(
            uuid: image.imageUUID, path: image.path, fileName: source.lastPathComponent, copyIntoCatalog: false
        )
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
    }

    func testFolderMovePersistenceFailureRestoresOriginalReadOnlyState() throws {
        variant.isReadOnly = true
        let source = image.path
        try failDatabaseUpdates()

        XCTAssertThrowsError(try manager.moveToFolderThrowing(variant: variant, folder: root.appendingPathComponent("Selects")))
        XCTAssertEqual(image.path, source)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source))
        XCTAssertTrue(variant.isReadOnly)
        XCTAssertFalse(image.isTrashed)
    }

    func testFolderMoveFailedRollbackReportsBothFailuresAndKeepsSurvivingPath() throws {
        let source = image.path
        let destination = root.appendingPathComponent("Selects/original.nef").path
        files.failingSource = destination
        try failDatabaseUpdates()

        XCTAssertThrowsError(try manager.moveToFolderThrowing(variant: variant, folder: root.appendingPathComponent("Selects"))) {
            self.assertCombinedFailure($0)
        }
        XCTAssertEqual(image.path, destination)
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: source))
    }

    func testRestorePersistenceFailureRestoresExactModelFlagsAndRetainsRecordForRetry() throws {
        let source = image.path
        let session = makeSession()
        try manager.moveToTrashThrowing(variants: [variant], session: session)
        let trashedPath = image.path
        // A failed operation must preserve existing flags, not infer them from folder names.
        variant.isReadOnly = false
        try failDatabaseUpdates()

        XCTAssertThrowsError(try manager.restoreThrowing(variant: variant, session: session))
        XCTAssertEqual(image.path, trashedPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashedPath))
        XCTAssertTrue(image.isTrashed)
        XCTAssertFalse(variant.isReadOnly)
        try DataCoreManager.shared.execute(query: "DROP TRIGGER fail_image_update;")

        try manager.restoreThrowing(variant: variant, session: session)
        XCTAssertEqual(image.path, source)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source))
        XCTAssertFalse(image.isTrashed)
    }

    func testRestoreFailedRollbackReportsBothFailuresAndKeepsSurvivingPath() throws {
        let source = image.path
        let session = makeSession()
        try manager.moveToTrashThrowing(variants: [variant], session: session)
        let trashedPath = image.path
        files.failingSource = source
        try failDatabaseUpdates()

        XCTAssertThrowsError(try manager.restoreThrowing(variant: variant, session: session)) {
            self.assertCombinedFailure($0)
        }
        XCTAssertEqual(image.path, source)
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashedPath))
        XCTAssertFalse(image.isTrashed)
        XCTAssertFalse(variant.isReadOnly)
    }

    func testFolderMoveRejectsOuterTransactionBeforeMovingOriginal() throws {
        let source = image.path
        try DataCoreManager.shared.writer().performTransaction {
            XCTAssertThrowsError(try manager.moveToFolderThrowing(variant: variant, folder: root.appendingPathComponent("Selects")))
        }
        XCTAssertEqual(image.path, source)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Selects/original.nef").path))
    }

    private func makeSession() -> SessionBase {
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        session.rootFolder = root.path
        session.trashFolder = root.appendingPathComponent("Trash").path
        return session
    }

    private func failDatabaseUpdates() throws {
        try DataCoreManager.shared.execute(query: """
            CREATE TRIGGER fail_image_update BEFORE UPDATE ON ZIMAGE
            BEGIN SELECT RAISE(ABORT, 'injected database failure'); END;
            """)
    }

    private func assertCombinedFailure(_ error: Error, file: StaticString = #filePath, line: UInt = #line) {
        guard case .fileOperationFailed = error as? TrashManager.TrashError else {
            return XCTFail("Unexpected error: \(error)", file: file, line: line)
        }
        XCTAssertTrue(error.localizedDescription.contains("injected database failure"), file: file, line: line)
        XCTAssertTrue(error.localizedDescription.contains("rollback failed"), file: file, line: line)
        XCTAssertTrue(error.localizedDescription.contains("injected filesystem failure"), file: file, line: line)
    }
}

private final class FailingMoveFileManager: FileManager, @unchecked Sendable {
    var failingSource: String?

    override func moveItem(at srcURL: URL, to dstURL: URL) throws {
        if srcURL.path == failingSource {
            throw NSError(domain: "TrashRollbackTests", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "injected filesystem failure"])
        }
        try super.moveItem(at: srcURL, to: dstURL)
    }
}
