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
            originalURL: originalURL, source: source, options: .masks, requiresMask: true
        )
        guard let file = inventory.files.first(where: { $0.kind == .localAdjustmentMask }) else {
            throw Failure.missingArchive
        }
        let handle = try FileHandle(forReadingFrom: file.sourceURL)
        defer { try? handle.close() }
        // Bound actual bytes read, not a racy preflight file-size estimate.
        let limit = 64 * 1024 * 1024
        var bytes = Data()
        while let part = try handle.read(upToCount: min(1024 * 1024, limit + 1 - bytes.count)), !part.isEmpty {
            bytes.append(part)
            guard bytes.count <= limit else { throw Failure.archiveTooLarge }
        }
        return try NativeMaskArchive(data: bytes)
    }
}
