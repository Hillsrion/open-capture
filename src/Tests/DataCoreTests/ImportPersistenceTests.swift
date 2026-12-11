import DataCore
import SQLite3
import XCTest

final class ImportPersistenceTests: XCTestCase {
    private var database: OpaquePointer?
    private var databaseURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        DataCoreManager.shared.closeDatabase()

        databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("import-persistence-\(UUID().uuidString).cosessiondb")

        guard sqlite3_open(databaseURL.path, &database) == SQLITE_OK else {
            throw databaseError("Unable to open test database")
        }
        try execute(DatabaseSchema.createTablesQuery)
    }

    override func tearDownWithError() throws {
        sqlite3_close(database)
        database = nil
        try? FileManager.default.removeItem(at: databaseURL)
        try super.tearDownWithError()
    }

    func testRegisterImportedImagePersistsImportFieldsAndReturnsPrimaryKey() throws {
        let writer = DatabaseWriter(database: database)
        let imageUUID = UUID().uuidString
        let imagePath = "/Volumes/Photos/Capture/Test Image.CR3"

        let imagePK = try writer.registerImportedImage(
            uuid: imageUUID,
            path: imagePath,
            fileName: "Test Image.CR3",
            imageProperties: [
                "ZISO": 640,
                "ZEXP_APERTURE": 2.8,
                "ZEXP_SHUTTERSPEED": 0.0025,
                "ZEXP_FOCALLENGTH": 33.5,
                "ZMULTISHOT_SEQUENCEID": "FS-11",
                "ZMULTISHOT_TYPE": 6,
                "ZMULTISHOT_COUNT": 2,
                "ZMULTISHOT_TOTAL": 9
            ]
        )

        XCTAssertGreaterThan(imagePK, 0)
        XCTAssertEqual(try scalarInt("SELECT Z_ENT FROM ZIMAGE WHERE Z_PK = \(imagePK);"), 12)
        let row = try querySingleRow(
            "SELECT ZIMAGEUUID, ZSIDECARPATH, ZDISPLAYNAME, ZIMAGEFILENAME, "
                + "ZRAWMETADATAMODIFICATIONDATE, ZMULTISHOT_SEQUENCEID, ZMULTISHOT_TYPE, "
                + "ZMULTISHOT_COUNT, ZMULTISHOT_TOTAL FROM ZIMAGE WHERE Z_PK = \(imagePK);"
        )
        XCTAssertEqual(row.text(at: 0), imageUUID)
        XCTAssertEqual(row.text(at: 1), imagePath)
        XCTAssertEqual(row.text(at: 2), "Test Image.CR3")
        XCTAssertEqual(row.text(at: 3), "Test Image.CR3")
        XCTAssertGreaterThan(row.double(at: 4), 0)
        XCTAssertEqual(row.text(at: 5), "FS-11")
        XCTAssertEqual(row.int(at: 6), 6)
        XCTAssertEqual(row.int(at: 7), 2)
        XCTAssertEqual(row.int(at: 8), 9)

        let imageSettings = try DatabaseReader(database: database).fetchImageSettings(uuid: imageUUID)
        XCTAssertEqual(imageSettings["ZISO"] as? Int, 640)
        XCTAssertEqual(imageSettings["ZEXP_APERTURE"] as? Double, 2.8)
        XCTAssertEqual(imageSettings["ZEXP_SHUTTERSPEED"] as? Double, 0.0025)
        XCTAssertEqual(imageSettings["ZEXP_FOCALLENGTH"] as? Double, 33.5)
        XCTAssertEqual(imageSettings["ZMULTISHOT_SEQUENCEID"] as? String, "FS-11")
        XCTAssertEqual(imageSettings["ZMULTISHOT_TYPE"] as? Int, 6)
        XCTAssertEqual(imageSettings["ZMULTISHOT_COUNT"] as? Int, 2)
        XCTAssertEqual(imageSettings["ZMULTISHOT_TOTAL"] as? Int, 9)
    }

    func testCreateVariantCreatesAndLinksCaptureOneLayerGraph() throws {
        let writer = DatabaseWriter(database: database)
        let imagePK = try writer.registerImportedImage(
            uuid: UUID().uuidString,
            path: "/Volumes/Photos/Test.CR3",
            fileName: "Test.CR3"
        )
        let variantUUID = UUID().uuidString

        try writer.createVariant(uuid: variantUUID, imagePK: imagePK)

        let variant = try querySingleRow(
            "SELECT Z_PK, ZIMAGE, ZISMODIFIED, ZDEFAULTLAYER, ZADJUSTMENTLAYER, "
                + "ZCOMBINEDSETTINGS FROM ZVARIANT WHERE ZVARIANTUUID = '\(variantUUID)';"
        )
        let variantPK = variant.int(at: 0)
        let layerPKs = [variant.int(at: 3), variant.int(at: 4), variant.int(at: 5)]

        XCTAssertGreaterThan(variantPK, 0)
        XCTAssertEqual(try scalarInt("SELECT Z_ENT FROM ZVARIANT WHERE Z_PK = \(variantPK);"), 15)
        XCTAssertEqual(variant.int(at: 1), imagePK)
        XCTAssertEqual(variant.int(at: 2), 0)
        XCTAssertEqual(Set(layerPKs).count, 3)
        XCTAssertEqual(try layerPKs.map { try scalarInt("SELECT Z_ENT FROM ZVARIANTLAYER WHERE Z_PK = \($0);") },
                       [18, 17, 20])
        XCTAssertTrue(layerPKs.allSatisfy { $0 > 0 })
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM ZVARIANTLAYER WHERE ZVARIANT = \(variantPK);"), 3)

        for layerPK in layerPKs {
            let layer = try querySingleRow(
                "SELECT ZVARIANT, ZMETADATA FROM ZVARIANTLAYER WHERE Z_PK = \(layerPK);"
            )
            let metadataPK = layer.int(at: 1)
            XCTAssertEqual(layer.int(at: 0), variantPK)
            XCTAssertGreaterThan(metadataPK, 0)

            let metadata = try querySingleRow(
                "SELECT ZLAYER, ZBASIC_RATING, ZCOLOR_TAG_INDEX "
                    + "FROM ZVARIANTMETADATA WHERE Z_PK = \(metadataPK);"
            )
            XCTAssertEqual(metadata.int(at: 0), layerPK)
            XCTAssertEqual(metadata.int(at: 1), 0)
            XCTAssertEqual(metadata.int(at: 2), 0)
        }
    }

    func testApplyStyleAdjustmentsWritesSupportedValuesOnlyToDefaultLayer() throws {
        let (writer, variantUUID) = try makeVariant()
        let dustPayload = Data([0x43, 0x31, 0x36, 0x37])

        try writer.applyStyleAdjustments(
            variantUUID: variantUUID,
            adjustments: [
                "ZEXPOSURE": 1.25,
                "ZCLARITYMETHOD": 3,
                "ZCROPOUTSIDEIMAGE": true,
                "ZGRADATIONCURVE": "0,0;0.5,0.6;1,1",
                "ZICCPROFILE": "Phase One/Generic",
                "ZWHITEBALANCE": "2.100000;1.000000;1.430000",
                "ZTECHNICALPROCESSINGMETHOD": 2,
                "ZRELATIVEDUST": dustPayload,
                "ZMASKUUID": "mask-uuid",
                "ZBRUSHSIZE": Float(42.5),
                "ZERASERAUTOMASK": true,
                "ZOPACITY": 0.65,
                "UNSUPPORTED_IMPORT_KEY": "ignored"
            ]
        )

        let row = try querySingleRow(
            "SELECT L.ZEXPOSURE, L.ZCLARITYMETHOD, L.ZCROPOUTSIDEIMAGE, "
                + "L.ZGRADATIONCURVE, L.ZICCPROFILE, L.ZWHITEBALANCE, L.ZRELATIVEDUST, "
                + "L.ZTECHNICALPROCESSINGMETHOD, L.ZMASKUUID, L.ZBRUSHSIZE, "
                + "L.ZERASERAUTOMASK, L.ZOPACITY, V.ZISMODIFIED "
                + "FROM ZVARIANT V JOIN ZVARIANTLAYER L ON L.Z_PK = V.ZDEFAULTLAYER "
                + "WHERE V.ZVARIANTUUID = '\(variantUUID)';"
        )
        XCTAssertEqual(row.double(at: 0), 1.25, accuracy: 0.000_001)
        XCTAssertEqual(row.int(at: 1), 3)
        XCTAssertEqual(row.int(at: 2), 1)
        XCTAssertEqual(row.text(at: 3), "0,0;0.5,0.6;1,1")
        XCTAssertEqual(row.text(at: 4), "Phase One/Generic")
        XCTAssertEqual(row.text(at: 5), "2.100000;1.000000;1.430000")
        XCTAssertEqual(row.data(at: 6), dustPayload)
        XCTAssertEqual(row.int(at: 7), 2)
        XCTAssertEqual(row.text(at: 8), "mask-uuid")
        XCTAssertEqual(row.double(at: 9), 42.5, accuracy: 0.000_001)
        XCTAssertEqual(row.int(at: 10), 1)
        XCTAssertEqual(row.double(at: 11), 0.65, accuracy: 0.000_001)
        XCTAssertEqual(row.int(at: 12), 1)

        XCTAssertEqual(
            try scalarInt(
                "SELECT COUNT(*) FROM ZVARIANTLAYER L JOIN ZVARIANT V ON L.ZVARIANT = V.Z_PK "
                    + "WHERE V.ZVARIANTUUID = '\(variantUUID)' "
                    + "AND L.Z_PK != V.ZDEFAULTLAYER AND L.ZEXPOSURE IS NOT NULL;"
            ),
            0
        )
    }

    func testApplyVariantMetadataOverridesWritesDefaultLayerMetadata() throws {
        let (writer, variantUUID) = try makeVariant()

        try writer.applyVariantMetadataOverrides(
            variantUUID: variantUUID,
            metadata: [
                "ZBASIC_RATING": 4,
                "ZCOLOR_TAG_INDEX": 2,
                "ZCONTENT_KEYWORDS": "portrait, studio",
                "ZCONTENT_DESCRIPTION": "Imported description",
                "ZCONTENT_HEADLINE": "Import headline",
                "ZSTATUS_COPYRIGHTNOTICE": "Copyright 2026",
                "ZSTATUS_JOBIDENTIFIER": "Campaign 42",
                "ZIMAGE_LOCATION": "Studio A",
                "ZIMAGE_CITY": "Paris",
                "ZIMAGE_STATE": "Ile-de-France",
                "ZIMAGE_COUNTRY": "France",
                "UNSUPPORTED_METADATA_KEY": "ignored"
            ]
        )

        let row = try querySingleRow(
            "SELECT M.ZBASIC_RATING, M.ZCOLOR_TAG_INDEX, M.ZCONTENT_KEYWORDS, "
                + "M.ZCONTENT_DESCRIPTION, M.ZCONTENT_HEADLINE, M.ZSTATUS_COPYRIGHTNOTICE, "
                + "M.ZSTATUS_JOBIDENTIFIER, M.ZIMAGE_LOCATION, M.ZIMAGE_CITY, M.ZIMAGE_STATE, M.ZIMAGE_COUNTRY "
                + "FROM ZVARIANT V "
                + "JOIN ZVARIANTLAYER L ON L.Z_PK = V.ZDEFAULTLAYER "
                + "JOIN ZVARIANTMETADATA M ON M.Z_PK = L.ZMETADATA "
                + "WHERE V.ZVARIANTUUID = '\(variantUUID)';"
        )
        XCTAssertEqual(row.int(at: 0), 4)
        XCTAssertEqual(row.int(at: 1), 2)
        XCTAssertEqual(row.text(at: 2), "portrait, studio")
        XCTAssertEqual(row.text(at: 3), "Imported description")
        XCTAssertEqual(row.text(at: 4), "Import headline")
        XCTAssertEqual(row.text(at: 5), "Copyright 2026")
        XCTAssertEqual(row.text(at: 6), "Campaign 42")
        XCTAssertEqual(row.text(at: 7), "Studio A")
        XCTAssertEqual(row.text(at: 8), "Paris")
        XCTAssertEqual(row.text(at: 9), "Ile-de-France")
        XCTAssertEqual(row.text(at: 10), "France")

        XCTAssertEqual(
            try scalarInt(
                "SELECT COUNT(*) FROM ZVARIANTMETADATA M "
                    + "JOIN ZVARIANTLAYER L ON M.ZLAYER = L.Z_PK "
                    + "JOIN ZVARIANT V ON L.ZVARIANT = V.Z_PK "
                    + "WHERE V.ZVARIANTUUID = '\(variantUUID)' "
                    + "AND L.Z_PK != V.ZDEFAULTLAYER AND M.ZBASIC_RATING != 0;"
            ),
            0
        )
    }

    func testSchemaContainsEveryImportAdjustmentAndMetadataColumnUsedByWriter() throws {
        let layerColumns = try columnNames(in: "ZVARIANTLAYER")
        let metadataColumns = try columnNames(in: "ZVARIANTMETADATA")
        let variantColumns = try columnNames(in: "ZVARIANT")

        XCTAssertTrue(variantColumns.isSuperset(of: [
            "ZIMAGE", "ZDEFAULTLAYER", "ZADJUSTMENTLAYER", "ZCOMBINEDSETTINGS"
        ]))
        XCTAssertTrue(layerColumns.isSuperset(of: Self.importAdjustmentColumns))
        XCTAssertTrue(metadataColumns.isSuperset(of: Self.importMetadataColumns))
    }

    func testImportTransactionRollsBackPartialImageAndVariantGraph() throws {
        let writer = DatabaseWriter(database: database)

        XCTAssertThrowsError(try writer.performTransaction {
            let imagePK = try writer.registerImportedImage(
                uuid: UUID().uuidString,
                path: "/Volumes/Photos/Rollback.CR3",
                fileName: "Rollback.CR3"
            )
            try writer.createVariant(uuid: UUID().uuidString, imagePK: imagePK)
            throw NSError(domain: "ImportPersistenceTests", code: 99)
        })

        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM ZIMAGE;"), 0)
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM ZVARIANT;"), 0)
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM ZVARIANTLAYER;"), 0)
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM ZVARIANTMETADATA;"), 0)
    }

    func testReaderHydratesImportedLayerAndMetadataForBrowser() throws {
        let (writer, variantUUID) = try makeVariant()
        try writer.applyStyleAdjustments(
            variantUUID: variantUUID,
            adjustments: ["ZEXPOSURE": 0.75, "ZSTYLEUUID": "style-id"]
        )
        try writer.applyVariantMetadataOverrides(
            variantUUID: variantUUID,
            metadata: ["ZBASIC_RATING": 5, "ZCOLOR_TAG_INDEX": 3]
        )

        let reader = DatabaseReader(database: database)
        let layer = try reader.fetchDefaultLayerSettings(uuid: variantUUID)
        let metadata = try reader.fetchVariantMetadata(uuid: variantUUID)

        XCTAssertEqual(layer["ZEXPOSURE"] as? Double, 0.75)
        XCTAssertEqual(layer["ZSTYLEUUID"] as? String, "style-id")
        XCTAssertEqual(metadata["ZBASIC_RATING"] as? Int, 5)
        XCTAssertEqual(metadata["ZCOLOR_TAG_INDEX"] as? Int, 3)
    }

    func testLocalLayerSynchronizationRollsBackOnInvalidOpacity() throws {
        let (writer, variantUUID) = try makeVariant()
        let valid = LocalLayerRecord(rowID: nil, index: 0, name: "Valid", opacity: 0.5,
                                     isVisible: true, maskUUID: nil)
        let invalid = LocalLayerRecord(rowID: nil, index: 1, name: "Invalid", opacity: .nan,
                                       isVisible: true, maskUUID: nil)

        XCTAssertThrowsError(try writer.synchronizeLocalLayers(
            variantUUID: variantUUID, layers: [valid, invalid], isModified: true
        ))
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM ZVARIANTLAYER;"), 3)
        XCTAssertEqual(try scalarInt("SELECT ZISMODIFIED FROM ZVARIANT WHERE ZVARIANTUUID = '\(variantUUID)';"), 0)
    }

    private func makeVariant() throws -> (DatabaseWriter, String) {
        let writer = DatabaseWriter(database: database)
        let imagePK = try writer.registerImportedImage(
            uuid: UUID().uuidString,
            path: "/Volumes/Photos/Test.CR3",
            fileName: "Test.CR3"
        )
        let variantUUID = UUID().uuidString
        try writer.createVariant(uuid: variantUUID, imagePK: imagePK)
        return (writer, variantUUID)
    }

    private func execute(_ query: String) throws {
        guard sqlite3_exec(database, query, nil, nil, nil) == SQLITE_OK else {
            throw databaseError("SQLite execution failed")
        }
    }

    private func scalarInt(_ query: String) throws -> Int {
        try querySingleRow(query).int(at: 0)
    }

    private func querySingleRow(_ query: String) throws -> SQLiteRow {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
            throw databaseError("SQLite prepare failed")
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw databaseError("Expected one SQLite row")
        }
        return SQLiteRow(statement: statement)
    }

    private func columnNames(in table: String) throws -> Set<String> {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "PRAGMA table_info(\(table));", -1, &statement, nil) == SQLITE_OK else {
            throw databaseError("Unable to inspect \(table)")
        }
        defer { sqlite3_finalize(statement) }

        var names = Set<String>()
        while sqlite3_step(statement) == SQLITE_ROW {
            if let name = sqlite3_column_text(statement, 1) {
                names.insert(String(cString: name))
            }
        }
        return names
    }

    private func databaseError(_ context: String) -> NSError {
        let message = database.map { String(cString: sqlite3_errmsg($0)) } ?? "database unavailable"
        return NSError(
            domain: "DataCoreTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "\(context): \(message)"]
        )
    }

    private static let importAdjustmentColumns: Set<String> = [
        "ZEXPOSURE", "ZCONTRAST", "ZSATURATION", "ZBRIGHTNESS", "ZCLARITY",
        "ZCLARITYSTRUCTURE", "ZCLARITYMETHOD", "ZHIGHLIGHTRECOVERY", "ZSHADOWRECOVERY",
        "ZWHITERECOVERY", "ZBLACKRECOVERY", "ZDEHAZEAMOUNT", "ZDEHAZECOLOR",
        "ZCALCULATEDDEHAZECOLOR", "ZDEHAZELEVELHIGH", "ZDEHAZELEVELLOW",
        "ZLEVELSHIGHLIGHT", "ZLEVELSSHADOW", "ZLEVELSTARGETHIGHLIGHT",
        "ZLEVELSTARGETSHADOW", "ZLEVELSTARGETENABLE", "ZGRADATIONCURVE",
        "ZGRADATIONCURVERED", "ZGRADATIONCURVEGREEN", "ZGRADATIONCURVEBLUE",
        "ZGRADATIONCURVEY", "ZFILMCURVE", "ZWHITEBALANCE", "ZICCPROFILE", "ZROTATION",
        "ZFLIP", "ZCROP", "ZCROPOUTSIDEIMAGE", "ZCROPASPECTRATIONAME", "ZCANVASSIZE",
        "ZIMAGEDIMENSIONS", "ZMIDTONE", "ZOPACITY", "ZUSMAMOUNT", "ZUSMRADIUS",
        "ZUSMTHRESHOLD", "ZUSMHALOCONTROL", "ZUSMMETHOD", "ZNOISEREDUCTIONAMOUNT",
        "ZNOISEDETAILSAMOUNT", "ZCNRAMOUNT", "ZCLEANLONGEXPOSUREAMOUNT",
        "ZFILMGRAINAMOUNT", "ZFILMGRAINDENSITY", "ZFILMGRAINGRANULARITY",
        "ZFILMGRAINTYPE", "ZFINEGRAINAMOUNT", "ZTECHNICALPROCESSINGMETHOD",
        "ZCOLORBALANCE", "ZCOLORBALANCESHADOW",
        "ZCOLORBALANCEMIDTONE", "ZCOLORBALANCEHIGHLIGHT", "ZCOLORCORRECTIONS",
        "ZCORRESPONDINGPOINTS", "ZLENSAPERTURE", "ZLENSFOCALLENGTH", "ZLENSDISTORTION",
        "ZLENSLIGHTFALLOFF", "ZLENSLCC", "ZLENSLCCLIGHTFALLOFF",
        "ZLENSLCCLIGHTFALLOFFAMOUNT", "ZLENSLCCBITMAPHASH", "ZLENSOPTICCENTER",
        "ZLENSOPTICCENTERENABLED", "ZLENSSHIFT", "ZLENSSHIFTDIRECTION", "ZLENSSHIFTXY",
        "ZLENSTILT", "ZLENSTILTDIRECTION", "ZLENSRADIALBLUR", "ZLENSCOLORCASTENABLED",
        "ZLENSCHROMABRENABLED", "ZLENSCHROMABRORIGIN", "ZLENSCUSTOMCHROMABR",
        "ZLENSCUSTOMCHROMABRNAME", "ZLENSDEFAULTCHROMABR", "ZLENSCHROMAFRINGING",
        "ZLENSPURPLEFRINGINGAMOUNT", "ZLENSVIGNETTING", "ZLENSDUSTREMOVALENABLED",
        "ZLENSIDGUID", "ZLENSREVISIONIDGUID", "ZLENSDIFFRACTIONCORRECTIONENABLED",
        "ZGEOMETRYCANVASCLIPPING", "ZGEOMETRYKEYSTONEAMOUNT", "ZGEOMETRYKEYSTONEASPECT",
        "ZGEOMETRYKEYSTONEFOCALLENGTH", "ZGEOMETRYKEYSTONETILTX",
        "ZGEOMETRYKEYSTONETILTY", "ZGEOMETRYKEYSTONESKEW", "ZBWENABLED", "ZBWRED",
        "ZBWYELLOW", "ZBWGREEN", "ZBWCYAN", "ZBWBLUE", "ZBWMAGENTA",
        "ZBWLIGHTTONEHUE", "ZBWLIGHTTONESATURATION", "ZBWDARKTONEHUE",
        "ZBWDARKTONESATURATION", "ZMOIRE", "ZSPOTS", "ZRELATIVESPOTS", "ZRELATIVEDUST",
        "ZMASKUUID", "ZBRUSHSTYLEUUID", "ZBRUSHSTYLENAME", "ZBRUSHSIZE",
        "ZBRUSHHARDNESS", "ZBRUSHOPACITY", "ZBRUSHFLOW", "ZBRUSHAIRBRUSH",
        "ZBRUSHUSEPENPRESSURE", "ZBRUSHAUTOMASK", "ZERASERSIZE", "ZERASERHARDNESS",
        "ZERASEROPACITY", "ZERASERFLOW", "ZERASERAIRBRUSH", "ZERASERUSEPENPRESSURE",
        "ZERASERAUTOMASK", "ZLAYERSELECTPOINT", "ZSTYLEUUID", "ZSTYLESOURCE",
        "ZSTYLEMODIFIED"
    ]

    private static let importMetadataColumns: Set<String> = [
        "ZLAYER", "ZBASIC_RATING", "ZCOLOR_TAG_INDEX", "ZCONTENT_KEYWORDS",
        "ZCONTENT_DESCRIPTION", "ZCONTENT_HEADLINE", "ZSTATUS_COPYRIGHTNOTICE",
        "ZSTATUS_JOBIDENTIFIER",
        "ZIMAGE_LOCATION", "ZIMAGE_CITY", "ZIMAGE_STATE", "ZIMAGE_COUNTRY"
    ]
}

