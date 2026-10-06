import Foundation
import XCTest
@testable import AppCoreShared

final class NativeMaskFileUpdateTests: XCTestCase {
    private var root: URL!
    private var location: PersistedMaskLoader.Location { .init(rootURL: root, relativePath: "Settings/frame.nef.comask") }
    private var file: URL { location.fileURL }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("NativeMaskFileUpdate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Settings"), withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func testReversibleReplacementPreservesOldInodeBytesPermissionsAndDate() throws {
        try Data([1, 2, 3]).write(to: file)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.posixPermissions: 0o640, .modificationDate: date], ofItemAtPath: file.path)
        let before = try FileManager.default.attributesOfItem(atPath: file.path)
        let update = try NativeMaskFileUpdate(location: location)
        XCTAssertEqual(update.originalBytes, Data([1, 2, 3]))
        try update.stage(Data([9, 8, 7, 6]))
        try update.publish()
        XCTAssertEqual(try Data(contentsOf: file), Data([9, 8, 7, 6]))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o640)
        try update.rollback()
        XCTAssertEqual(try Data(contentsOf: file), Data([1, 2, 3]))
        let restored = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(restored[.systemFileNumber] as? NSNumber, before[.systemFileNumber] as? NSNumber)
        XCTAssertEqual(restored[.modificationDate] as? Date, date)
        XCTAssertEqual(restored[.posixPermissions] as? Int, 0o640)
        XCTAssertEqual(try files(), ["frame.nef.comask"])
    }

    func testNewPublicationIsExclusiveAndRollbackRemovesOnlyItsOwnFile() throws {
        let update = try NativeMaskFileUpdate(location: location)
        XCTAssertNil(update.originalBytes)
        try update.stage(Data([9]))
        try update.publish()
        XCTAssertEqual(try Data(contentsOf: file), Data([9]))
        try update.rollback()
        XCTAssertEqual(try files(), [])
    }

    func testCommitKeepsNewContentsAndCleansBackup() throws {
        try Data([1]).write(to: file)
        let update = try NativeMaskFileUpdate(location: location)
        try update.stage(Data([8, 9]))
        try update.publish()
        update.finish()
        try update.rollback() // Already committed: cannot undo committed SQL.
        XCTAssertEqual(try Data(contentsOf: file), Data([8, 9]))
        XCTAssertEqual(try files(), ["frame.nef.comask"])
    }

    func testConcurrentTargetCreationAndReplacementAreNeverOverwritten() throws {
        do {
            let update = try NativeMaskFileUpdate(location: location)
            try update.stage(Data([9]))
            try Data([3]).write(to: file)
            XCTAssertThrowsError(try update.publish())
            XCTAssertEqual(try Data(contentsOf: file), Data([3]))
        }
        XCTAssertEqual(try files(), ["frame.nef.comask"])
        do {
            let update = try NativeMaskFileUpdate(location: location)
            try update.stage(Data([9]))
            try FileManager.default.removeItem(at: file)
            try Data([4]).write(to: file)
            XCTAssertThrowsError(try update.publish())
            XCTAssertEqual(try Data(contentsOf: file), Data([4]))
        }
        XCTAssertEqual(try files(), ["frame.nef.comask"])
    }

    func testUnsafeLeafAndDirectorySymlinksAreRejectedWithoutChangingTheirTargets() throws {
        let outside = root.appendingPathComponent("outside")
        try Data([1, 2]).write(to: outside)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: outside)
        XCTAssertThrowsError(try NativeMaskFileUpdate(location: location))
        XCTAssertEqual(try Data(contentsOf: outside), Data([1, 2]))
        let unsafe = PersistedMaskLoader.Location(rootURL: root, relativePath: "Linked/frame.nef.comask")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Linked"), withDestinationURL: root.appendingPathComponent("Settings"))
        XCTAssertThrowsError(try NativeMaskFileUpdate(location: unsafe))
        for path in ["../other.comask", "/other.comask", "Settings//other.comask"] {
            XCTAssertThrowsError(try NativeMaskFileUpdate(location: .init(rootURL: root, relativePath: path)))
        }
    }

    func testExternallyChangedPublishedFileIsNotDeletedOrRolledBackOver() throws {
        try Data([1]).write(to: file)
        let update = try NativeMaskFileUpdate(location: location)
        try update.stage(Data([9]))
        try update.publish()
        try FileManager.default.removeItem(at: file)
        try Data([4, 5]).write(to: file)
        XCTAssertThrowsError(try update.rollback())
        XCTAssertEqual(try Data(contentsOf: file), Data([4, 5]))
        // The old mask backup intentionally remains available for recovery.
        let backup = try XCTUnwrap(try files().first { $0.hasSuffix(".stage") })
        XCTAssertEqual(try Data(contentsOf: file.deletingLastPathComponent().appendingPathComponent(backup)), Data([1]))
    }

    private func files() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).sorted()
    }
}
