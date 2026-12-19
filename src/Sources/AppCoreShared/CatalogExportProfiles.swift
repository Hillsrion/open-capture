import CryptoKit
import DataCore
import Foundation
import ImageCore

/// Read-only resolution of exact native profile keys. No prefix scan certifies identities.
public enum CatalogExportProfiles {
    public enum Source: Sendable {
        /// Caller-resolved CaptureOne root, including native temporary mirrors if applicable.
        /// Supply the native priority array, not a list sorted by filesystem contents.
        /// Native assumesExistence selects the first EXISTING FOLDER, not the first profile.
        case session(captureOneFolderURL: URL, settingsFoldersByPriority: [String], assumesExistence: Bool)
        case catalog(containingFolderURL: URL)
        case unsupportedLayout(String)
    }

    /// `storedKey` is the exact native lensLCC/SidecarID filename, without adding .lcc.
    /// Original ModelCore MCAdjLayerKeys +0x310 = lccName, +0x318 = lccProfile;
    /// MOImage 0x15225c unions all variants' lccName values, not profile display names.
    /// `displayName` is the resolved MCLCCProfile getter, not a filename-derived label.
    public struct LCC: Hashable, Sendable {
        public let storedKey: String
        public let displayName: String
        fileprivate let fileHash: String?
        fileprivate let bitmapHash: String?
        public init(storedKey: String, displayName: String) {
            self.storedKey = storedKey
            self.displayName = displayName
            fileHash = nil
            bitmapHash = nil
        }

        fileprivate init(registeredKey: String, displayName: String, fileHash: String, bitmapHash: String?) {
            storedKey = registeredKey
            self.displayName = displayName
            self.fileHash = fileHash
            self.bitmapHash = bitmapHash
        }
    }

    /// Resolved ICCProfile getters, independent of the persisted sidecar filename.
    /// Original ModelCore MCAdjLayerKeys +0x1a0 = iccProfilePath, +0x1a8 = iccProfile.
    /// Customness MUST come from !isAppBundleProfile, not extension or camera-name heuristics.
    public struct ICC: Equatable, Sendable {
        public let storedKey: String
        public let profileFilename: String
        public let profileExtension: String
        public let isAppBundleProfile: Bool?
        public init(storedKey: String, profileFilename: String, profileExtension: String,
                    isAppBundleProfile: Bool?) {
            self.storedKey = storedKey
            self.profileFilename = profileFilename
            self.profileExtension = profileExtension
            self.isAppBundleProfile = isAppBundleProfile
        }
    }

    /// A boundary for already-resolved native getter values at one frozen layer revision.
    /// MOVariant 0xefb34/0xefe80 uses MCVariant.layerObjectForLayerKey:sidecarsTracker:.
    /// ModelCore 0x9fc14/0x9e7d0 resolves SideCarID through TryGetSideCarBuffer; a SQL
    /// string or adjacent profile is not itself the resulting ICCProfile/MCLCCProfile.
    /// This is deliberately NOT an arbitrary dictionary/archive parser.
    public struct LayerKeys: Equatable, Sendable {
        public let lcc: LCC?
        public let icc: ICC?
        public init(lcc: LCC? = nil, icc: ICC? = nil) { self.lcc = lcc; self.icc = icc }
    }

    public struct NamedResolution: Equatable, Sendable {
        public let inventory: CatalogExportAuxiliaries.Inventory
        public let referencedCatalogLCCNames: [String]
        public let referencedCatalogICCNames: [String]
        public let profileDestinations: [URL: String]
    }

    /// Issued only by resolve(graph:...). Getter classifications remain the explicit native
    /// boundary; callers cannot construct a certification or transplant it to another graph.
    public struct LayerCertification: Equatable, Sendable {
        public let imageRowIDs: Set<Int>
        public let lccStoredKey: String?
        fileprivate let bitmapHash: String?
        public let iccStoredKey: String?
        public let isAppBundleICC: Bool?

