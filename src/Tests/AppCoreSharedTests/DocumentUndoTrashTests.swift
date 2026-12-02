import DataCore
import Foundation
import XCTest
@testable import AppCoreShared

/// The document-level undo law measured on the deletion controllers:
/// POCatalogImageDeletionController 0x1d08c8 (action name "Move To Trash" gated on
/// isUndoRegistrationEnabled && canUndo) and POSessionImageDeletionController
/// 0x22fabc / 0x230c84 (the swap closure registered on the document's undo manager).
final class DocumentUndoTrashTests: XCTestCase {
    private var rootURL: URL!

    override func setUpWithError() throws {
        DataCoreManager.shared.closeDatabase()
        rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentUndoTrashTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: rootURL)
    }

    func testManagerPopsNewestGroupFirstAndRebuiltEntriesMakeRedo() throws {
        let manager = CODocumentUndoManager()
        var log: [String] = []
        manager.registerUndo(withTarget: self) { _ in log.append("first") }
        manager.registerUndo(withTarget: self) { _ in log.append("second") }

        XCTAssertTrue(manager.canUndo)
        XCTAssertFalse(manager.canRedo)

        // One registration outside playback is one group; undo pops the newest first.
        manager.undo()
        XCTAssertEqual(log, ["second"])
        XCTAssertTrue(manager.canUndo)
        // The closure registered no inverse, so there is nothing to redo yet.
        XCTAssertFalse(manager.canRedo)

        manager.undo()
        XCTAssertEqual(log, ["second", "first"])
        XCTAssertFalse(manager.canUndo)

        // A closure that re-registers builds the redo entry on the opposing stack.
        let relay = UndoRelay()
        relay.manager = manager
        manager.registerUndo(withTarget: relay) { target in
            log.append("undoable")
            target.manager?.registerUndo(withTarget: target) { target in
                log.append("redone")
                target.manager?.registerUndo(withTarget: target) { target in
                    log.append("undoable")
                }
            }
        }
        manager.undo()
        XCTAssertEqual(log, ["second", "first", "undoable"])
        XCTAssertTrue(manager.canRedo)

        manager.redo()
        XCTAssertEqual(log, ["second", "first", "undoable", "redone"])
        XCTAssertTrue(manager.canUndo)
    }

    private final class UndoRelay {
        var manager: CODocumentUndoManager?
    }

    func testManagerDropsRegistrationsWhileDisabledAndIgnoresNamesWithNoGroup() throws {
        let manager = CODocumentUndoManager()
        manager.disableUndoRegistration()
        manager.registerUndo(withTarget: self) { _ in
            XCTFail("A dropped registration must never run")
        }
        XCTAssertFalse(manager.isUndoRegistrationEnabled)
        XCTAssertFalse(manager.canUndo)

        manager.setActionName("Move To Trash")
        XCTAssertNil(manager.actionNameOfTopUndoGroup)

        manager.enableUndoRegistration()
        XCTAssertTrue(manager.isUndoRegistrationEnabled)
        XCTAssertFalse(manager.canUndo)
        manager.undo()
        manager.redo()
    }

    func testCatalogTrashUndoRestoresTheFlagAndNamesTheGroup() throws {
        let sourceURL = rootURL.appendingPathComponent("catalog.nef")
        try Data("fixture".utf8).write(to: sourceURL)
        let image = ImageBase(imageUUID: UUID().uuidString, path: sourceURL.path, context: nil)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        let session = SessionBase(documentUUID: UUID().uuidString, type: 1, context: nil)

        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)

        XCTAssertTrue(session.undoManager.canUndo)
        XCTAssertEqual(session.undoManager.actionNameOfTopUndoGroup, "Move To Trash")

        session.undoManager.undo()

        XCTAssertFalse(image.isTrashed)
        XCTAssertFalse(variant.isReadOnly)
        XCTAssertFalse(TrashManager.shared.isTrashed(variant: variant))
        XCTAssertTrue(session.undoManager.canRedo)

        session.undoManager.redo()

        XCTAssertTrue(image.isTrashed)
        XCTAssertTrue(variant.isReadOnly)
        XCTAssertEqual(session.undoManager.actionNameOfTopUndoGroup, "Move To Trash")
    }

    func testCatalogExplicitRestoreUndoTrashesAgain() throws {
        let sourceURL = rootURL.appendingPathComponent("restore-me.nef")
        try Data("fixture".utf8).write(to: sourceURL)
        let image = ImageBase(imageUUID: UUID().uuidString, path: sourceURL.path, context: nil)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        let session = SessionBase(documentUUID: UUID().uuidString, type: 1, context: nil)

        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)
        session.undoManager.clear()

        try TrashManager.shared.restoreThrowing(variant: variant, session: session)

        XCTAssertFalse(image.isTrashed)
        XCTAssertTrue(session.undoManager.canUndo)
        XCTAssertNil(session.undoManager.actionNameOfTopUndoGroup)

        session.undoManager.undo()

        XCTAssertTrue(image.isTrashed)
        XCTAssertTrue(variant.isReadOnly)
    }

    func testSessionTrashUndoMovesFilesBackAndRedoMovesThemAgain() throws {
        let captureURL = rootURL.appendingPathComponent("Capture", isDirectory: true)
        let trashURL = rootURL.appendingPathComponent("Trash", isDirectory: true)
        let session = makeSession(captureURL: captureURL, trashURL: trashURL)
        let sourceURL = captureURL.appendingPathComponent("session.nef")
        try FileManager.default.createDirectory(at: captureURL, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: sourceURL)
        let image = ImageBase(imageUUID: UUID().uuidString, path: sourceURL.path, context: nil)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)

        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)

        let trashedPath = image.path
        XCTAssertTrue(trashedPath != sourceURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashedPath))
        XCTAssertNil(session.undoManager.actionNameOfTopUndoGroup)
        XCTAssertTrue(session.undoManager.canUndo)

        session.undoManager.undo()

        XCTAssertFalse(image.isTrashed)
        XCTAssertEqual(image.path, sourceURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashedPath))
        XCTAssertTrue(session.undoManager.canRedo)

        session.undoManager.redo()

        XCTAssertTrue(image.isTrashed)
        XCTAssertEqual(image.path, trashedPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashedPath))
        XCTAssertTrue(session.undoManager.canUndo)

        session.undoManager.undo()

        XCTAssertEqual(image.path, sourceURL.path)
        XCTAssertFalse(image.isTrashed)
    }

    func testSessionExplicitRestoreUndoMovesFilesBackToTrash() throws {
        let captureURL = rootURL.appendingPathComponent("Capture", isDirectory: true)
        let trashURL = rootURL.appendingPathComponent("Trash", isDirectory: true)
        let session = makeSession(captureURL: captureURL, trashURL: trashURL)
        let sourceURL = captureURL.appendingPathComponent("restore.nef")
        try FileManager.default.createDirectory(at: captureURL, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: sourceURL)
        let image = ImageBase(imageUUID: UUID().uuidString, path: sourceURL.path, context: nil)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)

        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)
        session.undoManager.clear()
        try TrashManager.shared.restoreThrowing(variant: variant, session: session)

        XCTAssertEqual(image.path, sourceURL.path)
        XCTAssertTrue(session.undoManager.canUndo)

        session.undoManager.undo()

        XCTAssertTrue(image.isTrashed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
    }

    func testDisabledRegistrationWindowDropsTheTrashUndo() throws {
        let sourceURL = rootURL.appendingPathComponent("gated.nef")
        try Data("fixture".utf8).write(to: sourceURL)
        let image = ImageBase(imageUUID: UUID().uuidString, path: sourceURL.path, context: nil)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        let session = SessionBase(documentUUID: UUID().uuidString, type: 1, context: nil)

        session.undoManager.disableUndoRegistration()
        try TrashManager.shared.moveToTrashThrowing(variants: [variant], session: session)

        XCTAssertTrue(image.isTrashed)
        XCTAssertFalse(session.undoManager.canUndo)
        XCTAssertNil(session.undoManager.actionNameOfTopUndoGroup)

        session.undoManager.enableUndoRegistration()
        session.undoManager.undo()

        XCTAssertTrue(image.isTrashed)
    }

    private func makeSession(captureURL: URL, trashURL: URL) -> SessionBase {
        let session = SessionBase(documentUUID: UUID().uuidString, type: 0, context: nil)
        session.rootFolder = rootURL.path
        session.captureFolder = captureURL.path
        session.trashFolder = trashURL.path
        return session
    }
}
