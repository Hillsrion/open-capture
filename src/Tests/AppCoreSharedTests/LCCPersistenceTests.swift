import DataCore
import SQLite3
import XCTest
@testable import AppCoreShared
@testable import ImageCore

final class LCCPersistenceTests: XCTestCase {
    private func archive(dust: LCCDustMap? = nil) throws -> Data {
        let color = try XCTUnwrap(LCCColorCast(width: 6720, height: 4480, means: SIMD3(1100, 1200, 1000),
                                              gains: .init(repeating: 32768, count: 3816)))
        let light = try LCCLightModel(width: 6720, height: 4480, step: 280, words: .init(repeating: 32000, count: 1152))
        return try NativeLCCProfile.encode(LCCCalibration(color: color, light: light, dust: dust),
            metadata: .init(serial: "000000000000", timestamp: 1234567890, aperture: 1800, focal: 35000, distance: 1020),
            hash: Data(repeating: 0xab, count: 16))
    }

    func testDustCannotBeEnabledWhenTheProfileContainsOnlyColorAndLight() throws {
        XCTAssertThrowsError(try LCCAdjustment(displayName: "Studio", data: archive(), dust: true))
    }

    private func fixture(_ name: String) throws -> Data? {
        guard let directory = ProcessInfo.processInfo.environment["OPENC1_LCC_RECOVERY_FIXTURES"] else { return nil }
        return try Data(contentsOf: URL(fileURLWithPath: directory).appendingPathComponent(name))
    }

