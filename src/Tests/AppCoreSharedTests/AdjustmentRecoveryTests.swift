import DataCore
import Foundation
import SQLite3
import XCTest
@testable import AppCoreShared

/// The process tests exercise the real SQLite commit hooks. Here we retain
/// the stages and deliberately stop between individual filesystem operations.
final class AdjustmentRecoveryTests: XCTestCase {
    private let manager = DataCoreManager.shared
    private let fm = FileManager.default
    private var folder: URL!
    private var document: URL!
    private var profile: URL { folder.appendingPathComponent("new.lcc") }
    private var settings: URL { folder.appendingPathComponent("old.cos") }
    private var stages: [NativeMaskFileUpdate] = []
    private var journal: AdjustmentRecovery?

    override func setUpWithError() throws {
        folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        document = folder.appendingPathComponent("fixture.cosessiondb")
        try manager.createDatabase(at: document, for: 0)
        let pk = try manager.writer().registerImportedImage(uuid: "img", path: folder.appendingPathComponent("raw.CR3").path,
                                                           fileName: "raw.CR3", copyIntoCatalog: false)
        try manager.writer().createVariant(uuid: "variant", imagePK: pk)
        try manager.execute(query: "UPDATE ZIMAGE SET ZSETTINGSMODIFICATIONDATE=1789939864.69;")
        try Data([1]).write(to: settings)
    }

    override func tearDownWithError() throws {
        manager.closeDatabase()
        journal?.finish()
        journal = nil
        stages = []
        if let folder { try fm.removeItem(at: folder) }
    }

    private func prepare(publishing count: Int) throws {
        try manager.execute(query: "BEGIN IMMEDIATE;")
        stages = try [profile, settings].map {
            try NativeMaskFileUpdate(location: .init(rootURL: folder, relativePath: $0.lastPathComponent))
        }
        try stages[0].stage(Data([2]))
        try stages[1].stage(Data([3]))
        journal = try AdjustmentRecovery(database: XCTUnwrap(manager.db), variant: "variant",
                                         files: stages.map { try $0.publication() })
        for stage in stages.prefix(count) { try stage.publish() }
    }

    private func interrupt(committed: Bool = false) throws {
        if committed { try manager.execute(query: "COMMIT;") }
        manager.closeDatabase()
        journal = nil
    }

    private func verifyReopen(committed: Bool = false) throws {
        for _ in 0..<2 {
            try manager.openDatabase(at: document)
            XCTAssertEqual(try Data(contentsOf: settings), Data([committed ? 3 : 1]))
            XCTAssertEqual(fm.fileExists(atPath: profile.path), committed)
            if committed { XCTAssertEqual(try Data(contentsOf: profile), Data([2])) }
            XCTAssertFalse(try fm.contentsOfDirectory(atPath: folder.path).contains { $0.hasSuffix(".stage") })
            manager.closeDatabase()
        }
    }

    func testStopBeforeFirstRename() throws {
        try prepare(publishing: 0)
        try interrupt()
        try verifyReopen()
    }

    func testStopBetweenCreatingProfileAndReplacingSettings() throws {
        try prepare(publishing: 1)
        try interrupt()
        try verifyReopen()
    }

    func testStopAfterSwappingBackBeforeDiscardingStage() throws {
        try prepare(publishing: 2)
        try interrupt()
        let stage = try XCTUnwrap(fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "stage" })
        XCTAssertEqual(renamex_np(settings.path, stage.path, UInt32(RENAME_SWAP)), 0)
        try verifyReopen()
    }

    func testStopAfterCommittedBackupDiscarded() throws {
        try prepare(publishing: 2)
        try interrupt(committed: true)
        stages.forEach { $0.finish() }
        try verifyReopen(committed: true)
    }

    func testConflictingFilePreventsPartialRollbackUntilOriginalIsRestored() throws {
        try prepare(publishing: 2)
        try interrupt()
        let saved = folder.appendingPathComponent("moved")
        try fm.moveItem(at: profile, to: saved)
        try Data([9]).write(to: profile)
        XCTAssertThrowsError(try manager.openDatabase(at: document))
        XCTAssertNil(manager.db)
        XCTAssertEqual(try Data(contentsOf: profile), Data([9]))
        XCTAssertEqual(try Data(contentsOf: settings), Data([3]))
        try fm.removeItem(at: profile)
        try fm.createSymbolicLink(at: profile, withDestinationURL: saved)
        XCTAssertThrowsError(try manager.openDatabase(at: document))
        XCTAssertEqual(try Data(contentsOf: saved), Data([2]))
        XCTAssertEqual(try Data(contentsOf: settings), Data([3]))
        try fm.removeItem(at: profile)
        try fm.moveItem(at: saved, to: profile)
        try verifyReopen()
    }

    func testReplacedDatabaseCannotReplayItsPredecessorsJournal() throws {
        try prepare(publishing: 2)
        try interrupt()
        let saved = folder.appendingPathComponent("saved.db")
        try fm.moveItem(at: document, to: saved)
        try fm.copyItem(at: saved, to: document)
        XCTAssertThrowsError(try manager.openDatabase(at: document))
        XCTAssertNil(manager.db)
        XCTAssertEqual(try Data(contentsOf: settings), Data([3]))
        try fm.removeItem(at: document)
        try fm.moveItem(at: saved, to: document)
        try verifyReopen()
    }

    func testExternalSettingsEditDoesNotDecideCommit() throws {
        try prepare(publishing: 2)
        try interrupt()
        func changeDate(_ value: String) throws {
            var handle: OpaquePointer?
            XCTAssertEqual(sqlite3_open_v2(document.path, &handle, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
            defer { sqlite3_close(handle) }
            XCTAssertEqual(sqlite3_exec(handle, "UPDATE ZIMAGE SET ZSETTINGSMODIFICATIONDATE=\(value);", nil, nil, nil), SQLITE_OK)
        }
        try changeDate("1800000000")
        XCTAssertThrowsError(try manager.openDatabase(at: document))
        XCTAssertEqual(try Data(contentsOf: settings), Data([3]))
        try changeDate("1789939864.69")
        try verifyReopen()
    }

    func testPublicationCannotResumeWhileSaverOwnsJournal() throws {
        try prepare(publishing: 2)
        try manager.execute(query: "COMMIT;")
        manager.closeDatabase()
        XCTAssertThrowsError(try manager.openDatabase(at: document))
        XCTAssertNil(manager.db)
        journal = nil
        try verifyReopen(committed: true)
    }
}
