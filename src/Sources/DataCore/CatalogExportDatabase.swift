import Foundation
import SQLite3

/// Transfers selected native rows into a fresh catalog database, never a pruned source backup.
/// The caller owns both connections and keeps this destination private until assets are copied.
public enum CatalogExportDatabase {
    public struct OriginalLocation {
        public let url: URL
        public let isManaged: Bool
        /// CatalogDocument's logical sidecar path, not a filesystem .cos path.
        public let sidecarPath: String?

        public init(url: URL, isManaged: Bool, sidecarPath: String?) {
            self.url = url
            self.isManaged = isManaged
            self.sidecarPath = sidecarPath
        }
    }

    public struct Transfer {
        public let documentUUID: String
        public let imageIDs: [Int: Int]
        public let variantIDs: [Int: Int]
        public let layerIDs: [Int: Int]
        public let retouchingLayerIDs: [Int: Int]
        public let metadataIDs: [Int: Int]
        public let collectionIDs: [Int: Int]
        public let imageUUIDs: [Int: String]
        public let variantUUIDs: [Int: String]
        /// Source local-layer row identity -> cloned destination mask UUID.
        public let maskUUIDs: [Int: UUID]
    }

    /// `source` must be the immutable snapshot used to resolve `graph`.
    /// `destination` must be a new, empty database; failure rolls back schema and rows together.
    /// Originals must already have their FINAL package paths, not temporary staging paths.
    public static func transfer(
        from source: OpaquePointer, graph: CatalogExportGraph, into destination: OpaquePointer,
        catalogDatabaseURL: URL, originals: [Int: OriginalLocation], date: Date = Date(),
        maskBindings: CatalogExportMaskBindings? = nil
    ) throws -> Transfer {
        guard source != destination, sqlite3_db_readonly(source, "main") == 1,
              sqlite3_get_autocommit(destination) != 0,
              sqlite3_db_readonly(destination, "main") == 0, catalogDatabaseURL.isFileURL else {
            throw failure("Choose a new writable catalog database outside an active transaction.")
        }
        let input = SQL(database: source)
        let output = SQL(database: destination)
        guard try output.rows("SELECT name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%';").isEmpty else {
            throw failure("Catalog export cannot overwrite an existing database.")
        }
        let schema = try input.rows("SELECT type,name,sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY type,name;")
        let tables = schema.filter { $0["type"]?.string == "table" }
        let names = Set(tables.compactMap { $0["name"]?.string })
        let required: Set<String> = ["ZDOCUMENTCONTENT", "ZCOLLECTION", "ZIMAGE", "ZVARIANT", "ZVARIANTLAYER", "ZVARIANTMETADATA", "ZPATHLOCATION"]
        guard required.isSubset(of: names) else { throw failure("The source database is missing its native image graph schema.") }
        // Document/UI state is deliberately NOT transplanted into the new document.
        let handled = required.union(["ZENTITIES", "ZVERSIONINFO", "ZIMAGEINCOLLECTION", "ZVARIANTINCOLLECTION",
            "ZIMAGEINCOLLECTIONPROPERTIES", "ZMETADATA", "ZSIDECAR", "ZKEYWORD", "ZDOCUMENTSETTING",
            "ZPROCESSHISTORY", "ZSELECTEDVARIANTS", "ZCOMPAREVARIANTS", "ZCAPTUREPILOT", "ZENABLEDOUTPUTRECIPE", "ZRETOUCHINGLAYER"])
        for name in names.subtracting(handled) {
            // Measured BLOCKED(original parity): native migration 802 drops
            // ZVARIANTLAYERLOCALADJUSTMENTLINK and resolves local ownership into
            // ZVARIANTLAYER.ZVARIANT, but no exported .cocatalog sample with
            // populated historical tables exists to migrate against; unknown
            // populated tables fail closed rather than being dropped or copied.
            guard try input.rows("SELECT 1 AS present FROM \(quote(name)) LIMIT 1;").isEmpty else {
                throw failure("Catalog export cannot yet transfer the populated native table \(name).")
            }
        }
        let imageIDs = try map(graph.images)
        let variantIDs = try map(graph.variants)
        let layerIDs = try map(graph.layers)
        let retouchingLayerIDs = try map(graph.retouchingLayers)
        let metadataIDs = try map(graph.metadata)
        guard Set(originals.keys) == Set(imageIDs.keys) else { throw failure("Every exported original needs exactly one final location.") }
        var collectionIDs: [Int: Int] = [:]
        var nextCollectionID = 4
        for row in graph.collections {
            guard let id = row["Z_PK"] as? Int else { throw failure("Invalid collection identity.") }
            let entity = row["Z_ENT"] as? Int ?? -1
            if entity == 40 { collectionIDs[id] = 2 }
            else if entity == 39 { collectionIDs[id] = 3 }
            else if entity == 7 && (row["ZNAME"] as? String) == "root" && row["ZPARENT"] == nil { collectionIDs[id] = 1 }
            else {
                collectionIDs[id] = nextCollectionID
                nextCollectionID += 1
            }
        }
        let imageUUIDs = imageIDs.mapValues { _ in UUID().uuidString }
        let variantUUIDs = variantIDs.mapValues { _ in UUID().uuidString }
        let documentUUID = UUID().uuidString
        let rootURL = catalogDatabaseURL.deletingLastPathComponent().standardizedFileURL
        var locationIDs: [String: Int] = [:]
        var locationRows: [Row] = []
        var imageLocations: [Int: Int] = [:]
        var originalPaths = Set<String>()
        for original in graph.originals {
            guard let target = originals[original.imageRowID], target.url.isFileURL,
                  !target.url.path.utf8.contains(0), !target.url.lastPathComponent.isEmpty else {
                throw failure("An exported original has an invalid final path.")
            }
            let folder = target.url.deletingLastPathComponent().standardizedFileURL
            let inside = folder.pathComponents.starts(with: rootURL.pathComponents)
            guard originalPaths.insert(target.url.standardizedFileURL.path).inserted else {
                throw failure("Exported originals cannot overwrite or alias one another's final file path.")
            }
            guard target.isManaged == inside else {
                throw failure("Managed originals must be inside this catalog, and referenced originals outside it.")
            }
            guard original.shouldCopy == target.isManaged else {
                throw failure("The original's final storage must match the requested native copy/reference policy.")
            }
            guard let sidecar = target.sidecarPath, !sidecar.isEmpty,
                  !(sidecar as NSString).isAbsolutePath, !sidecar.utf8.contains(0),
                  sidecar.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  (sidecar as NSString).lastPathComponent == target.url.lastPathComponent else {
                throw failure("An exported original needs a valid native logical sidecar path.")
            }
            if target.isManaged {
                let originalsRoot = rootURL.appendingPathComponent("Originals")
                guard folder.pathComponents.starts(with: originalsRoot.pathComponents),
                      sidecar == FolderPathRelocation.relativePath(from: originalsRoot, to: target.url) else {
                    throw failure("A managed sidecar path must match its native Originals-relative path.")
                }
            }
            if !target.isManaged, target.url.standardizedFileURL != original.sourceURL.standardizedFileURL {
                throw failure("A referenced original cannot silently change its source path.")
            }
            let id: Int
            if let existing = locationIDs[folder.path] { id = existing }
            else {
                id = locationIDs.count + 1
                locationIDs[folder.path] = id
                let macRoot: String
                let relative: String
                let volume: String
                if inside {
                    macRoot = ""
                    volume = ""
                    relative = FolderPathRelocation.relativePath(from: rootURL, to: folder)
                } else if folder.pathComponents.count >= 3, folder.pathComponents[1] == "Volumes" {
                    volume = folder.pathComponents[2]
                    macRoot = "/Volumes/\(volume)"
                    relative = String(folder.path.dropFirst(macRoot.count))
                } else {
                    macRoot = "/"
                    volume = "/"
                    relative = String(folder.path.dropFirst())
                }
                locationRows.append(["Z_PK": .integer(Int64(id)), "Z_ENT": .integer(38),
                    "ZISRELATIVE": .integer(inside ? 1 : 0), "ZMACROOT": .text(macRoot),
                    "ZRELATIVEPATH": .text(relative), "ZVOLUME": .text(volume), "ZWINROOT": .text("")])
            }
            imageLocations[original.imageRowID] = id
        }
        let imageRows = try input.selectedRows("ZIMAGE", IDs: imageIDs.keys)
        let variantRows = try input.selectedRows("ZVARIANT", IDs: variantIDs.keys)
        let layerRows = try input.selectedRows("ZVARIANTLAYER", IDs: layerIDs.keys)
        let retouchingRows = names.contains("ZRETOUCHINGLAYER")
            ? try input.selectedRows("ZRETOUCHINGLAYER", IDs: retouchingLayerIDs.keys) : []
        guard retouchingRows.count == retouchingLayerIDs.count else {
            throw failure("The retouching graph must come from this same source snapshot.")
        }
        let metadataRows = try input.selectedRows("ZVARIANTMETADATA", IDs: metadataIDs.keys)
        if let maskBindings {
            let variantImages = Dictionary(uniqueKeysWithValues: try variantRows.map { row -> (Int, Int) in
                guard let image = row["ZIMAGE"]?.integer else { throw CatalogExportMaskBindings.BindingError.invalidReference }
                return (try identity(row), Int(image))
            })
            var sourceReferences: [Int: CatalogExportMaskBindings.Reference] = [:]
            for row in layerRows {
                let value = row["ZMASKUUID"] ?? .null
                if value == .null || value == .text("") { continue }
                guard let text = value.string, let id = try CatalogExportMaskBindings.uuid(text),
                      row["Z_ENT"]?.integer == 23, let variant = row["ZVARIANT"]?.integer,
                      let image = variantImages[Int(variant)] else {
                    throw CatalogExportMaskBindings.BindingError.invalidReference
                }
                let layer = try identity(row)
                sourceReferences[layer] = .init(layerRowID: layer, variantRowID: Int(variant), imageRowID: image, sourceID: id)
            }
            // Validate against raw snapshot values, not the reader's lossy UTF-8 view.
            // Wrong/stale/incomplete bindings fail before destination schema is created.
            try maskBindings.validate(sourceReferences: sourceReferences)
        }
        var keywordRows: [CatalogExportKeywordLibrary.Record] = []
        if names.contains("ZKEYWORD") {
            let columns = Set(try input.rows("PRAGMA table_info(ZKEYWORD);").compactMap { $0["name"]?.string })
            let nativeColumns: Set<String> = ["Z_ENT", "Z_PK", "ZNAME", "ZPARENT", "ZLEFT", "ZRIGHT", "ZISEXPORTABLE", "ZDESCRIPTION"]
            if nativeColumns.isSubset(of: columns) {
                // New catalog cache = effective imported variant paths + their ancestors.
                // Native catalog import applies variant settings, NOT the unrelated source
                // vocabulary/description/synonym library. Save derives a fresh ZKEYWORD tree.
                keywordRows = try CatalogExportKeywordLibrary.records(from: source, imageIDs: Set(imageIDs.keys))
            } else if !(try input.rows("SELECT 1 AS present FROM ZKEYWORD LIMIT 1;")).isEmpty {
                // TODO: migrate the reconstruction's legacy UUID keyword table to native
                // nested-set persistence before exporting its populated vocabulary.
                throw failure("Legacy keyword vocabulary requires native schema migration before catalog export.")
            }
        }
        // Neither rehydrate through MC* models nor whitelist adjustment keys: preserve every
        // source SQLite value, including NULL, invalid UTF-8 text bytes and opaque mask payloads.
        let oldForeignKeys = try output.rows("PRAGMA foreign_keys;").first?.values.first?.integer ?? 0
        try output.execute("PRAGMA foreign_keys=OFF;")
        defer { try? output.execute("PRAGMA foreign_keys=\(oldForeignKeys);") }
        try output.execute("BEGIN IMMEDIATE;")
        var committed = false
        defer { if !committed { try? output.execute("ROLLBACK;") } }
        for table in tables {
            guard let ddl = table["sql"]?.string else { throw failure("Invalid native schema definition.") }
            guard !ddl.uppercased().contains("CREATE VIRTUAL TABLE") else { throw failure("Native virtual tables require an explicit export rule.") }
            try output.execute(ddl)
        }
        for name in ["ZENTITIES", "ZVERSIONINFO"] where names.contains(name) {
            for row in try input.rows("SELECT * FROM \(quote(name));") { try output.insert(row, into: name) }
        }
        let now = date.timeIntervalSince1970
        // CatalogRow init (AppCoreShared 0x245f2c) delegates to DocumentContentRow;
        // unlike image/collection rows its native discriminator remains NULL.
        try output.insert(["Z_PK": .integer(1), "Z_ENT": .null, "ZDOCUMENTUUID": .text(documentUUID),
            "ZDOCUMENTTYPE": .integer(1), "ZDATECREATED": .real(now), "ZDATEMODIFIED": .real(now),
            "ZOUTPUTCOUNTER": .integer(1), "ZOUTPUTCOUNTERINCREMENT": .integer(1),
            "ZROOTCOLLECTION": .integer(1), "ZSELECTEDCOLLECTION": .integer(2)], into: "ZDOCUMENTCONTENT")
        try output.insert(["Z_PK": .integer(1), "Z_ENT": .integer(7), "ZUUID": .text(UUID().uuidString),
            "ZNAME": .text("root"), "ZDOCUMENT": .integer(1), "ZALLIMAGESCOLLECTION": .integer(2),
            "ZSORTORDER": .text("filename"), "ZCAPTURECOUNTERINCREMENT": .integer(1),
            "ZOUTPUTCOUNTER": .integer(1), "ZOUTPUTCOUNTERINCREMENT": .integer(1), "ZIMPORTCOUNTERINCREMENT": .integer(1),
            "ZDATECREATED": .real(now), "ZDATEMODIFIED": .real(now), "ZCOLLECTIONINDEX": .integer(0)], into: "ZCOLLECTION")
        for (id, entity, name) in [(2, 40, "All Images"), (3, 39, "Catalog")] {
            try output.insert(["Z_PK": .integer(Int64(id)), "Z_ENT": .integer(Int64(entity)),
                "ZUUID": .text(UUID().uuidString), "ZNAME": .text(name), "ZPARENT": .integer(1),
                "ZSORTORDER": .text("filename"),
                "ZCOLLECTIONINDEX": .integer(Int64((id - 1) * 128))], into: "ZCOLLECTION")
        }
        let sourceCollections = try input.selectedRows("ZCOLLECTION", IDs: collectionIDs.keys)
        for row in sourceCollections {
            let id = try identity(row)
            guard let mapped = collectionIDs[id], mapped > 3 else { continue }
            // +[CatalogDocument insertCollections:into:accumulateInto:] 0x101373ca0
            // copies class/name/search criteria and smart criteria, NOT source root roles,
            // selection, counters, folder paths, sort order or Capture Pilot credentials.
            var clone: Row = ["Z_PK": .integer(Int64(mapped)), "Z_ENT": row["Z_ENT"] ?? .null,
                "ZUUID": .text(UUID().uuidString), "ZNAME": row["ZNAME"] ?? .null,
                "ZSEARCHCRITERIA": row["ZSEARCHCRITERIA"] ?? .null,
                "ZSMARTCRITERIA": row["ZSMARTCRITERIA"] ?? .null,
                "ZSORTORDER": .text("filename"),
                "ZPARENT": .integer(Int64((row["ZPARENT"]?.integer.flatMap { collectionIDs[Int($0)] }) ?? 1)),
                "ZCOLLECTIONINDEX": .integer(Int64((mapped - 1) * 128))]
            if (row["Z_ENT"]?.integer ?? 0) == 7 {
                clone["ZDOCUMENT"] = .null
                // ProjectCollectionRow init 0x210cb8-0x210d18; do not import source counters.
                clone["ZCAPTURECOUNTERINCREMENT"] = .integer(1)
                clone["ZOUTPUTCOUNTERINCREMENT"] = .integer(1)
                clone["ZOUTPUTCOUNTER"] = .integer(1)
                clone["ZIMPORTCOUNTERINCREMENT"] = .integer(1)
            }
            try output.insert(clone, into: "ZCOLLECTION")
        }
        for row in locationRows { try output.insert(row, into: "ZPATHLOCATION") }
        for var row in imageRows {
            let id = try identity(row)
            guard let target = originals[id], let newID = imageIDs[id], let uuid = imageUUIDs[id], let location = imageLocations[id] else {
                throw failure("An original is missing its export identity or location.")
            }
            row["Z_PK"] = .integer(Int64(newID))
            row["ZIMAGEUUID"] = .text(uuid)
            row["ZIMAGELOCATION"] = .integer(Int64(location))
            row["ZIMAGEFILENAME"] = .text(target.url.lastPathComponent)
            row["ZISINSIDECATALOG"] = .integer(target.isManaged ? 1 : 0)
            row["ZSIDECARPATH"] = target.sidecarPath.map(Value.text) ?? .null
            row["ZIMPORTDATE"] = .real(now)
            try output.insert(row, into: "ZIMAGE")
        }
        for var row in variantRows {
            let id = try identity(row)
            row["Z_PK"] = .integer(Int64(variantIDs[id]!))
            row["ZVARIANTUUID"] = .text(variantUUIDs[id]!)
            try remap(&row, columns: ["ZIMAGE"], through: imageIDs)
            try remap(&row, columns: ["ZDEFAULTLAYER", "ZADJUSTMENTLAYER", "ZCOMBINEDSETTINGS"], through: layerIDs)
            try output.insert(row, into: "ZVARIANT")
        }
        for var row in layerRows {
            let id = try identity(row)
            row["Z_PK"] = .integer(Int64(layerIDs[id]!))
            try remap(&row, columns: ["ZVARIANT"], through: variantIDs)
            try remap(&row, columns: ["ZMETADATA"], through: metadataIDs)
            if let maskID = maskBindings?.replacements[id] { row["ZMASKUUID"] = .text(maskID.uuidString) }
            try output.insert(row, into: "ZVARIANTLAYER")
        }
        for var row in metadataRows {
            let id = try identity(row)
            row["Z_PK"] = .integer(Int64(metadataIDs[id]!))
            try remap(&row, columns: ["ZLAYER"], through: layerIDs)
            try output.insert(row, into: "ZVARIANTMETADATA")
        }
        for var row in retouchingRows {
            let id = try identity(row)
            guard let owner = row["ZVARIANT"]?.integer, owner > 0, variantIDs[Int(owner)] != nil else {
                throw failure("A retouching layer has no scoped variant owner.")
            }
            row["Z_PK"] = .integer(Int64(retouchingLayerIDs[id]!))
            try remap(&row, columns: ["ZVARIANT"], through: variantIDs)
            // MOVariant 0xcffb4 saves faces with their variant owner. Keep all native
            // face/crop/amount/opacity fields and unknown payloads without parsing them.
            // TODO: clone all retouch masks consistently with .comask serialization;
            // preserving UUIDs/bytes here is a lossless transfer, not native mask cloning.
            try output.insert(row, into: "ZRETOUCHINGLAYER")
        }
        for keyword in keywordRows {
            // KeywordTreeFromPath 0x74e04 initializes isExcluded=false; native RowsFromTree
            // 0x6ee60 XORs that flag to persist ZISEXPORTABLE=true. Roots have NULL parents.
            try output.insert(["Z_PK": .integer(Int64(keyword.id)), "Z_ENT": .integer(44),
                "ZNAME": .bytes(keyword.name, isText: true), "ZPARENT": keyword.parent.map { .integer(Int64($0)) } ?? .null,
                "ZLEFT": .integer(Int64(keyword.left)), "ZRIGHT": .integer(Int64(keyword.right)),
                "ZISEXPORTABLE": .integer(1), "ZDESCRIPTION": .null], into: "ZKEYWORD")
        }
        if names.contains("ZIMAGEINCOLLECTION") {
            for (index, link) in graph.imageMembership.enumerated() {
                guard let image = link["ZIMAGE"] as? Int, let collection = link["ZCOLLECTION"] as? Int,
                      let newImage = imageIDs[image], let newCollection = collectionIDs[collection] else { throw failure("Invalid image membership.") }
                try output.insert(["Z_PK": .integer(Int64(index + 1)), "Z_ENT": .integer(47),
                    "ZIMAGE": .integer(Int64(newImage)), "ZCOLLECTION": .integer(Int64(newCollection))], into: "ZIMAGEINCOLLECTION")
            }
        }
        if names.contains("ZVARIANTINCOLLECTION") {
            var links = Set<String>()
            var next = 1
            var variantToImage: [Int: Int] = [:]
            for row in variantRows {
                guard let image = row["ZIMAGE"]?.integer, imageIDs[Int(image)] != nil else {
                    throw failure("A variant is missing its exported source image.")
                }
                variantToImage[try identity(row)] = Int(image)
            }
            for collection in graph.collections where [2, 6].contains(collection["Z_ENT"] as? Int ?? -1) {
                guard let oldCollection = collection["Z_PK"] as? Int, let newCollection = collectionIDs[oldCollection] else { continue }
                var members = Set(graph.imageMembership.filter { ($0["ZCOLLECTION"] as? Int) == oldCollection }.compactMap { $0["ZIMAGE"] as? Int })
                for link in graph.variantMembership where (link["ZCOLLECTION"] as? Int) == oldCollection {
                    if let variant = link["ZVARIANT"] as? Int, let image = variantToImage[variant] { members.insert(image) }
                }
                // POCaptureOneCatalogImporter 0x101427fe8 tests source IMAGE membership;
                // POImporter then adds destination-image variants to each mapped collection.
                for (oldVariant, oldImage) in variantToImage.sorted(by: { $0.key < $1.key }) where members.contains(oldImage) {
                    guard let newVariant = variantIDs[oldVariant], links.insert("\(newCollection):\(newVariant)").inserted else { continue }
                    try output.insert(["Z_PK": .integer(Int64(next)), "Z_ENT": .integer(48),
                        "ZVARIANT": .integer(Int64(newVariant)), "ZCOLLECTION": .integer(Int64(newCollection))], into: "ZVARIANTINCOLLECTION")
                    next += 1
                }
            }
        }
        for table in ["ZIMAGEINCOLLECTIONPROPERTIES", "ZMETADATA"] where names.contains(table) {
            var next = 1
            for var row in try input.rows("SELECT * FROM \(quote(table)) ORDER BY Z_PK;") {
                if let image = row["ZIMAGE"]?.integer, image > 0, imageIDs[Int(image)] == nil { continue }
                if let variant = row["ZVARIANT"]?.integer, variant > 0, variantIDs[Int(variant)] == nil { continue }
                if let collection = row["ZCOLLECTION"]?.integer, collection > 0, collectionIDs[Int(collection)] == nil { continue }
                guard row["ZIMAGE"]?.integer != nil || row["ZVARIANT"]?.integer != nil else { continue }
                row["Z_PK"] = .integer(Int64(next))
                try remap(&row, columns: ["ZIMAGE"], through: imageIDs)
                try remap(&row, columns: ["ZVARIANT"], through: variantIDs)
                try remap(&row, columns: ["ZCOLLECTION"], through: collectionIDs)
                try output.insert(row, into: table)
                next += 1
            }
        }
        if names.contains("ZSIDECAR") {
            var next = 1
            // LccID binds the registration. The bitmap hash describes the
            // reference image and cannot select a profile file by its SHA-1.
            let keys = Set(layerRows.compactMap { $0["ZLENSLCC"]?.string }.filter { !$0.isEmpty })
            var copied = Set<String>()
            for var row in try input.rows("SELECT * FROM ZSIDECAR ORDER BY Z_PK;") {
                if let image = row["ZIMAGE"]?.integer {
                    guard imageIDs[Int(image)] != nil else { continue }
                    // Measured BLOCKED(original parity): legacy filesystem sidecar rows
                    // (the reconstruction's ZPATH shape - genuine native rows carry
                    // ZFILEHASH) need a real legacy-document sample to remap through
                    // the asset copier; they fail closed rather than being transplanted.
                    throw failure("Legacy filesystem sidecar rows require asset-path remapping.")
                }
                guard row["ZTYPE"]?.integer == 1, let name = row["ZNAME"]?.string, keys.contains(name) else { continue }
                guard copied.insert(name).inserted, row["ZFILEHASH"]?.string != nil,
                      row["ZDISPLAYNAME"]?.string != nil else {
                    throw failure("The selected LCC registration is incomplete or ambiguous.")
                }
                row["Z_PK"] = .integer(Int64(next))
                try output.insert(row, into: "ZSIDECAR")
                next += 1
            }
        }
        // Triggers are installed AFTER transfer so copying data cannot run source-document
        // callbacks or silently rewrite opaque settings. Constraints/indices still validate it.
        for object in schema where object["type"]?.string != "table" {
            if let ddl = object["sql"]?.string { try output.execute(ddl) }
        }
        guard try output.rows("PRAGMA foreign_key_check;").isEmpty,
              try output.rows("PRAGMA integrity_check;").first?.values.first?.string == "ok" else {
            throw failure("The exported native catalog graph failed integrity verification.")
        }
        try output.execute("COMMIT;")
        committed = true
        return Transfer(documentUUID: documentUUID, imageIDs: imageIDs, variantIDs: variantIDs,
            layerIDs: layerIDs, retouchingLayerIDs: retouchingLayerIDs,
            metadataIDs: metadataIDs, collectionIDs: collectionIDs,
            imageUUIDs: imageUUIDs, variantUUIDs: variantUUIDs, maskUUIDs: maskBindings?.replacements ?? [:])
    }

