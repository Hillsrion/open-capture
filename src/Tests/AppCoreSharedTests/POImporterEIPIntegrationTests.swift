import Combine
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

    @MainActor
    func testBurstPublishesCommittedVariantsAndMetadataBeforeTheNextAsset() throws {
        let database = DataCoreManager.shared
        let generation = database.databaseGeneration
        XCTAssertNotNil(sqlite3_db_mutex(try XCTUnwrap(database.db)))
        let source = try makeDirectory(named: "burst")
        let importer = configuredImporter(destinationDirectory: try makeDirectory(named: "results"))
        importer.settings.metadata.jobName = "Burst"
        for i in 0..<12 {
            let url = try writeFile(in: source, named: "frame-\(i).NEF", contents: Data("raw".utf8))
            importer.pickedState.setPicked(true, for: url)
        }
        var ids = Set<String>()
        let assets = NotificationCenter.default.publisher(for: .POImporterDidImportAsset).sink { note in
            guard let asset = note.object as? ImportedAsset else { return }
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(note.userInfo?["databaseGeneration"] as? UUID, generation)
            XCTAssertTrue(ids.insert(asset.imageUUID).inserted)
            let reader = database.reader()
            do {
                XCTAssertEqual(sqlite3_get_autocommit(database.db), 1)
                let variants = try reader.fetchVariantRows(imageUUID: asset.imageUUID)
                XCTAssertEqual(variants.first?["ZVARIANTUUID"] as? String, asset.variantUUID)
                let metadata = try reader.fetchVariantMetadata(uuid: asset.variantUUID)
                XCTAssertEqual(metadata["ZSTATUS_JOBIDENTIFIER"] as? String, "Burst")
                XCTAssertEqual(try reader.fetchImageRows().count, ids.count)
            } catch { XCTFail("Could not read the committed import: \(error)") }
        }
        defer { assets.cancel() }
        let completed = expectation(forNotification: .POImporterDidComplete, object: importer)
        importer.startImport()
        wait(for: [completed], timeout: 15)
        XCTAssertEqual(ids.count, 12)
        XCTAssertEqual(try importedImagePaths().count, 12)
    }

    @MainActor
    func testSwitchDuringPublicationStopsBatchAndDoesNotNotifyNewDocument() throws {
        let database = DataCoreManager.shared
        let source = try makeDirectory(named: "switch")
        let destination = try makeDirectory(named: "first-session")
        let importer = configuredImporter(destinationDirectory: destination)
        for name in ["first.NEF", "second.NEF"] {
            let url = try writeFile(in: source, named: name, contents: Data("raw".utf8))
            importer.pickedState.setPicked(true, for: url)
        }
        let next = temporaryDirectory.appendingPathComponent("next.cosessiondb")
        let stopped = expectation(description: "Old session import stopped")
        let status = importer.$status.sink { state in
            if case .cancelled(let count) = state {
                XCTAssertEqual(count, 1)
                stopped.fulfill()
            }
        }
        let assets = NotificationCenter.default.publisher(for: .POImporterDidImportAsset).sink { note in
            XCTAssertEqual((note.object as? ImportedAsset)?.fileURL.lastPathComponent, "first.NEF")
            do { try database.createDatabase(at: next, for: 0) }
            catch { XCTFail("Could not switch documents: \(error)") }
        }
        let completion = NotificationCenter.default.publisher(for: .POImporterDidComplete).sink { _ in
            XCTFail("A cancelled import must not refresh the replacement document")
        }
        defer { assets.cancel(); status.cancel(); completion.cancel() }
        importer.startImport()
        wait(for: [stopped], timeout: 15)
        XCTAssertEqual(database.documentURL, next)
        XCTAssertTrue(try importedImagePaths().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("second.NEF").path))
        try database.openDatabase(at: databaseURL)
        XCTAssertEqual(try importedImagePaths(), [destination.appendingPathComponent("first.NEF").path])
    }

    func testImportRejectsAReopenedHandleAndRollsBackBeforeUnlocking() throws {
        enum Failure: Error { case rollback }
        let database = DataCoreManager.shared
        let generation = database.databaseGeneration
        try database.openDatabase(at: databaseURL)
        XCTAssertThrowsError(try database.performImportTransaction(in: generation) { _, _, _ in
            XCTFail("An older request must never acquire the reopened document")
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertThrowsError(try database.performImportTransaction(in: database.databaseGeneration) { _, _, _ in
            try database.execute(query: "CREATE TABLE import_rollback_probe (id INTEGER)")
            throw Failure.rollback
        }) { XCTAssertTrue($0 is Failure) }
        XCTAssertEqual(sqlite3_get_autocommit(database.db), 1)
        XCTAssertThrowsError(try database.execute(query: "SELECT * FROM import_rollback_probe"))
    }

    func testImportOwnsConnectionBetweenStatementsAndRejectsAnOuterTransaction() throws {
        let database = DataCoreManager.shared
        let generation = database.databaseGeneration
        let attempted = DispatchSemaphore(value: 0)
        let read = expectation(description: "Reader resumes after commit")
        try database.performImportTransaction(in: generation) { _, _, _ in
            try database.execute(query: "CREATE TABLE import_visibility (id INTEGER)")
            DispatchQueue.global().async {
                guard let mutex = sqlite3_db_mutex(database.db) else {
                    XCTFail("Missing connection mutex")
                    attempted.signal()
                    read.fulfill()
                    return
                }
                let result = sqlite3_mutex_try(mutex)
                if result == SQLITE_OK { sqlite3_mutex_leave(mutex) }
                XCTAssertEqual(result, SQLITE_BUSY)
                attempted.signal()
                do {
                    try database.execute(query: "SELECT committed FROM import_visibility")
                } catch { XCTFail("Reader observed partial schema: \(error)") }
                read.fulfill()
            }
            XCTAssertEqual(attempted.wait(timeout: .now() + 5), .success)
            try database.execute(query: "ALTER TABLE import_visibility ADD COLUMN committed INTEGER")
        }
        wait(for: [read], timeout: 5)
        try database.execute(query: "BEGIN")
        defer { try? database.execute(query: "ROLLBACK") }
        XCTAssertThrowsError(try database.performImportTransaction(in: generation) { _, _, _ in
            XCTFail("Unexpectedly joined an unrelated transaction")
        })
        XCTAssertEqual(sqlite3_get_autocommit(database.db), 0)
    }

    func testImportCopiesTheXMPSidecarAlongsideAUniquelyNamedOriginal() async throws {
        let source = try makeDirectory(named: "xmp-source")
        let destination = try makeDirectory(named: "xmp-destination")
        let raw = Data("raw-payload".utf8)
        let sidecar = Data(XMPGenerator.generateXMP(metadata: XMPMetadata(rating: 4)).utf8)
        let rawURL = try writeFile(in: source, named: "portrait.NEF", contents: raw)
        let sourceXMP = try writeFile(in: source, named: "portrait.xmp", contents: sidecar)
        let existing = Data("existing sidecar".utf8)
        let existingXMP = try writeFile(in: destination, named: "portrait.xmp", contents: existing)

        let importer = configuredImporter(destinationDirectory: destination)
        importer.pickedState.setPicked(true, for: rawURL)
        try await runImport(importer)

        let importedRaw = destination.appendingPathComponent("portrait 1.NEF")
        let importedXMP = destination.appendingPathComponent("portrait 1.xmp")
        XCTAssertEqual(try Data(contentsOf: importedRaw), raw)
        XCTAssertEqual(try Data(contentsOf: importedXMP), sidecar)
        XCTAssertEqual(try Data(contentsOf: existingXMP), existing)
        XCTAssertEqual(try Data(contentsOf: sourceXMP), sidecar)
        XCTAssertEqual(try importedImagePaths(), [importedRaw.path])
        let reader = DataCoreManager.shared.reader()
        let variant = try XCTUnwrap(reader.fetchVariantRows().first?["ZVARIANTUUID"] as? String)
        XCTAssertEqual(try reader.fetchVariantMetadata(uuid: variant)["ZBASIC_RATING"] as? Int, 4)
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
        let importedSidecarURL = destinationDirectory.appendingPathComponent("CaptureOne/Settings1674/portrait.NEF.cos")
        XCTAssertEqual(try Data(contentsOf: importedRawURL), Data("unpacked-raw-payload".utf8))
        XCTAssertEqual(try Data(contentsOf: importedSidecarURL), Data("unpacked-settings-payload".utf8))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: destinationDirectory.appendingPathComponent("portrait.eip").path
            )
        )
        XCTAssertEqual(try importedImagePaths(), [importedRawURL.path])
    }

    func testNativeCOSVariantsAndMasksSurvivePackagedAndUnpackedImport() async throws {
        try DataCoreManager.shared.execute(query: "INSERT INTO ZDOCUMENTCONTENT (Z_PK, ZDOCUMENTTYPE) VALUES (1, 0);")
        let source = try makeDirectory(named: "native-cos-source")
        let rawURL = try writeFile(in: source, named: "frame.NEF", contents: Data("raw".utf8))
        let golden = try XCTUnwrap(NativeParametricDocumentFixture.goldens.first)
        let maskURL = try writeFile(in: source, named: "frame.comask", contents: golden.archive)
        // XML produced by native MCImagePersistency for two synthetic variants.
        // The local mask UUID points at the separate native mask fixture.
        let settingsURL = try writeFile(in: source, named: "frame.cos", contents: Data("""
            <?xml version="1.0"?>
            <IMG>
                <E K="Version" V="1530" />
                <VAR Engine="1">
                    <E K="UUID" V="2CF67A16-D19A-4C88-B758-709D2FC83051" />
                    <DL><E K="Basic_Rating" V="2" /><E K="Exposure" V="0.25" /><E K="Saturation" V="6" /></DL>
                    <AL><E K="Basic_Rating" V="4" /><E K="Clarity" V="11" /><E K="Exposure" V="1.25" /><E K="UsmAmount" V="123" /></AL>
                    <LA><E K="Enabled" V="1" /><E K="Exposure" V="0.75" /><E K="MaskUUID" V="\(NativeParametricDocumentFixture.id)" /><E K="Name" V="OpenC1 Dodge" /><E K="Opacity" V="55" /></LA>
                    <LA><E K="Enabled" V="0" /><E K="Exposure" V="-0.25" /><E K="Name" V="OpenC1 Burn" /><E K="Opacity" V="30" /></LA>
                </VAR>
                <VAR Engine="1">
                    <E K="UUID" V="EF47FC44-9862-4F74-B4B5-C963C911D8DC" />
                    <DL><E K="Basic_Rating" V="2" /><E K="Exposure" V="0.25" /></DL>
                    <AL><E K="Exposure" V="0.25" /></AL>
                    <SL><E K="Contrast" V="18" /><E K="Exposure" V="0.8" /><E K="Saturation" V="17" /><E K="UUID" V="9851E8AA-1C3F-4F29-AA74-50BE1C81BFD4" /></SL>
                    <SL><E K="Exposure" V="0.9" /><E K="Saturation" V="27" /><E K="UUID" V="2C3CADE4-E492-4112-8D5C-3BBAF04573C2" /></SL>
                </VAR>
            </IMG>
            """.utf8))
        let eipURL = source.appendingPathComponent("frame.eip")
        try EIPManager.shared.packToEIP(rawURL: rawURL, settingsURL: settingsURL, iccURL: nil, maskURL: maskURL, outputURL: eipURL)

        for unpack in [false, true] {
            if unpack {
                try DataCoreManager.shared.execute(query: "UPDATE ZDOCUMENTCONTENT SET ZDOCUMENTTYPE = 1;")
                DataCoreManager.shared.documentType = 1
            }
            let destination = try makeDirectory(named: "native-cos-\(unpack)")
            let importer = configuredImporter(destinationDirectory: destination)
            importer.settings.alwaysUnpackEIP = unpack
            importer.pickedState.setPicked(true, for: eipURL)
            try await runImport(importer)
        }

        DataCoreManager.shared.closeDatabase()
        try DataCoreManager.shared.openDatabase(at: databaseURL)
        let reader = DataCoreManager.shared.reader()
        let images = try DatabaseImageLoader.loadImages(reader: reader, databaseURL: databaseURL, context: nil)
        XCTAssertEqual(images.map(\.variants.count), [2, 2])
        let originalIDs = ["2CF67A16-D19A-4C88-B758-709D2FC83051", "EF47FC44-9862-4F74-B4B5-C963C911D8DC"]
        XCTAssertEqual(images.first?.variants.map(\.variantUUID), originalIDs)
        XCTAssertEqual(Set(images.flatMap(\.variants).map(\.variantUUID)).count, 4)
        for image in images {
            let first = try XCTUnwrap(image.variants.first)
            let row = try reader.fetchVariantRow(uuid: first.variantUUID)
            XCTAssertEqual(row["ZPROCESSINGENGINE"] as? Int, 1)
            let baseline = try reader.fetchDefaultLayerSettings(uuid: first.variantUUID)
            XCTAssertEqual(baseline["ZEXPOSURE"] as? Double, 0.25)
            XCTAssertEqual(image.variants.map(\.rating), [4, 2])
            XCTAssertEqual(first.layers.map(\.name), ["Background", "OpenC1 Burn", "OpenC1 Dodge"])
            XCTAssertEqual(first.layers.dropFirst().map(\.isVisible), [false, true])
            let settings = VariantProcessSettingsBuilder.makeSettings(for: first)
            XCTAssertEqual(settings.exposure, 1.25)
            XCTAssertEqual(settings.saturation, 6)
            XCTAssertEqual(settings.clarity.amount, 11)
            XCTAssertEqual(settings.sharpening.amount, 123)
            let importedAdjustments = Array(settings.localAdjustments.prefix(2))
            XCTAssertEqual(importedAdjustments.map(\.settings.exposure), [-0.25, 0.75])
            let dodge = try XCTUnwrap(importedAdjustments.last)
            XCTAssertEqual(dodge.opacity, 0.55)
            XCTAssertEqual(dodge.maskData, golden.samples)

            let styled = try XCTUnwrap(image.variants.last)
            let styledSettings = VariantProcessSettingsBuilder.makeSettings(for: styled)
            XCTAssertEqual(styledSettings.exposure, 0.9)
            XCTAssertEqual(styledSettings.contrast, 18)
            XCTAssertEqual(styledSettings.saturation, 27)
            XCTAssertEqual(styled.layers.map(\.name), ["Background"])
            _ = try DataCoreManager.shared.writer().synchronizeLocalLayers(variantUUID: styled.variantUUID,
                                                                           layers: [], isModified: true)
            let styleRows = try reader.fetchVariantLayerRows(variantUUID: styled.variantUUID).filter { $0["Z_ENT"] as? Int == 19 }
            XCTAssertEqual(styleRows.compactMap { $0["ZSTYLEUUID"] as? String },
                           ["9851E8AA-1C3F-4F29-AA74-50BE1C81BFD4", "2C3CADE4-E492-4112-8D5C-3BBAF04573C2"])
        }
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
