import DataCore
import Foundation

/// Read-only allocation of FINAL catalog locations; never creates folders or copies assets.
/// Evidence is in RawDumps/Source/Frameworks/AppCoreShared/AppCoreShared_Disassembly.S:
/// generateUniquePathWithDate:andCounter: (line 440378, 0x1a7ff0), makeUniqueFileName
/// (line 440267, 0x1a7e38), makeUniqueRAWFileName: (line 489599, 0x1d71a8), and
/// MOImage configureRelativeSidecarPathForImage:andOriginalsFolderLength: (0x144d34).
public enum CatalogExportPathPlanner {
    public struct Original {
        public let sourceURL: URL
        public let shouldCopy: Bool

        public init(sourceURL: URL, shouldCopy: Bool) {
            self.sourceURL = sourceURL
            self.shouldCopy = shouldCopy
        }
    }

    public enum PlanningError: Error, Equatable {
        case invalidImageRowID(Int)
        case invalidURL(URL)
        case invalidDate
        case invalidCounter(Int)
        case counterExhausted
        case duplicateReferencedOriginal(URL)
        case referencedOriginalInsidePackage(URL)
        case unsafeDestination(URL)
        case invalidSidecarPath(String)
        case unsupportedReferencedCollision(String)
        case unsupportedAuxiliaryCollision(String)
    }

    /// `finalPackageURL` is the containing .cocatalog folder, NOT the database or staging URL.
    /// `counter` (default 0) is the managed batch folder and the last allocated reference
    /// counter: references increment it independently, once per image, in ascending row-ID
    /// order. Native managed export starts in Originals/<UTC date>/0 (CatalogDocument,
    /// Main disassembly 0x10137398c); reference creation increments the document counter
    /// BEFORE generating <UTC date>/<counter>/<unchanged filename> (0x144df8-0x144ea0).
    /// DateFormatter retains native locale/calendar defaults: YYYY is a WEEK-year, not yyyy.
    ///
    /// Pass persisted/reserved logical paths in `occupiedSidecarPaths` if planning into an
    /// existing package. Disk originals and native .cop/.cof/.comask slots are also checked.
    /// Managed names use RAW's unchanged-stem + " N" + optional extension, starting at 1.
    /// In-memory reservations conservatively include case/Unicode aliases for portability.
    /// Reference collisions fail explicitly: native sidecar creation has no filename rename
    /// or disk collision retry. RAW's destructive orphan cleanup is NOT performed here;
    /// orphan auxiliary collisions also fail, rather than silently deleting/moving assets.
    ///
    /// The caller must stage assets separately, then use this map for CatalogExportDatabase
    /// transfer. Planning does not reserve the filesystem against concurrent writers.
    public static func plan(
        originals: [Int: Original],
        finalPackageURL: URL,
        date: Date,
        counter: Int = 0,
        occupiedSidecarPaths: Set<String> = [],
        fileManager: FileManager = .default
    ) throws -> [Int: DataCore.CatalogExportDatabase.OriginalLocation] {
        try validateURL(finalPackageURL, allowDirectory: true)
        guard date.timeIntervalSinceReferenceDate.isFinite else { throw PlanningError.invalidDate }
        guard counter >= 0, counter <= Int(Int32.max) else { throw PlanningError.invalidCounter(counter) }
        let package = finalPackageURL.standardizedFileURL
        let originalsRoot = package.appendingPathComponent("Originals", isDirectory: true)
        try validateAncestors(of: originalsRoot, inside: package, fileManager: fileManager)
        let datePath = sidecarDatePath(date)
        let managedDirectory = (datePath as NSString).appendingPathComponent(String(counter))
        try validateSidecarPath(managedDirectory)
        var occupied = Set<String>()
        for path in occupiedSidecarPaths {
            try validateSidecarPath(path)
            occupied.insert(collisionKey(path))
        }
        var referenceCounter = counter
        var references = Set<String>()
        var result: [Int: DataCore.CatalogExportDatabase.OriginalLocation] = [:]
        for imageRowID in originals.keys.sorted() {
            guard imageRowID > 0 else { throw PlanningError.invalidImageRowID(imageRowID) }
            let original = originals[imageRowID]!
            try validateURL(original.sourceURL, allowDirectory: false)
            let filename = original.sourceURL.lastPathComponent
            if original.shouldCopy {
                var suffix = 0
                while true {
                    let name = collisionFilename(filename, suffix: suffix, style: .raw)
                    let relative = (managedDirectory as NSString).appendingPathComponent(name)
                    let destination = originalsRoot.appendingPathComponent(relative)
                    try validateAncestors(of: destination.deletingLastPathComponent(),
                                          inside: package, fileManager: fileManager)
                    if occupied.contains(collisionKey(relative)) || exists(destination, fileManager) {
                        guard suffix < Int(Int32.max) else { throw PlanningError.counterExhausted }
                        suffix += 1
                        continue
                    }
                    if try auxiliaryExists(relative, package: package, fileManager: fileManager) {
                        throw PlanningError.unsupportedAuxiliaryCollision(relative)
                    }
                    occupied.insert(collisionKey(relative))
                    result[imageRowID] = .init(url: destination, isManaged: true, sidecarPath: relative)
                    break
                }
            } else {
                let canonical = original.sourceURL.standardizedFileURL
                guard !canonical.pathComponents.starts(with: package.pathComponents) else {
                    throw PlanningError.referencedOriginalInsidePackage(original.sourceURL)
                }
                guard references.insert(collisionKey(canonical.path)).inserted else {
                    throw PlanningError.duplicateReferencedOriginal(original.sourceURL)
                }
                guard referenceCounter < Int(Int32.max) else { throw PlanningError.counterExhausted }
                referenceCounter += 1
                let directory = (datePath as NSString).appendingPathComponent(String(referenceCounter))
                let relative = (directory as NSString).appendingPathComponent(filename)
                if try occupied.contains(collisionKey(relative))
                    || exists(originalsRoot.appendingPathComponent(relative), fileManager)
                    || auxiliaryExists(relative, package: package, fileManager: fileManager) {
                    // 0x144e88 appends the original filename; 0x144ea0 persists it directly.
                    // TODO: no native retry is proven for an already occupied reference slot.
                    throw PlanningError.unsupportedReferencedCollision(relative)
                }
                occupied.insert(collisionKey(relative))
                result[imageRowID] = .init(url: original.sourceURL, isManaged: false, sidecarPath: relative)
            }
        }
        return result
    }