private struct SQLiteRow {
    let values: [SQLiteValue]

    init(statement: OpaquePointer?) {
        values = (0..<sqlite3_column_count(statement)).map { index in
            switch sqlite3_column_type(statement, index) {
            case SQLITE_INTEGER:
                return .integer(Int(sqlite3_column_int64(statement, index)))
            case SQLITE_FLOAT:
                return .double(sqlite3_column_double(statement, index))
            case SQLITE_TEXT:
                return sqlite3_column_text(statement, index).map { .text(String(cString: $0)) } ?? .null
            case SQLITE_BLOB:
                guard let bytes = sqlite3_column_blob(statement, index) else { return .data(Data()) }
                return .data(Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, index))))
            default:
                return .null
            }
        }
    }

    func int(at index: Int) -> Int {
        guard case let .integer(value) = values[index] else { return 0 }
        return value
    }

    func double(at index: Int) -> Double {
        switch values[index] {
        case let .double(value): return value
        case let .integer(value): return Double(value)
        default: return 0
        }
    }

    func text(at index: Int) -> String? {
        guard case let .text(value) = values[index] else { return nil }
        return value
    }

    func data(at index: Int) -> Data? {
        guard case let .data(value) = values[index] else { return nil }
        return value
    }
}

private enum SQLiteValue {
    case integer(Int)
    case double(Double)
    case text(String)
    case data(Data)
    case null
}
