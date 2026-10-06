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
        return try NativeMaskArchive(data: read(location.fileURL))
    }

    struct Location {
        let rootURL: URL
        let relativePath: String
        var fileURL: URL { rootURL.appendingPathComponent(relativePath) }
    }

    static func location(imageRow: [String: Any], originalURL: URL,
                         databaseURL: URL, documentType: Int?, requiresMask: Bool) throws -> Location {
        let source: CatalogExportAuxiliaries.Source
        switch documentType {
        case 0: source = .session()
        case 1:
            source = .catalog(.init(containingFolderURL: databaseURL.deletingLastPathComponent(),
                                    sidecarPath: imageRow["ZSIDECARPATH"] as? String))
        default: throw Failure.unknownDocumentType
        }
        // TODO(native parity): caller-resolved temporary mirrors, older settings
        // priorities and EIP package members. Use only the proven current native
        // Settings1674/session and persisted catalog LAM layout, not adjacent guesses.
        let inventory = try CatalogExportAuxiliaries.inventory(
            originalURL: originalURL, source: source, options: .masks, requiresMask: requiresMask
        )
        if let file = inventory.files.first(where: { $0.kind == .localAdjustmentMask }) {
            return Location(rootURL: file.rootURL, relativePath: file.relativePath)
        }
        // inventory validated the native layout and every existing path component,
        // even when the first drawing has not created the mask asset yet.
        if documentType == 0 {
            return Location(rootURL: originalURL.deletingLastPathComponent(),
                            relativePath: "CaptureOne/\(inventory.settingsFolderURL.lastPathComponent)/\(originalURL.lastPathComponent).comask")
        }
        guard let sidecar = imageRow["ZSIDECARPATH"] as? String else { throw Failure.missingArchive }
        return Location(rootURL: databaseURL.deletingLastPathComponent(), relativePath: "Adjustments/LAM/\(sidecar).comask")
    }

    private static func read(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        // Bound actual bytes read, not a racy preflight file-size estimate.
        let limit = 64 * 1024 * 1024
        var bytes = Data()
        while let part = try handle.read(upToCount: min(1024 * 1024, limit + 1 - bytes.count)), !part.isEmpty {
            bytes.append(part)
            guard bytes.count <= limit else { throw Failure.archiveTooLarge }
        }
        return bytes
    }
}