    static func allocateSidecarPath(for original: URL, managed: Bool, package: URL, date: Date,
                                    counter: Int?, occupied: [String]) throws -> (path: String, counter: Int?) {
        let manager = FileManager.default
        let used = Set(occupied.map(collisionKey))
        let originalsRoot = package.appendingPathComponent("Originals", isDirectory: true)
        let components = original.standardizedFileURL.pathComponents
        let rootComponents = originalsRoot.standardizedFileURL.pathComponents
        if managed, components.starts(with: rootComponents) {
            let relative = components.dropFirst(rootComponents.count).joined(separator: "/")
            try validateSidecarPath(relative)
            if try used.contains(collisionKey(relative)) || auxiliaryExists(relative, package: package, fileManager: manager) {
                throw PlanningError.unsupportedAuxiliaryCollision(relative)
            }
            return (relative, nil)
        }

        let datePath = sidecarDatePath(date)
        let existingCounters = occupied.compactMap { path -> Int? in
            guard path.hasPrefix(datePath) else { return nil }
            return path.dropFirst(datePath.count).split(separator: "/").first.flatMap { Int($0) }
        }
        var next = max(0, counter ?? 0, existingCounters.max() ?? 0)
        while next < Int(Int32.max) {
            next += 1
            let relative = "\(datePath)\(next)/\(original.lastPathComponent)"
            try validateSidecarPath(relative)
            if try used.contains(collisionKey(relative)) || exists(originalsRoot.appendingPathComponent(relative), manager)
                || auxiliaryExists(relative, package: package, fileManager: manager) { continue }
            return (relative, next)
        }
        throw PlanningError.counterExhausted
    }

