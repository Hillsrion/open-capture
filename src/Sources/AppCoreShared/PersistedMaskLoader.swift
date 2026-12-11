import Foundation
import ImageCore

/// Read-only loading of the exact native per-image mask pack, shared by variants.
/// No filename-stem globbing, UUID filenames or alternate-layout guesses.
enum PersistedMaskLoader {
    enum Failure: Error {
        case unknownDocumentType
        case missingArchive
        case archiveTooLarge
    }

    static func load(imageRow: [String: Any], originalURL: URL,
                     databaseURL: URL, documentType: Int?) throws -> NativeMaskArchive {
        let location = try location(imageRow: imageRow, originalURL: originalURL,
                                    databaseURL: databaseURL, documentType: documentType, requiresMask: true)
        return try NativeMaskArchive(data: read(location))
    }

    struct Location {
        let rootURL: URL
        let relativePath: String
        var embedded = false
        var fallbackPackage: URL?
        var fallbackFile: URL?
        var legacySettings: URL?
        var catalogStem: String?
        var fileURL: URL { rootURL.appendingPathComponent(relativePath) }
    }

    /// Session writes use the current folder even when the working COS and its
    /// mask archive were loaded from an earlier Settings version.
    static func sessionWriteLocation(for original: URL) throws -> Location {
        let current = CatalogExportAuxiliaries.defaultSettingsFolderName
        let root = original.deletingLastPathComponent()
        let name = original.lastPathComponent
        _ = try CatalogExportAuxiliaries.inventory(originalURL: original, source: .session(),
                                                    settingsFolderName: current, options: [.settings, .masks])
        var location = Location(rootURL: root, relativePath: "CaptureOne/\(current)/\(name).comask")
        if let older = NativeImageSettings.settingsFolder(for: original), older != current {
            let previous = try CatalogExportAuxiliaries.inventory(originalURL: original, source: .session(),
                                                                  settingsFolderName: older, options: [.settings, .masks])
            location.fallbackFile = previous.files.first { $0.kind == .localAdjustmentMask }?.sourceURL
            location.legacySettings = previous.files.first { $0.kind == .settings }?.sourceURL
        }
        return location
    }

    static func nativeCatalogStem(_ storedPath: String?, originalURL: URL, catalog: URL) -> String? {
        guard let storedPath, !storedPath.isEmpty, !(storedPath as NSString).isAbsolutePath,
              catalog.appendingPathComponent(storedPath).standardizedFileURL != originalURL.standardizedFileURL else { return nil }
        return storedPath
    }

    static func location(imageRow: [String: Any], originalURL: URL,
                         databaseURL: URL, documentType: Int?, requiresMask: Bool) throws -> Location {
        if originalURL.pathExtension.lowercased() == "eip" {
            if documentType == 1 {
                let catalog = databaseURL.deletingLastPathComponent()
                if let path = nativeCatalogStem(imageRow["ZSIDECARPATH"] as? String, originalURL: originalURL, catalog: catalog) {
                    let slot = try CatalogExportAuxiliaries.catalogMaskPath(path, under: catalog)
                    return Location(rootURL: catalog, relativePath: slot.relativePath, fallbackPackage: originalURL, catalogStem: path)
                }
            }
            // Session writes target the package. Old catalog rows can still read the
            // import-time masks here until a bundle sidecar has been allocated.
            return Location(rootURL: originalURL.deletingLastPathComponent(), relativePath: originalURL.lastPathComponent,
                            embedded: true)
        }
        let source: CatalogExportAuxiliaries.Source
        switch documentType {
        case 0: source = .session()
        case 1:
            let root = databaseURL.deletingLastPathComponent()
            let sidecar = imageRow["ZSIDECARPATH"] as? String
            // Legacy import rows mirror the original's location here. Follow
            // the native sidecar copied alongside that original in this case.
            if let sidecar, !sidecar.isEmpty {
                let mirror = (sidecar as NSString).isAbsolutePath ? URL(fileURLWithPath: sidecar) : root.appendingPathComponent(sidecar)
                if mirror.standardizedFileURL == originalURL.standardizedFileURL {
                    source = .session()
                } else {
                    source = .catalog(.init(containingFolderURL: root, sidecarPath: sidecar))
                }
            } else {
                source = .catalog(.init(containingFolderURL: root, sidecarPath: sidecar))
            }
        default: throw Failure.unknownDocumentType
        }
        // Session settings and the accompanying archives share the measured
        // settings-folder priority. Without a COS, use the current write location.
        var settingsFolder = CatalogExportAuxiliaries.defaultSettingsFolderName
        if case .session = source, let existing = NativeImageSettings.settingsFolder(for: originalURL) {
            settingsFolder = existing
        }
        let inventory = try CatalogExportAuxiliaries.inventory(
            originalURL: originalURL, source: source, settingsFolderName: settingsFolder,
            options: .masks, requiresMask: requiresMask
        )
        if let file = inventory.files.first(where: { $0.kind == .localAdjustmentMask }) {
            return Location(rootURL: file.rootURL, relativePath: file.relativePath)
        }
        // inventory validated the native layout and every existing path component,
        // even when the first drawing has not created the mask asset yet.
        if case .session = source {
            return Location(rootURL: originalURL.deletingLastPathComponent(),
                            relativePath: "CaptureOne/\(inventory.settingsFolderURL.lastPathComponent)/\(originalURL.lastPathComponent).comask")
        }
        guard let sidecar = imageRow["ZSIDECARPATH"] as? String else { throw Failure.missingArchive }
        return Location(rootURL: databaseURL.deletingLastPathComponent(), relativePath: "Adjustments/LAM/\(sidecar).comask")
    }

    static func read(_ location: Location) throws -> Data {
        if !location.embedded {
            do { return try read(location.fileURL) }
            catch let error as NSError where location.fallbackPackage != nil && error.domain == NSCocoaErrorDomain
                && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {}
        }
        guard let package = location.embedded ? location.fileURL : location.fallbackPackage,
              let data = try EIPManager.shared.adjustmentData(at: package, kind: .mask) else {
            throw Failure.missingArchive
        }
        return data
    }

    static func read(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try read(handle)
    }

    static func read(_ handle: FileHandle, limit: Int = EIPManager.AdjustmentKind.mask.maximumSize) throws -> Data {
        // Bound actual bytes read, not a racy preflight file-size estimate.
        var bytes = Data()
        while let part = try handle.read(upToCount: min(1024 * 1024, limit + 1 - bytes.count)), !part.isEmpty {
            bytes.append(part)
            guard bytes.count <= limit else { throw Failure.archiveTooLarge }
        }
        return bytes
    }
}
