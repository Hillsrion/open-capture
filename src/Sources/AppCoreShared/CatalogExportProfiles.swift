import CryptoKit
import DataCore
import Foundation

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
    public struct LCC: Equatable, Sendable {
        public let storedKey: String
        public let displayName: String
        public init(storedKey: String, displayName: String) {
            self.storedKey = storedKey
            self.displayName = displayName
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

    public struct Resolution: Sendable {
        /// Profile-only inventories; combine with non-profile auxiliaries before asset planning.
        public let inventories: [Int: CatalogExportAuxiliaries.Inventory]
        public let profileDestinations: [URL: String]
        public let profilesVerifiedForImages: Set<Int>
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
        for lcc in lccs {
            try component(lcc.storedKey)
            try component(lcc.displayName)
            try add(.lcc, name: "\(lcc.storedKey).lcc", destination: "Adjustments/LCC/\(lcc.displayName).lcc")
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
    /// Nonempty SQL values need matching native getter keys; filesystem presence is no proof.
    /// TODO: prove SQL -> ModelCore SideCarID conversion and inherited-layer selection before
    /// interpreting raw ZLENSLCC/ZICCPROFILE automatically. No plist/UTF8/UUID fallback here.
    public static func resolve(graph: CatalogExportGraph, sources: [Int: Source],
                               nativeKeysByLayer: [Int: LayerKeys] = [:],
                               fileManager: FileManager = .default) throws -> Resolution {
        var originals: [Int: URL] = [:]
        for original in graph.originals {
            guard originals.updateValue(original.sourceURL, forKey: original.imageRowID) == nil else {
                throw ResolutionError.invalidGraph("Duplicate original identity")
            }
        }
        guard Set(sources.keys) == Set(originals.keys) else {
            throw ResolutionError.invalidGraph("Every original needs an exact native profile source")
        }
        var variants: [Int: Int] = [:]
        var layerImages: [Int: Set<Int>] = [:]
        for row in graph.variants {
            guard let id = row["Z_PK"] as? Int, id > 0, let image = row["ZIMAGE"] as? Int,
                  originals[image] != nil, variants.updateValue(image, forKey: id) == nil else {
                throw ResolutionError.invalidGraph("Missing, foreign or duplicate variant identity")
            }
            for key in ["ZDEFAULTLAYER", "ZADJUSTMENTLAYER", "ZCOMBINEDSETTINGS"] {
                if let layer = row[key] as? Int, layer > 0 { layerImages[layer, default: []].insert(image) }
            }
        }
        var lccs: [Int: [LCC]] = [:]
        var iccs: [Int: [ICC]] = [:]
        var seenLayers = Set<Int>()
        for row in graph.layers {
            guard let id = row["Z_PK"] as? Int, id > 0, seenLayers.insert(id).inserted else {
                throw ResolutionError.invalidGraph("Missing or duplicate layer identity")
            }
            var images = layerImages[id] ?? []
            if let variant = row["ZVARIANT"] as? Int, variant > 0 {
                guard let image = variants[variant] else { throw ResolutionError.invalidGraph("Foreign layer owner") }
                images.insert(image)
            }
            guard !images.isEmpty else { throw ResolutionError.invalidGraph("Orphan transferred layer") }
            // Bitmap hashes are a distinct getter at 0xeff90, NOT SidecarManager.data.sha1Digest.
            // TODO: legacy bitmap-hash -> LCC identity reconstruction. Never equate the hashes.
            if nonempty(row["ZLENSLCCBITMAPHASH"]) {
                throw ResolutionError.unresolvedLayerKey(layer: id, key: "ZLENSLCCBITMAPHASH")
            }
            let keys = nativeKeysByLayer[id]
            try match(row["ZLENSLCC"], storedKey: keys?.lcc?.storedKey, layer: id, key: "ZLENSLCC")
            try match(row["ZICCPROFILE"], storedKey: keys?.icc?.storedKey, layer: id, key: "ZICCPROFILE")
            // The raw SQL writer preserves stored keys. Native import registers the
            // destination profile after copying under its display/profile filename.
            // TODO: reconstruct that SidecarManager/ModelCore rebinding. A proven source
            // getter is NOT permission to publish SQL pointing at a differently named file.
            if let lcc = keys?.lcc, lcc.storedKey != lcc.displayName {
                throw ResolutionError.requiresDestinationRebinding(layer: id, key: "ZLENSLCC")
            }
            if let icc = keys?.icc, icc.isAppBundleProfile == false, icc.storedKey != icc.profileFilename {
                throw ResolutionError.requiresDestinationRebinding(layer: id, key: "ZICCPROFILE")
            }
            for image in images {
                if let lcc = keys?.lcc { lccs[image, default: []].append(lcc) }
                if let icc = keys?.icc { iccs[image, default: []].append(icc) }
            }
        }
        guard Set(layerImages.keys).isSubset(of: seenLayers), Set(nativeKeysByLayer.keys).isSubset(of: seenLayers) else {
            throw ResolutionError.invalidGraph("Missing internal layer or out-of-scope native keys")
        }
        var inventories: [Int: CatalogExportAuxiliaries.Inventory] = [:]
        var destinations: [URL: String] = [:]
        var owners: [String: URL] = [:]
        for id in originals.keys.sorted() {
            let named = try resolveNamed(originalURL: originals[id]!, source: sources[id]!,
                                         lccs: lccs[id] ?? [], iccs: iccs[id] ?? [], fileManager: fileManager)
            inventories[id] = named.inventory
            for (url, path) in named.profileDestinations {
                try insert(url: url, destination: path, destinations: &destinations, owners: &owners)
            }
        }
        return Resolution(inventories: inventories, profileDestinations: destinations,
                          profilesVerifiedForImages: Set(originals.keys))
    }

    /// Proven SidecarManager registration hash: uppercase SHA-1 of profile.data (0x27f8a8,
    /// 0x27fb64). Registration also needs a persisted name/displayName/type=1 row; this helper
    /// neither allocates UUIDs nor mutates SQL. It is NOT lensLccBitmapHash.
    public static func lccRegistrationHash(profileData: Data) -> String {
        Insecure.SHA1.hash(data: profileData).map { String(format: "%02X", $0) }.joined()
    }

    private static func match(_ value: Any?, storedKey: String?, layer: Int, key: String) throws {
        guard nonempty(value) else {
            if storedKey != nil { throw ResolutionError.mismatchedLayerKey(layer: layer, key: key) }
            return
        }
        guard let string = value as? String, let storedKey else {
            throw ResolutionError.unresolvedLayerKey(layer: layer, key: key)
        }
        guard string == storedKey else { throw ResolutionError.mismatchedLayerKey(layer: layer, key: key) }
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

    private static func requiredFile(root: URL, path: String, fileManager: FileManager) throws -> URL {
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