    private static func sidecarDatePath(_ date: Date) -> String {
        let formatter = DateFormatter()
        // 0x1a8090–0x1a80a8 and the native formatter helper set only these.
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "YYYY/MM/dd/"
        return formatter.string(from: date)
    }

    enum NamingStyle { case file, raw }

    /// Both native loops retain the ORIGINAL stem; they do not parse/increment an existing
    /// suffix. NSString 0x1a7f0c/0x1a7f2c uses "%@ %lu.%@", even for an empty extension.
    /// RAW 0x1d7388-0x1d73dc uses " %d" and appends the extension ONLY if nonempty.
    static func collisionFilename(_ filename: String, suffix: Int, style: NamingStyle) -> String {
        guard suffix > 0 else { return filename }
        let path = filename as NSString
        let stem = path.deletingPathExtension
        let ext = path.pathExtension
        if style == .file { return String(format: "%@ %lu.%@", stem, UInt(suffix), ext) }
        let name = stem + String(format: " %d", Int32(suffix))
        return ext.isEmpty ? name : (name as NSString).appendingPathExtension(ext)!
    }

    private static func validateURL(_ url: URL, allowDirectory: Bool) throws {
        guard url.isFileURL, url.baseURL == nil, (url.path as NSString).isAbsolutePath,
              url.host == nil || url.host == "" || url.host == "localhost",
              url.query == nil, url.fragment == nil, !url.path.utf8.contains(0),
              !url.lastPathComponent.isEmpty, url.lastPathComponent != "/",
              !url.lastPathComponent.contains("/"),
              url.lastPathComponent != ".", url.lastPathComponent != "..",
              allowDirectory || !url.hasDirectoryPath else { throw PlanningError.invalidURL(url) }
    }

    private static func validateSidecarPath(_ path: String) throws {
        guard !(path as NSString).isAbsolutePath, !path.utf8.contains(0),
              path.split(separator: "/", omittingEmptySubsequences: false)
                .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw PlanningError.invalidSidecarPath(path)
        }
    }

    private static func collisionKey(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.lowercased(with: Locale(identifier: "en_US_POSIX"))
    }

    private static func exists(_ url: URL, _ fileManager: FileManager) -> Bool {
        // Include dangling symlinks: they cannot be a safe destination for staging.
        fileManager.fileExists(atPath: url.path) || (try? fileManager.attributesOfItem(atPath: url.path)) != nil
    }

    private static func validateAncestors(of directory: URL, inside package: URL,
                                          fileManager: FileManager) throws {
        var current = directory
        while current.pathComponents.starts(with: package.pathComponents) {
            do {
                let attributes = try fileManager.attributesOfItem(atPath: current.path)
                guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                    throw PlanningError.unsafeDestination(current)
                }
            } catch let error as NSError where error.domain == NSCocoaErrorDomain
                && error.code == NSFileReadNoSuchFileError {
                // Missing directories are allocated by the caller, not the planner.
            }
            if current == package { break }
            current.deleteLastPathComponent()
        }
    }

    private static func auxiliaryExists(_ relative: String, package: URL,
                                        fileManager: FileManager) throws -> Bool {
        let filename = (relative as NSString).lastPathComponent
        // Native inventory: 0xd337c (.cop), 0xd38c8 (nested .cof), 0xd2cf0 (.comask).
        for path in ["Cache/Previews/\(relative).cop", "Cache/Previews/\(relative)/\(filename).cof",
                     "Adjustments/LAM/\(relative).comask"] {
            let url = package.appendingPathComponent(path)
            try validateAncestors(of: url.deletingLastPathComponent(), inside: package, fileManager: fileManager)
            if exists(url, fileManager) { return true }
        }
        return false
    }
}
