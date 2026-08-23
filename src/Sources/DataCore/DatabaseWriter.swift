import Foundation
import SQLite3

/// Reconstructed logic for writing to Capture One databases.
/// Implements the 'Document Writer' pattern found in disassembly.
public class DatabaseWriter {
    
    private var db: OpaquePointer?
    
    public init(database: OpaquePointer?) {
        self.db = database
    }
    
    /// Reconstructed logic for registering a newly imported image.
    public func registerImportedImage(uuid: String, path: String, fileName: String) throws -> Int {
        // Handle physical file storage differences between Catalogs and Sessions
        let finalPath = try DataCoreManager.shared.handleImageStorage(sourcePath: path, fileName: fileName)
        
        let query = "INSERT INTO ZIMAGE (ZIMAGEUUID, ZSIDECARPATH, ZDISPLAYNAME, ZIMAGEFILENAME, ZRAWMETADATAMODIFICATIONDATE) VALUES (?, ?, ?, ?, ?);"
        var statement: OpaquePointer?
        
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        
        var insertedRowID: Int64 = 0
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, (uuid as NSString).utf8String, -1, nil)
            sqlite3_bind_text(statement, 2, (finalPath as NSString).utf8String, -1, nil)
            sqlite3_bind_text(statement, 3, (fileName as NSString).utf8String, -1, nil)
            sqlite3_bind_text(statement, 4, (fileName as NSString).utf8String, -1, nil)
            sqlite3_bind_double(statement, 5, Date().timeIntervalSince1970)
            
            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 5, userInfo: [NSLocalizedDescriptionKey: error])
            }
            insertedRowID = sqlite3_last_insert_rowid(db)
        }
        sqlite3_finalize(statement)
        return Int(insertedRowID)
    }
    
    /// Updates the image name and filename in the database (WF-501).
    public func updateImageName(uuid: String, displayName: String, fileName: String, path: String) throws {
        let query = "UPDATE ZIMAGE SET ZDISPLAYNAME = ?, ZIMAGEFILENAME = ?, ZSIDECARPATH = ? WHERE ZIMAGEUUID = ?;"
        var statement: OpaquePointer?
        
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, (displayName as NSString).utf8String, -1, nil)
            sqlite3_bind_text(statement, 2, (fileName as NSString).utf8String, -1, nil)
            sqlite3_bind_text(statement, 3, (path as NSString).utf8String, -1, nil)
            sqlite3_bind_text(statement, 4, (uuid as NSString).utf8String, -1, nil)
            
            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 11, userInfo: [NSLocalizedDescriptionKey: error])
            }
        }
        sqlite3_finalize(statement)
    }
    
    /// Reconstructed logic for creating a variant for an image.
    public func createVariant(uuid: String, imagePK: Int) throws {
        let query = "INSERT INTO ZVARIANT (ZVARIANTUUID, ZIMAGE, ZISMODIFIED) VALUES (?, ?, ?);"
        var statement: OpaquePointer?
        
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        
        var variantPK: Int64 = 0
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, (uuid as NSString).utf8String, -1, nil)
            sqlite3_bind_int(statement, 2, Int32(imagePK))
            sqlite3_bind_int(statement, 3, 0)
            
            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 6, userInfo: [NSLocalizedDescriptionKey: error])
            }
            variantPK = sqlite3_last_insert_rowid(db)
        }
        sqlite3_finalize(statement)
        
        // Create default + adjustment + combined settings layers to match the C1 schema expectations.
        // TODO: Capture One seeds layer presets and canvas sizes; we only create empty layers for now.
        let defaultLayerPK = try createVariantLayer(variantPK: Int(variantPK))
        let adjustmentLayerPK = try createVariantLayer(variantPK: Int(variantPK))
        let combinedLayerPK = try createVariantLayer(variantPK: Int(variantPK))
        
        try updateVariantLayerLinks(
            variantPK: Int(variantPK),
            defaultLayerPK: defaultLayerPK,
            adjustmentLayerPK: adjustmentLayerPK,
            combinedLayerPK: combinedLayerPK
        )
    }

    /// Applies style adjustments to the default layer of a variant.
    /// TODO: Extend to cover full adjustment vocabulary (curves, levels, ICC, etc) and style stack metadata.
    public func applyStyleAdjustments(variantUUID: String, adjustments: [String: Any]) throws {
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        
        guard let defaultLayerPK = try fetchDefaultLayerPK(variantUUID: variantUUID) else { return }
        
        // Map supported adjustments directly onto ZVARIANTLAYER columns.
        let supportedKeys: Set<String> = [
            "ZEXPOSURE",
            "ZCONTRAST",
            "ZSATURATION",
            "ZBRIGHTNESS",
            "ZCLARITY",
            "ZCLARITYSTRUCTURE",
            "ZCLARITYMETHOD",
            "ZHIGHLIGHTRECOVERY",
            "ZSHADOWRECOVERY",
            "ZWHITERECOVERY",
            "ZBLACKRECOVERY",
            "ZDEHAZEAMOUNT",
            "ZDEHAZECOLOR",
            "ZCALCULATEDDEHAZECOLOR",
            "ZDEHAZELEVELHIGH",
            "ZDEHAZELEVELLOW",
            "ZLEVELSHIGHLIGHT",
            "ZLEVELSSHADOW",
            "ZLEVELSTARGETHIGHLIGHT",
            "ZLEVELSTARGETSHADOW",
            "ZLEVELSTARGETENABLE",
            "ZGRADATIONCURVE",
            "ZGRADATIONCURVERED",
            "ZGRADATIONCURVEGREEN",
            "ZGRADATIONCURVEBLUE",
            "ZGRADATIONCURVEY",
            "ZFILMCURVE",
            "ZWHITEBALANCE",
            "ZICCPROFILE",
            "ZROTATION",
            "ZFLIP",
            "ZCROP",
            "ZCROPOUTSIDEIMAGE",
            "ZCROPASPECTRATIONAME",
            "ZCANVASSIZE",
            "ZIMAGEDIMENSIONS",
            "ZMIDTONE",
            "ZOPACITY",
            "ZUSMAMOUNT",
            "ZUSMRADIUS",
            "ZUSMTHRESHOLD",
            "ZUSMHALOCONTROL",
            "ZUSMMETHOD",
            "ZNOISEREDUCTIONAMOUNT",
            "ZNOISEDETAILSAMOUNT",
            "ZCNRAMOUNT",
            "ZCLEANLONGEXPOSUREAMOUNT",
            "ZFILMGRAINAMOUNT",
            "ZFILMGRAINDENSITY",
            "ZFILMGRAINGRANULARITY",
            "ZFILMGRAINTYPE",
            "ZFINEGRAINAMOUNT",
            "ZCOLORBALANCE",
            "ZCOLORBALANCESHADOW",
            "ZCOLORBALANCEMIDTONE",
            "ZCOLORBALANCEHIGHLIGHT",
            "ZCOLORCORRECTIONS",
            "ZCORRESPONDINGPOINTS",
            "ZLENSAPERTURE",
            "ZLENSFOCALLENGTH",
            "ZLENSDISTORTION",
            "ZLENSLIGHTFALLOFF",
            "ZLENSLCC",
            "ZLENSLCCLIGHTFALLOFF",
            "ZLENSLCCLIGHTFALLOFFAMOUNT",
            "ZLENSLCCBITMAPHASH",
            "ZLENSOPTICCENTER",
            "ZLENSOPTICCENTERENABLED",
            "ZLENSSHIFT",
            "ZLENSSHIFTDIRECTION",
            "ZLENSSHIFTXY",
            "ZLENSTILT",
            "ZLENSTILTDIRECTION",
            "ZLENSRADIALBLUR",
            "ZLENSCOLORCASTENABLED",
            "ZLENSCHROMABRENABLED",
            "ZLENSCHROMABRORIGIN",
            "ZLENSCUSTOMCHROMABR",
            "ZLENSCUSTOMCHROMABRNAME",
            "ZLENSDEFAULTCHROMABR",
            "ZLENSCHROMAFRINGING",
            "ZLENSPURPLEFRINGINGAMOUNT",
            "ZLENSVIGNETTING",
            "ZLENSDUSTREMOVALENABLED",
            "ZLENSIDGUID",
            "ZLENSREVISIONIDGUID",
            "ZLENSDIFFRACTIONCORRECTIONENABLED",
            "ZGEOMETRYCANVASCLIPPING",
            "ZGEOMETRYKEYSTONEAMOUNT",
            "ZGEOMETRYKEYSTONEASPECT",
            "ZGEOMETRYKEYSTONEFOCALLENGTH",
            "ZGEOMETRYKEYSTONETILTX",
            "ZGEOMETRYKEYSTONETILTY",
            "ZGEOMETRYKEYSTONESKEW",
            "ZBWENABLED",
            "ZBWRED",
            "ZBWYELLOW",
            "ZBWGREEN",
            "ZBWCYAN",
            "ZBWBLUE",
            "ZBWMAGENTA",
            "ZBWLIGHTTONEHUE",
            "ZBWLIGHTTONESATURATION",
            "ZBWDARKTONEHUE",
            "ZBWDARKTONESATURATION",
            "ZMOIRE",
            "ZSPOTS",
            "ZRELATIVESPOTS",
            "ZRELATIVEDUST",
            "ZMASKUUID",
            "ZBRUSHSTYLEUUID",
            "ZBRUSHSTYLENAME",
            "ZBRUSHSIZE",
            "ZBRUSHHARDNESS",
            "ZBRUSHOPACITY",
            "ZBRUSHFLOW",
            "ZBRUSHAIRBRUSH",
            "ZBRUSHUSEPENPRESSURE",
            "ZBRUSHAUTOMASK",
            "ZERASERSIZE",
            "ZERASERHARDNESS",
            "ZERASEROPACITY",
            "ZERASERFLOW",
            "ZERASERAIRBRUSH",
            "ZERASERUSEPENPRESSURE",
            "ZERASERAUTOMASK",
            "ZLAYERSELECTPOINT"
        ]
        
        let filtered = adjustments.filter { supportedKeys.contains($0.key) }
        guard !filtered.isEmpty else {
            // TODO: The style only contained unsupported keys; wire these once the corresponding schema
            // bindings and adjustment persistence are implemented.
            if !adjustments.isEmpty {
                print("[DataCore] Style adjustments contained unsupported keys: \(Array(adjustments.keys).sorted())")
            }
            return
        }
        
        let sortedKeys = filtered.keys.sorted()
        let assignments = sortedKeys.map { "\($0) = ?" }.joined(separator: ", ")
        let query = "UPDATE ZVARIANTLAYER SET \(assignments) WHERE Z_PK = ?;"
        var statement: OpaquePointer?
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            var bindIndex: Int32 = 1
            for key in sortedKeys {
                let value = filtered[key]
                if let doubleValue = value as? Double {
                    sqlite3_bind_double(statement, bindIndex, doubleValue)
                } else if let floatValue = value as? Float {
                    sqlite3_bind_double(statement, bindIndex, Double(floatValue))
                } else if let intValue = value as? Int {
                    sqlite3_bind_int(statement, bindIndex, Int32(intValue))
                } else if let boolValue = value as? Bool {
                    sqlite3_bind_int(statement, bindIndex, boolValue ? 1 : 0)
                } else if let dataValue = value as? Data {
                    dataValue.withUnsafeBytes { raw in
                        sqlite3_bind_blob(statement, bindIndex, raw.baseAddress, Int32(dataValue.count), nil)
                    }
                } else if let stringValue = value as? String {
                    sqlite3_bind_text(statement, bindIndex, (stringValue as NSString).utf8String, -1, nil)
                } else {
                    sqlite3_bind_null(statement, bindIndex)
                }
                bindIndex += 1
            }
            sqlite3_bind_int(statement, bindIndex, Int32(defaultLayerPK))
            
            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 13, userInfo: [NSLocalizedDescriptionKey: error])
            }
        }
        sqlite3_finalize(statement)
        
        // Mark variant as modified
        let modifiedQuery = "UPDATE ZVARIANT SET ZISMODIFIED = 1 WHERE ZVARIANTUUID = ?;"
        if sqlite3_prepare_v2(db, modifiedQuery, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, (variantUUID as NSString).utf8String, -1, nil)
            sqlite3_step(statement)
        }
        sqlite3_finalize(statement)
    }

    /// Applies metadata overrides to the variant metadata table.
    /// Only updates supported keys present in the metadata dictionary.
    public func applyVariantMetadataOverrides(variantUUID: String, metadata: [String: Any]) throws {
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }

        guard let metadataPK = try fetchVariantMetadataPK(variantUUID: variantUUID) else { return }

        let supportedKeys: Set<String> = [
            "ZBASIC_RATING",
            "ZCOLOR_TAG_INDEX",
            "ZCONTENT_KEYWORDS",
            "ZCONTENT_DESCRIPTION",
            "ZCONTENT_HEADLINE",
            "ZSTATUS_COPYRIGHTNOTICE",
            "ZIMAGE_LOCATION",
            "ZIMAGE_CITY",
            "ZIMAGE_STATE",
            "ZIMAGE_COUNTRY"
        ]

        let filtered = metadata.filter { supportedKeys.contains($0.key) }
        guard !filtered.isEmpty else { return }

        let sortedKeys = filtered.keys.sorted()
        let assignments = sortedKeys.map { "\($0) = ?" }.joined(separator: ", ")
        let query = "UPDATE ZVARIANTMETADATA SET \(assignments) WHERE Z_PK = ?;"
        var statement: OpaquePointer?

        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            var bindIndex: Int32 = 1
            for key in sortedKeys {
                let value = filtered[key]
                if let doubleValue = value as? Double {
                    sqlite3_bind_double(statement, bindIndex, doubleValue)
                } else if let floatValue = value as? Float {
                    sqlite3_bind_double(statement, bindIndex, Double(floatValue))
                } else if let intValue = value as? Int {
                    sqlite3_bind_int(statement, bindIndex, Int32(intValue))
                } else if let boolValue = value as? Bool {
                    sqlite3_bind_int(statement, bindIndex, boolValue ? 1 : 0)
                } else if let stringValue = value as? String {
                    sqlite3_bind_text(statement, bindIndex, (stringValue as NSString).utf8String, -1, nil)
                } else {
                    sqlite3_bind_null(statement, bindIndex)
                }
                bindIndex += 1
            }
            sqlite3_bind_int(statement, bindIndex, Int32(metadataPK))

            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 18, userInfo: [NSLocalizedDescriptionKey: error])
            }
        }
        sqlite3_finalize(statement)
    }

    private func fetchVariantMetadataPK(variantUUID: String) throws -> Int? {
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        let query = """
            SELECT ZMETADATA FROM ZVARIANTLAYER
            WHERE Z_PK = (SELECT ZDEFAULTLAYER FROM ZVARIANT WHERE ZVARIANTUUID = ?);
        """
        var statement: OpaquePointer?
        var metadataPK: Int?

        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, (variantUUID as NSString).utf8String, -1, nil)
            if sqlite3_step(statement) == SQLITE_ROW {
                metadataPK = Int(sqlite3_column_int(statement, 0))
            }
        }
        sqlite3_finalize(statement)
        return metadataPK
    }

    /// Applies smart adjustment deltas to the default layer (exposure + white balance).
    /// The white balance format is preserved as a semicolon-separated triplet.
    public func applySmartAdjustmentDeltas(variantUUID: String, exposureDelta: Double?, kelvinDelta: Double?, tintDelta: Double?) throws {
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        guard let defaultLayerPK = try fetchDefaultLayerPK(variantUUID: variantUUID) else { return }

        let query = "SELECT ZEXPOSURE, ZWHITEBALANCE FROM ZVARIANTLAYER WHERE Z_PK = ?;"
        var statement: OpaquePointer?

        var currentExposure: Double = 0.0
        var currentWhiteBalance: String?

        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_int(statement, 1, Int32(defaultLayerPK))
            if sqlite3_step(statement) == SQLITE_ROW {
                if sqlite3_column_type(statement, 0) != SQLITE_NULL {
                    currentExposure = sqlite3_column_double(statement, 0)
                }
                if let wbText = sqlite3_column_text(statement, 1) {
                    currentWhiteBalance = String(cString: wbText)
                }
            }
        }
        sqlite3_finalize(statement)

        var adjustments: [String: Any] = [:]
        if let exposureDelta, exposureDelta != 0 {
            adjustments["ZEXPOSURE"] = currentExposure + exposureDelta
        }

        if kelvinDelta != nil || tintDelta != nil {
            let wbComponents = parseWhiteBalance(currentWhiteBalance)
            var nextWB = wbComponents
            // TODO: Map Kelvin/Tint deltas to the C1 WB triplet properly.
            // For now, we apply a small linear scale to keep values in the existing range.
            if let kelvinDelta {
                nextWB[0] += kelvinDelta / 1000.0
            }
            if let tintDelta {
                nextWB[2] += tintDelta / 100.0
            }
            adjustments["ZWHITEBALANCE"] = formatWhiteBalance(nextWB)
        }

        guard !adjustments.isEmpty else { return }
        try applyStyleAdjustments(variantUUID: variantUUID, adjustments: adjustments)
    }

    private func parseWhiteBalance(_ value: String?) -> [Double] {
        if let value {
            let parts = value.split(separator: ";").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count >= 3 {
                return [parts[0], parts[1], parts[2]]
            }
        }
        // Default neutral-ish values from observed sessions
        return [2.0, 1.0, 1.5]
    }

    private func formatWhiteBalance(_ values: [Double]) -> String {
        guard values.count >= 3 else { return "2.000000;1.000000;1.500000" }
        return String(format: "%.6f;%.6f;%.6f", values[0], values[1], values[2])
    }

    private func fetchDefaultLayerPK(variantUUID: String) throws -> Int? {
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        let query = "SELECT ZDEFAULTLAYER FROM ZVARIANT WHERE ZVARIANTUUID = ?;"
        var statement: OpaquePointer?
        var layerPK: Int?
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, (variantUUID as NSString).utf8String, -1, nil)
            if sqlite3_step(statement) == SQLITE_ROW {
                layerPK = Int(sqlite3_column_int(statement, 0))
            }
        }
        sqlite3_finalize(statement)
        return layerPK
    }
    
    private func createVariantLayer(variantPK: Int) throws -> Int {
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        let insertQuery = "INSERT INTO ZVARIANTLAYER (ZVARIANT) VALUES (?);"
        var statement: OpaquePointer?
        var layerPK: Int64 = 0
        
        if sqlite3_prepare_v2(db, insertQuery, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_int(statement, 1, Int32(variantPK))
            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 14, userInfo: [NSLocalizedDescriptionKey: error])
            }
            layerPK = sqlite3_last_insert_rowid(db)
        }
        sqlite3_finalize(statement)
        
        let metadataPK = try createVariantMetadata(layerPK: Int(layerPK))
        try updateVariantLayerMetadata(layerPK: Int(layerPK), metadataPK: metadataPK)
        return Int(layerPK)
    }
    
    private func createVariantMetadata(layerPK: Int) throws -> Int {
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        let insertQuery = "INSERT INTO ZVARIANTMETADATA (ZLAYER, ZBASIC_RATING, ZCOLOR_TAG_INDEX) VALUES (?, 0, 0);"
        var statement: OpaquePointer?
        var metadataPK: Int64 = 0
        
        if sqlite3_prepare_v2(db, insertQuery, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_int(statement, 1, Int32(layerPK))
            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 15, userInfo: [NSLocalizedDescriptionKey: error])
            }
            metadataPK = sqlite3_last_insert_rowid(db)
        }
        sqlite3_finalize(statement)
        return Int(metadataPK)
    }
    
    private func updateVariantLayerMetadata(layerPK: Int, metadataPK: Int) throws {
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        let updateQuery = "UPDATE ZVARIANTLAYER SET ZMETADATA = ? WHERE Z_PK = ?;"
        var statement: OpaquePointer?
        
        if sqlite3_prepare_v2(db, updateQuery, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_int(statement, 1, Int32(metadataPK))
            sqlite3_bind_int(statement, 2, Int32(layerPK))
            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 16, userInfo: [NSLocalizedDescriptionKey: error])
            }
        }
        sqlite3_finalize(statement)
    }
    
    private func updateVariantLayerLinks(variantPK: Int, defaultLayerPK: Int, adjustmentLayerPK: Int, combinedLayerPK: Int) throws {
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        let updateQuery = """
            UPDATE ZVARIANT
            SET ZDEFAULTLAYER = ?, ZADJUSTMENTLAYER = ?, ZCOMBINEDSETTINGS = ?
            WHERE Z_PK = ?;
        """
        var statement: OpaquePointer?
        
        if sqlite3_prepare_v2(db, updateQuery, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_int(statement, 1, Int32(defaultLayerPK))
            sqlite3_bind_int(statement, 2, Int32(adjustmentLayerPK))
            sqlite3_bind_int(statement, 3, Int32(combinedLayerPK))
            sqlite3_bind_int(statement, 4, Int32(variantPK))
            
            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 17, userInfo: [NSLocalizedDescriptionKey: error])
            }
        }
        sqlite3_finalize(statement)
    }
    
    /// Reconstructed logic for updating an image's path (e.g., during move to selects/trash).
    public func updateImagePath(imageUUID: String, newPath: String) throws {
        let query = "UPDATE ZIMAGE SET ZSIDECARPATH = ? WHERE ZIMAGEUUID = ?;"
        var statement: OpaquePointer?
        
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, (newPath as NSString).utf8String, -1, nil)
            sqlite3_bind_text(statement, 2, (imageUUID as NSString).utf8String, -1, nil)
            
            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 7, userInfo: [NSLocalizedDescriptionKey: error])
            }
        }
        sqlite3_finalize(statement)
    }
    
    /// Reconstructed logic for saving session metadata.
    public func saveSessionInfo(uuid: String, capture: String?, selects: String?, output: String?, trash: String?) throws {
        let query = "UPDATE ZDOCUMENTCONTENT SET ZCAPTUREFOLDER = ?, ZSELECTSFOLDER = ?, ZOUTPUTFOLDER = ?, ZTRASHFOLDER = ? WHERE ZDOCUMENTUUID = ?;"
        var statement: OpaquePointer?
        
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, (capture as NSString?)?.utf8String, -1, nil)
            sqlite3_bind_text(statement, 2, (selects as NSString?)?.utf8String, -1, nil)
            sqlite3_bind_text(statement, 3, (output as NSString?)?.utf8String, -1, nil)
            sqlite3_bind_text(statement, 4, (trash as NSString?)?.utf8String, -1, nil)
            sqlite3_bind_text(statement, 5, (uuid as NSString).utf8String, -1, nil)
            
            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 8, userInfo: [NSLocalizedDescriptionKey: error])
            }
        }
        sqlite3_finalize(statement)
    }
    
    /// Reconstructed logic for updating variant metadata (rating, color tag) (CORE-009).
    /// Updated to match Capture One 16.7.x schema using ZVARIANTMETADATA.
    public func updateVariantMetadata(uuid: String, rating: Int, colorTag: Int) throws {
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }

        // 1. Update ZVARIANTMETADATA through ZVARIANT -> ZVARIANTLAYER relationship
        let metadataQuery = """
            UPDATE ZVARIANTMETADATA 
            SET ZBASIC_RATING = ?, ZCOLOR_TAG_INDEX = ? 
            WHERE Z_PK = (
                SELECT ZMETADATA FROM ZVARIANTLAYER 
                WHERE Z_PK = (SELECT ZDEFAULTLAYER FROM ZVARIANT WHERE ZVARIANTUUID = ?)
            );
        """
        
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, metadataQuery, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_int(statement, 1, Int32(rating))
            sqlite3_bind_int(statement, 2, Int32(colorTag))
            sqlite3_bind_text(statement, 3, (uuid as NSString).utf8String, -1, nil)
            
            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 10, userInfo: [NSLocalizedDescriptionKey: error])
            }
        }
        sqlite3_finalize(statement)
        
        // 2. Mark variant as modified
        let modifiedQuery = "UPDATE ZVARIANT SET ZISMODIFIED = 1 WHERE ZVARIANTUUID = ?;"
        if sqlite3_prepare_v2(db, modifiedQuery, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, (uuid as NSString).utf8String, -1, nil)
            sqlite3_step(statement)
        }
        sqlite3_finalize(statement)
    }

    /// Links a variant to a collection (ZVARIANTINCOLLECTION).
    public func addVariantToCollection(variantUUID: String, collectionUUID: String) throws {
        let query = """
            INSERT INTO ZVARIANTINCOLLECTION (Z_ENT, ZCOLLECTION, ZVARIANT)
            SELECT 1, 
                   (SELECT Z_PK FROM ZCOLLECTION WHERE ZUUID = ?),
                   (SELECT Z_PK FROM ZVARIANT WHERE ZVARIANTUUID = ?)
            WHERE NOT EXISTS (
                SELECT 1 FROM ZVARIANTINCOLLECTION 
                WHERE ZCOLLECTION = (SELECT Z_PK FROM ZCOLLECTION WHERE ZUUID = ?)
                AND ZVARIANT = (SELECT Z_PK FROM ZVARIANT WHERE ZVARIANTUUID = ?)
            );
        """
        var statement: OpaquePointer?
        
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, (collectionUUID as NSString).utf8String, -1, nil)
            sqlite3_bind_text(statement, 2, (variantUUID as NSString).utf8String, -1, nil)
            sqlite3_bind_text(statement, 3, (collectionUUID as NSString).utf8String, -1, nil)
            sqlite3_bind_text(statement, 4, (variantUUID as NSString).utf8String, -1, nil)
            
            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 12, userInfo: [NSLocalizedDescriptionKey: error])
            }
        }
        sqlite3_finalize(statement)
    }

    /// Reconstructed logic for updating a smart album's predicate
    public func updateSmartAlbumPredicate(uuid: String, predicateSQL: String) throws {
        let query = "UPDATE ZCOLLECTION SET ZPREDICATE = ? WHERE ZUUID = ?;"
        var statement: OpaquePointer?
        
        guard let db = db else { throw NSError(domain: "DataCore", code: 3, userInfo: nil) }
        
        if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, (predicateSQL as NSString).utf8String, -1, nil)
            sqlite3_bind_text(statement, 2, (uuid as NSString).utf8String, -1, nil)
            
            if sqlite3_step(statement) != SQLITE_DONE {
                let error = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(statement)
                throw NSError(domain: "DataCore", code: 13, userInfo: [NSLocalizedDescriptionKey: error])
            }
        }
        sqlite3_finalize(statement)
    }
}
