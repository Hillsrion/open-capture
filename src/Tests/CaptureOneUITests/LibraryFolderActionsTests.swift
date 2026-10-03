import AppKit
import DataCore
import XCTest
@testable import AppCoreShared
@testable import CaptureOneUI

final class LibraryFolderActionsTests: XCTestCase {
    @MainActor
    func testCreatingInsideSelectedFolderKeepsEditsAndRevealsDirectoryNode() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("library-create-command-\(UUID().uuidString)")
        let capture = root.appendingPathComponent("Capture")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        try Data("raw".utf8).write(to: capture.appendingPathComponent("original.nef"))
        let commands = AppCommandCenter.shared
        let adjustments = AdjustmentToolController.shared
        let node = FileSystemNode(path: capture.path)
        defer {
            node.isExpanded = false
            commands.session = nil
            commands.browser.dataSource = []
            adjustments.currentVariant = nil
            commands.notice = nil
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("Session.cosessiondb"), for: 0)
        let session = SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(), context: nil)
        session.rootFolder = root.path
        commands.configure(session: session, recipeManager: OutputRecipeManager.shared, batchQueue: BatchQueue())
        commands.selectSessionFolder(type: .capture)
        let image = try XCTUnwrap(commands.browser.dataSource.first)
        let variant = try XCTUnwrap(image.primaryVariant)
        let layer = try XCTUnwrap(variant.layers.first)
        adjustments.currentVariant = variant
        adjustments.exposure = 1.75
        variant.mcVariant?.setObject(1.75, forKey: "ZEXPOSURE")
        let refreshed = expectation(forNotification: .COFolderCollectionDidSync, object: nil)
        let newFolder = try commands.createLibraryFolder(inside: capture, named: "Day 2/Scene 1")
        node.revealCreatedFolder(newFolder)
        XCTAssertTrue(node.isExpanded)
        let child = try XCTUnwrap(node.children?.first)
        XCTAssertEqual(child.name, "Day 2")
        XCTAssertTrue(child.isExpanded)
        XCTAssertEqual(child.children?.first?.path, newFolder.path)
        wait(for: [refreshed], timeout: 5)
        XCTAssertTrue(commands.browser.dataSource.first === image)
        XCTAssertTrue(adjustments.currentVariant === variant)
        XCTAssertTrue(variant.layers.first === layer)
        XCTAssertEqual((variant.mcVariant?.objectForKey("ZEXPOSURE") as? NSNumber)?.doubleValue, 1.75)
        XCTAssertTrue(session.arrangedUserFavouriteCollections.isEmpty)
        XCTAssertEqual(try DataCoreManager.shared.reader().fetchImageRows().count, 1)
        XCTAssertNil(commands.notice)
    }

    @MainActor
    func testNewCaptureCommandSelectsTheNewFavoriteAndItsRenameFollowsSystemRole() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("library-new-capture-\(UUID().uuidString)")
        let capture = root.appendingPathComponent("Capture")
        try FileManager.default.createDirectory(at: capture, withIntermediateDirectories: true)
        let raw = capture.appendingPathComponent("original.nef")
        try Data("raw".utf8).write(to: raw)
        let commands = AppCommandCenter.shared
        let adjustments = AdjustmentToolController.shared
        defer {
            commands.session = nil
            commands.browser.dataSource = []
            adjustments.currentVariant = nil
            commands.notice = nil
            DataCoreManager.shared.closeDatabase()
            try? FileManager.default.removeItem(at: root)
        }
        try DataCoreManager.shared.createDatabase(at: root.appendingPathComponent("Session.cosessiondb"), for: 0)
        let session = SessionBase(dictionary: try DataCoreManager.shared.reader().fetchSessionInfo(), context: nil)
        session.rootFolder = root.path
        commands.configure(session: session, recipeManager: OutputRecipeManager.shared, batchQueue: BatchQueue())
        commands.selectSessionFolder(type: .capture)
        XCTAssertEqual(commands.browser.dataSource.count, 1)
        let favorite = try commands.createNewSessionFolder(type: .capture)
        XCTAssertEqual(favorite.folderPath, root.appendingPathComponent("Capture 1").path)
        XCTAssertTrue(commands.browser.dataSource.isEmpty)
        XCTAssertNil(adjustments.currentVariant)
        XCTAssertTrue(FileManager.default.fileExists(atPath: raw.path))
        let renamed = try commands.renameFolder(at: URL(fileURLWithPath: favorite.folderPath!), to: "Next Shoot")
        XCTAssertEqual(session.captureFolder, renamed.path)
        XCTAssertTrue(session.arrangedUserFavouriteCollections.first === favorite)
        commands.selectSessionFolder(type: .capture)
        XCTAssertTrue(commands.browser.dataSource.isEmpty)
        XCTAssertEqual(commands.documentImageCount, 1)
    }

    @MainActor
    func testContextualImportUsesExistingWindowModelAndIdleCancelClosesStandaloneWindow() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("library-import-window-\(UUID().uuidString)")
        let source = root.appendingPathComponent("Source")
        let destination = root.appendingPathComponent("Destination")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let windows = COWindowManager.shared
        let commands = AppCommandCenter.shared
        let oldSettings = commands.importer.settings
        let original = POImporter()
        original.settings.includeSubfolders = true
        original.settings.namingFormat = "Retained Name"
        defer {
            windows.closeImporterWindow(for: original)
            commands.importer.settings = oldSettings
            _ = try? commands.configureImportLaunch()
            commands.notice = nil
            try? FileManager.default.removeItem(at: root)
        }
        XCTAssertTrue(windows.openImporterWindow(importer: original) === original)
        XCTAssertTrue(windows.openImporterWindow(importer: POImporter()) === original)
        XCTAssertTrue(windows.activeImporter === original)
        let scanned = expectation(description: "Contextual scan completed")
        let subscription = original.$status.dropFirst().sink { status in
            if case .idle = status { scanned.fulfill() }
        }
        defer { subscription.cancel() }
        let launched = try commands.configureImportLaunch(sourceURL: source, destinationURL: destination)
        wait(for: [scanned], timeout: 5)
        XCTAssertTrue(launched === original)
        XCTAssertTrue(commands.importer === original)
        XCTAssertEqual(original.sourceURL?.path, source.path)
        XCTAssertEqual(original.settings.destinationFolderType, .customFolder)
        XCTAssertEqual(original.settings.destinationCustomPath, destination.path)
        XCTAssertTrue(original.settings.includeSubfolders)
        XCTAssertEqual(original.settings.namingFormat, "Retained Name")
        XCTAssertThrowsError(try commands.configureImportLaunch(destinationURL: root.appendingPathComponent("Absent")))
        XCTAssertTrue(commands.importer === original)
        XCTAssertEqual(original.settings.destinationCustomPath, destination.path)
        XCTAssertFalse(windows.closeImporterWindow(for: POImporter()))
        XCTAssertTrue(windows.closeImporterWindow(for: original))
        XCTAssertNil(windows.activeImporter)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
    }
}
