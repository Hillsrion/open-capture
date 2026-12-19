import AppCoreShared
import DataCore
import Foundation
import XCTest

final class SessionBuilderTests: XCTestCase {
    private let manager = DataCoreManager.shared
    private let builder = COSessionBuilderController()
    private let files = FileManager.default
    private let base = FileManager.default.temporaryDirectory.appendingPathComponent("SessionBuilder-\(UUID())")

    override func setUpWithError() throws {
        builder.location = base
        builder.sessionName = "Étude 1.2"
        try manager.createDatabase(at: base.appendingPathComponent("Previous.cosessiondb"), for: 0)
    }

    override func tearDownWithError() throws {
        manager.closeDatabase()
        try files.removeItem(at: base)
    }

    func testManualSessionOpensWithIdentityAndPortableRolesWithoutReplacingActiveHandle() throws {
        let generation = manager.databaseGeneration
        builder.captureFolder = "[Job Name]/Prises"
        builder.selectsFolder = "Choix"
        builder.outputFolder = "Sortie/TIFF"
        builder.trashFolder = "Corbeille"
        let wrapper = try builder.createSession()
        XCTAssertEqual(manager.databaseGeneration, generation)
        let database = wrapper.deletingPathExtension().appendingPathExtension("cosessiondb")
        let bytes = try Data(contentsOf: database)
        XCTAssertGreaterThan(bytes.count, 0)
        try manager.openDatabase(at: database)
        let info = try manager.reader().fetchSessionInfo()
        XCTAssertEqual(manager.documentType, 0)
        XCTAssertNotNil(UUID(uuidString: info["ZDOCUMENTUUID"] as? String ?? ""))
        for (role, path) in [("CAPTURE", "Étude 1.2/Prises"), ("SELECTS", "Choix"),
                             ("OUTPUT", "Sortie/TIFF"), ("TRASH", "Corbeille")] {
            XCTAssertEqual(info["Z\(role)FOLDER"] as? String, path)
            XCTAssertTrue(files.fileExists(atPath: wrapper.deletingLastPathComponent().appendingPathComponent(path).path))
        }
        XCTAssertEqual(try manager.importDestinationURL().lastPathComponent, "Prises")
    }

    func testCollisionDoesNotPopulateOrChangeExistingDirectory() throws {
        let root = base.appendingPathComponent(builder.sessionName)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        let database = root.appendingPathComponent(builder.sessionName + ".cosessiondb")
        let sentinel = Data("existing".utf8)
        try sentinel.write(to: database)
        XCTAssertThrowsError(try builder.createSession())
        XCTAssertEqual(try files.contentsOfDirectory(atPath: root.path), [database.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: database), sentinel)
    }
}

extension SessionBuilderTests {
    func testAutomatedToManualHierarchyAndFavoritesSurviveMove() throws {
        builder.captureFolder = "Studio/Prises"
        builder.autoFavorite = true
        builder.addCaptureFolders = true
        builder.mode = .automated
        builder.folders = .init(format: "Day_[2 Digit Counter]", count: 5, start: 3)
        builder.addSubfolders = true
        builder.subfolders = .init(format: "[Session Name]_[3 Digit Counter]", count: 7, start: 8)
        let paths = try builder.capturePaths()
        XCTAssertEqual(paths.count, 35)
        XCTAssertEqual(paths.first, "Day_03/Étude 1.2_008")
        XCTAssertEqual(paths[7], "Day_04/Étude 1.2_008")
        XCTAssertEqual(paths.last, "Day_07/Étude 1.2_014")
        XCTAssertEqual(builder.previewPaths.count, 40)
        try builder.selectMethod(.manual)
        XCTAssertEqual(try builder.capturePaths(), paths)
        builder.folderList += "\nLight, Tests"
        let wrapper = try builder.createSession()
        let newRoot = base.appendingPathComponent("Moved")
        try files.moveItem(at: wrapper.deletingLastPathComponent(), to: newRoot)
        for folder in builder.previewPaths {
            XCTAssertTrue(files.fileExists(atPath: newRoot.appendingPathComponent("Studio/Prises/" + folder).path))
            XCTAssertFalse(files.fileExists(atPath: newRoot.appendingPathComponent(folder).path))
        }
        let database = newRoot.appendingPathComponent(builder.sessionName + ".cosessiondb")
        try manager.openDatabase(at: database)
        XCTAssertEqual(try manager.importDestinationURL().path, newRoot.appendingPathComponent("Studio/Prises").path)
        let graph = try CollectionGraphLoader.load(reader: manager.reader(), databaseURL: database,
                                                   context: nil, images: [])
        XCTAssertEqual(graph.favorites.count, 4)
        XCTAssertTrue(graph.favorites.contains { $0.folderPath == newRoot.appendingPathComponent("Studio/Prises").path })
    }

    func testAutomatedPathsAreInsideCaptureWithoutFavorites() throws {
        builder.addCaptureFolders = true
        builder.mode = .automated
        builder.folders = .init(format: "Day_[2 Digit Counter]", count: 2, start: 9)
        let wrapper = try builder.createSession()
        let database = wrapper.deletingPathExtension().appendingPathExtension("cosessiondb")
        try manager.openDatabase(at: database)
        let capture = try manager.importDestinationURL()
        XCTAssertEqual(Set(try files.contentsOfDirectory(atPath: capture.path)), ["Day_09", "Day_10"])
        let graph = try CollectionGraphLoader.load(reader: manager.reader(), databaseURL: database,
                                                   context: nil, images: [])
        XCTAssertTrue(graph.favorites.isEmpty)
    }

    func testRejectsUnsafeComponentsConflictingFoldersAndFailedPublishWithoutResidue() throws {
        let generation = manager.databaseGeneration
        for bad in ["..", ".", "a/b", " ", "name\u{0}more"] {
            builder.sessionName = bad
            XCTAssertThrowsError(try builder.createSession())
        }
        builder.sessionName = "Safe"
        for bad in ["../escape", "/absolute", "a//b", "a/./b", "", "Selects", "Safe.cosessiondb"] {
            builder.captureFolder = bad
            XCTAssertThrowsError(try builder.createSession())
        }
        builder.captureFolder = "Capture"
        builder.addCaptureFolders = true
        builder.folderList = "First/Valid;../../escape"
        builder.delimiter = .semicolon
        XCTAssertThrowsError(try builder.createSession())
        builder.folderList = "First/Valid"
        try files.createSymbolicLink(at: base.appendingPathComponent("Safe"),
                                     withDestinationURL: base.appendingPathComponent("missing"))
        XCTAssertThrowsError(try builder.createSession())
        XCTAssertEqual(Set(try files.contentsOfDirectory(atPath: base.path)), ["Previous.cosessiondb", "Safe"])
        XCTAssertEqual(manager.databaseGeneration, generation)
    }

    func testInvalidCounterDoesNotChangeModeOrCreateFiles() throws {
        builder.addCaptureFolders = true
        builder.mode = .automated
        for value in [Int.max, 0, Int.min] {
            builder.folders.count = value
            XCTAssertThrowsError(try builder.createSession())
        }
        builder.folders = .init(format: "[1 Digit Counter]", count: 2, start: Int.max)
        XCTAssertThrowsError(try builder.selectMethod(.manual))
        XCTAssertEqual(builder.mode, .automated)
        builder.folders = .init(format: "Duplicate", count: 2)
        XCTAssertThrowsError(try builder.createSession())
        XCTAssertEqual(try files.contentsOfDirectory(atPath: base.path), ["Previous.cosessiondb"])
    }
}