        fileprivate init(imageRowIDs: Set<Int>, keys: LayerKeys?) {
            self.imageRowIDs = imageRowIDs
            lccStoredKey = keys?.lcc?.storedKey
            bitmapHash = keys?.lcc?.bitmapHash
            iccStoredKey = keys?.icc?.storedKey
            isAppBundleICC = keys?.icc?.isAppBundleProfile
        }
    }

    public struct Resolution: Sendable {
        /// Profile-only inventories; combine with non-profile auxiliaries before asset planning.
        public let inventories: [Int: CatalogExportAuxiliaries.Inventory]
        public let profileDestinations: [URL: String]
        public let certificationsByLayer: [Int: LayerCertification]
        fileprivate let revision: GraphRevision
        let sharedCalibrations: Set<String>

        /// Legacy callers may inspect this set; new planning uses the sealed layer evidence.
        public var profilesVerifiedForImages: Set<Int> { Set(inventories.keys) }

        public var bundledICCKeysByLayer: [Int: String] {
            certificationsByLayer.compactMapValues { $0.isAppBundleICC == true ? $0.iccStoredKey : nil }
        }

        public var bundledICCKeysByImage: [Int: Set<String>] {
            var result: [Int: Set<String>] = [:]
            for certification in certificationsByLayer.values where certification.isAppBundleICC == true {
                if let key = certification.iccStoredKey {
                    for image in certification.imageRowIDs { result[image, default: []].insert(key) }
                }
            }
            return result
        }

        fileprivate init(inventories: [Int: CatalogExportAuxiliaries.Inventory], profileDestinations: [URL: String],
                         certificationsByLayer: [Int: LayerCertification], revision: GraphRevision,
                         sharedCalibrations: Set<String>) {
            self.sharedCalibrations = sharedCalibrations
            self.inventories = inventories
            self.profileDestinations = profileDestinations
            self.certificationsByLayer = certificationsByLayer
            self.revision = revision
        }

        /// Pure validation: never rereads a live database or infers a bundle identity from paths.
        func validate(graph: CatalogExportGraph) throws {
            guard try GraphRevision(graph) == revision else { throw ResolutionError.staleResolution }
            let scope = try CatalogExportProfiles.scope(graph)
            guard Set(scope.originals.keys) == Set(inventories.keys),
                  Set(scope.layerImages.keys) == Set(certificationsByLayer.keys) else {
                throw ResolutionError.staleResolution
            }
            for row in graph.layers {
                let id = row["Z_PK"] as! Int // scope validated identities and ownership.
                guard let certification = certificationsByLayer[id],
                      certification.imageRowIDs == scope.layerImages[id] else { throw ResolutionError.staleResolution }
                try CatalogExportProfiles.match(row["ZLENSLCC"], storedKey: certification.lccStoredKey,
                                                layer: id, key: "ZLENSLCC")
                try CatalogExportProfiles.match(row["ZICCPROFILE"], storedKey: certification.iccStoredKey,
                                                layer: id, key: "ZICCPROFILE")
                if certification.iccStoredKey != nil, certification.isAppBundleICC == nil {
                    throw ResolutionError.unresolvedLayerKey(layer: id, key: "ZICCPROFILE")
                }
                try CatalogExportProfiles.match(row["ZLENSLCCBITMAPHASH"], storedKey: certification.bitmapHash,
                                                layer: id, key: "ZLENSLCCBITMAPHASH")
            }
        }
    }

    public enum ResolutionError: Error, Equatable {
        case unsupportedLayout(String)
        case invalidName(String)
        case unsafeFile(URL)
        case missingProfile(URL)
        case unknownICCClassification(String)
        case unresolvedLayerKey(layer: Int, key: String)
        case mismatchedLayerKey(layer: Int, key: String)
        case requiresDestinationRebinding(layer: Int, key: String)
        case invalidGraph(String)
        case conflictingDestination(String)
        case staleResolution
    }

