import DataCore
import XCTest
@testable import AppCoreShared

final class BatchRenameTests: XCTestCase {
    func testTokenBatchRenamesOriginalsAndDatabaseRows() throws {
        let root = try makeRoot()
        defer { cleanup(root) }
        try openDatabase(in: root)
        let first = try makeVariant("first", in: root, register: true)
        let second = try makeVariant("second", in: root, register: true)
        let controller = COBatchRenameController()
        controller.tokens = CaptureNamingFormatter.parse(formatString: "[Image Name]_[Sequence ID]")
        controller.startCounter = 5
        controller.counterStep = 2

        XCTAssertEqual(controller.names(for: [first, second]), ["first_0005", "second_0007"])
        try controller.execute(on: [first, second])
        XCTAssertEqual(first.image?.imageFileName, "first_0005.nef")
        XCTAssertEqual(second.image?.imageFileName, "second_0007.nef")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("first_0005.nef").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("second_0007.nef").path))
        let row = try DataCoreManager.shared.reader().fetchImageSettings(uuid: "first")
        XCTAssertEqual(row["ZDISPLAYNAME"] as? String, "first_0005")
    }

    func testDuplicateDestinationPreflightDoesNotChangeFiles() throws {
        let root = try makeRoot()
        defer { cleanup(root) }
        try openDatabase(in: root)
        let first = try makeVariant("first", in: root, register: true)
        let second = try makeVariant("second", in: root, register: true)
        let controller = COBatchRenameController()

        XCTAssertThrowsError(try controller.execute(on: [first, second], names: ["same", "same"]))
        XCTAssertThrowsError(try controller.execute(on: [first, second], names: ["same.nef", "same"]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("first.nef").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("second.nef").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("same.nef").path))
        XCTAssertEqual(first.image?.displayName, "first")
    }

    func testDatabaseFailureRollsBackEarlierBatchItems() throws {
        let root = try makeRoot()
        defer { cleanup(root) }
        try openDatabase(in: root)
        let first = try makeVariant("first", in: root, register: true)
        let second = try makeVariant("second", in: root, register: false)
        let controller = COBatchRenameController()

        XCTAssertThrowsError(try controller.execute(on: [first, second], names: ["renamed-first", "renamed-second"]))
        XCTAssertEqual(first.image?.path, root.appendingPathComponent("first.nef").path)
        XCTAssertEqual(first.image?.displayName, "first")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("first.nef").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("second.nef").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("renamed-first.nef").path))
        let row = try DataCoreManager.shared.reader().fetchImageSettings(uuid: "first")
        XCTAssertEqual(row["ZIMAGEFILENAME"] as? String, "first.nef")
    }

    func testFindReplaceRenamesUsingCurrentImageName() throws {
        let root = try makeRoot()
        defer { cleanup(root) }
        try openDatabase(in: root)
        let variant = try makeVariant("summer-shot", in: root, register: true)

        try COBatchRenameController().executeFindReplace(
            on: [variant], find: "summer", replace: "winter"
        )
        XCTAssertEqual(variant.image?.imageFileName, "winter-shot.nef")
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("batch-rename-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func openDatabase(in root: URL) throws {
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("Session.cosessiondb"), for: 0)
    }

    private func makeVariant(_ name: String, in root: URL, register: Bool) throws -> VariantBase {
        let source = root.appendingPathComponent("\(name).nef")
        try "raw".write(to: source, atomically: true, encoding: .utf8)
        let image = ImageBase(imageUUID: name, path: source.path, context: nil)
        image.displayName = name
        image.imageFileName = source.lastPathComponent
        if register {
            _ = try DataCoreManager.shared.writer().registerImportedImage(
                uuid: name, path: source.path, fileName: source.lastPathComponent,
                copyIntoCatalog: false
            )
        }
        let variant = VariantBase(variantUUID: "variant-\(name)", image: image, context: nil)
        image.variants = [variant]
        return variant
    }

    private func cleanup(_ root: URL) {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: root)
    }
}
