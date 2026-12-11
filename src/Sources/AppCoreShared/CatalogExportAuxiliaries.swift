import Foundation

/// Read-only native auxiliary inventory. This is not a copy operation or a SQL/settings parser.
/// Evidence: AppCoreShared_Disassembly.S, POFileManager _auxilliariesForFileAtPath:useSettingsFolder:
/// entry 0x1dc03c (0x1dc054 is its frame setup), copySettingsAuxiliaries... 0x1d8284.
public enum CatalogExportAuxiliaries {
    public enum Kind: String, Hashable, Sendable {
        case settings, localAdjustmentMask, lcc, icc, sidecar, proxy, focusMask
    }

    public struct Options: OptionSet, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let settings = Options(rawValue: 1 << 0)
        public static let masks = Options(rawValue: 1 << 1)
        public static let lccs = Options(rawValue: 1 << 2)
        public static let iccs = Options(rawValue: 1 << 3)
        public static let sidecars = Options(rawValue: 1 << 4)
        /// Native includesProxies gates BOTH .cop and .cof (0x1dc250-0x1dc424).
        public static let proxies = Options(rawValue: 1 << 5)
        /// POFileManager init 0x1d6f5c-0x1d6fa0: everything below except sidecars.
        /// includesThumbnails is not consulted by _auxilliariesForFileAtPath:.
        public static let nativeDefault: Options = [.settings, .masks, .lccs, .iccs, .proxies]
    }

    public struct CatalogSource: Sendable {
        /// The native document.containingFolderURL, NOT the .cocatalogdb file URL.
        public let containingFolderURL: URL
        /// Exact persisted zImage.zsidecarpath for this original, not an image UUID.
        /// Managed originals can use a relative originals path; referenced originals use
        /// a date/counter/name path (MOImage configureRelativeSidecarPath... 0x144d34).
        public let sidecarPath: String?
        /// nil means unknown. Proxy inventory requires true; false uses native temporary storage.
        public let hasImportDate: Bool?
        public init(containingFolderURL: URL, sidecarPath: String?, hasImportDate: Bool? = nil) {
            self.containingFolderURL = containingFolderURL
            self.sidecarPath = sidecarPath
            self.hasImportDate = hasImportDate
        }
    }

    public enum Source: Sendable {
        /// nil selects the persistent adjacent CaptureOne folder. An explicit URL must be
        /// a caller-resolved native CaptureOne root, including any native temporary mirror.
        /// TODO: 0xd3b5c-0xd3ba8 redirects DCF/nonwritable roots to userTempFolder+absolutePath.
        /// Do not choose that branch from today's permissions on a read-only source snapshot.
        case session(captureOneFolderURL: URL? = nil, hasDocument: Bool = true)
        /// The caller has resolved this original to an existing sourceDB image row.
        case catalog(CatalogSource)
        case unsupportedLayout(String)
    }

    public struct File: Equatable, Sendable {
        public let kind: Kind
        public let sourceURL: URL
        /// Retains the native hierarchy; do not flatten catalog sidecar directories.
        public let rootURL: URL
        public let relativePath: String
    }

    public struct Inventory: Equatable, Sendable {
        public let originalURL: URL
        public let settingsFolderURL: URL
        public let files: [File]
    }

    public enum InventoryError: Error, Equatable {
        case unsupportedLayout(String)
        case invalidPath(String)
        case unsafeFile(URL)
        case missingRequiredMask(URL)
        case missingReferencedLCC(URL)
        case missingReferencedICC(URL)
        case disabledRequiredAuxiliary(Kind)
    }

    /// First item in the native constant array at 0x601f58; imageSettingsFolderName
    /// (0xd3bd4) takes firstObject, NOT the first existing older settings folder.
    public static let defaultSettingsFolderName = "Settings1674"

    /// Exact native naming, with fail-closed shape checks added for safe export planning.
    /// Missing optional files are omitted; I/O errors and unsafe matching entries are thrown.
    /// `requiresMask` should be supplied from the transferred adjustments when they reference
    /// a mask. It never permits a missing/disabled mask to be silently dropped.
    /// `referencedCatalogLCCNames` are extensionless lccProfile.name values from transferred
    /// variants, not a scan of all profiles in Adjustments/LCC (0x1dd298-0x1dd39c).
    /// The default supplies the concrete native first settings-folder name. Explicit nil/empty
    /// reproduces the helper's empty-folder selection; its session-document mask branch is
    /// rejected rather than silently yielding no mask. Native temporary storage is caller-resolved.
    /// `referencedCatalogICCNames` are exact full filenames (icc/icm), resolved from
    /// native profile references, NOT adjacent-prefix guesses (0xd2728).
    public static func inventory(
        originalURL: URL,
        source: Source,
        settingsFolderName: String? = defaultSettingsFolderName,
        options: Options = .nativeDefault,
        requiresMask: Bool = false,
        referencedCatalogLCCNames: [String] = [],
        referencedCatalogICCNames: [String] = [],
        fileManager: FileManager = .default
    ) throws -> Inventory {
        let original = try absoluteFileURL(originalURL)
        guard original.pathExtension.lowercased() != "eip" else {
            // Native 0x1dc428/0x1dc438 skips settings/masks/LCC/ICC for packages.
            // TODO: prove PackageFileManager archive member/reference handling before exporting EIP.
            throw InventoryError.unsupportedLayout("EIP auxiliaries require package-aware inventory")
        }
        if let attributes = try attributes(original, fileManager),
           attributes[.type] as? FileAttributeType != .typeRegular {
            throw InventoryError.unsafeFile(original)
        }
        let folderName = settingsFolderName.flatMap { $0.isEmpty ? nil : $0 }
            ?? defaultSettingsFolderName
        try validateRelativePath(folderName, singleComponent: true)
        let adjacentRoot = original.deletingLastPathComponent().appendingPathComponent("CaptureOne")
        let settingsRoot: URL
        let catalog: CatalogSource?
        let hasSessionDocument: Bool
        switch source {
        case .session(let resolvedRoot, let hasDocument):
            settingsRoot = try absoluteFileURL(resolvedRoot ?? adjacentRoot)
            catalog = nil
            hasSessionDocument = hasDocument
        case .catalog(let context):
            settingsRoot = adjacentRoot
            catalog = context
            hasSessionDocument = false
        case .unsupportedLayout(let reason):
            throw InventoryError.unsupportedLayout(reason)
        }
        guard !requiresMask || options.contains(.masks) else {
            throw InventoryError.disabledRequiredAuxiliary(.localAdjustmentMask)
        }
        if catalog == nil, hasSessionDocument, options.contains(.masks),
           settingsFolderName == nil || settingsFolderName == "" {
            // 0x1dc510-0x1dc5bc routes a session DOCUMENT with an empty useSettingsFolder
            // to CatalogLAMaskPath...; 0xd2b9c returns an empty path for documentType != 1.
            // Fail explicitly instead of returning an inventory that drops a referenced mask.
            throw InventoryError.unsupportedLayout("Session document mask inventory requires an explicit settings folder name")
        }
        guard referencedCatalogLCCNames.isEmpty || options.contains(.lccs) else {
            throw InventoryError.disabledRequiredAuxiliary(.lcc)
        }
        guard referencedCatalogICCNames.isEmpty || options.contains(.iccs) else {
            throw InventoryError.disabledRequiredAuxiliary(.icc)
        }
        guard catalog != nil || referencedCatalogLCCNames.isEmpty else {
            // TODO: reconstruct 0xd2108 lccProfilePathForImagePath:profileName:assumesExistence:
            // priority/fallback behavior before accepting named session profile references.
            throw InventoryError.unsupportedLayout("Named LCC references require catalog context")
        }
        guard catalog != nil || referencedCatalogICCNames.isEmpty else {
            throw InventoryError.unsupportedLayout("Named ICC references require catalog context")
        }

        var files: [File] = []
        func add(_ kind: Kind, root: URL, path: String, required: Bool = false) throws {
            try validateRelativePath(path)
            let root = try absoluteFileURL(root)
            let url = root.appendingPathComponent(path)
            let exists = try validateFile(root: root, path: path, fileManager: fileManager)
            guard exists else {
                if required {
                    if kind == .localAdjustmentMask { throw InventoryError.missingRequiredMask(url) }
                    if kind == .icc { throw InventoryError.missingReferencedICC(url) }
                    throw InventoryError.missingReferencedLCC(url)
                }
                return
            }
            let entry = File(kind: kind, sourceURL: url, rootURL: root, relativePath: path)
            if !files.contains(entry) { files.append(entry) }
        }

        let filename = original.lastPathComponent
        if options.contains(.sidecars) {
            // 0x1dc174-0x1dc218: exact case-sensitive stem, lowercased extension in
            // POFileManager's array 0x6028d0 (one CFString: xmp at 0x5f3980).
            let directory = original.deletingLastPathComponent()
            let stem = (filename as NSString).deletingPathExtension
            for name in try directoryNames(root: directory, path: nil, fileManager: fileManager) {
                if name != filename, (name as NSString).deletingPathExtension == stem,
                   (name as NSString).pathExtension.lowercased() == "xmp" {
                    try add(.sidecar, root: directory, path: name)
                }
            }
        }

        var catalogRoot: URL?
        var sidecar: String?
        if let catalog, options.contains(.masks) || options.contains(.proxies)
            || !referencedCatalogLCCNames.isEmpty || !referencedCatalogICCNames.isEmpty {
            let root = try absoluteFileURL(catalog.containingFolderURL)
            catalogRoot = root
            if let rootAttributes = try attributes(root, fileManager),
               rootAttributes[.type] as? FileAttributeType != .typeDirectory {
                throw InventoryError.unsafeFile(root)
            }
            if options.contains(.masks) || options.contains(.proxies) {
                guard let path = catalog.sidecarPath, !path.isEmpty else {
                    // TODO: prove transient/no-row fallback (0xd2e78-0xd2ef4) using actual
                    // isTransient/isInsideCatalog state. A UUID is insufficient to choose it.
                    throw InventoryError.unsupportedLayout("Catalog image requires persisted sidecarPath")
                }
                try validateRelativePath(path)
                sidecar = path
            }
            if options.contains(.proxies), catalog.hasImportDate != true {
                // 0xd3460 selects fileManager temporaryDirectoryPath: then STEM.cop.
                // TODO: resolve that exact native temporary directory; never guess a package path.
                throw InventoryError.unsupportedLayout("Catalog proxy requires a proven importDate; absent dates use native temporary storage")
            }
        }

        if options.contains(.proxies) {
            if let root = catalogRoot, let path = sidecar {
                // 0xd337c imported-image branch and 0xd38c8: distinct .cof layout!
                try add(.proxy, root: root, path: "Cache/Previews/\(path).cop")
                try add(.focusMask, root: root, path: "Cache/Previews/\(path)/\(filename).cof")
            } else {
                // 0xd3090, 0xd37e0, 0xd36b4, 0xd1c88.
                try add(.proxy, root: settingsRoot, path: "Cache/Proxies/\(filename).cop")
                try add(.focusMask, root: settingsRoot, path: "Cache/Proxies/\(filename).cof")
            }
        }
        // Settings are session-only (documentType == 0), 0x1dc43c-0x1dc4ec.
        // 0xd3d6c appends the COMPLETE filename followed by kImageSettingsExtension (.cos).
        if catalog == nil, options.contains(.settings) {
            try add(.settings, root: settingsRoot, path: "\(folderName)/\(filename).cos")
        }
        if options.contains(.masks) {
            if let root = catalogRoot, let path = sidecar {
                // 0xd2cf0 CatalogLAMaskPathForImage: -> Adjustments/LAM/<sidecarPath>.comask.
                try add(.localAdjustmentMask, root: root,
                        path: "Adjustments/LAM/\(path).comask", required: requiresMask)
            } else {
                // 0xd2920; explicit settings-folder branch at 0x1dc588.
                try add(.localAdjustmentMask, root: settingsRoot,
                        path: "\(folderName)/\(filename).comask", required: requiresMask)
            }
        }
        if options.contains(.lccs) || options.contains(.iccs) {
            // 0x1dc65c-0x1dcaac: nonrecursive, length > full filename, case-insensitive
            // prefix of FULL filename, lowercase extension lcc / icc / icm. No stem glob,
            // no delimiter requirement, no alternate-settings-folder search, even in catalogs.
            for name in try directoryNames(root: settingsRoot, path: folderName, fileManager: fileManager) {
                let nativeName = name as NSString
                guard nativeName.length > (filename as NSString).length,
                      nativeName.compare(filename, options: .caseInsensitive,
                                         range: NSRange(location: 0, length: (filename as NSString).length))
                        == .orderedSame else { continue }
                let ext = nativeName.pathExtension.lowercased()
                if ext == "lcc", options.contains(.lccs) {
                    try add(.lcc, root: settingsRoot, path: "\(folderName)/\(name)")
                } else if ["icc", "icm"].contains(ext), options.contains(.iccs) {
                    try add(.icc, root: settingsRoot, path: "\(folderName)/\(name)")
                }
            }
        }
        if let root = catalogRoot {
            // Separate referenced-profile resolver 0xd2318, NOT _auxilliaries... enumeration.
            for name in referencedCatalogLCCNames {
                try validateRelativePath(name, singleComponent: true)
                try add(.lcc, root: root, path: "Adjustments/LCC/\(name).lcc", required: true)
            }
            for name in referencedCatalogICCNames {
                try validateRelativePath(name, singleComponent: true)
                guard ["icc", "icm"].contains((name as NSString).pathExtension.lowercased()),
                      !(name as NSString).deletingPathExtension.isEmpty else {
                    throw InventoryError.invalidPath(name)
                }
                try add(.icc, root: root, path: "Adjustments/ICC/\(name)", required: true)
            }
        }
        files.sort { ($0.kind.rawValue, $0.sourceURL.path) < ($1.kind.rawValue, $1.sourceURL.path) }
        return Inventory(originalURL: original,
                         settingsFolderURL: settingsRoot.appendingPathComponent(folderName), files: files)
    }

    private static func absoluteFileURL(_ url: URL) throws -> URL {
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.contains("\0") else {
            throw InventoryError.invalidPath(url.absoluteString)
        }
        return URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: false)
    }

    static func catalogMaskPath(_ sidecar: String, under root: URL) throws -> (relativePath: String, exists: Bool) {
        try validateRelativePath(sidecar)
        let relative = "Adjustments/LAM/\(sidecar).comask"
        return (relative, try validateFile(root: absoluteFileURL(root), path: relative, fileManager: .default))
    }

    private static func validateRelativePath(_ path: String, singleComponent: Bool = false) throws {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.contains("\0"), !components.isEmpty,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              !singleComponent || components.count == 1 else {
            throw InventoryError.invalidPath(path)
        }
    }

    private static func attributes(_ url: URL, _ fileManager: FileManager) throws
        -> [FileAttributeKey: Any]? {
        do { return try fileManager.attributesOfItem(atPath: url.path) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain
            && error.code == CocoaError.fileReadNoSuchFile.rawValue { return nil }
    }

    private static func directoryNames(root: URL, path: String?, fileManager: FileManager) throws -> [String] {
        var url = root
        let components = path?.split(separator: "/").map(String.init) ?? []
        for index in -1..<components.count {
            if index >= 0 { url.appendPathComponent(components[index]) }
            guard let attrs = try attributes(url, fileManager) else { return [] }
            guard attrs[.type] as? FileAttributeType == .typeDirectory else {
                throw InventoryError.unsafeFile(url)
            }
        }
        return try fileManager.contentsOfDirectory(atPath: url.path).sorted()
    }

    private static func validateFile(root: URL, path: String, fileManager: FileManager) throws -> Bool {
        var url = root
        let components = path.split(separator: "/").map(String.init)
        for index in -1..<components.count {
            if index >= 0 { url.appendPathComponent(components[index]) }
            guard let attrs = try attributes(url, fileManager) else { return false }
            let expected: FileAttributeType = index == components.count - 1 ? .typeRegular : .typeDirectory
            guard attrs[.type] as? FileAttributeType == expected else {
                throw InventoryError.unsafeFile(url)
            }
        }
        return true
    }
}
