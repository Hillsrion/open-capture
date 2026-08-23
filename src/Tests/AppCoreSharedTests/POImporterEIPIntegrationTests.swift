import SQLite3
import XCTest
import DataCore
@testable import AppCoreShared

final class POImporterEIPIntegrationTests: XCTestCase {
    private var temporaryDirectory: URL!
    private var databaseURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()

        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("po-importer-eip-tests-\(UUID().uuidString)", isDirectory: true)
        databaseURL = temporaryDirectory.appendingPathComponent("import.cosessiondb")

        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        try DataCoreManager.shared.execute(query: DatabaseSchema.createTablesQuery)
    }

    override func tearDownWithError() throws {
        DataCoreManager.shared.closeDatabase()
        try? FileManager.default.removeItem(at: temporaryDirectory)
        try super.tearDownWithError()
    }

    func testImportingRAWWithAlwaysPackAsEIPCreatesArchiveAndPersistsItsPath() async throws {
        let sourceDirectory = try makeDirectory(named: "pack-source")
        let destinationDirectory = try makeDirectory(named: "pack-destination")
        let rawURL = try writeFile(
            in: sourceDirectory,
            named: "capture.CR3",
            contents: Data("raw-payload".utf8)
        )
        _ = try writeFile(
            in: sourceDirectory,
            named: "capture.cos",
            contents: Data("settings-payload".utf8)
        )

        let importer = configuredImporter(destinationDirectory: destinationDirectory)
        importer.settings.alwaysPackAsEIP = true
        importer.pickedState.setPicked(true, for: rawURL)

        try await runImport(importer)

        let importedEIPURL = destinationDirectory.appendingPathComponent("capture.eip")
        XCTAssertTrue(FileManager.default.fileExists(atPath: importedEIPURL.path))
        XCTAssertTrue(EIPManager.shared.isEIP(at: importedEIPURL))
        XCTAssertEqual(try importedImagePaths(), [importedEIPURL.path])

        let inspectionDirectory = try makeDirectory(named: "packed-inspection")
        let unpackedRawURL = try EIPManager.shared.unpackEIP(
            at: importedEIPURL,
            destinationFolder: inspectionDirectory
        )
        XCTAssertEqual(try Data(contentsOf: unpackedRawURL), Data("raw-payload".utf8))
        XCTAssertEqual(
            try Data(contentsOf: inspectionDirectory.appendingPathComponent("capture.cos")),
            Data("settings-payload".utf8)
        )
    }

    func testImportingEIPWithAlwaysUnpackExtractsRAWAndSidecarAndPersistsRAWPath() async throws {
        let sourceDirectory = try makeDirectory(named: "unpack-source")
        let destinationDirectory = try makeDirectory(named: "unpack-destination")
        let rawURL = try writeFile(
            in: sourceDirectory,
            named: "portrait.NEF",
            contents: Data("unpacked-raw-payload".utf8)
        )
        let sidecarURL = try writeFile(
            in: sourceDirectory,
            named: "portrait.cos",
            contents: Data("unpacked-settings-payload".utf8)
        )
        let sourceEIPURL = sourceDirectory.appendingPathComponent("portrait.eip")
        try EIPManager.shared.packToEIP(
            rawURL: rawURL,
            settingsURL: sidecarURL,
            iccURL: nil,
            outputURL: sourceEIPURL
        )

        let importer = configuredImporter(destinationDirectory: destinationDirectory)
        importer.settings.alwaysUnpackEIP = true
        importer.pickedState.setPicked(true, for: sourceEIPURL)

        try await runImport(importer)

        let importedRawURL = destinationDirectory.appendingPathComponent("portrait.NEF")
        let importedSidecarURL = destinationDirectory.appendingPathComponent("portrait.cos")
        XCTAssertEqual(try Data(contentsOf: importedRawURL), Data("unpacked-raw-payload".utf8))
        XCTAssertEqual(try Data(contentsOf: importedSidecarURL), Data("unpacked-settings-payload".utf8))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: destinationDirectory.appendingPathComponent("portrait.eip").path
            )
        )
        XCTAssertEqual(try importedImagePaths(), [importedRawURL.path])
    }

    private func configuredImporter(destinationDirectory: URL) -> POImporter {
        let importer = POImporter()
        importer.settings.destinationFolderType = .customFolder
        importer.settings.destinationCustomPath = destinationDirectory.path
        importer.settings.namingFormat = "[Image Name]"
        importer.settings.smartAdjustmentsEnabled = false
        importer.settings.duplicateHandling = .skip
        return importer
    }

    private func runImport(_ importer: POImporter) async throws {
        let completed = expectation(description: "POImporter completed")
        let observer = NotificationCenter.default.addObserver(
            forName: .POImporterDidComplete,
            object: nil,
            queue: .main
        ) { notification in
            guard let notifyingImporter = notification.object as? POImporter,
                  notifyingImporter === importer else {
                return
            }
            completed.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        importer.startImport()
        await fulfillment(of: [completed], timeout: 15.0)

        guard case .completed(let importedCount) = importer.status else {
            XCTFail("Expected a completed import, got \(importer.status)")
            return
        }
        XCTAssertEqual(importedCount, 1)
    }

    private func importedImagePaths() throws -> [String] {
        guard let database = DataCoreManager.shared.db else {
            throw NSError(
                domain: "POImporterEIPIntegrationTests",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The temporary SQLite database is not open."]
            )
        }

        var statement: OpaquePointer?
        let query = "SELECT ZSIDECARPATH FROM ZIMAGE ORDER BY Z_PK;"
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw sqliteError(database)
        }
        defer { sqlite3_finalize(statement) }

        var paths: [String] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                guard let value = sqlite3_column_text(statement, 0) else {
                    throw NSError(
                        domain: "POImporterEIPIntegrationTests",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Imported image path is NULL."]
                    )
                }
                paths.append(String(cString: value))
            case SQLITE_DONE:
                return paths
            default:
                throw sqliteError(database)
            }
        }
    }

    private func sqliteError(_ database: OpaquePointer) -> NSError {
        NSError(
            domain: "POImporterEIPIntegrationTests",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(database))]
        )
    }

    private func makeDirectory(named name: String) throws -> URL {
        let url = temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeFile(in directory: URL, named name: String, contents: Data) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try contents.write(to: url)
        return url
    }
}
