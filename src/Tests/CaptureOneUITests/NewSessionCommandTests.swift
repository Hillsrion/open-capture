import AppKit
import AppCoreShared
import DataCore
import XCTest
@testable import CaptureOneUI

final class NewSessionCommandTests: XCTestCase {
    @MainActor
    func testCancelCollisionAndUnreadableDocumentKeepPreviousSelectionAndRecents() throws {
        _ = NSApplication.shared
        let manager = DataCoreManager.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NewSessionCommand-\(UUID())")
        let database = root.appendingPathComponent("Existing/Existing.cosessiondb")
        let commands = AppCommandCenter.shared
        let previous = commands.session
        let notice = commands.notice
        let route = commands.presentedSheet
        defer {
            manager.closeDatabase()
            commands.session = previous
            commands.notice = notice
            commands.presentedSheet = route
            try? FileManager.default.removeItem(at: root)
        }
        try manager.createDatabase(at: database, for: 0)
        let session = SessionBase(dictionary: try manager.reader().fetchSessionInfo(), context: nil)
        commands.session = session
        let generation = manager.databaseGeneration
        let recent = CORecentDocumentManager.shared.recentDocuments
        let files = FileManager.default
        let existing = try Data(contentsOf: database)
        let wrapper = database.deletingPathExtension().appendingPathExtension("cosession")
        let marker = Data("Do not replace".utf8)
        try marker.write(to: wrapper)
        commands.newSession()
        XCTAssertTrue(commands.session === session)
        commands.presentedSheet = nil
        XCTAssertTrue(commands.session === session)
        commands.newSession()
        commands.createSession(name: "Existing", location: root, subfolders: [:])
        XCTAssertEqual(commands.notice?.title, "Creation Error")
        XCTAssertEqual(commands.presentedSheet, .newSession)
        XCTAssertEqual(try Data(contentsOf: wrapper), marker)
        XCTAssertEqual(try Data(contentsOf: database), existing)
        commands.presentedSheet = nil
        let missing = root.appendingPathComponent("Invalid.cosessiondb")
        commands.openDocument(at: missing)
        XCTAssertFalse(files.fileExists(atPath: missing.path))
        try Data().write(to: missing)
        commands.openDocument(at: missing)
        XCTAssertEqual(commands.notice?.title, "Open Error")
        XCTAssertEqual(try Data(contentsOf: missing).count, 0)
        XCTAssertTrue(commands.session === session)
        XCTAssertEqual(manager.databaseGeneration, generation)
        XCTAssertEqual(manager.documentURL, database)
        XCTAssertEqual(try manager.reader().fetchSessionInfo()["ZDOCUMENTUUID"] as? String, session.documentUUID)
        XCTAssertEqual(CORecentDocumentManager.shared.recentDocuments, recent)
    }
}

extension NewSessionCommandTests {
    @MainActor
    func testVariantRatingsAndTagsRemainIndependentOfFilterHistoryAndFailedWrites() throws {
        _ = NSApplication.shared
        let db = DataCoreManager.shared
        let controls = AdjustmentToolController.shared
        let commands = AppCommandCenter.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Metadata-\(UUID())")
        let database = folder.appendingPathComponent("Ratings.cosessiondb")
        let file = folder.appendingPathComponent("Capture/Photo.CR3")
        let history = COUndoRedoManager.shared
        let predicate = controls.activePredicate
        let originalNotice = commands.notice
        let originalVariant = controls.currentVariant
        defer {
            controls.currentVariant = nil
            controls.activePredicate = predicate
            commands.notice = originalNotice
            db.closeDatabase()
            controls.currentVariant = originalVariant
            try? FileManager.default.removeItem(at: folder)
        }
        try db.createDatabase(at: database, for: 0)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: false)
        try Data("fixture".utf8).write(to: file)
        let writer = db.writer()
        let imageID = try writer.registerImportedImage(uuid: UUID().uuidString, path: file.path,
                                                       fileName: file.lastPathComponent, copyIntoCatalog: false)
        for _ in 1...2 { try writer.createVariant(uuid: UUID().uuidString, imagePK: imageID) }
        let image = try XCTUnwrap(DatabaseImageLoader.loadImages(reader: db.reader(), databaseURL: database,
                                                                 context: nil).first)
        XCTAssertEqual(image.variants.count, 2)
        let first = try XCTUnwrap(image.variants.first)
        let second = try XCTUnwrap(image.variants.last)
        controls.currentVariant = first
        XCTAssertTrue(commands.editMetadata(.rating(4), on: first))
        XCTAssertTrue(commands.editMetadata(.colorTag(.orange), on: first))
        controls.currentVariant = second
        XCTAssertTrue(commands.editMetadata(.rating(2), on: second))
        let step = history.stack(for: second).currentItem?.id
        controls.activePredicate.minRating = 4
        controls.activePredicate.maxRating = 4
        controls.flushPendingAdjustments()
        XCTAssertEqual(history.stack(for: second).currentItem?.id, step)
        XCTAssertEqual(second.rating, 2)
        XCTAssertEqual(first.colorTag, .orange)
        XCTAssertEqual(first.rating, 4)
        XCTAssertEqual(second.colorTag, .none)
        try db.execute(query: """
            CREATE TRIGGER rejectRating BEFORE UPDATE ON ZVARIANTMETADATA
            BEGIN SELECT RAISE(ABORT, 'metadata blocked'); END;
            """)
        XCTAssertFalse(commands.editMetadata(.colorTag(.blue), on: second))
        XCTAssertEqual(second.colorTag, .none)
        XCTAssertEqual(history.stack(for: second).currentItem?.id, step)
        commands.undo()
        XCTAssertEqual(second.rating, 2)
        XCTAssertEqual(history.stack(for: second).currentItem?.id, step)
        try db.execute(query: "DROP TRIGGER rejectRating")
        XCTAssertTrue(controls.currentVariant === second)
        XCTAssertEqual(history.stack(for: second).currentItem?.name, "Rating")
        XCTAssertTrue(history.stack(for: second).canUndo)
        commands.notice = nil
        commands.undo()
        XCTAssertNil(commands.notice?.message)
        XCTAssertNotEqual(history.stack(for: second).currentItem?.id, step)
        XCTAssertEqual(second.rating, 0)
        XCTAssertEqual(try db.reader().fetchVariantMetadata(uuid: second.variantUUID)["ZBASIC_RATING"] as? Int, 0)
        commands.redo()
        XCTAssertEqual(second.rating, 2)
        XCTAssertTrue(commands.editMetadata(.colorTag(.blue), on: second))
        controls.exposure = 0.35
        controls.flushPendingAdjustments()
        XCTAssertEqual(second.colorTag, .blue)
        XCTAssertEqual(second.rating, 2)
        commands.undo()
        XCTAssertEqual(second.colorTag, .blue)
        XCTAssertEqual(second.rating, 2)
        controls.currentVariant = nil
        try db.openDatabase(at: database)
        let reloaded = try XCTUnwrap(DatabaseImageLoader.loadImages(reader: db.reader(), databaseURL: database,
                                                                    context: nil).first)
        let a = try XCTUnwrap(reloaded.variants.first { $0.variantUUID == first.variantUUID })
        let b = try XCTUnwrap(reloaded.variants.first { $0.variantUUID == second.variantUUID })
        XCTAssertEqual(a.rating, 4)
        XCTAssertEqual(a.colorTag, .orange)
        XCTAssertEqual(b.rating, 2)
        XCTAssertEqual(b.colorTag, .blue)
    }
}
