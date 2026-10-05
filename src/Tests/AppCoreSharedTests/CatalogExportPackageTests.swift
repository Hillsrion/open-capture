import AppCoreShared
import DataCore
import Darwin
import Foundation
import SQLite3
import XCTest

final class CatalogExportPackageTests: XCTestCase {
    private var root: URL!
    private var source: OpaquePointer?
    private let fm = FileManager.default
    private var sourceURL: URL { root.appendingPathComponent("Source.cosessiondb") }
    private var original: URL { root.appendingPathComponent("Capture/shot.nef") }
    private var mask: URL { root.appendingPathComponent("Capture/CaptureOne/Settings1674/shot.nef.comask") }
    private var target: URL { root.appendingPathComponent("Export.cocatalog") }
    private let originalBytes = Data([0, 1, 255, 7])
    private let maskBytes = Data([0, 255, 0, 3, 2, 1])

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("CatalogPackage-\(UUID().uuidString)").resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        source = try open(sourceURL)
        try execute(DatabaseSchema.createTablesQuery)
        try execute("""
            INSERT INTO ZDOCUMENTCONTENT (Z_PK,ZDOCUMENTTYPE,ZDOCUMENTUUID,ZROOTCOLLECTION) VALUES (9,0,'source-document',99);
            INSERT INTO ZCOLLECTION (Z_PK,Z_ENT,ZUUID,ZNAME,ZPARENT) VALUES (99,7,'root','root',NULL),(7,2,'album','Album',99);
            INSERT INTO ZPATHLOCATION (Z_PK,Z_ENT,ZISRELATIVE,ZMACROOT,ZRELATIVEPATH) VALUES (6,38,1,'','Capture');
            INSERT INTO ZIMAGE (Z_PK,Z_ENT,ZIMAGEUUID,ZIMAGELOCATION,ZIMAGEFILENAME,ZISINSIDECATALOG) VALUES (11,12,'source-image',6,'shot.nef',0);
            INSERT INTO ZVARIANT (Z_PK,Z_ENT,ZVARIANTUUID,ZIMAGE,ZDEFAULTLAYER) VALUES (100,15,'source-variant',11,200);
            INSERT INTO ZVARIANTLAYER (Z_PK,Z_ENT,ZVARIANT,ZMETADATA,ZEXPOSURE,ZMASKUUID) VALUES (200,18,100,300,2.5,NULL),(201,23,100,301,0.7,'native-mask');
            INSERT INTO ZVARIANTMETADATA (Z_PK,Z_ENT,ZLAYER,ZBASIC_RATING) VALUES (300,13,200,5),(301,13,201,3);
            INSERT INTO ZIMAGEINCOLLECTION (Z_PK,Z_ENT,ZCOLLECTION,ZIMAGE) VALUES (1,47,7,11);
            """)
        try write(originalBytes, to: original)
        try write(maskBytes, to: mask)
    }

    override func tearDownWithError() throws {
        sqlite3_close(source)
        source = nil
        try? fm.removeItem(at: root)
    }

    func testCopiesManagedOriginalAndOpaqueMaskThenPublishesReopenableCatalog() throws {
        let sourceBefore = try Data(contentsOf: sourceURL)
        var progress: [(Int, Int)] = []
        let result = try export(progress: { progress.append(($0, $1)) })
        XCTAssertEqual(result.copiedFileCount, 2)
        XCTAssertEqual(progress.map(\.0), [0, 1, 2])
        XCTAssertEqual(Set(progress.map(\.1)), [2])
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Originals/2026/10/04/0/shot.nef")), originalBytes)
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Adjustments/LAM/2026/10/04/0/shot.nef.comask")), maskBytes)
        XCTAssertEqual(try Data(contentsOf: sourceURL), sourceBefore)
        XCTAssertEqual(try Data(contentsOf: original), originalBytes)
        XCTAssertEqual(try Data(contentsOf: mask), maskBytes)
        XCTAssertNotEqual(result.transfer.variantUUIDs[100], "source-variant")
        let database = try open(result.databaseURL, readonly: true)
        defer { sqlite3_close(database) }
        let reader = DatabaseReader(database: database)
        let layers = try reader.fetchVariantLayerRows()
        XCTAssertEqual(layers.first { ($0["Z_ENT"] as? Int) == 23 }?["ZMASKUUID"] as? String, "native-mask")
        XCTAssertEqual(layers.first { ($0["Z_ENT"] as? Int) == 18 }?["ZEXPOSURE"] as? Double, 2.5)
        XCTAssertEqual(try reader.fetchVariantMetadataRows().count, 2)
        XCTAssertEqual(try reader.fetchImageRows().first?["ZSIDECARPATH"] as? String, "2026/10/04/0/shot.nef")
        try assertNoWorkspace()
        try execute("INSERT INTO ZDOCUMENTSETTING (Z_PK,ZSETTINGKEY,ZSETTINGVALUE) VALUES (2,'still-open','yes');")
    }

    func testReferencedOriginalStaysOutsidePackageButItsMaskIsCopied() throws {
        let before = try fm.contentsOfDirectory(atPath: original.deletingLastPathComponent().path).sorted()
        let result = try export(includeOriginals: false)
        XCTAssertEqual(result.copiedFileCount, 1)
        XCTAssertFalse(fm.fileExists(atPath: target.appendingPathComponent("Originals").path))
        XCTAssertEqual(try Data(contentsOf: original), originalBytes)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: original.deletingLastPathComponent().path).sorted(), before)
        let database = try open(result.databaseURL, readonly: true)
        defer { sqlite3_close(database) }
        XCTAssertEqual(try DatabaseReader(database: database).fetchImageRows().first?["ZISINSIDECATALOG"] as? Int, 0)
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Adjustments/LAM/2026/10/04/1/shot.nef.comask")), maskBytes)
    }

    func testMissingOriginalIsReportedAndNotCopiedWithItsDependentRows() throws {
        try fm.removeItem(at: original)
        let result = try export()
        XCTAssertEqual(result.missingOriginals, [original])
        XCTAssertEqual(result.copiedFileCount, 0)
        let database = try open(result.databaseURL, readonly: true)
        defer { sqlite3_close(database) }
        XCTAssertTrue(try DatabaseReader(database: database).fetchVariantLayerRows().isEmpty)
    }

    func testCancellationDuringCopyLeavesNeitherPackageNorWorkspace() throws {
        var cancel = false
        XCTAssertThrowsError(try export(cancelled: { cancel }, progress: { done, _ in if done == 1 { cancel = true } })) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        try assertNoWorkspace()
        XCTAssertEqual(try Data(contentsOf: original), originalBytes)
    }

    func testCancellationBeforeStartDoesNotCallResolverOrCreateFiles() throws {
        XCTAssertThrowsError(try CatalogExportPackage.export(from: source!, sourceDatabaseURL: sourceURL,
            scope: .collection(7), to: target, cancelled: { true }, resolveAssets: { _, _, _ in
                XCTFail("A cancelled operation must not resolve assets")
                throw CancellationError()
            })) { XCTAssertTrue($0 is CancellationError) }
        try assertNoWorkspace()
        XCTAssertFalse(fm.fileExists(atPath: target.path))
    }

    func testExistingPackageAndDanglingSymlinkAreNeverReplaced() throws {
        let marker = target.appendingPathComponent("keep.txt")
        try write(Data("existing".utf8), to: marker)
        XCTAssertThrowsError(try export())
        XCTAssertEqual(try Data(contentsOf: marker), Data("existing".utf8))
        try fm.removeItem(at: target)
        try fm.createSymbolicLink(at: target, withDestinationURL: root.appendingPathComponent("absent"))
        XCTAssertThrowsError(try export())
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: target.path), root.appendingPathComponent("absent").path)
        try assertNoWorkspace()
    }

    func testDestinationCreatedDuringCopyIsPreservedByExclusivePublication() throws {
        let marker = target.appendingPathComponent("keep.txt")
        XCTAssertThrowsError(try export(progress: { done, total in
            if done == total { try! self.write(Data("intervening".utf8), to: marker) }
        }))
        XCTAssertEqual(try Data(contentsOf: marker), Data("intervening".utf8))
        XCTAssertFalse(fm.fileExists(atPath: target.appendingPathComponent("Export.cocatalogdb").path))
        try assertNoWorkspace()
    }

    func testReplacedCopiedOrReferencedSourceIsDetectedBeforePublication() throws {
        for includeOriginals in [true, false] {
            XCTAssertThrowsError(try export(includeOriginals: includeOriginals, progress: { done, total in
                if done == total { try! self.write(Data([8, 9]), to: self.original) }
            }))
            XCTAssertFalse(fm.fileExists(atPath: target.path))
            try assertNoWorkspace()
            try write(originalBytes, to: original)
        }
    }

    func testAuxiliaryDisappearingAfterResolutionAbortsWithoutPartialCatalog() throws {
        XCTAssertThrowsError(try export(transform: { plan in
            try self.fm.removeItem(at: self.mask)
            return plan
        }))
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        try assertNoWorkspace()
    }

    func testAuxiliarySymlinkAndDirectoryAreRejectedAtCopyTime() throws {
        for directory in [false, true] {
            XCTAssertThrowsError(try export(transform: { plan in
                try self.fm.removeItem(at: self.mask)
                if directory { try self.fm.createDirectory(at: self.mask, withIntermediateDirectories: false) }
                else { try self.fm.createSymbolicLink(at: self.mask, withDestinationURL: self.original) }
                return plan
            }))
            XCTAssertFalse(fm.fileExists(atPath: target.path))
            try assertNoWorkspace()
            try fm.removeItem(at: mask)
            try write(maskBytes, to: mask)
        }
    }

    func testUnsafeAndConflictingDestinationsFailWithoutPublishing() throws {
        for path in ["../escape", "/absolute", "Adjustments//mask", "Export.cocatalogdb", "Export.cocatalogdb-wal/x"] {
            XCTAssertThrowsError(try export(transform: { plan in
                CatalogExportPackage.Plan(originals: plan.originals, auxiliaries: [.init(sourceURL: self.mask, relativePath: path)])
            }))
            try assertNoWorkspace()
            XCTAssertFalse(fm.fileExists(atPath: target.path))
        }
        for path in ["Adjustments/LAM/2026/10/04/0/SHOT.NEF.COMASK", "Adjustments/LAM/2026/10/04/0/shot.nef.comask/child"] {
            XCTAssertThrowsError(try export(transform: { plan in
                .init(originals: plan.originals, auxiliaries: plan.auxiliaries + [.init(sourceURL: self.original, relativePath: path)])
            }))
            try assertNoWorkspace()
        }
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("escape").path))
    }

    func testSharedProfileSourceIsCopiedOnlyOnce() throws {
        let result = try export(transform: { plan in
            .init(originals: plan.originals, auxiliaries: plan.auxiliaries + plan.auxiliaries, maskPolicy: plan.maskPolicy)
        })
        XCTAssertEqual(result.copiedFileCount, 2)
    }

    func testSQLTransferFailureAfterCopyRemovesPrivateFilesAndPreservesSource() throws {
        try execute("CREATE TABLE ZUNKNOWNRELATION (Z_PK INTEGER); INSERT INTO ZUNKNOWNRELATION VALUES (1);")
        let before = try Data(contentsOf: sourceURL)
        XCTAssertThrowsError(try export())
        XCTAssertEqual(try Data(contentsOf: sourceURL), before)
        XCTAssertEqual(try Data(contentsOf: mask), maskBytes)
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        try assertNoWorkspace()
    }

    func testNativeSettingsCacheFocusAndOptionalXMPCopyUseFinalOriginalName() throws {
        let settings = original.deletingLastPathComponent().appendingPathComponent("CaptureOne/Settings1674/shot.nef.cos")
        let proxy = original.deletingLastPathComponent().appendingPathComponent("CaptureOne/Cache/Proxies/shot.nef.cop")
        let focus = proxy.deletingLastPathComponent().appendingPathComponent("shot.nef.cof")
        let xmp = original.deletingLastPathComponent().appendingPathComponent("shot.XMP")
        for url in [settings, proxy, focus, xmp] { try write(Data(url.lastPathComponent.utf8), to: url) }
        let result = try export(options: CatalogExportAuxiliaries.Options.nativeDefault.union(.sidecars))
        XCTAssertEqual(result.copiedFileCount, 6)
        for (sourceURL, path) in [
            (settings, "Originals/2026/10/04/0/CaptureOne/Settings1674/shot.nef.cos"),
            (proxy, "Cache/Previews/2026/10/04/0/shot.nef.cop"),
            (focus, "Cache/Previews/2026/10/04/0/shot.nef/shot.nef.cof"),
            (xmp, "Originals/2026/10/04/0/shot.XMP")
        ] {
            XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent(path)), try Data(contentsOf: sourceURL))
        }
    }

    func testUnresolvedProfileReferencesCannotSilentlyLoseNativeProfiles() throws {
        try execute("UPDATE ZVARIANTLAYER SET ZICCPROFILE='native-opaque-profile' WHERE Z_PK=200;")
        XCTAssertThrowsError(try export())
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        try assertNoWorkspace()
        // A native resolver can certify a built-in application profile: it requires no file.
        let result = try export(profilesVerified: [11])
        XCTAssertEqual(result.copiedFileCount, 2)
    }

    func testResolvedExactProfilesKeepSQLReferencesAndCopiedCatalogNamesConsistent() throws {
        let lens = CatalogExportProfiles.LCC(storedKey: "Native Lens", displayName: "Native Lens")
        let color = CatalogExportProfiles.ICC(storedKey: "Native Color.icm", profileFilename: "Native Color.icm",
                                             profileExtension: "icm", isAppBundleProfile: false)
        let lcc = mask.deletingLastPathComponent().appendingPathComponent("shot.nef.Native Lens.lcc")
        let icc = mask.deletingLastPathComponent().appendingPathComponent("shot.nef.Native Color.icm")
        try write(Data([8, 7, 6]), to: lcc)
        try write(Data([9, 8, 7]), to: icc)
        try execute("UPDATE ZVARIANTLAYER SET ZMASKUUID=NULL; UPDATE ZVARIANTLAYER SET ZLENSLCC='Native Lens',ZICCPROFILE='Native Color.icm' WHERE Z_PK=200;")
        let sourceBytes = try Data(contentsOf: sourceURL)
        let result = try exportResolvedProfiles(lens: lens, color: color)
        XCTAssertEqual(result.copiedFileCount, 3)
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Adjustments/LCC/Native Lens.lcc")), Data([8, 7, 6]))
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Adjustments/ICC/Native Color.icm")), Data([9, 8, 7]))
        let reopened = try open(result.databaseURL, readonly: true)
        let layer = try XCTUnwrap(try DatabaseReader(database: reopened).fetchVariantLayerRows()
            .first { ($0["Z_PK"] as? Int) == result.transfer.layerIDs[200] })
        sqlite3_close(reopened)
        XCTAssertEqual(layer["ZLENSLCC"] as? String, lens.storedKey)
        XCTAssertEqual(layer["ZICCPROFILE"] as? String, color.storedKey)
        XCTAssertEqual(try Data(contentsOf: sourceURL), sourceBytes)
        XCTAssertEqual(try Data(contentsOf: lcc), Data([8, 7, 6]))
    }

    func testProfileDestinationRenameRequiresRebindingAndDoesNotPublishPartialPackage() throws {
        try execute("UPDATE ZVARIANTLAYER SET ZMASKUUID=NULL; UPDATE ZVARIANTLAYER SET ZLENSLCC='stored-lens' WHERE Z_PK=200;")
        let sourceBytes = try Data(contentsOf: sourceURL)
        let lens = CatalogExportProfiles.LCC(storedKey: "stored-lens", displayName: "Different Destination")
        XCTAssertThrowsError(try exportResolvedProfiles(lens: lens)) { error in
            XCTAssertEqual(error as? CatalogExportProfiles.ResolutionError,
                           .requiresDestinationRebinding(layer: 200, key: "ZLENSLCC"))
        }
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        XCTAssertEqual(try Data(contentsOf: sourceURL), sourceBytes)
        try assertNoWorkspace()
    }

    private func exportResolvedProfiles(lens: CatalogExportProfiles.LCC,
                                        color: CatalogExportProfiles.ICC? = nil) throws -> CatalogExportPackage.Result {
        try CatalogExportPackage.export(from: source!, sourceDatabaseURL: sourceURL, scope: .collection(7), to: target) { _, graph, finalURL in
            let locations = try CatalogExportPathPlanner.plan(originals: Dictionary(uniqueKeysWithValues:
                graph.originals.map { ($0.imageRowID, .init(sourceURL: $0.sourceURL, shouldCopy: $0.shouldCopy)) }),
                finalPackageURL: finalURL, date: Date(timeIntervalSince1970: 1_700_000_000))
            let profiles = try CatalogExportProfiles.resolve(graph: graph,
                sources: [11: .session(captureOneFolderURL: self.original.deletingLastPathComponent().appendingPathComponent("CaptureOne"),
                                      settingsFoldersByPriority: ["Settings1674"], assumesExistence: true)],
                nativeKeysByLayer: [200: .init(lcc: lens, icc: color)])
            return try CatalogExportAssets.plan(graph: graph, originals: locations, inventories: profiles.inventories,
                profileDestinations: profiles.profileDestinations, profilesVerifiedForImages: profiles.profilesVerifiedForImages)
        }
    }

    func testExplicitNativeProfileNamesAreCopiedWithoutGuessingAdjacentPrefixNames() throws {
        let lcc = mask.deletingLastPathComponent().appendingPathComponent("shot.nef-camera.lcc")
        let icc = mask.deletingLastPathComponent().appendingPathComponent("shot.nef-camera.icm")
        try write(Data([8, 7, 6]), to: lcc)
        try write(Data([9, 8, 7]), to: icc)
        try execute("UPDATE ZVARIANTLAYER SET ZLENSLCC='native-lcc',ZICCPROFILE='native-icc' WHERE Z_PK=200;")
        XCTAssertThrowsError(try export(options: [.masks, .lccs, .iccs], profilesVerified: [11]))
        // Source resolution alone cannot certify differently named destination files.
        XCTAssertThrowsError(try export(options: [.masks, .lccs, .iccs],
            profileDestinations: [lcc: "Adjustments/LCC/Native Display Name.lcc", icc: "Adjustments/ICC/Native Profile.icm"],
            profilesVerified: [11]))
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        try assertNoWorkspace()
        try execute("UPDATE ZVARIANTLAYER SET ZLENSLCC='Native Display Name',ZICCPROFILE='Native Profile.icm' WHERE Z_PK=200;")
        let result = try export(options: [.masks, .lccs, .iccs],
            profileDestinations: [lcc: "Adjustments/LCC/Native Display Name.lcc", icc: "Adjustments/ICC/Native Profile.icm"],
            profilesVerified: [11])
        XCTAssertEqual(result.copiedFileCount, 4)
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Adjustments/LCC/Native Display Name.lcc")), Data([8, 7, 6]))
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Adjustments/ICC/Native Profile.icm")), Data([9, 8, 7]))
    }

    func testICCOnlyDestinationMismatchCannotPublishThroughManualCertification() throws {
        let icc = mask.deletingLastPathComponent().appendingPathComponent("shot.nef-camera.icm")
        try write(Data([9, 8, 7]), to: icc)
        try execute("UPDATE ZVARIANTLAYER SET ZICCPROFILE='stored-profile.icm' WHERE Z_PK=200;")
        XCTAssertThrowsError(try export(options: [.masks, .iccs],
            profileDestinations: [icc: "Adjustments/ICC/Different Name.icm"], profilesVerified: [11]))
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        try assertNoWorkspace()
    }

    func testInternalLayerWithoutBackPointerUsesItsVariantForwardReference() throws {
        try execute("UPDATE ZVARIANTLAYER SET ZVARIANT=NULL WHERE Z_PK=200;")
        XCTAssertEqual(try export().transfer.layerIDs.count, 2)
    }

    func testRetouchOnlyMasksAreRequiredEvenWithoutAnyLocalLayerMask() throws {
        try createRetouchOnlyFace()
        XCTAssertThrowsError(try export(options: []))
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        try assertNoWorkspace()
        try fm.removeItem(at: mask)
        XCTAssertThrowsError(try export())
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        try assertNoWorkspace()
    }

    func testRetouchOnlyMaskAndSeparateFaceRowsSurviveManagedAndReferencedPackages() throws {
        try createRetouchOnlyFace()
        for copy in [true, false] {
            let result = try export(includeOriginals: copy)
            XCTAssertEqual(result.transfer.retouchingLayerIDs, [50: 1])
            let sidecar = copy ? "2026/10/04/0/shot.nef" : "2026/10/04/1/shot.nef"
            XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Adjustments/LAM/\(sidecar).comask")), maskBytes)
            let reopened = try open(result.databaseURL, readonly: true)
            let graph = try CatalogExportGraph.read(reader: DatabaseReader(database: reopened),
                sourceDatabaseURL: result.databaseURL, scope: .folder(copy ? target.appendingPathComponent("Originals") : original.deletingLastPathComponent()),
                includeSubfolders: true, includeReferencedOriginals: false)
            sqlite3_close(reopened)
            XCTAssertEqual(graph.retouchingLayers.count, 1)
            XCTAssertEqual(graph.retouchingLayers.first?["ZVARIANT"] as? Int, result.transfer.variantIDs[100])
            XCTAssertEqual(graph.retouchingLayers.first?["ZEYEBRIGHTLEFTIRISMASKUUID"] as? String, "retouch-eye-mask")
            XCTAssertEqual(try Data(contentsOf: mask), maskBytes)
            try fm.removeItem(at: target)
        }
    }

    func testRetouchWithoutMaskReferencesDoesNotRequireOrInventAMaskFile() throws {
        try createRetouchOnlyFace()
        try execute("UPDATE ZRETOUCHINGLAYER SET ZEYEBRIGHTLEFTIRISMASKUUID=NULL;")
        try fm.removeItem(at: mask)
        let result = try export()
        XCTAssertEqual(result.copiedFileCount, 1)
        XCTAssertEqual(result.transfer.retouchingLayerIDs.count, 1)
    }

    private func createRetouchOnlyFace() throws {
        try execute("""
            UPDATE ZVARIANTLAYER SET ZMASKUUID=NULL;
            CREATE TABLE ZRETOUCHINGLAYER (Z_PK INTEGER PRIMARY KEY,ZVARIANT INTEGER NOT NULL,ZFACE TEXT,
              ZBLEMISHREMOVALMASKUUID TEXT,ZEYEBRIGHTLEFTIRISMASKUUID TEXT,ZOPACITY FLOAT,
              FOREIGN KEY(ZVARIANT) REFERENCES ZVARIANT(Z_PK));
            INSERT INTO ZRETOUCHINGLAYER VALUES (50,100,'native-face',NULL,'retouch-eye-mask',0.5);
            """)
    }

    func testCancellationInsideLargeOriginalCopyCleansPartialFile() throws {
        try write(Data(repeating: 7, count: 4 * 1024 * 1024), to: original)
        var checks = 0
        XCTAssertThrowsError(try export(cancelled: {
            checks += 1
            return checks >= 6
        })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        try assertNoWorkspace()
        XCTAssertEqual(try Data(contentsOf: original).count, 4 * 1024 * 1024)
    }

    func testCopyRetainsExtendedMetadataPermissionsAndModificationDate() throws {
        let value = Data([0, 4, 5, 255])
        let name = "org.openc1.export-test"
        XCTAssertEqual(value.withUnsafeBytes { setxattr(original.path, name, $0.baseAddress, $0.count, 0, 0) }, 0)
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        try fm.setAttributes([.posixPermissions: 0o440, .modificationDate: date], ofItemAtPath: original.path)
        _ = try export()
        let copied = target.appendingPathComponent("Originals/2026/10/04/0/shot.nef")
        var bytes = [UInt8](repeating: 0, count: value.count)
        XCTAssertEqual(bytes.withUnsafeMutableBytes { getxattr(copied.path, name, $0.baseAddress, $0.count, 0, 0) }, value.count)
        XCTAssertEqual(Data(bytes), value)
        let attributes = try fm.attributesOfItem(atPath: copied.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o440)
        XCTAssertEqual(attributes[.modificationDate] as? Date, date)
    }

    func testDuplicateOriginalNamesKeepDistinctBytesMasksAndNativeSidecarPaths() throws {
        let second = root.appendingPathComponent("Selects/shot.nef")
        let secondMask = second.deletingLastPathComponent().appendingPathComponent("CaptureOne/Settings1674/shot.nef.comask")
        try write(Data([9, 10]), to: second)
        try write(Data([11, 12]), to: secondMask)
        try execute("""
            INSERT INTO ZPATHLOCATION (Z_PK,Z_ENT,ZISRELATIVE,ZMACROOT,ZRELATIVEPATH) VALUES (8,38,1,'','Selects');
            INSERT INTO ZIMAGE (Z_PK,Z_ENT,ZIMAGEUUID,ZIMAGELOCATION,ZIMAGEFILENAME,ZISINSIDECATALOG) VALUES (22,12,'second-image',8,'shot.nef',0);
            INSERT INTO ZVARIANT (Z_PK,Z_ENT,ZVARIANTUUID,ZIMAGE,ZDEFAULTLAYER) VALUES (101,15,'second-variant',22,202);
            INSERT INTO ZVARIANTLAYER (Z_PK,Z_ENT,ZVARIANT,ZMETADATA,ZMASKUUID) VALUES (202,18,101,302,NULL),(203,23,101,303,'second-mask');
            INSERT INTO ZVARIANTMETADATA (Z_PK,Z_ENT,ZLAYER) VALUES (302,13,202),(303,13,203);
            INSERT INTO ZIMAGEINCOLLECTION (Z_PK,Z_ENT,ZCOLLECTION,ZIMAGE) VALUES (2,47,7,22);
            """)
        for copy in [true, false] {
            let result = try export(includeOriginals: copy)
            XCTAssertEqual(result.copiedFileCount, copy ? 4 : 2)
            let firstPath = copy ? "2026/10/04/0/shot.nef" : "2026/10/04/1/shot.nef"
            let secondPath = copy ? "2026/10/04/0/shot 1.nef" : "2026/10/04/2/shot.nef"
            XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Adjustments/LAM/\(firstPath).comask")), maskBytes)
            XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Adjustments/LAM/\(secondPath).comask")), Data([11, 12]))
            if copy {
                XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Originals/\(firstPath)")), originalBytes)
                XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Originals/\(secondPath)")), Data([9, 10]))
            }
            let database = try open(result.databaseURL, readonly: true)
            let rows = try DatabaseReader(database: database).fetchImageRows()
            sqlite3_close(database)
            XCTAssertEqual(Set(rows.compactMap { $0["ZSIDECARPATH"] as? String }), [firstPath, secondPath])
            XCTAssertEqual(try Data(contentsOf: second), Data([9, 10]))
            try fm.removeItem(at: target)
        }
    }

    func testDestinationParentReplacementNeverCleansUnownedReplacementWorkspace() throws {
        let moved = root.appendingPathExtension("moved")
        defer { try? fm.removeItem(at: moved) }
        var workspaceName: String?
        XCTAssertThrowsError(try export(progress: { done, total in
            guard done == total else { return }
            workspaceName = try! self.fm.contentsOfDirectory(atPath: self.root.path).first { $0.hasPrefix(".capture-export-") }
            try! self.fm.moveItem(at: self.root, to: moved)
            try! self.fm.createDirectory(at: self.root, withIntermediateDirectories: true)
            try! self.write(Data("unowned".utf8), to: self.root.appendingPathComponent(workspaceName!).appendingPathComponent("keep.txt"))
        }))
        let name = try XCTUnwrap(workspaceName)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(name).appendingPathComponent("keep.txt")), Data("unowned".utf8))
        XCTAssertFalse(fm.fileExists(atPath: moved.appendingPathComponent(name).path))
        XCTAssertFalse(fm.fileExists(atPath: target.path))
    }

    private func export(includeOriginals: Bool = true, cancelled: () -> Bool = { false },
                        progress: (Int, Int) -> Void = { _, _ in },
                        options: CatalogExportAuxiliaries.Options = .masks,
                        profileDestinations: [URL: String] = [:], profilesVerified: Set<Int> = [],
                        transform: (CatalogExportPackage.Plan) throws -> CatalogExportPackage.Plan = { $0 }) throws -> CatalogExportPackage.Result {
        try CatalogExportPackage.export(from: source!, sourceDatabaseURL: sourceURL, scope: .collection(7),
            to: target, includeReferencedOriginals: includeOriginals, cancelled: cancelled, progress: progress) { _, graph, finalURL in
            let date = ISO8601DateFormatter().date(from: "2026-10-04T12:00:00Z")!
            let locations = try CatalogExportPathPlanner.plan(originals: Dictionary(uniqueKeysWithValues:
                graph.originals.map { ($0.imageRowID, .init(sourceURL: $0.sourceURL, shouldCopy: $0.shouldCopy)) }),
                finalPackageURL: finalURL, date: date)
            var inventories: [Int: CatalogExportAuxiliaries.Inventory] = [:]
            for image in graph.originals {
                inventories[image.imageRowID] = try CatalogExportAuxiliaries.inventory(originalURL: image.sourceURL, source: .session(),
                    options: options, requiresMask: false)
            }
            return try transform(CatalogExportAssets.plan(graph: graph, originals: locations, inventories: inventories,
                profileDestinations: profileDestinations, profilesVerifiedForImages: profilesVerified, maskPolicy: .preserveOpaque))
        }
    }

    private func assertNoWorkspace(file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".capture-export-") }.isEmpty, file: file, line: line)
    }

    private func write(_ data: Data, to url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(source, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "PackageTests", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(source))])
        }
    }

    private func open(_ url: URL, readonly: Bool = false) throws -> OpaquePointer {
        var database: OpaquePointer?
        let flags = readonly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(url.path, &database, flags, nil) == SQLITE_OK, let database else {
            throw NSError(domain: "PackageTests", code: 2)
        }
        return database
    }
}
