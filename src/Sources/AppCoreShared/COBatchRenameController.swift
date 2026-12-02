import Foundation
import Combine

/// Resolves a batch rename before changing originals, sidecars, and database rows.
public final class COBatchRenameController: ObservableObject {
    public enum RenameError: LocalizedError {
        case missingImage
        case emptyFindText
        case duplicateDestination(String)
        case destinationExists(String)
        case invalidName(String)
        case sourceMissing(String)
        case rollbackFailed(original: Error, rollback: Error)

        public var errorDescription: String? {
            switch self {
            case .missingImage: return "A selected variant has no image."
            case .emptyFindText: return "Enter text to find before replacing names."
            case .duplicateDestination(let name): return "More than one image would be named \(name)."
            case .destinationExists(let path): return "A file already exists at \(path)."
            case .invalidName(let name): return "Invalid image name: \(name)."
            case .sourceMissing(let path): return "Image file not found: \(path)."
            case .rollbackFailed(let original, let rollback):
                return "Rename failed: \(original.localizedDescription). Rollback also failed: \(rollback.localizedDescription)."
            }
        }
    }

    @Published public var tokens: [CaptureNamingToken]
    @Published public var startCounter = 1
    @Published public var counterStep = 1
    @Published public var jobName = ""
    @Published public var previewNames: [String] = []

    public init() {
        tokens = CaptureNamingFormatter.parse(formatString: "[Image Name]_")
        tokens.append(CaptureNamingToken(name: "Counter", type: .counter))
    }

    public func updatePreview(for variants: [VariantBase]) {
        previewNames = names(for: variants)
    }

    public func names(for variants: [VariantBase]) -> [String] {
        variants.enumerated().map { index, variant in
            COTokenNamingManager.shared.resolve(
                tokens: tokens, variant: variant,
                counter: startCounter + index * counterStep, jobName: jobName
            )
        }
    }

    public func execute(on variants: [VariantBase]) throws {
        try execute(on: variants, names: names(for: variants))
    }

    public func executeFindReplace(on variants: [VariantBase], find: String, replace: String) throws {
        guard !find.isEmpty else { throw RenameError.emptyFindText }
        let names = try variants.map { variant -> String in
            guard let image = variant.image else { throw RenameError.missingImage }
            return image.displayName.replacingOccurrences(of: find, with: replace)
        }
        try execute(on: variants, names: names)
    }

    public func execute(on variants: [VariantBase], names: [String]) throws {
        guard variants.count == names.count else { throw RenameError.invalidName("Batch size mismatch") }
        var plan: [(image: ImageBase, oldName: String, oldPath: String, newName: String)] = []
        var destinations = Set<String>()
        var seenImages = Set<String>()
        for (variant, rawName) in zip(variants, names) {
            guard let image = variant.image else { throw RenameError.missingImage }
            guard seenImages.insert(image.imageUUID).inserted else { continue }
            let source = URL(fileURLWithPath: image.path).standardizedFileURL
            guard FileManager.default.fileExists(atPath: source.path) else {
                throw RenameError.sourceMissing(source.path)
            }
            let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = source.pathExtension.isEmpty ? "" : ".\(source.pathExtension)"
            let name = !suffix.isEmpty && trimmed.lowercased().hasSuffix(suffix.lowercased())
                ? String(trimmed.dropLast(suffix.count)) : trimmed
            guard !name.isEmpty, name != ".", name != "..", !name.contains("/"),
                  !name.contains("\\"), !name.contains("\0") else {
                throw RenameError.invalidName(rawName)
            }
            var target = source.deletingLastPathComponent().appendingPathComponent(name)
            if !source.pathExtension.isEmpty { target.appendPathExtension(source.pathExtension) }
            let key = target.standardizedFileURL.path.lowercased()
            guard destinations.insert(key).inserted else {
                throw RenameError.duplicateDestination(target.lastPathComponent)
            }
            if target != source && FileManager.default.fileExists(atPath: target.path) {
                throw RenameError.destinationExists(target.path)
            }
            plan.append((image, source.deletingPathExtension().lastPathComponent, source.path, name))
        }

        var completed: [(image: ImageBase, oldName: String)] = []
        do {
            for item in plan {
                try item.image.renameFile(to: item.newName)
                if item.image.path != item.oldPath {
                    completed.append((item.image, item.oldName))
                }
            }
        } catch {
            for item in completed.reversed() {
                do {
                    try item.image.renameFile(to: item.oldName)
                } catch let rollbackError {
                    throw RenameError.rollbackFailed(original: error, rollback: rollbackError)
                }
            }
            throw error
        }
        // Measured: the AppCoreShared rename engine registers nothing on the document
        // undo manager - ImageRenamer's full surface (renameWithInfo:document: 0x2782d8,
        // performIteration:forActivity: 0x278a6c, renameImage:destinationName:...:error:
        // 0x279338/0x2793fc, sanitizeDestinationName: 0x279adc) carries no undoManager,
        // registration, grouping or action-name call. The batch grouping observed in
        // the app belongs to the command layer (Main, Swift), whose local symbols are
        // stripped from the binary; the engine-level parity is to register nothing.
    }
}