    /// AppCoreShared 0xa159c-0xa16d8: bundle path resolves symlinks; profile.path does not.
    /// Both comparisons are native STRING prefixes, plus the exact EMBEDDED sentinel.
    /// The cultural heritage root is AppCoreConstants.culturalHeritageFolderPath, NOT Profiles.
    public static func isAppBundleProfile(profilePath: String, profileName: String,
                                          imageCoreResourcesBundleURL: URL,
                                          culturalHeritageFolderURL: URL) throws -> Bool {
        let bundle = try absolute(imageCoreResourcesBundleURL).resolvingSymlinksInPath().path
        let heritage = try absolute(culturalHeritageFolderURL).appendingPathComponent("Profiles").path
        guard !profilePath.contains("\0") else { throw ResolutionError.invalidName(profilePath) }
        return profileName == "EMBEDDED" || profilePath.hasPrefix(bundle) || profilePath.hasPrefix(heritage)
    }

    /// Exact native source filesystem resolution, without inferring display names or customness.
    /// AppCoreShared 0xd1ff4/0xd2108/0xd24d8: session <FULL original>.<key>.<extension>.
    /// Catalog 0xd2318/0xd2728: Adjustments/{LCC,ICC}/<stored key>.<extension>.
    /// Destination naming: lcc ops 0x1dd2a0 displayName; custom ICC ops 0x1ddaf0-0x1ddb28.
    public static func resolveNamed(originalURL: URL, source: Source, lccs: [LCC] = [],
                                    iccs: [ICC] = [], fileManager: FileManager = .default) throws -> NamedResolution {
        let original = try absolute(originalURL)
        if let attrs = try attributes(original, fileManager: fileManager),
           attrs[.type] as? FileAttributeType != .typeRegular {
            throw ResolutionError.unsafeFile(original)
        }
        guard original.pathExtension.lowercased() != "eip" else {
            // TODO: PackageFileManager member unpacking and cached ICC lookup (0xf67b4).
            throw ResolutionError.unsupportedLayout("EIP profiles require package-aware resolution")
        }
        let root: URL
        let settings: URL
        let catalog: Bool
        switch source {
        case .catalog(let containingFolder):
            root = try absolute(containingFolder)
            settings = original.deletingLastPathComponent().appendingPathComponent("CaptureOne")
                .appendingPathComponent(CatalogExportAuxiliaries.defaultSettingsFolderName)
            catalog = true
        case .session(let captureOne, let priority, let assumesExistence):
            root = try absolute(captureOne)
            guard let first = priority.first else {
                throw ResolutionError.unsupportedLayout("Native settings-folder priority is unknown")
            }
            for name in priority { try component(name) }
            var selected = first
            if assumesExistence {
                for name in priority where try directoryExists(root: root, path: name, fileManager: fileManager) {
                    selected = name
                    break
                }
            }
            settings = root.appendingPathComponent(selected)
            catalog = false
        case .unsupportedLayout(let reason): throw ResolutionError.unsupportedLayout(reason)
        }
        var files: [CatalogExportAuxiliaries.File] = []
        var destinations: [URL: String] = [:]
        var owners: [String: URL] = [:]
        var lccNames = Set<String>()
        var iccNames = Set<String>()
        func add(_ kind: CatalogExportAuxiliaries.Kind, name: String, destination: String) throws {
            let relative = catalog ? "Adjustments/\(kind == .lcc ? "LCC" : "ICC")/\(name)"
                : "\(settings.lastPathComponent)/\(original.lastPathComponent).\(name)"
            let url = try requiredFile(root: root, path: relative, fileManager: fileManager)
            try insert(url: url, destination: destination, destinations: &destinations, owners: &owners)
            let file = CatalogExportAuxiliaries.File(kind: kind, sourceURL: url, rootURL: root, relativePath: relative)
            if !files.contains(file) { files.append(file) }
        }
        var checked = Set<LCC>()
        for lcc in lccs where checked.insert(lcc).inserted {
            try component(lcc.storedKey)
            // Registrations preserve the SQL storage key and its display name
            // separately. Two calibration IDs may share one user-facing label.
            let key = lcc.fileHash == nil ? lcc.displayName : lcc.storedKey
            try component(key)
            let destination = "Adjustments/LCC/\(key).lcc"
            try add(.lcc, name: "\(lcc.storedKey).lcc", destination: destination)
            if let digest = lcc.fileHash {
                guard let url = owners[destination] else { throw ResolutionError.conflictingDestination(destination) }
                try verifyProfile(at: url, fileHash: digest, bitmapHash: lcc.bitmapHash)
            }
            if catalog { lccNames.insert(lcc.storedKey) }
        }
        for icc in iccs {
            try component(icc.storedKey)
            guard let bundled = icc.isAppBundleProfile else {
                throw ResolutionError.unknownICCClassification(icc.storedKey)
            }
            if bundled { continue } // Includes EMBEDDED; no copy or guessed catalog profile.
            let ext = icc.profileExtension
            try component(icc.profileFilename)
            guard ["icc", "icm"].contains(ext.lowercased()),
                  (icc.profileFilename as NSString).pathExtension == ext else {
                throw ResolutionError.invalidName(icc.profileFilename)
            }
            // TODO: prove extensionless stored-key fallback to kICCProfileExtension (0xf6894)
            // before accepting it; full referenced filenames deliberately keep icc/icm guards.
            try iccFilename(icc.storedKey)
            let stem = (icc.profileFilename as NSString).deletingPathExtension
            try component(stem)
            try add(.icc, name: icc.storedKey, destination: "Adjustments/ICC/\(stem).\(ext)")
            if catalog { iccNames.insert(icc.storedKey) }
        }
        files.sort { ($0.kind.rawValue, $0.sourceURL.path) < ($1.kind.rawValue, $1.sourceURL.path) }
        return NamedResolution(inventory: .init(originalURL: original, settingsFolderURL: settings, files: files),
                               referencedCatalogLCCNames: lccNames.sorted(), referencedCatalogICCNames: iccNames.sorted(),
                               profileDestinations: destinations)
    }