    private static func map(_ rows: [[String: Any]]) throws -> [Int: Int] {
        var result: [Int: Int] = [:]
        for row in rows {
            guard let id = row["Z_PK"] as? Int, id > 0, result[id] == nil else { throw failure("Invalid export row identity.") }
            result[id] = result.count + 1
        }
        return result
    }

    private static func identity(_ row: Row) throws -> Int {
        guard let id = row["Z_PK"]?.integer, id > 0 else { throw failure("Invalid native row identity.") }
        return Int(id)
    }

    private static func remap(_ row: inout Row, columns: [String], through mapping: [Int: Int]) throws {
        for column in columns {
            guard let value = row[column], value != .null else { continue }
            guard let old = value.integer else { throw failure("Invalid native relation \(column).") }
            if old == 0 { continue }
            guard let new = mapping[Int(old)] else { throw failure("A native relation \(column) falls outside the export graph.") }
            row[column] = .integer(Int64(new))
        }
    }

    private typealias Row = [String: Value]
    private enum Value: Equatable {
        case null, integer(Int64), real(Double), bytes(Data, isText: Bool)
        static func text(_ string: String) -> Value { .bytes(Data(string.utf8), isText: true) }
        var integer: Int64? { if case let .integer(value) = self { return value }; return nil }
        var string: String? { if case let .bytes(bytes, true) = self { return String(data: bytes, encoding: .utf8) }; return nil }
    }

