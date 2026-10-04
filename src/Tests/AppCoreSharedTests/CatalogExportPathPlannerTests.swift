import DataCore
import Foundation
import SQLite3
import XCTest
@testable import AppCoreShared

final class CatalogExportPathPlannerTests: XCTestCase {
    private typealias Planner = CatalogExportPathPlanner
    private let fm = FileManager.default
    private var root: URL!
    private var package: URL { root.appendingPathComponent("Final.cocatalog") }
    private var date: Date { ISO8601DateFormatter().date(from: "2024-06-15T12:00:00Z")! }
    private let day = "2024/06/15"

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("catalog-path-planner-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try fm.removeItem(at: root) }

    private func input(_ name: String, copy: Bool = true) -> Planner.Original {
        .init(sourceURL: root.appendingPathComponent("Source/\(name)"), shouldCopy: copy)
    }

    @discardableResult
    private func write(_ relative: String) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(relative.utf8).write(to: url)
        return url
    }

    private func assertError(_ expected: Planner.PlanningError, _ work: () throws -> Void,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try work(), file: file, line: line) {
            XCTAssertEqual($0 as? Planner.PlanningError, expected, file: file, line: line)
        }
    }

    func testManagedLocationIsFinalAndOriginalsRelativeWithoutCreatingAnything() throws {
        let result = try Planner.plan(originals: [11: input("frame.CR3")], finalPackageURL: package, date: date)
        let location = try XCTUnwrap(result[11])
        XCTAssertTrue(location.isManaged)
        XCTAssertEqual(location.sidecarPath, "\(day)/0/frame.CR3")
        XCTAssertEqual(location.url, package.appendingPathComponent("Originals/\(day)/0/frame.CR3"))
        XCTAssertEqual(location.sidecarPath,
                       FolderPathRelocation.relativePath(from: package.appendingPathComponent("Originals"), to: location.url))
        XCTAssertFalse(fm.fileExists(atPath: package.path))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path), [])
    }

    func testNativeUTCDateIgnoresSourceOffsetAndProcessTimezone() throws {
        let instant = ISO8601DateFormatter().date(from: "2024-06-15T23:30:00-02:00")!
        let old = NSTimeZone.default
        NSTimeZone.default = TimeZone(secondsFromGMT: -12 * 3600)!
        defer { NSTimeZone.default = old }
        let result = try Planner.plan(originals: [1: input("frame.CR3")], finalPackageURL: package, date: instant)
        XCTAssertEqual(result[1]?.sidecarPath, "2024/06/16/0/frame.CR3")
    }

    func testUppercaseYYYYRetainsNativeDefaultWeekRulesAtYearBoundary() throws {
        // Native does not set locale/calendar. Match those defaults, not an invented ISO calendar.
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "YYYY/MM/dd/"
        let calendarYear = DateFormatter()
        calendarYear.timeZone = formatter.timeZone
        calendarYear.dateFormat = "yyyy/MM/dd/"
        var foundRollover = false
        for year in 2016...2026 {
            for monthDay in ["01-01", "12-31"] {
                let instant = ISO8601DateFormatter().date(from: "\(year)-\(monthDay)T12:00:00Z")!
                let prefix = formatter.string(from: instant)
                let result = try Planner.plan(originals: [1: input("frame.CR3")], finalPackageURL: package, date: instant)
                XCTAssertEqual(result[1]?.sidecarPath, prefix + "0/frame.CR3")
                foundRollover = foundRollover || prefix != calendarYear.string(from: instant)
            }
        }
        XCTAssertTrue(foundRollover, "Exercise a real week-year/calendar-year difference with the native defaults")
    }

    func testCounterIsUnpaddedAndCopiedImagesShareBatchFolder() throws {
        let result = try Planner.plan(originals: [2: input("b.nef"), 1: input("a.nef")],
                                      finalPackageURL: package, date: date, counter: 42)
        XCTAssertEqual(result[1]?.sidecarPath, "\(day)/42/a.nef")
        XCTAssertEqual(result[2]?.sidecarPath, "\(day)/42/b.nef")
    }

    func testRAWFileCollisionsStartAtOneAndAlwaysUseUnchangedStem() throws {
        for name in ["frame.CR3", "frame 1.CR3", "frame 2.CR3"] {
            try write("Final.cocatalog/Originals/\(day)/0/\(name)")
        }
        let result = try Planner.plan(originals: [22: input("B/frame.CR3"), 11: input("A/frame.CR3")],
                                      finalPackageURL: package, date: date)
        XCTAssertEqual(result[11]?.url.lastPathComponent, "frame 3.CR3")
        XCTAssertEqual(result[22]?.url.lastPathComponent, "frame 4.CR3")
        XCTAssertEqual(result[22]?.sidecarPath, "\(day)/0/frame 4.CR3")
        XCTAssertFalse(fm.fileExists(atPath: result[11]!.url.path))
    }

    func testPreexistingSuffixIsNotParsedAndCompoundExtensionIsPreserved() throws {
        try write("Final.cocatalog/Originals/\(day)/0/frame 9.CR3")
        try write("Final.cocatalog/Originals/\(day)/0/frame.capture.raw")
        let result = try Planner.plan(originals: [1: input("frame 9.CR3"), 2: input("frame.capture.raw")],
                                      finalPackageURL: package, date: date)
        XCTAssertEqual(result[1]?.url.lastPathComponent, "frame 9 1.CR3")
        XCTAssertEqual(result[2]?.url.lastPathComponent, "frame.capture 1.raw")
    }

    func testDifferentExtensionsDoNotCollide() throws {
        let result = try Planner.plan(originals: [1: input("frame.CR3"), 2: input("frame.NEF")],
                                      finalPackageURL: package, date: date)
        XCTAssertEqual(result[1]?.url.lastPathComponent, "frame.CR3")
        XCTAssertEqual(result[2]?.url.lastPathComponent, "frame.NEF")
    }

    func testNSStringAndRAWExtensionlessAlgorithmsAreDeliberatelyDifferent() throws {
        // 0x1a7f2c is "%@ %lu.%@"; RAW's 0x1d7354 omits empty extensions.
        XCTAssertEqual(Planner.collisionFilename("frame", suffix: 0, style: .file), "frame")
        XCTAssertEqual(Planner.collisionFilename("frame", suffix: 1, style: .file), "frame 1.")
        XCTAssertEqual(Planner.collisionFilename("frame", suffix: 2, style: .raw), "frame 2")
        XCTAssertEqual(Planner.collisionFilename(".hidden", suffix: 1, style: .raw), ".hidden 1")
        XCTAssertEqual(Planner.collisionFilename("frame.CR3", suffix: 12, style: .file), "frame 12.CR3")
        try write("Final.cocatalog/Originals/\(day)/0/frame")
        let result = try Planner.plan(originals: [1: input("frame")], finalPackageURL: package, date: date)
        XCTAssertEqual(result[1]?.url.lastPathComponent, "frame 1")
    }

    func testBatchReservationsAreDeterministicAndPortableAcrossCaseAliases() throws {
        let first: [Int: Planner.Original] = [20: input("frame.cr3"), 10: input("Frame.CR3")]
        let second: [Int: Planner.Original] = [10: first[10]!, 20: first[20]!]
        let a = try Planner.plan(originals: first, finalPackageURL: package, date: date)
        let b = try Planner.plan(originals: second, finalPackageURL: package, date: date)
        XCTAssertEqual(a[10]?.url.lastPathComponent, "Frame.CR3")
        XCTAssertEqual(a[20]?.url.lastPathComponent, "frame 1.cr3")
        XCTAssertEqual(a.mapValues(\.sidecarPath), b.mapValues(\.sidecarPath))
    }

    func testReferencedURLsStayExactAndCountersIncrementPerReferenceNotPerCopy() throws {
        let exact = URL(string: root.absoluteString + "/Source/../Referenced/frame%20one.CR3")!
        let result = try Planner.plan(originals: [30: input("Other/frame one.CR3", copy: false),
                                                  20: input("copied.CR3"),
                                                  10: .init(sourceURL: exact, shouldCopy: false)],
                                      finalPackageURL: package, date: date, counter: 8)
        XCTAssertEqual(result[10]?.url.absoluteString, exact.absoluteString)
        XCTAssertFalse(result[10]!.isManaged)
        XCTAssertEqual(result[10]?.sidecarPath, "\(day)/9/frame one.CR3")
        XCTAssertEqual(result[20]?.sidecarPath, "\(day)/8/copied.CR3")
        XCTAssertEqual(result[30]?.sidecarPath, "\(day)/10/frame one.CR3")
        XCTAssertFalse(fm.fileExists(atPath: package.path))
    }

    func testReferencedSameNameInDifferentFoldersGetsIndependentNativeCounters() throws {
        let result = try Planner.plan(originals: [1: input("A/frame.CR3", copy: false),
                                                  2: input("B/frame.CR3", copy: false)],
                                      finalPackageURL: package, date: date)
        XCTAssertEqual(result[1]?.sidecarPath, "\(day)/1/frame.CR3")
        XCTAssertEqual(result[2]?.sidecarPath, "\(day)/2/frame.CR3")
        XCTAssertEqual(result[1]?.url.lastPathComponent, "frame.CR3")
        XCTAssertEqual(result[2]?.url.lastPathComponent, "frame.CR3")
    }

    func testReservedManagedPathUsesSuffixButReferencedCollisionFailsWithoutRetry() throws {
        let managed = try Planner.plan(originals: [1: input("frame.CR3")], finalPackageURL: package,
                                        date: date, occupiedSidecarPaths: ["\(day)/0/frame.CR3"])
        XCTAssertEqual(managed[1]?.sidecarPath, "\(day)/0/frame 1.CR3")
        assertError(.unsupportedReferencedCollision("\(day)/1/frame.CR3")) {
            _ = try Planner.plan(originals: [1: input("frame.CR3", copy: false)], finalPackageURL: package,
                                 date: date, occupiedSidecarPaths: ["\(day)/1/frame.CR3"])
        }
    }

    func testNativeReferencedAuxiliaryCollisionsFailAndLeaveFilesUntouched() throws {
        let relative = "\(day)/1/frame.CR3"
        for path in ["Cache/Previews/\(relative).cop", "Cache/Previews/\(relative)/frame.CR3.cof",
                     "Adjustments/LAM/\(relative).comask", "Originals/\(relative)"] {
            let url = try write("Final.cocatalog/\(path)")
            let before = try Data(contentsOf: url)
            assertError(.unsupportedReferencedCollision(relative)) {
                _ = try Planner.plan(originals: [1: input("frame.CR3", copy: false)],
                                     finalPackageURL: package, date: date)
            }
            XCTAssertEqual(try Data(contentsOf: url), before)
            try fm.removeItem(at: package)
        }
    }

    func testManagedOrphanAuxiliaryDoesNotInvokeDestructiveRAWCleanup() throws {
        let relative = "\(day)/0/frame.CR3"
        let url = try write("Final.cocatalog/Cache/Previews/\(relative).cop")
        let before = try Data(contentsOf: url)
        assertError(.unsupportedAuxiliaryCollision(relative)) {
            _ = try Planner.plan(originals: [1: input("frame.CR3")], finalPackageURL: package, date: date)
        }
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    func testDuplicateReferencedSourceAliasesAndReferenceInsidePackageFail() throws {
        let original = input("frame.CR3", copy: false)
        assertError(.duplicateReferencedOriginal(original.sourceURL)) {
            _ = try Planner.plan(originals: [1: original, 2: original], finalPackageURL: package, date: date)
        }
        let inside = package.appendingPathComponent("Originals/frame.CR3")
        assertError(.referencedOriginalInsidePackage(inside)) {
            _ = try Planner.plan(originals: [1: .init(sourceURL: inside, shouldCopy: false)],
                                 finalPackageURL: package, date: date)
        }
    }

    func testFilenameSymlinkAndDirectoryAreOccupiedButAncestorSymlinkFails() throws {
        let directory = package.appendingPathComponent("Originals/\(day)/0")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: directory.appendingPathComponent("frame.CR3"),
                                  withDestinationURL: root.appendingPathComponent("missing"))
        try fm.createDirectory(at: directory.appendingPathComponent("frame 1.CR3"), withIntermediateDirectories: false)
        let result = try Planner.plan(originals: [1: input("frame.CR3")], finalPackageURL: package, date: date)
        XCTAssertEqual(result[1]?.url.lastPathComponent, "frame 2.CR3")
        try fm.removeItem(at: package)
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        let originals = package.appendingPathComponent("Originals", isDirectory: true)
        try fm.createSymbolicLink(at: originals, withDestinationURL: root)
        assertError(.unsafeDestination(originals)) {
            _ = try Planner.plan(originals: [1: input("frame.CR3")], finalPackageURL: package, date: date)
        }
    }

    func testInvalidInputsAndCounterOverflowFailExplicitly() throws {
        assertError(.invalidImageRowID(0)) {
            _ = try Planner.plan(originals: [0: input("frame.CR3")], finalPackageURL: package, date: date)
        }
        for counter in [-1, Int(Int32.max) + 1] {
            assertError(.invalidCounter(counter)) {
                _ = try Planner.plan(originals: [:], finalPackageURL: package, date: date, counter: counter)
            }
        }
        assertError(.invalidDate) {
            _ = try Planner.plan(originals: [:], finalPackageURL: package,
                                 date: Date(timeIntervalSince1970: .infinity))
        }
        assertError(.counterExhausted) {
            _ = try Planner.plan(originals: [1: input("frame.CR3", copy: false)], finalPackageURL: package,
                                 date: date, counter: Int(Int32.max))
        }
        let maximum = try Planner.plan(originals: [1: input("frame.CR3")], finalPackageURL: package,
                                       date: date, counter: Int(Int32.max))
        XCTAssertEqual(maximum[1]?.sidecarPath, "\(day)/2147483647/frame.CR3")
        for path in ["", "/absolute", "../escape", "a//b", "a/./b", "a/../b", "a\0b"] {
            assertError(.invalidSidecarPath(path)) {
                _ = try Planner.plan(originals: [:], finalPackageURL: package,
                                     date: date, occupiedSidecarPaths: [path])
            }
        }
        let remote = URL(string: "https://example.com/frame.CR3")!
        assertError(.invalidURL(remote)) {
            _ = try Planner.plan(originals: [1: .init(sourceURL: remote, shouldCopy: true)],
                                 finalPackageURL: package, date: date)
        }
        assertError(.invalidURL(remote)) {
            _ = try Planner.plan(originals: [:], finalPackageURL: remote, date: date)
        }
    }

    func testEmptyPlanAndRepeatedPlanningAreReadOnly() throws {
        XCTAssertTrue(try Planner.plan(originals: [:], finalPackageURL: package, date: date).isEmpty)
        let inputs = [1: input("frame.CR3"), 2: input("Other/frame.CR3")]
        let first = try Planner.plan(originals: inputs, finalPackageURL: package, date: date)
        let second = try Planner.plan(originals: inputs, finalPackageURL: package, date: date)
        XCTAssertEqual(first.mapValues(\.url), second.mapValues(\.url))
        XCTAssertFalse(fm.fileExists(atPath: package.path))
    }

    func testPlansTransferThroughExistingCatalogDatabaseForManagedAndReferencedOriginals() throws {
        let sourceURL = root.appendingPathComponent("Source.cosessiondb")
        var source: OpaquePointer?
        XCTAssertEqual(sqlite3_open(sourceURL.path, &source), SQLITE_OK)
        defer { sqlite3_close(source) }
        try execute(source, DatabaseSchema.createTablesQuery)
        try execute(source, """
            INSERT INTO ZCOLLECTION (Z_PK,Z_ENT,ZUUID,ZNAME) VALUES (10,2,'album','Album');
            INSERT INTO ZPATHLOCATION (Z_PK,Z_ENT,ZISRELATIVE,ZMACROOT,ZRELATIVEPATH)
              VALUES (20,38,1,'','Source');
            INSERT INTO ZIMAGE (Z_PK,Z_ENT,ZIMAGEUUID,ZIMAGELOCATION,ZIMAGEFILENAME,ZISINSIDECATALOG)
              VALUES (30,12,'image',20,'frame.CR3',0);
            INSERT INTO ZIMAGEINCOLLECTION (Z_PK,Z_ENT,ZIMAGE,ZCOLLECTION) VALUES (40,47,30,10);
            """)
        try write("Source/frame.CR3")
        sqlite3_close(source)
        source = nil
        XCTAssertEqual(sqlite3_open_v2(sourceURL.path, &source, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        for shouldCopy in [true, false] {
            let graph = try CatalogExportGraph.read(reader: DatabaseReader(database: source), sourceDatabaseURL: sourceURL,
                scope: .collection(10), includeSubfolders: false, includeReferencedOriginals: shouldCopy)
            let inputs = Dictionary(uniqueKeysWithValues: graph.originals.map {
                ($0.imageRowID, Planner.Original(sourceURL: $0.sourceURL, shouldCopy: $0.shouldCopy))
            })
            let locations = try Planner.plan(originals: inputs, finalPackageURL: package, date: date)
            var destination: OpaquePointer?
            XCTAssertEqual(sqlite3_open(":memory:", &destination), SQLITE_OK)
            defer { sqlite3_close(destination) }
            let transfer = try CatalogExportDatabase.transfer(from: source!, graph: graph, into: destination!,
                catalogDatabaseURL: package.appendingPathComponent("Final.cocatalogdb"), originals: locations, date: date)
            XCTAssertEqual(transfer.imageIDs[30], 1)
            XCTAssertEqual(try scalar(destination, "SELECT ZSIDECARPATH FROM ZIMAGE;"),
                           "\(day)/\(shouldCopy ? 0 : 1)/frame.CR3")
            XCTAssertEqual(try scalar(destination, "SELECT ZISINSIDECATALOG FROM ZIMAGE;"), shouldCopy ? "1" : "0")
        }
        XCTAssertFalse(fm.fileExists(atPath: package.path))
    }

    private func execute(_ database: OpaquePointer?, _ query: String) throws {
        guard sqlite3_exec(database, query, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "CatalogPlannerTests", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(database))])
        }
    }

    private func scalar(_ database: OpaquePointer?, _ query: String) throws -> String? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
            throw NSError(domain: "CatalogPlannerTests", code: 2)
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let value = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: value)
    }
}