    /// Resolves EVERY transferred layer, including default/adjustment/combined and local layers.
    /// For registered LCCs, pass the reader for the frozen export snapshot. The
    /// profile must match both its registration and any supplied bitmap hash.
    /// ICCs and legacy name-only references still require explicit getter keys.
    public static func resolve(graph: CatalogExportGraph, sources: [Int: Source],
                               nativeKeysByLayer: [Int: LayerKeys] = [:],
                               registrations: DatabaseReader? = nil,
                               fileManager: FileManager = .default) throws -> Resolution {
        let scope = try scope(graph)
        let originals = scope.originals
        guard Set(sources.keys) == Set(originals.keys) else {
            throw ResolutionError.invalidGraph("Every original needs an exact native profile source")
        }
        var lccs: [Int: [LCC]] = [:]
        var iccs: [Int: [ICC]] = [:]
        var certifications: [Int: LayerCertification] = [:]
        for row in graph.layers {
            let id = row["Z_PK"] as! Int // scope validated identities and ownership.
            let images = scope.layerImages[id]!
            var keys = nativeKeysByLayer[id]
            if let name = row["ZLENSLCC"] as? String, !name.isEmpty,
               let registration = try registrations?.lccRegistration(name: name) {
                if let provided = keys?.lcc,
                   provided.storedKey != name || provided.displayName != registration.displayName {
                    throw ResolutionError.mismatchedLayerKey(layer: id, key: "ZLENSLCC")
                }
                let bitmap = row["ZLENSLCCBITMAPHASH"] as? String
                let lcc = LCC(registeredKey: name, displayName: registration.displayName, fileHash: registration.hash,
                              bitmapHash: bitmap?.isEmpty == false ? bitmap : nil)
                keys = .init(lcc: lcc, icc: keys?.icc)
            }
            if nonempty(row["ZLENSLCCBITMAPHASH"]), keys?.lcc?.bitmapHash == nil {
                throw ResolutionError.unresolvedLayerKey(layer: id, key: "ZLENSLCCBITMAPHASH")
            }
            try match(row["ZLENSLCC"], storedKey: keys?.lcc?.storedKey, layer: id, key: "ZLENSLCC")
            try match(row["ZICCPROFILE"], storedKey: keys?.icc?.storedKey, layer: id, key: "ZICCPROFILE")
            // Without a registration the destination must already have the SQL name.
            if let lcc = keys?.lcc, lcc.fileHash == nil, !lcc.storedKey.utf8.elementsEqual(lcc.displayName.utf8) {
                throw ResolutionError.requiresDestinationRebinding(layer: id, key: "ZLENSLCC")
            }
            if let icc = keys?.icc, icc.isAppBundleProfile == false,
               !icc.storedKey.utf8.elementsEqual(icc.profileFilename.utf8) {
                throw ResolutionError.requiresDestinationRebinding(layer: id, key: "ZICCPROFILE")
            }
            certifications[id] = LayerCertification(imageRowIDs: images, keys: keys)
            for image in images {
                if let lcc = keys?.lcc { lccs[image, default: []].append(lcc) }
                if let icc = keys?.icc { iccs[image, default: []].append(icc) }
            }
        }
        guard Set(nativeKeysByLayer.keys).isSubset(of: scope.layerImages.keys) else {
            throw ResolutionError.invalidGraph("Out-of-scope native keys")
        }
        // Copy primitive values, not references to mutable NSDictionary/NSData instances.
        let revision = try GraphRevision(graph)
        var inventories: [Int: CatalogExportAuxiliaries.Inventory] = [:]
        var destinations: [URL: String] = [:]
        var owners: [String: URL] = [:]
        var shared = Set<String>()
        var verified = Set<String>()
        for id in originals.keys.sorted() {
            let named = try resolveNamed(originalURL: originals[id]!, source: sources[id]!,
                                         lccs: lccs[id] ?? [], iccs: iccs[id] ?? [], fileManager: fileManager)
            inventories[id] = named.inventory
            let registered = Set((lccs[id] ?? []).compactMap {
                $0.fileHash != nil ? "Adjustments/LCC/\($0.storedKey).lcc" : nil
            })
            for (url, path) in named.profileDestinations {
                if let prior = owners[path], prior != url, registered.contains(path), verified.contains(path) {
                    // Session files have different original-specific prefixes.
                    // Publish one copy only for byte-identical verified files.
                    guard try readProfile(prior) == readProfile(url),
                          destinations[url].map({ $0 == path }) ?? true else {
                        throw ResolutionError.conflictingDestination(path)
                    }
                    destinations[url] = path
                    shared.insert(path)
                } else {
                    try insert(url: url, destination: path, destinations: &destinations, owners: &owners)
                }
            }
            verified.formUnion(registered)
        }
        return Resolution(inventories: inventories, profileDestinations: destinations,
                          certificationsByLayer: certifications, revision: revision, sharedCalibrations: shared)
    }