    private func withDocument(_ type: Int16, packed: Bool = false, rawBytes: Data = Data("private test original".utf8),
                              body: (URL, URL, ImageBase, () throws -> ImageBase) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = folder.appendingPathComponent(type == 0 ? "Test.cosessiondb" : "Test.cocatalogdb")
        let manager = DataCoreManager.shared
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            manager.closeDatabase()
            try? FileManager.default.removeItem(at: folder)
        }
        let raw = folder.appendingPathComponent("two.CR3")
        try rawBytes.write(to: raw)
        let original = packed ? folder.appendingPathComponent("two.eip") : raw
        if packed {
            try EIPManager.shared.packToEIP(rawURL: raw, settingsURL: nil, iccURL: nil, outputURL: original)
        }
        try manager.createDatabase(at: db, for: type)
        let writer = manager.writer()
        let pk = try writer.registerImportedImage(uuid: UUID().uuidString, path: original.path,
                                                  fileName: original.lastPathComponent, copyIntoCatalog: false)
        try writer.createVariant(uuid: UUID().uuidString, imagePK: pk)
        try writer.createVariant(uuid: UUID().uuidString, imagePK: pk)
        func load() throws -> ImageBase {
            try XCTUnwrap(DatabaseImageLoader.loadImages(reader: manager.reader(), databaseURL: db, context: nil).first)
        }
        let image = try load()
        try body(folder, original, image) {
            manager.closeDatabase()
            try manager.openDatabase(at: db)
            return try load()
        }
        XCTAssertEqual(try Data(contentsOf: raw), rawBytes)
    }

    /// Exercise the real save path in a disposable second process. _exit skips
    /// deinit, catch, defer, and all application-level cleanup.
    func testAbruptExitDuringLCCPublication() throws {
        let manager = DataCoreManager.shared
        let environment = ProcessInfo.processInfo.environment
        let fm = FileManager.default
        let candidate = try LCCAdjustment(id: "replacement", displayName: "Replacement",
                                          data: fixture("second.lcc") ?? archive(), uniform: true, amount: 65)
        if let worker = environment["OPENC1_LCC_WORKER"] {
            let folder = fm.temporaryDirectory.appendingPathComponent(try XCTUnwrap(UUID(uuidString: worker)).uuidString)
            let db = folder.appendingPathComponent(environment["OPENC1_CATALOG"] == "1"
                ? "Test.cocatalogdb" : "Test.cosessiondb")
            guard fm.fileExists(atPath: db.path) else { return XCTFail("No disposable document") }
            try manager.openDatabase(at: db)
            defer { manager.closeDatabase() }
            let image = try XCTUnwrap(DatabaseImageLoader.loadImages(reader: manager.reader(), databaseURL: db, context: nil).first)
            let target = try XCTUnwrap(image.variants.first { $0.variantUUID == environment["OPENC1_VARIANT"] })
            if environment["OPENC1_AFTER_COMMIT"] == "1" {
                sqlite3_wal_hook(manager.db, { _, _, _, _ in _exit(43) }, nil)
            } else {
                sqlite3_commit_hook(manager.db, { _ in _exit(42) }, nil)
            }
            try LCCAdjustment.apply(candidate, to: target)
            return XCTFail("SQLite commit hook did not interrupt publication")
        }
        let bytes = try fixture("target.CR3") ?? Data("private test original".utf8)
        print("LCC recovery input", bytes.count, "bytes, replacement", candidate.data.count)
        for kind in ["session", "catalog", "eip"] {
            let catalog = kind == "catalog"
            for committed in [false, true] {
                try withDocument(catalog ? 1 : 0, packed: kind == "eip", rawBytes: bytes) { folder, original, image, reopen in
                    let a = try XCTUnwrap(image.variants.first)
                    let b = try XCTUnwrap(image.variants.last)
                    let previous = try LCCAdjustment(id: "previous", displayName: "Previous", data: fixture("first.lcc") ?? archive(), color: false)
                    try LCCAdjustment.apply(previous, to: b)
                    let originalBytes = try Data(contentsOf: original)
                    if committed { try manager.execute(query: "PRAGMA journal_mode=WAL;") }
                    manager.closeDatabase()
                    let child = Process()
                    child.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
                    child.arguments = ["xctest", "-XCTest", "AppCoreSharedTests.LCCPersistenceTests/testAbruptExitDuringLCCPublication",
                                       Bundle(for: Self.self).bundlePath]
                    child.environment = environment.merging([
                        "OPENC1_LCC_WORKER": folder.lastPathComponent, "OPENC1_VARIANT": a.variantUUID,
                        "OPENC1_CATALOG": catalog ? "1" : "0", "OPENC1_AFTER_COMMIT": committed ? "1" : "0"
                    ]) { _, value in value }
                    try child.run()
                    child.waitUntilExit()
                    let label = "\(kind) committed \(committed)"
                    guard child.terminationStatus == (committed ? 43 : 42), child.terminationReason == .exit else {
                        return XCTFail("\(label) child exit \(child.terminationStatus)")
                    }
                    for _ in 0..<2 {
                        let loaded = try reopen()
                        let first = try XCTUnwrap(loaded.variants.first { $0.variantUUID == a.variantUUID })
                        let sibling = try XCTUnwrap(loaded.variants.first { $0.variantUUID == b.variantUUID })
                        XCTAssertEqual(try LCCAdjustment.current(on: first), committed ? candidate : nil, label)
                        XCTAssertEqual(try LCCAdjustment.current(on: sibling), previous, label)
                        XCTAssertEqual(try manager.reader().lccRegistration(name: candidate.id) != nil, committed, label)
                        if !catalog {
                            let fields = try XCTUnwrap(NativeImageSettings.read(for: original)?.variants)
                            XCTAssertEqual(fields.first { $0.uuid == a.variantUUID }?.adjustments["ZLENSLCC"] as? String,
                                           committed ? candidate.id : nil, label)
                            XCTAssertEqual(fields.first { $0.uuid == b.variantUUID }?.adjustments["ZLENSLCC"] as? String,
                                           previous.id, label)
                        }
                        if kind == "eip" {
                            let zip = try EIPZIPDirectory(url: original)
                            XCTAssertEqual(try zip.contents(of: zip.original(), maximumSize: bytes.count), bytes)
                            if !committed { XCTAssertEqual(try Data(contentsOf: original), originalBytes, label) }
                        } else {
                            let names = try fm.subpathsOfDirectory(atPath: folder.path)
                            XCTAssertEqual(names.contains { $0.hasSuffix("replacement.lcc") }, committed, label)
                        }
                        XCTAssertFalse(try fm.subpathsOfDirectory(atPath: folder.path).contains { $0.hasSuffix(".stage") }, label)
                    }
                }
            }
        }
    }

    func testOlderFolderMigrationKeepsEveryVariantProfile() throws {
        try checkOlderFolder(conflict: false)
    }

    func testOlderFolderCollisionLeavesTheWholeDocumentOnItsPreviousVersion() throws {
        try checkOlderFolder(conflict: true)
    }

    private func checkOlderFolder(conflict: Bool) throws {
        let bytes = try fixture("target.CR3") ?? Data("private test original".utf8)
        try withDocument(0, rawBytes: bytes) { folder, original, image, reopen in
            let a = try XCTUnwrap(image.variants.first)
            let b = try XCTUnwrap(image.variants.last)
            let first = try LCCAdjustment(id: "first", displayName: "Standard", data: fixture("first.lcc") ?? archive())
            let second = try LCCAdjustment(id: "second", displayName: "Wide", data: fixture("second.lcc") ?? archive(),
                                           color: false, uniform: false)
            try LCCAdjustment.apply(first, to: a)
            try LCCAdjustment.apply(second, to: b)
            let fm = FileManager.default
            let current = folder.appendingPathComponent("CaptureOne/Settings1674")
            let legacy = folder.appendingPathComponent("CaptureOne/Settings153")
            try fm.moveItem(at: current, to: legacy)
            let previous = try Data(contentsOf: legacy.appendingPathComponent("two.CR3.cos"))
            let loaded = try reopen()
            let target = try XCTUnwrap(loaded.variants.first { $0.variantUUID == a.variantUUID })
            XCTAssertEqual(try LCCAdjustment.current(on: target), first)
            let collision = current.appendingPathComponent("two.CR3.second.lcc")
            try fm.createDirectory(at: current, withIntermediateDirectories: false)
            if conflict {
                try Data([99]).write(to: collision)
                XCTAssertThrowsError(try LayerStackPersistence.saveScalarAdjustments(["Exposure": 1.25], on: target))
                XCTAssertEqual(try Data(contentsOf: collision), Data([99]))
                XCTAssertEqual(try fm.contentsOfDirectory(atPath: current.path), ["two.CR3.second.lcc"])
                XCTAssertEqual(NativeImageSettings.settingsFolder(for: original), "Settings153")
            } else {
                try LayerStackPersistence.saveScalarAdjustments(["Exposure": 1.25], on: target)
                XCTAssertEqual(NativeImageSettings.settingsFolder(for: original), "Settings1674")
                for profile in [first, second] {
                    let name = "two.CR3.\(profile.id).lcc"
                    XCTAssertEqual(try Data(contentsOf: current.appendingPathComponent(name)), profile.data)
                    XCTAssertEqual(try Data(contentsOf: legacy.appendingPathComponent(name)), profile.data)
                }
            }
            XCTAssertEqual(try Data(contentsOf: legacy.appendingPathComponent("two.CR3.cos")), previous)
            let after = try reopen()
            let edited = try XCTUnwrap(after.variants.first { $0.variantUUID == a.variantUUID })
            XCTAssertEqual(try LCCAdjustment.current(on: edited), first)
            XCTAssertEqual(edited.nativeScalarAdjustments?.effectiveValue(for: "Exposure").flatMap(Double.init),
                           conflict ? nil : 1.25)
            XCTAssertEqual(try LCCAdjustment.current(on: XCTUnwrap(after.variants.first { $0.variantUUID == b.variantUUID })), second)
        }
    }

    func testOlderFolderMigrationAndLCCEditShareOneCommit() throws {
        try withDocument(0) { folder, original, image, reopen in
            let a = try XCTUnwrap(image.variants.first)
            let b = try XCTUnwrap(image.variants.last)
            let wide = try fixture("second.lcc") ?? archive()
            let standard = try fixture("first.lcc") ?? archive()
            let sibling = try LCCAdjustment(id: "shared", displayName: "Standard", data: standard, color: false)
            let fresh = try LCCAdjustment(id: "new", displayName: "Wide", data: wide, uniform: true)
            try LCCAdjustment.apply(sibling, to: b)
            let current = folder.appendingPathComponent("CaptureOne/Settings1674")
            let legacy = folder.appendingPathComponent("CaptureOne/Settings153")
            try FileManager.default.moveItem(at: current, to: legacy)
            let db = DataCoreManager.shared
            try db.execute(query: """
                CREATE TRIGGER reject_change BEFORE UPDATE OF ZLENSLCC ON ZVARIANTLAYER
                BEGIN SELECT RAISE(ABORT, 'reject change'); END;
                """)
            XCTAssertThrowsError(try LCCAdjustment.apply(fresh, to: a))
            XCTAssertNil(try db.reader().lccRegistration(name: fresh.id))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: current.path), [])
            XCTAssertEqual(NativeImageSettings.settingsFolder(for: original), "Settings153")
            try db.execute(query: "DROP TRIGGER reject_change;")
            try LCCAdjustment.apply(fresh, to: a)
            XCTAssertEqual(NativeImageSettings.settingsFolder(for: original), "Settings1674")
            let restored = try reopen()
            XCTAssertEqual(try LCCAdjustment.current(on: XCTUnwrap(restored.variants.first { $0.variantUUID == a.variantUUID })), fresh)
            XCTAssertEqual(try LCCAdjustment.current(on: XCTUnwrap(restored.variants.first { $0.variantUUID == b.variantUUID })), sibling)
            XCTAssertEqual(try Data(contentsOf: legacy.appendingPathComponent("two.CR3.shared.lcc")), standard)
            XCTAssertEqual(try Data(contentsOf: current.appendingPathComponent("two.CR3.shared.lcc")), standard)
            XCTAssertEqual(try Data(contentsOf: current.appendingPathComponent("two.CR3.new.lcc")), wide)
        }
    }

    func testExportCatalogPreservesRegisteredProfilesAndTheirDistinctHashes() throws {
        let bytes = try fixture("target.CR3") ?? Data("private test original".utf8)
        try withDocument(0, rawBytes: bytes) { folder, original, image, _ in
            let db = DataCoreManager.shared
            let first = try LCCAdjustment(id: "cal-1", displayName: "Studio", data: fixture("first.lcc") ?? archive(),
                                          uniform: true, amount: 65)
            let second = try LCCAdjustment(id: "cal-2", displayName: "Studio", data: fixture("second.lcc") ?? archive(),
                                           color: false)
            try LCCAdjustment.apply(first, to: XCTUnwrap(image.variants.first))
            try LCCAdjustment.apply(second, to: XCTUnwrap(image.variants.last))
            let output = folder.appendingPathComponent("Portable.cocatalog")
            let result = try exportCatalog(folder, to: output)
            XCTAssertEqual(result.copiedFileCount, 3)
            XCTAssertEqual(try Data(contentsOf: original), bytes)
            db.closeDatabase()
            try db.openDatabase(at: result.databaseURL)
            let loaded = try XCTUnwrap(DatabaseImageLoader.loadImages(reader: db.reader(), databaseURL: result.databaseURL,
                                                                      context: nil).first)
            XCTAssertEqual(loaded.variants.count, 2)
            let variants = try loaded.variants.compactMap { try LCCAdjustment.current(on: $0) }
            XCTAssertEqual(variants.count, 2)
            for profile in [first, second] {
                XCTAssertTrue(variants.contains(profile))
                let archived = try Data(contentsOf: output.appendingPathComponent("Adjustments/LCC/\(profile.id).lcc"))
                XCTAssertEqual(archived, profile.data)
                let registered = try XCTUnwrap(db.reader().lccRegistration(name: profile.id))
                XCTAssertEqual(registered.displayName, profile.displayName)
                XCTAssertEqual(registered.hash, CatalogExportProfiles.lccRegistrationHash(profileData: archived))
                XCTAssertNotEqual(registered.hash, profile.bitmapHash)
            }
        }
    }

    private func exportCatalog(_ folder: URL, to output: URL, progress: (Int, Int) -> Void = { _, _ in }) throws
        -> CatalogExportPackage.Result {
        let db = DataCoreManager.shared
        return try CatalogExportPackage.export(from: XCTUnwrap(db.db), sourceDatabaseURL: XCTUnwrap(db.documentURL),
                                                     scope: .folder(folder), to: output, progress: progress) { snapshot, graph, finalURL in
            let locations = try CatalogExportPathPlanner.plan(originals: Dictionary(uniqueKeysWithValues:
                graph.originals.map { ($0.imageRowID, .init(sourceURL: $0.sourceURL, shouldCopy: $0.shouldCopy)) }),
                finalPackageURL: finalURL, date: Date(timeIntervalSince1970: 1_700_000_000))
            let sources = Dictionary(uniqueKeysWithValues: graph.originals.map {
                ($0.imageRowID, CatalogExportProfiles.Source.session(captureOneFolderURL: folder.appendingPathComponent("CaptureOne"),
                    settingsFoldersByPriority: ["Settings1674"], assumesExistence: true))
            })
            let profiles = try CatalogExportProfiles.resolve(graph: graph, sources: sources, registrations: DatabaseReader(database: snapshot))
            return try CatalogExportAssets.plan(graph: graph, originals: locations, inventories: profiles.inventories,
                                                profileResolution: profiles)
        }
    }

    func testExportCatalogDeduplicatesOneRegisteredCalibrationAcrossTwoOriginals() throws {
        let bytes = try fixture("target.CR3") ?? Data("private test original".utf8)
        try withDocument(0, rawBytes: bytes) { folder, _, image, reopen in
            let db = DataCoreManager.shared
            let profile = try LCCAdjustment(id: "shared", displayName: "Studio", data: fixture("first.lcc") ?? archive())
            try LCCAdjustment.apply(profile, to: XCTUnwrap(image.variants.first))
            let other = folder.appendingPathComponent("other.CR3")
            try (fixture("other.CR3") ?? Data("another original".utf8)).write(to: other)
            let pk = try db.writer().registerImportedImage(uuid: UUID().uuidString, path: other.path,
                                                           fileName: other.lastPathComponent, copyIntoCatalog: false)
            let uuid = UUID().uuidString
            try db.writer().createVariant(uuid: uuid, imagePK: pk)
            _ = try reopen()
            let source = try DatabaseImageLoader.loadImages(reader: db.reader(), databaseURL: XCTUnwrap(db.documentURL),
                                                            context: nil)
            try LCCAdjustment.apply(profile, to: XCTUnwrap(source.flatMap(\.variants).first { $0.variantUUID == uuid }))
            let output = folder.appendingPathComponent("Portable.cocatalog")
            let result = try exportCatalog(folder, to: output)
            XCTAssertEqual(result.copiedFileCount, 3)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.appendingPathComponent("Adjustments/LCC").path),
                           ["shared.lcc"])
            db.closeDatabase()
            try db.openDatabase(at: result.databaseURL)
            let loaded = try DatabaseImageLoader.loadImages(reader: db.reader(), databaseURL: result.databaseURL, context: nil)
            XCTAssertEqual(loaded.count, 2)
            for original in loaded {
                XCTAssertEqual(try original.variants.compactMap { try LCCAdjustment.current(on: $0) }, [profile])
            }
        }
    }

    func testExportCatalogRejectsAProfileChangedBetweenResolutionAndCopy() throws {
        try withDocument(0) { folder, _, image, _ in
            let profile = try LCCAdjustment(id: "first", displayName: "Studio", data: fixture("first.lcc") ?? archive())
            try LCCAdjustment.apply(profile, to: XCTUnwrap(image.variants.first))
            let file = folder.appendingPathComponent("CaptureOne/Settings1674/two.CR3.first.lcc")
            let output = folder.appendingPathComponent("Portable.cocatalog")
            var changed = false
            XCTAssertThrowsError(try exportCatalog(folder, to: output) { done, _ in
                guard !changed, done == 0 else { return }
                do {
                    try Data([99]).write(to: file, options: .atomic)
                    changed = true
                } catch { XCTFail(error.localizedDescription) }
            })
            XCTAssertTrue(changed)
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
            XCTAssertEqual(try Data(contentsOf: file), Data([99]))
        }
    }

    func testExportCatalogRejectsCorrectFileWithWrongBitmapHash() throws {
        try withDocument(0) { folder, _, image, _ in
            let profile = try LCCAdjustment(id: "first", displayName: "Studio", data: fixture("first.lcc") ?? archive())
            try LCCAdjustment.apply(profile, to: XCTUnwrap(image.variants.first))
            try DataCoreManager.shared.execute(query: "UPDATE ZVARIANTLAYER SET ZLENSLCCBITMAPHASH='BAD' WHERE ZLENSLCC='first';")
            let output = folder.appendingPathComponent("Portable.cocatalog")
            XCTAssertThrowsError(try exportCatalog(folder, to: output))
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        }
    }

    func testSession() throws { try checkDocument(0) }
    func testCatalog() throws { try checkDocument(1) }
    func testSessionEIP() throws { try checkDocument(0, packed: true) }

    private func checkDocument(_ type: Int16, packed: Bool = false) throws {
        try withDocument(type, packed: packed) { folder, original, image, reopen in
            let a = try XCTUnwrap(image.variants.first)
            let b = try XCTUnwrap(image.variants.last)
            XCTAssertFalse(a === b)
            let dust = try LCCDustMap(width: 6720, height: 4480, records: [256, 512, 3, 1, 0, 0, 7, 2], codes: [0, 7, 255])
            let profile = try LCCAdjustment(displayName: "Studio", data: archive(dust: dust), dust: true,
                                            uniform: true, amount: 72.5)
            let history = COUndoRedoManager.shared
            try LCCAdjustment.apply(profile, to: a)
            XCTAssertEqual(profile.bitmapHash, String(repeating: "AB", count: 16))
            let registration = try XCTUnwrap(DataCoreManager.shared.reader().lccRegistration(name: profile.id))
            XCTAssertEqual(registration.displayName, profile.displayName)
            XCTAssertEqual(registration.hash, CatalogExportProfiles.lccRegistrationHash(profileData: profile.data))
            XCTAssertNil(try LCCAdjustment.current(on: b))
            func read(_ source: ImageBase) throws -> LCCAdjustment? {
                let variant = try XCTUnwrap(source.variants.first { $0.variantUUID == a.variantUUID })
                return try LCCAdjustment.current(on: variant)
            }
            XCTAssertEqual(try read(reopen()), profile)
            let settings = VariantProcessSettingsBuilder.makeSettings(for: a).lensCorrection
            XCTAssertEqual(settings.activeLCCDust, dust)
            XCTAssertNil(VariantProcessSettingsBuilder.makeBeforeSettings(for: a).lensCorrection.activeLCCDust)
            XCTAssertNotNil(settings.lccColorCast)
            XCTAssertNotNil(settings.lccLightModel)
            XCTAssertEqual(settings.lccLightFalloffAmount, 72.5)
            XCTAssertNil(VariantProcessSettingsBuilder.makeBeforeSettings(for: a).lensCorrection.lccProfileUUID)
            if type == 0 {
                let fields = try XCTUnwrap(NativeImageSettings.read(for: original)?.variants.first?.adjustments)
                XCTAssertEqual((fields["ZLENSDUSTREMOVALENABLED"] as? NSNumber)?.intValue, 1)
                XCTAssertEqual(fields["ZLENSLCC"] as? String, profile.id)
                XCTAssertEqual(fields["ZLENSLCCBITMAPHASH"] as? String, profile.bitmapHash)
                XCTAssertEqual(fields["ZLENSLCCLIGHTFALLOFFAMOUNT"] as? Double, 72.5)
            }
            history.undo(for: a)
            XCTAssertNil(try read(reopen()))
            history.redo(for: a)
            XCTAssertEqual(try read(reopen()), profile)
            let export = try XCTUnwrap(EIPVariantExport(variant: a))
            let disabled = try LCCAdjustment(id: profile.id, displayName: "Studio", data: profile.data, color: false)
            try LCCAdjustment.apply(disabled, to: b)
            XCTAssertNil(VariantProcessSettingsBuilder.makeSettings(for: b).lensCorrection.lccProfileUUID)
            COAdjustmentResetService.shared.reset(a, mode: .tool("LCC"))
            let after = try reopen()
            XCTAssertNil(try read(after))
            XCTAssertEqual(try LCCAdjustment.current(on: XCTUnwrap(after.variants.first { $0.variantUUID == b.variantUUID })), disabled)
            if type == 0 {
                let all = try XCTUnwrap(NativeImageSettings.read(for: original)?.variants)
                XCTAssertEqual(all.count, 2)
                XCTAssertNil(all.first(where: { $0.uuid == a.variantUUID })?.adjustments["ZLENSLCC"])
                XCTAssertEqual(all.first(where: { $0.uuid == b.variantUUID })?.adjustments["ZLENSLCC"] as? String, disabled.id)
            }
            let output = folder.appendingPathComponent("selection.eip")
            try export.write(original: original, to: output, iccURL: nil)
            let directory = try EIPZIPDirectory(url: output)
            XCTAssertEqual(try EIPManager.shared.lccData(id: profile.id, in: directory), profile.data)
            XCTAssertEqual(try directory.contents(of: directory.original(), maximumSize: 64), Data("private test original".utf8))
            XCTAssertEqual(try NativeImageSettings.read(for: output)?.variants.first?.adjustments["ZLENSLCC"] as? String, profile.id)
        }
    }

    func testCollisionDoesNotReplaceFileOrCreateUndo() throws {
        try withDocument(1) { folder, _, image, reopen in
            let variant = try XCTUnwrap(image.variants.first)
            let profile = try LCCAdjustment(displayName: "Lens", data: archive())
            let file = folder.appendingPathComponent("Adjustments/LCC/\(profile.id).lcc")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let foreign = Data("another profile".utf8)
            try foreign.write(to: file)
            XCTAssertThrowsError(try LCCAdjustment.apply(profile, to: variant))
            XCTAssertEqual(try Data(contentsOf: file), foreign)
            XCTAssertNil(try DataCoreManager.shared.reader().lccRegistration(name: profile.id))
            XCTAssertFalse(COUndoRedoManager.shared.stack(for: variant).canUndo)
            XCTAssertNil(try LCCAdjustment.current(on: variant))
            XCTAssertNil(try LCCAdjustment.current(on: XCTUnwrap(reopen().variants.first)))
        }
    }

    func testSubstitutionIsReportedAndBlocksAdjustedRendering() throws {
        try withDocument(0) { folder, original, image, reopen in
            let variant = try XCTUnwrap(image.variants.first)
            let profile = try LCCAdjustment(displayName: "Lens", data: archive())
            try LCCAdjustment.apply(profile, to: variant)
            let file = folder.appendingPathComponent("CaptureOne/Settings1674/\(original.lastPathComponent).\(profile.id).lcc")
            let bytes = try Data(contentsOf: file)
            XCTAssertEqual(bytes, profile.data)
            try Data(bytes.dropLast()).write(to: file)
            let loaded = try reopen()
            let restored = try XCTUnwrap(loaded.variants.first { $0.variantUUID == variant.variantUUID })
            XCTAssertThrowsError(try LCCAdjustment.current(on: restored))
            let lens = VariantProcessSettingsBuilder.makeSettings(for: restored).lensCorrection
            XCTAssertEqual(lens.lccProfileUUID, profile.id)
            XCTAssertNil(lens.lccColorCast)
            XCTAssertNil(lens.lccLightModel)
            XCTAssertNil(VariantProcessSettingsBuilder.makeBeforeSettings(for: restored).lensCorrection.lccProfileUUID)
        }
    }

    func testInvalidProfiles() throws {
        let data = try archive()
        for id in ["", ".", "..", "a/b", "a\\b", "a:b", "a\0b"] {
            XCTAssertThrowsError(try LCCAdjustment(id: id, displayName: "Studio", data: data))
        }
        XCTAssertThrowsError(try LCCAdjustment(displayName: "Studio", data: data, amount: .nan))
        XCTAssertThrowsError(try LCCAdjustment(displayName: "Studio", data: Data()))
    }

    func testOpeningACloneWithMatchingRowIDsDoesNotRedirectSidecars() throws {
        try withDocument(1) { folder, _, image, _ in
            let manager = DataCoreManager.shared
            let profile = try LCCAdjustment(displayName: "Studio", data: archive())
            let variant = try XCTUnwrap(image.variants.first)
            let db = try XCTUnwrap(manager.documentURL)
            manager.closeDatabase()
            let clone = folder.appendingPathComponent("Clone/Test.cocatalogdb")
            try FileManager.default.createDirectory(at: clone.deletingLastPathComponent(), withIntermediateDirectories: false)
            try FileManager.default.copyItem(at: db, to: clone)
            try manager.openDatabase(at: clone)
            XCTAssertTrue(try manager.reader().containsVariant(uuid: variant.variantUUID))
            XCTAssertThrowsError(try LCCAdjustment.apply(profile, to: variant))
            XCTAssertNil(try manager.reader().lccRegistration(name: profile.id))
            XCTAssertNil(try LCCAdjustment.current(on: variant))
        }
    }

    func testRollbackRestoresFilesAndRegistrationAfterSQLFailure() throws {
        try withDocument(0) { folder, original, image, reopen in
            let a = try XCTUnwrap(image.variants.first)
            let manager = DataCoreManager.shared
            let profile = try LCCAdjustment(displayName: "Studio", data: archive())
            XCTAssertEqual(sqlite3_exec(manager.db, """
                CREATE TRIGGER reject_lcc BEFORE UPDATE OF ZLENSLCC ON ZVARIANTLAYER
                BEGIN SELECT RAISE(ABORT, 'reject LCC'); END;
                """, nil, nil, nil), SQLITE_OK)
            XCTAssertThrowsError(try LCCAdjustment.apply(profile, to: a))
            XCTAssertNil(try manager.reader().lccRegistration(name: profile.id))
            XCTAssertNil(try NativeImageSettings.read(for: original))
            let directory = folder.appendingPathComponent("CaptureOne/Settings1674")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
            XCTAssertNil(try LCCAdjustment.current(on: a))
            XCTAssertNil(try LCCAdjustment.current(on: XCTUnwrap(reopen().variants.first)))
        }
    }

    func testEarlierExportStaysNeutralAndResetModesPersist() throws {
        try withDocument(0) { folder, original, image, reopen in
            let a = try XCTUnwrap(image.variants.first)
            let neutral = try XCTUnwrap(EIPVariantExport(variant: a))
            let profile = try LCCAdjustment(displayName: "Studio", data: archive(), color: false, uniform: true)
            try LCCAdjustment.apply(profile, to: a)
            let settings = VariantProcessSettingsBuilder.makeSettings(for: a).lensCorrection
            XCTAssertNil(settings.lccColorCast)
            XCTAssertNotNil(settings.lccLightModel)
            let output = folder.appendingPathComponent("before.eip")
            try neutral.write(original: original, to: output, iccURL: nil)
            let fields = try XCTUnwrap(NativeImageSettings.read(for: output)?.variants.first?.adjustments)
            XCTAssertNil(fields["ZLENSLCC"])
            XCTAssertNil(fields["ZLENSLCCBITMAPHASH"])
            COAdjustmentResetService.shared.reset(a, mode: .crop)
            XCTAssertEqual(try LCCAdjustment.current(on: a), profile)
            for mode in [COAdjustmentResetService.ResetMode.exceptGeometry, .all] {
                COAdjustmentResetService.shared.reset(a, mode: mode)
                let cleared = try reopen()
                XCTAssertNil(try LCCAdjustment.current(on: XCTUnwrap(cleared.variants.first { $0.variantUUID == a.variantUUID })))
                COUndoRedoManager.shared.undo(for: a)
                XCTAssertEqual(try LCCAdjustment.current(on: a), profile)
            }
        }
    }
}
