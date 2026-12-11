import AppCoreShared
import CoreServices
import DataCore
import Foundation

/// Tracks embedded metadata and XMP throughout the active document.
@MainActor
final class DocumentXMPSynchronization {
    private struct Original: Equatable {
        let path: String
        let rowID: Int?
        let primaryVariantUUID: String?
    }

    private var generation: UUID?
    private var originals: [String: Original] = [:]
    private var imageByPrimaryVariant: [String: String] = [:]
    private var imagesByFilePath: [String: Set<String>] = [:]
    private var watchedDirectories: Set<String> = []
    private var observation: XMPFileObservation?
    var didLoadMetadata: (([String: MetadataSynchronizer.Changes]) -> Void)?

    func reset() {
        generation = DataCoreManager.shared.databaseGeneration
        originals = [:]
        updateObservation()
    }

    func track(_ images: [ImageBase], replacing: Bool = true) {
        if generation != DataCoreManager.shared.databaseGeneration { reset() }
        var snapshot = replacing ? [:] : originals
        for image in images where !image.isTrashed && !image.path.isEmpty {
            snapshot[image.imageUUID] = Original(
                path: URL(fileURLWithPath: image.path).standardizedFileURL.path,
                rowID: image.mcImage?.objectForKey("Z_PK") as? Int,
                primaryVariantUUID: image.primaryVariant?.variantUUID
            )
        }
        let changed = images.filter { snapshot[$0.imageUUID] != originals[$0.imageUUID] }
        if snapshot != originals {
            originals = snapshot
            updateObservation()
        }
        for image in changed {
            let metadata = synchronize(image.imageUUID)
            Self.apply(metadata, to: image)
        }
    }

    static func apply(_ metadata: MetadataSynchronizer.Changes, to image: ImageBase) {
        image.applyOriginalMetadata(metadata.image)
        for variant in image.variants { variant.applySynchronizedMetadata(metadata.variant) }
    }

    func policyChanged() {
        updateObservation()
        reconcileTrackedOriginals()
    }

    func reconcileTrackedOriginals() {
        reload(ids: Set(originals.keys))
    }

    func metadataDidPersist(variantUUID: String, changedColumns: Set<String>) -> [String: MetadataSynchronizer.Changes] {
        guard !changedColumns.isEmpty, let imageUUID = imageByPrimaryVariant[variantUUID] else { return [:] }
        let metadata = synchronize(imageUUID, editingVariantUUID: variantUUID, changedColumns: changedColumns)
        return metadata.isEmpty ? [:] : [imageUUID: metadata]
    }

    private func updateObservation() {
        imageByPrimaryVariant = Dictionary(
            originals.compactMap { id, original in original.primaryVariantUUID.map { ($0, id) } },
            uniquingKeysWith: { first, _ in first }
        )
        guard XMPManager.shared.autoloadEnabled else {
            observation = nil
            watchedDirectories = []
            imagesByFilePath = [:]
            return
        }
        var directories: Set<String> = []
        var paths: [String: Set<String>] = [:]
        for (id, original) in originals {
            let url = URL(fileURLWithPath: original.path)
            let directory = url.deletingLastPathComponent().resolvingSymlinksInPath()
            let image = directory.appendingPathComponent(url.lastPathComponent)
            directories.insert(directory.path)
            for file in [image] + XMPManager.shared.candidateURLs(for: image) {
                paths[file.path, default: []].insert(id)
            }
        }
        imagesByFilePath = paths
        guard directories != watchedDirectories else { return }
        observation = nil
        watchedDirectories = directories
        if !directories.isEmpty {
            observation = XMPFileObservation(directories: directories.sorted()) { [weak self] paths, rescan in
                self?.filesDidChange(paths, rescan: rescan)
            }
        }
    }

    private func filesDidChange(_ paths: [String], rescan: Bool) {
        if rescan {
            reload(ids: Set(originals.keys))
        } else {
            var ids: Set<String> = []
            var resolvedDirectories: [URL: URL] = [:]
            for path in paths {
                if let matches = imagesByFilePath[path] {
                    ids.formUnion(matches)
                    continue
                }
                // FSEvents can report /private/var for a root supplied as /var.
                // Resolve the directory and keep the leaf even when it was removed.
                let file = URL(fileURLWithPath: path)
                let directory = file.deletingLastPathComponent()
                let resolved = resolvedDirectories[directory] ?? directory.resolvingSymlinksInPath()
                resolvedDirectories[directory] = resolved
                ids.formUnion(imagesByFilePath[resolved.appendingPathComponent(file.lastPathComponent).path] ?? [])
            }
            reload(ids: ids)
        }
    }

    private func reload(ids: Set<String>) {
        var updates: [String: MetadataSynchronizer.Changes] = [:]
        for id in ids.sorted() {
            let metadata = synchronize(id)
            if !metadata.isEmpty { updates[id] = metadata }
        }
        if !updates.isEmpty { didLoadMetadata?(updates) }
    }

    private func synchronize(
        _ imageUUID: String, editingVariantUUID: String? = nil, changedColumns: Set<String> = []
    ) -> MetadataSynchronizer.Changes {
        let data = DataCoreManager.shared
        let policy = XMPManager.shared
        guard generation == data.databaseGeneration, let database = data.db,
              policy.autoloadEnabled, let original = originals[imageUUID] else { return .init() }
        var isDirectory = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: original.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { return .init() }
        do {
            return try MetadataSynchronizer(database: database).synchronizeAutomatically(
                imageUUID: imageUUID, imageRowID: original.rowID, originalURL: URL(fileURLWithPath: original.path),
                sidecarURL: policy.xmpURL(for: original.path), writeEnabled: policy.autosyncEnabled,
                preferSidecar: policy.prefersSidecarMetadata, readOriginal: policy.readOriginalMetadata(at:),
                readContainedOriginalDate: policy.containedOriginalModificationDate(at:),
                editingVariantUUID: editingVariantUUID, changedColumns: changedColumns
            )
        } catch {
            NSLog("Metadata synchronization failed for %@: %@", original.path, error.localizedDescription)
            return .init()
        }
    }
}

private final class XMPFileObservation {
    private var stream: FSEventStreamRef?
    private let didChange: @MainActor ([String], Bool) -> Void

    init?(directories: [String], didChange: @escaping @MainActor ([String], Bool) -> Void) {
        self.didChange = didChange
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            { _, context, count, eventPaths, eventFlags, _ in
                guard let context else { return }
                let observation = Unmanaged<XMPFileObservation>.fromOpaque(context).takeUnretainedValue()
                let paths = eventPaths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
                let rescanFlags = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged
                let rescan = (0..<count).contains { eventFlags[$0] & FSEventStreamEventFlags(rescanFlags) != 0 }
                let changed = (0..<count).map { String(cString: paths[$0]) }
                MainActor.assumeIsolated { observation.didChange(changed, rescan) }
            },
            &context, directories as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.2, FSEventStreamCreateFlags(flags)
        ) else { return nil }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.stream = stream
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