    private struct Scope {
        let originals: [Int: URL]
        let layerImages: [Int: Set<Int>]
    }

    private static func scope(_ graph: CatalogExportGraph) throws -> Scope {
        var originals: [Int: URL] = [:]
        for original in graph.originals {
            guard original.imageRowID > 0, originals.updateValue(original.sourceURL, forKey: original.imageRowID) == nil else {
                throw ResolutionError.invalidGraph("Invalid or duplicate original identity")
            }
        }
        var variants: [Int: Int] = [:]
        var internalLayers: [Int: Set<Int>] = [:]
        for row in graph.variants {
            guard let id = row["Z_PK"] as? Int, id > 0, let image = row["ZIMAGE"] as? Int,
                  originals[image] != nil, variants.updateValue(image, forKey: id) == nil else {
                throw ResolutionError.invalidGraph("Missing, foreign or duplicate variant identity")
            }
            for key in ["ZDEFAULTLAYER", "ZADJUSTMENTLAYER", "ZCOMBINEDSETTINGS"] {
                if let layer = row[key] as? Int, layer > 0 { internalLayers[layer, default: []].insert(image) }
            }
        }
        var layerImages: [Int: Set<Int>] = [:]
        for row in graph.layers {
            guard let id = row["Z_PK"] as? Int, id > 0, layerImages[id] == nil else {
                throw ResolutionError.invalidGraph("Missing or duplicate layer identity")
            }
            var images = internalLayers[id] ?? []
            if let variant = row["ZVARIANT"] as? Int, variant > 0 {
                guard let image = variants[variant], images.isEmpty || images == Set([image]) else {
                    throw ResolutionError.invalidGraph("Foreign layer owner or internal image reference")
                }
                images.insert(image)
            }
            guard !images.isEmpty else { throw ResolutionError.invalidGraph("Orphan transferred layer") }
            layerImages[id] = images
        }
        guard Set(internalLayers.keys).isSubset(of: layerImages.keys) else {
            throw ResolutionError.invalidGraph("Missing internal layer")
        }
        return Scope(originals: originals, layerImages: layerImages)
    }

