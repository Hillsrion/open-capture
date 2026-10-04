import AppCoreShared
import DataCore
import Foundation
import SQLite3
import XCTest

final class CatalogExportDatabaseTests: XCTestCase {
    private var root: URL!
    private var source: OpaquePointer?
    private var destination: OpaquePointer?
    private var sourceURL: URL { root.appendingPathComponent("Source.cosessiondb") }
    private var catalogURL: URL { root.appendingPathComponent("Export.cocatalog") }
    private var destinationURL: URL { catalogURL.appendingPathComponent("Export.cocatalogdb") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("CatalogTransfer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: catalogURL, withIntermediateDirectories: true)
        source = try open(sourceURL)
        destination = try open(destinationURL)
        try execute(source, DatabaseSchema.createTablesQuery)
        try execute(source, """
            ALTER TABLE ZDOCUMENTCONTENT ADD COLUMN ZDATEMODIFIED FLOAT;
            ALTER TABLE ZCOLLECTION ADD COLUMN ZSEARCHCRITERIA VARCHAR;
            ALTER TABLE ZCOLLECTION ADD COLUMN ZDOCUMENT INTEGER;
            ALTER TABLE ZVARIANTLAYER ADD COLUMN ZOPAQUEDATA BLOB;
            ALTER TABLE ZVARIANTLAYER ADD COLUMN ZOPAQUETEXT VARCHAR;
            ALTER TABLE ZVARIANTLAYER ADD COLUMN ZNULLDEFAULT INTEGER DEFAULT 99;
            CREATE TABLE ZIMAGEINCOLLECTIONPROPERTIES (Z_PK INTEGER PRIMARY KEY,Z_ENT INTEGER,ZIMAGE INTEGER,ZCOLLECTION INTEGER,ZMANUALSORTINDEX INTEGER);
            CREATE TABLE ZCAPTUREPILOT (Z_PK INTEGER PRIMARY KEY,ZPASSWORD TEXT);
            CREATE TABLE ZPROCESSHISTORY (Z_PK INTEGER PRIMARY KEY,ZVARIANT INTEGER,ZURL TEXT);
            INSERT INTO ZDOCUMENTCONTENT (Z_PK,ZDOCUMENTTYPE,ZDOCUMENTUUID,ZROOTCOLLECTION,ZSELECTEDCOLLECTION)
              VALUES (9,0,'source-identity',99,700);
            INSERT INTO ZCOLLECTION (Z_PK,Z_ENT,ZUUID,ZNAME,ZPARENT,ZCAPTURECOLLECTION,ZSORTORDER,ZSEARCHCRITERIA)
              VALUES (99,7,'source-root','root',NULL,800,'date',NULL),
                     (400,7,'source-project','Project',99,800,'rating','project-search'),
                     (700,2,'source-album','Album',400,NULL,'rating','album-search'),
                     (800,3,'source-capture','Capture',NULL,NULL,'date',NULL),
                     (900,2,'outside','Other Album',99,NULL,'filename',NULL);
            INSERT INTO ZPATHLOCATION (Z_PK,Z_ENT,ZISRELATIVE,ZMACROOT,ZRELATIVEPATH)
              VALUES (60,38,1,'','Capture'),(70,38,1,'','Selects');
            INSERT INTO ZIMAGE (Z_PK,Z_ENT,ZIMAGEUUID,ZIMAGELOCATION,ZIMAGEFILENAME,ZISINSIDECATALOG,ZINDEX)
              VALUES (11,12,'source-image',60,'frame.nef',0,0),(22,12,'outside-image',70,'frame.nef',0,1);
            INSERT INTO ZVARIANT (Z_PK,Z_ENT,ZVARIANTUUID,ZIMAGE,ZINDEX,ZDEFAULTLAYER,ZADJUSTMENTLAYER,ZCOMBINEDSETTINGS)
              VALUES (100,15,'source-variant',11,0,200,201,202),
                     (101,15,'other-source-variant',11,1,203,NULL,NULL),
                     (900,15,'outside-variant',22,0,900,NULL,NULL);
            INSERT INTO ZVARIANTLAYER (Z_PK,Z_ENT,ZVARIANT,ZMETADATA,ZINDEX,ZEXPOSURE,ZMASKUUID,ZOPAQUEDATA,ZOPAQUETEXT,ZNULLDEFAULT)
              VALUES (200,18,100,300,0,2.5,NULL,X'00FF',CAST(X'FF0061' AS TEXT),NULL),
                     (201,17,100,301,1,NULL,NULL,NULL,NULL,NULL),
                     (202,20,100,302,2,NULL,NULL,X'',NULL,NULL),
                     (203,18,101,303,0,1.5,NULL,NULL,NULL,NULL),
                     (204,23,101,304,1,0.7,'opaque-native-mask',X'CAFE','native-payload',NULL),
                     (900,18,900,900,0,8,NULL,X'FEED','outside',NULL);
            INSERT INTO ZVARIANTMETADATA (Z_PK,Z_ENT,ZLAYER,ZBASIC_RATING,ZCONTENT_KEYWORDS,ZCONTACT_CREATOR)
              VALUES (300,13,200,5,'raw native keywords','Photo Author'),(301,13,201,0,NULL,NULL),
                     (302,13,202,0,NULL,NULL),(303,13,203,4,NULL,NULL),(304,13,204,3,NULL,NULL),
                     (900,13,900,1,'outside keywords','outside author');
            INSERT INTO ZVARIANTINCOLLECTION (Z_PK,Z_ENT,ZCOLLECTION,ZVARIANT) VALUES (111,48,700,100),(900,48,900,900);
            INSERT INTO ZIMAGEINCOLLECTION (Z_PK,Z_ENT,ZCOLLECTION,ZIMAGE) VALUES (111,47,700,11),(900,47,900,22);
            INSERT INTO ZIMAGEINCOLLECTIONPROPERTIES (Z_PK,Z_ENT,ZIMAGE,ZCOLLECTION,ZMANUALSORTINDEX)
              VALUES (1000,41,11,700,128),(1001,41,22,900,256);
            INSERT INTO ZCAPTUREPILOT VALUES (1,'private source credentials');
            INSERT INTO ZPROCESSHISTORY VALUES (1,100,'private output history');
            INSERT INTO ZDOCUMENTSETTING (Z_PK,ZSETTINGKEY,ZSETTINGVALUE) VALUES (1,'private-path','source-only');
            """)
        for folder in ["Capture", "Selects"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
            try Data([1, 2, 3]).write(to: root.appendingPathComponent("\(folder)/frame.nef"))
        }
    }

    override func tearDownWithError() throws {
        sqlite3_close(source)
        sqlite3_close(destination)
        source = nil
        destination = nil
        try? FileManager.default.removeItem(at: root)
    }

    func testCreatesIndependentNativeCatalogWithScopedRowsAndRemappedGraph() throws {
        let before = try scalar(source, "SELECT group_concat(ZVARIANTUUID) FROM ZVARIANT;")
        let transfer = try transfer()
        XCTAssertNotEqual(transfer.documentUUID, "source-identity")
        XCTAssertNotEqual(transfer.imageUUIDs[11], "source-image")
        XCTAssertNotEqual(transfer.variantUUIDs[100], "source-variant")
        XCTAssertEqual(transfer.imageIDs, [11: 1])
        XCTAssertEqual(transfer.variantIDs, [100: 1, 101: 2])
        let reader = DatabaseReader(database: destination)
        XCTAssertEqual(try reader.fetchSessionInfo()["ZDOCUMENTTYPE"] as? Int, 1)
        XCTAssertEqual(try reader.fetchImageRows().count, 1)
        XCTAssertEqual(try reader.fetchVariantRows().count, 2)
        XCTAssertEqual(try reader.fetchVariantLayerRows().count, 5)
        XCTAssertEqual(try reader.fetchVariantMetadataRows().count, 5)
        let variant = try XCTUnwrap(try reader.fetchVariantRows().first)
        XCTAssertEqual(variant["ZIMAGE"] as? Int, transfer.imageIDs[11])
        XCTAssertEqual(variant["ZDEFAULTLAYER"] as? Int, transfer.layerIDs[200])
        let layer = try XCTUnwrap(try reader.fetchVariantLayerRows().first { ($0["Z_PK"] as? Int) == transfer.layerIDs[200] })
        XCTAssertEqual(layer["ZMETADATA"] as? Int, transfer.metadataIDs[300])
        XCTAssertEqual(layer["ZEXPOSURE"] as? Double, 2.5)
        XCTAssertEqual(try scalar(destination, "PRAGMA integrity_check;"), "ok")
        XCTAssertEqual(try scalar(destination, "SELECT COUNT(*) FROM ZCAPTUREPILOT;"), "0")
        XCTAssertEqual(try scalar(destination, "SELECT COUNT(*) FROM ZPROCESSHISTORY;"), "0")
        XCTAssertEqual(try scalar(destination, "SELECT COUNT(*) FROM ZDOCUMENTSETTING;"), "0")
        XCTAssertEqual(try scalar(source, "SELECT group_concat(ZVARIANTUUID) FROM ZVARIANT;"), before)
        XCTAssertEqual(try scalar(source, "SELECT ZDOCUMENTUUID FROM ZDOCUMENTCONTENT;"), "source-identity")
        try execute(source, "UPDATE ZVARIANTLAYER SET ZEXPOSURE=6 WHERE Z_PK=200;")
        XCTAssertEqual(try scalar(destination, "SELECT ZEXPOSURE FROM ZVARIANTLAYER WHERE Z_PK=\(transfer.layerIDs[200]!);"), "2.5")
    }

    func testCopiesExactOpaqueBytesNullAndEmptyBlobWithoutEngineDefaults() throws {
        let result = try transfer()
        let id = try XCTUnwrap(result.layerIDs[200])
        XCTAssertEqual(try scalar(destination, "SELECT hex(ZOPAQUEDATA) FROM ZVARIANTLAYER WHERE Z_PK=\(id);"), "00FF")
        XCTAssertEqual(try scalar(destination, "SELECT hex(ZOPAQUETEXT) FROM ZVARIANTLAYER WHERE Z_PK=\(id);"), "FF0061")
        XCTAssertEqual(try scalar(destination, "SELECT typeof(ZOPAQUETEXT) FROM ZVARIANTLAYER WHERE Z_PK=\(id);"), "text")
        XCTAssertEqual(try scalar(destination, "SELECT typeof(ZNULLDEFAULT) FROM ZVARIANTLAYER WHERE Z_PK=\(id);"), "null")
        XCTAssertEqual(try scalar(destination, "SELECT typeof(ZOPAQUEDATA) FROM ZVARIANTLAYER WHERE Z_PK=\(result.layerIDs[202]!);"), "blob")
        XCTAssertEqual(try scalar(destination, "SELECT length(ZOPAQUEDATA) FROM ZVARIANTLAYER WHERE Z_PK=\(result.layerIDs[202]!);"), "0")
        XCTAssertEqual(try scalar(destination, "SELECT ZMASKUUID FROM ZVARIANTLAYER WHERE Z_PK=\(result.layerIDs[204]!);"), "opaque-native-mask")
    }

    func testSeparateRetouchFacesTransferAllVariantsWithRemappedOwnersAndExactPayloads() throws {
        try execute(source, """
            CREATE TABLE ZRETOUCHINGLAYER (Z_PK INTEGER PRIMARY KEY,Z_ENT INTEGER,ZVARIANT INTEGER NOT NULL,
              ZFACE TEXT,ZBLEMISHREMOVALMASKUUID TEXT,ZBLEMISHREMOVALMASKCROP TEXT,
              ZBLEMISHREMOVALAMOUNT FLOAT,ZOPACITY FLOAT,ZSKINEVENINGMASKUUID TEXT,
              ZEYEBRIGHTLEFTIRISMASKUUID TEXT,ZEYEBRIGHTRIGHTSCLERAMASKUUID TEXT,
              ZINCLUDENECKINBLEMISHREMOVAL BOOLEAN,ZOPAQUE BLOB,ZOPAQUETEXT TEXT,
              FOREIGN KEY(ZVARIANT) REFERENCES ZVARIANT(Z_PK));
            INSERT INTO ZRETOUCHINGLAYER VALUES (50,NULL,100,CAST(X'FF0061' AS TEXT),'blemish','{{1,2},{3,4}}',
              0.6,0.35,'skin','left-iris','right-sclera',1,X'00FF',CAST(X'FE0062' AS TEXT)),
              (60,NULL,101,NULL,NULL,NULL,NULL,0.7,NULL,NULL,NULL,NULL,X'',NULL),
              (70,NULL,900,'outside','outside-mask',NULL,1,1,NULL,NULL,NULL,0,X'FEED','outside');
            """)
        let before = try scalar(source, "SELECT group_concat(ZVARIANT) FROM ZRETOUCHINGLAYER ORDER BY Z_PK;")
        let result = try transfer()
        XCTAssertEqual(result.retouchingLayerIDs, [50: 1, 60: 2])
        XCTAssertEqual(try scalar(destination, "SELECT COUNT(*) FROM ZRETOUCHINGLAYER;"), "2")
        XCTAssertEqual(try scalar(destination, "SELECT ZVARIANT FROM ZRETOUCHINGLAYER WHERE Z_PK=1;"), "1")
        XCTAssertEqual(try scalar(destination, "SELECT ZVARIANT FROM ZRETOUCHINGLAYER WHERE Z_PK=2;"), "2")
        XCTAssertEqual(try scalar(destination, "SELECT hex(ZFACE) FROM ZRETOUCHINGLAYER WHERE Z_PK=1;"), "FF0061")
        XCTAssertEqual(try scalar(destination, "SELECT hex(ZOPAQUETEXT) FROM ZRETOUCHINGLAYER WHERE Z_PK=1;"), "FE0062")
        XCTAssertEqual(try scalar(destination, "SELECT hex(ZOPAQUE) FROM ZRETOUCHINGLAYER WHERE Z_PK=1;"), "00FF")
        XCTAssertEqual(try scalar(destination, "SELECT typeof(ZOPAQUE) FROM ZRETOUCHINGLAYER WHERE Z_PK=2;"), "blob")
        XCTAssertEqual(try scalar(destination, "SELECT length(ZOPAQUE) FROM ZRETOUCHINGLAYER WHERE Z_PK=2;"), "0")
        XCTAssertEqual(try scalar(destination, "SELECT typeof(ZFACE) FROM ZRETOUCHINGLAYER WHERE Z_PK=2;"), "null")
        XCTAssertEqual(try scalar(destination, "SELECT ZBLEMISHREMOVALMASKCROP FROM ZRETOUCHINGLAYER WHERE Z_PK=1;"), "{{1,2},{3,4}}")
        XCTAssertEqual(try scalar(destination, "SELECT ZOPACITY FROM ZRETOUCHINGLAYER WHERE Z_PK=1;"), "0.35")
        XCTAssertEqual(try scalar(destination, "SELECT ZSKINEVENINGMASKUUID FROM ZRETOUCHINGLAYER WHERE Z_PK=1;"), "skin")
        XCTAssertEqual(try scalar(destination, "SELECT ZEYEBRIGHTRIGHTSCLERAMASKUUID FROM ZRETOUCHINGLAYER WHERE Z_PK=1;"), "right-sclera")
        XCTAssertEqual(try scalar(destination, "SELECT group_concat(ZFACE) FROM ZRETOUCHINGLAYER WHERE ZFACE='outside';"), nil)
        XCTAssertNil(try scalar(destination, "PRAGMA foreign_key_check;"))
        XCTAssertEqual(try scalar(source, "SELECT group_concat(ZVARIANT) FROM ZRETOUCHINGLAYER ORDER BY Z_PK;"), before)
        try execute(source, "UPDATE ZRETOUCHINGLAYER SET ZOPACITY=0.9 WHERE Z_PK=50;")
        XCTAssertEqual(try scalar(destination, "SELECT ZOPACITY FROM ZRETOUCHINGLAYER WHERE Z_PK=1;"), "0.35")
    }

    func testRetouchOnlyOutsideScopeDoesNotBlockOrLeakIntoFreshCatalog() throws {
        try execute(source, """
            CREATE TABLE ZRETOUCHINGLAYER (Z_PK INTEGER PRIMARY KEY,ZVARIANT INTEGER,ZFACE TEXT,ZBLEMISHREMOVALMASKUUID TEXT);
            INSERT INTO ZRETOUCHINGLAYER VALUES (70,900,'outside','outside-mask');
            """)
        XCTAssertTrue(try transfer().retouchingLayerIDs.isEmpty)
        XCTAssertEqual(try scalar(destination, "SELECT COUNT(*) FROM ZRETOUCHINGLAYER;"), "0")
    }

    func testCollectionTransferHasNewRootAndCopiesOnlyNativeCatalogProperties() throws {
        let result = try transfer()
        let rows = try DatabaseReader(database: destination).fetchCollectionRows()
        let root = try XCTUnwrap(rows.first { ($0["Z_PK"] as? Int) == 1 })
        XCTAssertEqual(root["Z_ENT"] as? Int, 7)
        XCTAssertEqual(root["ZALLIMAGESCOLLECTION"] as? Int, 2)
        XCTAssertNil(root["ZCAPTURECOLLECTION"])
        XCTAssertNil(root["ZSELECTEDCOLLECTION"])
        XCTAssertEqual(rows.first { ($0["Z_PK"] as? Int) == 2 }?["Z_ENT"] as? Int, 40)
        XCTAssertEqual(rows.first { ($0["Z_PK"] as? Int) == 3 }?["Z_ENT"] as? Int, 39)
        let project = try XCTUnwrap(rows.first { ($0["Z_PK"] as? Int) == result.collectionIDs[400] })
        let album = try XCTUnwrap(rows.first { ($0["Z_PK"] as? Int) == result.collectionIDs[700] })
        XCTAssertEqual(project["ZPARENT"] as? Int, 1)
        XCTAssertEqual(album["ZPARENT"] as? Int, result.collectionIDs[400])
        XCTAssertEqual(album["ZSEARCHCRITERIA"] as? String, "album-search")
        XCTAssertEqual(album["ZSORTORDER"] as? String, "filename")
        XCTAssertNil(project["ZCAPTURECOLLECTION"])
        XCTAssertNotEqual(album["ZUUID"] as? String, "source-album")
        XCTAssertFalse(rows.contains { ($0["ZUUID"] as? String) == "outside" })
    }

    func testNativeImageMembershipExpandsAlbumToAllDestinationVariantsAndKeepsScopedProperties() throws {
        let result = try transfer()
        let reader = DatabaseReader(database: destination)
        let links = try reader.fetchVariantCollectionRows()
        XCTAssertEqual(Set(links.compactMap { $0["ZVARIANT"] as? Int }), Set(result.variantIDs.values))
        XCTAssertEqual(Set(links.compactMap { $0["ZCOLLECTION"] as? Int }), [try XCTUnwrap(result.collectionIDs[700])])
        XCTAssertEqual(try scalar(destination, "SELECT COUNT(*) FROM ZIMAGEINCOLLECTIONPROPERTIES;"), "1")
        XCTAssertEqual(try scalar(destination, "SELECT ZMANUALSORTINDEX FROM ZIMAGEINCOLLECTIONPROPERTIES;"), "128")
        XCTAssertEqual(try scalar(destination, "SELECT ZIMAGE FROM ZIMAGEINCOLLECTIONPROPERTIES;"), "1")
    }

    func testReopenedCatalogLoadsVariantsLayersAndMetadataAgainstCopiedOriginal() throws {
        let result = try transfer()
        sqlite3_close(destination)
        destination = try open(destinationURL, flags: SQLITE_OPEN_READONLY)
        let images = try DatabaseImageLoader.loadImages(reader: DatabaseReader(database: destination), databaseURL: destinationURL, context: nil)
        let image = try XCTUnwrap(images.first)
        XCTAssertEqual(image.imageUUID, result.imageUUIDs[11])
        XCTAssertTrue(image.isInsideCatalog)
        XCTAssertFalse(image.isMissing)
        XCTAssertEqual(image.variants.count, 2)
        XCTAssertEqual(image.variants[0].rating, 5)
        XCTAssertEqual(image.variants[1].layers.count, 2)
        XCTAssertEqual(image.variants[1].layers[1].maskUUID, "opaque-native-mask")
    }

    func testReferencedOriginalKeepsExternalPathAndCorrectFlag() throws {
        let result = try transfer(copy: false)
        let row = try XCTUnwrap(try DatabaseReader(database: destination).fetchImageRows().first)
        XCTAssertEqual(row["ZISINSIDECATALOG"] as? Int, 0)
        XCTAssertEqual(row["ZIMAGEUUID"] as? String, result.imageUUIDs[11])
        let image = try XCTUnwrap(try DatabaseImageLoader.loadImages(reader: DatabaseReader(database: destination), databaseURL: destinationURL, context: nil).first)
        XCTAssertEqual(image.path, root.appendingPathComponent("Capture/frame.nef").path)
        XCTAssertFalse(image.isMissing)
    }

    func testExistingDatabaseIsProtectedAndUnknownPopulatedGraphFailsClosed() throws {
        try execute(destination, "CREATE TABLE sentinel(value TEXT); INSERT INTO sentinel VALUES ('keep');")
        XCTAssertThrowsError(try transfer())
        XCTAssertEqual(try scalar(destination, "SELECT value FROM sentinel;"), "keep")
        try execute(destination, "DROP TABLE sentinel;")
        try execute(source, "CREATE TABLE UNKNOWN_NATIVE_LINK(Z_PK INTEGER PRIMARY KEY,ZIMAGE INTEGER); INSERT INTO UNKNOWN_NATIVE_LINK VALUES (1,11);")
        XCTAssertThrowsError(try transfer())
        XCTAssertEqual(try scalar(destination, "SELECT COUNT(*) FROM sqlite_master WHERE name NOT LIKE 'sqlite_%';"), "0")
        XCTAssertEqual(try scalar(source, "SELECT COUNT(*) FROM UNKNOWN_NATIVE_LINK;"), "1")
    }

    func testConstraintFailureRollsBackRowsAndSchemaAndRestoresForeignKeyPolicy() throws {
        try execute(source, "ALTER TABLE ZVARIANT ADD COLUMN ZSTRICT INTEGER CHECK(Z_PK>10);")
        try execute(destination, "PRAGMA foreign_keys=ON;")
        XCTAssertThrowsError(try transfer())
        XCTAssertEqual(sqlite3_get_autocommit(destination), 1)
        XCTAssertEqual(try scalar(destination, "PRAGMA foreign_keys;"), "1")
        XCTAssertEqual(try scalar(destination, "SELECT COUNT(*) FROM sqlite_master WHERE name NOT LIKE 'sqlite_%';"), "0")
        XCTAssertEqual(try scalar(source, "SELECT COUNT(*) FROM ZVARIANT;"), "3")
    }

    func testNativeTriggerIsPreservedButDoesNotRewriteRowsDuringTransfer() throws {
        try execute(source, """
            CREATE TABLE native_audit(value TEXT);
            CREATE TRIGGER native_variant_update AFTER UPDATE OF ZEXPOSURE ON ZVARIANTLAYER
              BEGIN INSERT INTO native_audit VALUES ('changed'); END;
            """)
        let result = try transfer()
        XCTAssertEqual(try scalar(destination, "SELECT COUNT(*) FROM native_audit;"), "0")
        try execute(destination, "UPDATE ZVARIANTLAYER SET ZEXPOSURE=7 WHERE Z_PK=\(result.layerIDs[200]!);")
        XCTAssertEqual(try scalar(destination, "SELECT value FROM native_audit;"), "changed")
    }

    func testRequiresCompleteOriginalPlanAndRejectsEscapingLogicalSidecar() throws {
        try withGraph { snapshot, graph in
            XCTAssertThrowsError(try CatalogExportDatabase.transfer(from: snapshot, graph: graph, into: try XCTUnwrap(destination),
                catalogDatabaseURL: destinationURL, originals: [:]))
            let target = catalogURL.appendingPathComponent("Originals/frame.nef")
            XCTAssertThrowsError(try CatalogExportDatabase.transfer(from: snapshot, graph: graph, into: try XCTUnwrap(destination),
                catalogDatabaseURL: destinationURL, originals: [11: .init(url: target, isManaged: true, sidecarPath: "../outside")]))
            XCTAssertThrowsError(try CatalogExportDatabase.transfer(from: snapshot, graph: graph, into: try XCTUnwrap(destination),
                catalogDatabaseURL: destinationURL, originals: [11: .init(url: target, isManaged: false, sidecarPath: nil)]))
        }
        XCTAssertEqual(try scalar(destination, "SELECT COUNT(*) FROM sqlite_master WHERE name NOT LIKE 'sqlite_%';"), "0")
    }

    func testNativeSessionRowsTransferWithoutLosingAnyLayerOrMetadataPayload() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sarah - Outdoor field studio.cosessiondb")
        let copied = root.appendingPathComponent("Native.cosessiondb")
        try FileManager.default.copyItem(at: fixture, to: copied)
        let native = try open(copied)
        defer { sqlite3_close(native) }
        let reader = DatabaseReader(database: native)
        let images = try reader.fetchImageRows()
        let locations = try reader.fetchPathLocationRows()
        let layers = try reader.fetchVariantLayerRows()
        let metadata = try reader.fetchVariantMetadataRows()
        for image in images {
            let location = try XCTUnwrap(locations.first { ($0["Z_PK"] as? Int) == image["ZIMAGELOCATION"] as? Int })
            let folder = try XCTUnwrap(PathLocationResolver.resolve(location, documentFolder: root))
            guard folder.pathComponents.starts(with: root.pathComponents) else {
                XCTFail("Native fixture files must stay in the disposable test folder.")
                return
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let filename = try XCTUnwrap(image["ZIMAGEFILENAME"] as? String)
            try Data([0]).write(to: folder.appendingPathComponent(filename))
        }
        let result = try CatalogExportSource.withSnapshot(from: native, sourceDatabaseURL: copied,
            scope: .collection(1, filteredImageUUIDs: Set(images.compactMap { $0["ZIMAGEUUID"] as? String })),
            includeSubfolders: false, includeReferencedOriginals: false) { snapshot, graph in
                let plans = Dictionary(uniqueKeysWithValues: graph.originals.map {
                    ($0.imageRowID, CatalogExportDatabase.OriginalLocation(url: $0.sourceURL,
                        isManaged: false, sidecarPath: "2026/10/04/1/\($0.sourceURL.lastPathComponent)"))
                })
                return try CatalogExportDatabase.transfer(from: snapshot, graph: graph, into: try XCTUnwrap(destination),
                    catalogDatabaseURL: destinationURL, originals: plans)
            }
        sqlite3_close(destination)
        destination = try open(destinationURL, flags: SQLITE_OPEN_READONLY)
        let exported = DatabaseReader(database: destination)
        XCTAssertEqual(try exported.fetchImageRows().count, 92)
        XCTAssertEqual(try exported.fetchVariantRows().count, try reader.fetchVariantRows().count)
        let exportedLayers = try exported.fetchVariantLayerRows()
        let exportedMetadata = try exported.fetchVariantMetadataRows()
        XCTAssertEqual(exportedLayers.count, layers.count)
        XCTAssertEqual(exportedMetadata.count, metadata.count)
        for row in layers {
            let newID = try XCTUnwrap(result.layerIDs[try XCTUnwrap(row["Z_PK"] as? Int)])
            let new = try XCTUnwrap(exportedLayers.first { ($0["Z_PK"] as? Int) == newID })
            XCTAssertEqual(NSDictionary(dictionary: row.filter { !["Z_PK", "ZVARIANT", "ZMETADATA"].contains($0.key) }),
                           NSDictionary(dictionary: new.filter { !["Z_PK", "ZVARIANT", "ZMETADATA"].contains($0.key) }))
        }
        for row in metadata {
            let newID = try XCTUnwrap(result.metadataIDs[try XCTUnwrap(row["Z_PK"] as? Int)])
            let new = try XCTUnwrap(exportedMetadata.first { ($0["Z_PK"] as? Int) == newID })
            XCTAssertEqual(NSDictionary(dictionary: row.filter { !["Z_PK", "ZLAYER"].contains($0.key) }),
                           NSDictionary(dictionary: new.filter { !["Z_PK", "ZLAYER"].contains($0.key) }))
        }
        XCTAssertNil(try exported.fetchSessionInfo()["Z_ENT"])
        XCTAssertEqual(try exported.fetchSessionInfo()["ZDOCUMENTTYPE"] as? Int, 1)
        XCTAssertEqual(try scalar(destination, "SELECT ZOUTPUTCOUNTER FROM ZDOCUMENTCONTENT;"), "1")
        XCTAssertEqual(try scalar(destination, "SELECT ZOUTPUTCOUNTERINCREMENT FROM ZDOCUMENTCONTENT;"), "1")
        XCTAssertEqual(try scalar(destination, "SELECT ZIMPORTCOUNTERINCREMENT FROM ZCOLLECTION WHERE Z_PK=1;"), "1")
        XCTAssertEqual(try scalar(destination, "PRAGMA integrity_check;"), "ok")
        XCTAssertEqual(try reader.fetchSessionInfo()["ZDOCUMENTUUID"] as? String, "4397CD33-AC37-4D3E-9DEB-8FBEDAFFA0CE")
    }

    func testNativeKeywordCacheIsDerivedFromImportedMetadataNotSourceVocabulary() throws {
        try installNativeKeywordSchema()
        try execute(source, """
            INSERT INTO ZKEYWORD (Z_PK,Z_ENT,ZNAME,ZPARENT,ZLEFT,ZRIGHT,ZISEXPORTABLE,ZDESCRIPTION) VALUES
                (700,44,'Nature',NULL,1,6,0,'private source description'),
                (800,44,'Birds',700,2,5,0,'private child description'),
                (850,45,'Unused synonym',800,3,4,0,'private synonym'),
                (900,44,'Unassigned library keyword',NULL,7,8,1,NULL);
            UPDATE ZVARIANTMETADATA SET ZCONTENT_KEYWORDS='Nature|Birds||0,People|Mary' WHERE Z_PK=302;
            UPDATE ZVARIANTMETADATA SET ZCONTENT_KEYWORDS='Art||opaque suffix' WHERE Z_PK=301;
            UPDATE ZVARIANTMETADATA SET ZCONTENT_KEYWORDS='Outside|Secret' WHERE Z_PK=900;
            """)
        let result = try transfer()
        XCTAssertEqual(try scalar(destination, "SELECT group_concat(ZNAME) FROM (SELECT ZNAME FROM ZKEYWORD ORDER BY ZLEFT);"), "Art,Nature,Birds,People,Mary")
        XCTAssertEqual(try scalar(destination, "SELECT group_concat(Z_PK) FROM (SELECT Z_PK FROM ZKEYWORD ORDER BY ZLEFT);"), "1,2,3,4,5")
        XCTAssertEqual(try scalar(destination, "SELECT group_concat(ZISEXPORTABLE) FROM ZKEYWORD;"), "1,1,1,1,1")
        XCTAssertEqual(try scalar(destination, "SELECT count(*) FROM ZKEYWORD WHERE ZDESCRIPTION IS NOT NULL OR Z_ENT<>44;"), "0")
        XCTAssertEqual(try scalar(destination, "SELECT ZPARENT FROM ZKEYWORD WHERE ZNAME='Birds';"), "2")
        XCTAssertEqual(try scalar(destination, "SELECT ZPARENT FROM ZKEYWORD WHERE ZNAME='Mary';"), "4")
        XCTAssertEqual(try scalar(destination, "SELECT ZLEFT || ':' || ZRIGHT FROM ZKEYWORD WHERE ZNAME='Nature';"), "3:6")
        XCTAssertEqual(try scalar(destination, "SELECT ZLEFT || ':' || ZRIGHT FROM ZKEYWORD WHERE ZNAME='Birds';"), "4:5")
        XCTAssertEqual(try scalar(destination, "SELECT ZCONTENT_KEYWORDS FROM ZVARIANTMETADATA WHERE Z_PK=\(result.metadataIDs[302]!);"), "Nature|Birds||0,People|Mary")
        XCTAssertEqual(try scalar(source, "SELECT count(*) FROM ZKEYWORD;"), "4")
        XCTAssertEqual(try scalar(destination, "PRAGMA integrity_check;"), "ok")
    }

    func testNativeKeywordCacheDoesNotUnconditionallyUnionDefaultAndLocalLayerValues() throws {
        try installNativeKeywordSchema()
        try execute(source, """
            UPDATE ZVARIANTMETADATA SET ZCONTENT_KEYWORDS='DefaultOnly' WHERE Z_PK=300;
            UPDATE ZVARIANTMETADATA SET ZCONTENT_KEYWORDS='' WHERE Z_PK=301;
            UPDATE ZVARIANTMETADATA SET ZCONTENT_KEYWORDS='EffectiveCombined' WHERE Z_PK=302;
            UPDATE ZVARIANTMETADATA SET ZCONTENT_KEYWORDS='Local|Selected' WHERE Z_PK=304;
            """)
        _ = try transfer()
        XCTAssertEqual(try scalar(destination, "SELECT group_concat(ZNAME) FROM (SELECT ZNAME FROM ZKEYWORD ORDER BY ZLEFT);"), "EffectiveCombined,Local,Selected")
        XCTAssertEqual(try scalar(destination, "SELECT count(*) FROM ZKEYWORD WHERE ZNAME IN ('DefaultOnly','outside keywords');"), "0")
        // Default metadata remains untouched; only the native cache's effective query differs.
        XCTAssertEqual(try scalar(destination, "SELECT count(*) FROM ZVARIANTMETADATA WHERE ZCONTENT_KEYWORDS='DefaultOnly';"), "1")
    }

    func testNativeKeywordNamesRemainCaseSensitiveAndPreserveSpacesApostrophesAndByteOrdering() throws {
        try installNativeKeywordSchema()
        try execute(source, """
            UPDATE ZVARIANTMETADATA SET ZCONTENT_KEYWORDS=' Zoo,Zoo,AA|Leaf,A|Leaf,Case,case,O''Brien' WHERE Z_PK=302;
            """)
        _ = try transfer()
        // The complete payload is trimmed once. Interior entry whitespace and case survive.
        XCTAssertEqual(try scalar(destination, "SELECT group_concat(ZNAME) FROM (SELECT ZNAME FROM ZKEYWORD ORDER BY ZLEFT);"), "AA,Leaf,A,Leaf,Case,O'Brien,Zoo,case")
        XCTAssertEqual(try scalar(destination, "SELECT count(*) FROM ZKEYWORD WHERE ZNAME='Zoo';"), "1")
        XCTAssertEqual(try scalar(destination, "SELECT count(*) FROM ZKEYWORD WHERE ZNAME IN ('Case','case');"), "2")
    }

    func testInvalidNativeKeywordPathsAreIgnoredWithoutRewritingMetadata() throws {
        try installNativeKeywordSchema()
        let payload = "Valid|Child,Invalid;,Bad<Arrow,Trailing|,|Leading,,Valid|Child||opaque"
        try execute(source, "UPDATE ZVARIANTMETADATA SET ZCONTENT_KEYWORDS='\(payload)' WHERE Z_PK=302;")
        let result = try transfer()
        XCTAssertEqual(try scalar(destination, "SELECT group_concat(ZNAME) FROM (SELECT ZNAME FROM ZKEYWORD ORDER BY ZLEFT);"), "Valid,Child")
        XCTAssertEqual(try scalar(destination, "SELECT ZCONTENT_KEYWORDS FROM ZVARIANTMETADATA WHERE Z_PK=\(result.metadataIDs[302]!);"), payload)
    }

    func testNativeKeywordCacheUsesCStringBoundaryButTransferPreservesOpaqueMetadataBytes() throws {
        try installNativeKeywordSchema()
        try execute(source, "UPDATE ZVARIANTMETADATA SET ZCONTENT_KEYWORDS=CAST(X'FF007C616263' AS TEXT) WHERE Z_PK=301;")
        let result = try transfer()
        XCTAssertEqual(try scalar(destination, "SELECT hex(ZNAME) FROM ZKEYWORD;"), "FF")
        XCTAssertEqual(try scalar(destination, "SELECT hex(ZCONTENT_KEYWORDS) FROM ZVARIANTMETADATA WHERE Z_PK=\(result.metadataIDs[301]!);"), "FF007C616263")
    }

    func testPopulatedLegacyKeywordTableStillRequiresMigrationNotNativeGuessing() throws {
        try execute(source, "INSERT INTO ZKEYWORD (Z_PK,ZNAME,ZUUID) VALUES (91,'Legacy','legacy-keyword');")
        XCTAssertThrowsError(try transfer())
        XCTAssertEqual(try scalar(destination, "SELECT count(*) FROM sqlite_master WHERE name NOT LIKE 'sqlite_%';"), "0")
        XCTAssertEqual(try scalar(source, "SELECT ZNAME FROM ZKEYWORD;"), "Legacy")
    }

    private func installNativeKeywordSchema() throws {
        try execute(source, """
            DROP TABLE ZKEYWORD;
            CREATE TABLE ZKEYWORD (Z_ENT INTEGER,Z_PK INTEGER PRIMARY KEY,ZNAME VARCHAR,ZPARENT INTEGER,
                ZLEFT INTEGER UNIQUE,ZRIGHT INTEGER UNIQUE,ZISEXPORTABLE BOOLEAN,ZDESCRIPTION VARCHAR,
                FOREIGN KEY(ZPARENT) REFERENCES ZKEYWORD(Z_PK),UNIQUE(ZNAME,ZPARENT),CHECK(ZLEFT<ZRIGHT),CHECK(Z_ENT IN (44,45)));
            CREATE INDEX ZKEYWORD_ZLEFT_INDEX ON ZKEYWORD(ZLEFT);
            """)
    }

    private func transfer(copy: Bool = true) throws -> CatalogExportDatabase.Transfer {
        try withGraph(copy: copy) { snapshot, graph in
            let target = copy ? catalogURL.appendingPathComponent("Originals/2026/10/04/1/frame.nef") : root.appendingPathComponent("Capture/frame.nef")
            if copy {
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: target.path) {
                    try FileManager.default.copyItem(at: root.appendingPathComponent("Capture/frame.nef"), to: target)
                }
            }
            return try CatalogExportDatabase.transfer(from: snapshot, graph: graph, into: try XCTUnwrap(destination),
                catalogDatabaseURL: destinationURL, originals: [11: .init(url: target, isManaged: copy, sidecarPath: "2026/10/04/1/frame.nef")])
        }
    }

    private func withGraph<T>(copy: Bool = true, body: (OpaquePointer, CatalogExportGraph) throws -> T) throws -> T {
        try CatalogExportSource.withSnapshot(from: try XCTUnwrap(source), sourceDatabaseURL: sourceURL, scope: .collection(400),
            includeSubfolders: false, includeReferencedOriginals: copy, body: body)
    }
    private func open(_ url: URL, flags: Int32 = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) throws -> OpaquePointer {
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &database, flags, nil), SQLITE_OK)
        return try XCTUnwrap(database)
    }
    private func execute(_ database: OpaquePointer?, _ query: String) throws {
        guard sqlite3_exec(database, query, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "CatalogExportDatabaseTests", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(database))])
        }
    }
    private func scalar(_ database: OpaquePointer?, _ query: String) throws -> String? {
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(database, query, -1, &statement, nil), SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let value = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: value)
    }
}