    private struct SQL {
        let database: OpaquePointer
        func execute(_ query: String) throws {
            guard sqlite3_exec(database, query, nil, nil, nil) == SQLITE_OK else { throw error() }
        }
        func rows(_ query: String) throws -> [Row] {
            let statement = try prepare(query)
            defer { sqlite3_finalize(statement) }
            var result: [Row] = []
            while true {
                let status = sqlite3_step(statement)
                if status == SQLITE_DONE { return result }
                guard status == SQLITE_ROW else { throw error() }
                var row: Row = [:]
                for column in 0..<sqlite3_column_count(statement) {
                    let name = String(cString: sqlite3_column_name(statement, column))
                    let type = sqlite3_column_type(statement, column)
                    switch type {
                    case SQLITE_INTEGER: row[name] = .integer(sqlite3_column_int64(statement, column))
                    case SQLITE_FLOAT: row[name] = .real(sqlite3_column_double(statement, column))
                    case SQLITE_TEXT, SQLITE_BLOB:
                        let count = Int(sqlite3_column_bytes(statement, column))
                        let pointer = sqlite3_column_blob(statement, column)
                        guard count == 0 || pointer != nil else { throw error() }
                        let bytes = count > 0 ? Data(bytes: pointer!, count: count) : Data()
                        row[name] = .bytes(bytes, isText: type == SQLITE_TEXT)
                    default: row[name] = .null
                    }
                }
                result.append(row)
            }
        }
        func selectedRows(_ table: String, IDs: Dictionary<Int, Int>.Keys) throws -> [Row] {
            let wanted = Set(IDs)
            let selected = try rows("SELECT * FROM \(quote(table)) ORDER BY Z_PK;").filter { row in
                row["Z_PK"]?.integer.map { wanted.contains(Int($0)) } ?? false
            }
            guard selected.count == wanted.count else { throw failure("An exported \(table) row is missing from the source snapshot.") }
            return selected
        }
        func insert(_ row: Row, into table: String) throws {
            let columns = Set(try rows("PRAGMA table_info(\(quote(table))); ").compactMap { $0["name"]?.string })
            let keys = row.keys.filter(columns.contains).sorted()
            guard !keys.isEmpty else { throw failure("Invalid native export table \(table).") }
            let statement = try prepare("INSERT INTO \(quote(table)) (\(keys.map(quote).joined(separator: ","))) VALUES (\(Array(repeating: "?", count: keys.count).joined(separator: ",")));")
            defer { sqlite3_finalize(statement) }
            for (offset, key) in keys.enumerated() {
                let index = Int32(offset + 1)
                let status: Int32
                switch row[key]! {
                case .null: status = sqlite3_bind_null(statement, index)
                case let .integer(value): status = sqlite3_bind_int64(statement, index, value)
                case let .real(value): status = sqlite3_bind_double(statement, index, value)
                case let .bytes(bytes, isText):
                    guard bytes.count <= Int(Int32.max) else { throw failure("A native payload exceeds SQLite's bind limit.") }
                    if bytes.isEmpty && !isText { status = sqlite3_bind_zeroblob(statement, index, 0) }
                    else {
                        var terminated = bytes
                        terminated.append(0)
                        status = terminated.withUnsafeBytes { buffer in
                            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                            return isText ? sqlite3_bind_text(statement, index, buffer.baseAddress!.assumingMemoryBound(to: CChar.self), Int32(bytes.count), transient)
                                : sqlite3_bind_blob(statement, index, buffer.baseAddress, Int32(bytes.count), transient)
                        }
                    }
                }
                guard status == SQLITE_OK else { throw error() }
            }
            guard sqlite3_step(statement) == SQLITE_DONE else { throw error() }
        }
        private func prepare(_ query: String) throws -> OpaquePointer {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK, let statement else { throw error() }
            return statement
        }
        private func error() -> NSError { failure(String(cString: sqlite3_errmsg(database))) }
    }

    private static func quote(_ identifier: String) -> String { "\"\(identifier.replacingOccurrences(of: "\"", with: "\"\""))\"" }
    private static func failure(_ message: String) -> NSError {
        NSError(domain: "CatalogExportDatabase", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