    /// Bind the evidence to ALL frozen SQL rows, including opaque bytes and unrelated settings.
    /// Supported inputs are DatabaseReader's SQLite primitives; unknown shapes fail explicitly.
    fileprivate struct GraphRevision: Equatable, Sendable {
        private struct Column: Equatable, Sendable {
            let name: String
            let value: Value
        }
        private enum Value: Equatable, Sendable {
            case null, text([UInt8]), blob([UInt8]), integer(Int64), real(UInt64)

            init(_ value: Any) throws {
                if value is NSNull { self = .null }
                // Swift String equality normalizes Unicode; SQL revision evidence must
                // distinguish canonically equivalent but byte-distinct TEXT payloads.
                else if let string = value as? String { self = .text(Array(string.utf8)) }
                else if let data = value as? Data { self = .blob(Array(data)) }
                else if let number = value as? NSNumber {
                    let type = String(cString: number.objCType)
                    self = ["f", "d"].contains(type) ? .real(number.doubleValue.bitPattern) : .integer(number.int64Value)
                } else { throw ResolutionError.invalidGraph("Unsupported frozen SQL value") }
            }
        }
        private struct Original: Equatable, Sendable {
            let id: Int
            let url: String
            let shouldCopy: Bool
        }
        private let tables: [[[Column]]]
        private let originals: [Original]
        private let missingOriginals: [String]

        init(_ graph: CatalogExportGraph) throws {
            tables = try [graph.collections, graph.images, graph.variants, graph.layers, graph.retouchingLayers,
                          graph.metadata, graph.locations, graph.imageMembership, graph.variantMembership].map { rows in
                try rows.map { row in
                    try row.keys.sorted().map { Column(name: $0, value: try Value(row[$0]!)) }
                }
            }
            originals = graph.originals.map { Original(id: $0.imageRowID, url: $0.sourceURL.absoluteString, shouldCopy: $0.shouldCopy) }
            missingOriginals = graph.missingOriginals.map(\.absoluteString)
        }
    }

    /// Proven SidecarManager registration hash: uppercase SHA-1 of profile.data (0x27f8a8,
    /// 0x27fb64). Registration also needs a persisted name/displayName/type=1 row; this helper
    /// neither allocates UUIDs nor mutates SQL. It is NOT lensLccBitmapHash.
    public static func lccRegistrationHash(profileData: Data) -> String {
        Insecure.SHA1.hash(data: profileData).map { String(format: "%02X", $0) }.joined()
    }

    private static func readProfile(_ url: URL) throws -> Data {
        try CatalogExportFileIO.readProfile(url, limit: LCCAdjustment.maximumSize)
    }

    static func verifyProfile(at url: URL, fileHash: String, bitmapHash: String?) throws {
        let bytes = try readProfile(url)
        guard lccRegistrationHash(profileData: bytes) == fileHash else {
            throw CatalogExportFileIO.failure("The LCC file differs from its sidecar registration.")
        }
        let profile = try NativeLCCProfile(data: bytes)
        guard bitmapHash == nil || bitmapHash?.uppercased() == profile.bitmapHash else {
            throw CatalogExportFileIO.failure("The LCC profile refers to a different reference image.")
        }
    }

    private static func match(_ value: Any?, storedKey: String?, layer: Int, key: String) throws {
        guard nonempty(value) else {
            if storedKey != nil { throw ResolutionError.mismatchedLayerKey(layer: layer, key: key) }
            return
        }
        guard let string = value as? String, let storedKey else {
            throw ResolutionError.unresolvedLayerKey(layer: layer, key: key)
        }
        guard string.utf8.elementsEqual(storedKey.utf8) else {
            throw ResolutionError.mismatchedLayerKey(layer: layer, key: key)
        }
    }

    private static func nonempty(_ value: Any?) -> Bool {
        guard let value, !(value is NSNull) else { return false }
        if let string = value as? String { return !string.isEmpty }
        if let data = value as? Data { return !data.isEmpty }
        return true
    }

    private static func insert(url: URL, destination: String, destinations: inout [URL: String],
                               owners: inout [String: URL]) throws {
        guard destinations[url].map({ $0 == destination }) ?? true,
              owners[destination].map({ $0 == url }) ?? true else {
            // TODO: native overwrite/dedup policy for different profiles with one displayName.
            throw ResolutionError.conflictingDestination(destination)
        }
        destinations[url] = destination
        owners[destination] = url
    }

    private static func component(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            throw ResolutionError.invalidName(name)
        }
    }

    private static func iccFilename(_ name: String) throws {
        try component(name)
        guard ["icc", "icm"].contains((name as NSString).pathExtension.lowercased()),
              !(name as NSString).deletingPathExtension.isEmpty else { throw ResolutionError.invalidName(name) }
    }

    private static func absolute(_ url: URL) throws -> URL {
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.contains("\0") else {
            throw ResolutionError.invalidName(url.absoluteString)
        }
        return URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: false)
    }

    private static func attributes(_ url: URL, fileManager: FileManager) throws -> [FileAttributeKey: Any]? {
        do { return try fileManager.attributesOfItem(atPath: url.path) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain
            && error.code == CocoaError.fileReadNoSuchFile.rawValue { return nil }
    }

    private static func directoryExists(root: URL, path: String, fileManager: FileManager) throws -> Bool {
        for url in [root, root.appendingPathComponent(path)] {
            guard let attrs = try attributes(url, fileManager: fileManager) else { return false }
            guard attrs[.type] as? FileAttributeType == .typeDirectory else { throw ResolutionError.unsafeFile(url) }
        }
        return true
    }

    static func requiredFile(root: URL, path: String, fileManager: FileManager) throws -> URL {
        let parts = path.split(separator: "/").map(String.init)
        for part in parts { try component(part) }
        let target = root.appendingPathComponent(path)
        var url = root
        for index in -1..<parts.count {
            if index >= 0 { url.appendPathComponent(parts[index]) }
            guard let attrs = try attributes(url, fileManager: fileManager) else { throw ResolutionError.missingProfile(target) }
            let type: FileAttributeType = index == parts.count - 1 ? .typeRegular : .typeDirectory
            guard attrs[.type] as? FileAttributeType == type else { throw ResolutionError.unsafeFile(url) }
        }
        return target
    }
}
