import Foundation
import CoreImage
import CryptoKit
import Metal

/// Managed proxy cache that mirrors C1's memory+disk proxy behavior.
/// Uses LRU eviction by total cost (bytes) and persists proxies to disk.
internal final class ProxyCache: MemoryEvictable {
    struct Key: Hashable {
        let url: URL
        let usesRawAxes: Bool
        var fullSourceVersion: RawImageEngine.SourceVersion? = nil
        var previewSourceVersion: RawImageEngine.SourceVersion? = nil
        var usesPhotoshopTiles = false
        var requiresUprightEXIF = false
        var requiresRAW = false
        var requiresHealCoverBasis = false
        var whiteBalance: RAWWhiteBalance?
        var usesCameraRGB = false
        var lccColorCast: LCCColorCast?
        var lccDust: LCCDustMap?
    }

    private struct MemoryItem {
        let pipeline: RawImageEngine.RenderPipeline
        let cost: Int
        var lastAccess: Date
    }
    
    private let queue = DispatchQueue(label: "ImageCore.ProxyCache")
    private var memory: [Key: MemoryItem] = [:]
    private var lru: [Key] = []
    private var currentBytes: Int = 0
    
    private let maxMemoryBytes: Int
    private let maxItems: Int
    private let diskStore: DiskStore
    
    init(maxMemoryBytes: Int = 512 * 1024 * 1024,
         maxItems: Int = 8,
         maxDiskBytes: Int = 2 * 1024 * 1024 * 1024) {
        self.maxMemoryBytes = maxMemoryBytes
        self.maxItems = maxItems
        self.diskStore = DiskStore(maxDiskBytes: maxDiskBytes)
        
        VRAMMonitor.shared.register(cache: self, priority: 10)
    }
    
    func pipeline(for key: Key, context: CIContext, loader: () -> CIImage?) -> RawImageEngine.RenderPipeline? {
        pipeline(for: key) {
            // A full source proves its pixel grid through the decoder.
            let usesDiskCache = key.fullSourceVersion == nil && !PhotoshopImageDocument.matchesExtension(key.url)
            let diskImage = usesDiskCache ? diskStore.loadImage(for: key) : nil
            guard let image = diskImage ?? loader() else { return nil }
            if diskImage == nil, usesDiskCache {
                diskStore.storeImage(image, for: key)
            }
            return RawImageEngine.RenderPipeline(sourceImage: image, context: context,
                                                hasFullRawSource: key.requiresRAW && key.usesRawAxes && key.fullSourceVersion != nil,
                                                hasHealCoverBasis: key.requiresHealCoverBasis && key.fullSourceVersion != nil)
        }
    }

    func pipeline(for key: Key, create: () -> RawImageEngine.RenderPipeline?) -> RawImageEngine.RenderPipeline? {
        if let existing = memoryPipeline(for: key) {
            return existing
        }
        guard let pipeline = create() else { return nil }

        return queue.sync {
            if let existing = memory[key] {
                touch(key)
                return existing.pipeline
            }
            // Photoshop detail retains a file and up to four row-offset tables. It loads pixels only for a render request.
            let cost = key.usesPhotoshopTiles ? Int(pipeline.sourceImage.extent.height) * 32 + 4 * 1024 * 1024
                : estimateCost(for: pipeline.sourceImage)
            insert(key: key, pipeline: pipeline, cost: cost)
            return pipeline
        }
    }
    
    private func memoryPipeline(for key: Key) -> RawImageEngine.RenderPipeline? {
        queue.sync {
            guard let item = memory[key] else { return nil }
            touch(key)
            return item.pipeline
        }
    }
    
    private func insert(key: Key, pipeline: RawImageEngine.RenderPipeline, cost: Int) {
        if let existing = memory[key] {
            currentBytes -= existing.cost
        }
        memory[key] = MemoryItem(pipeline: pipeline, cost: max(1, cost), lastAccess: Date())
        currentBytes += max(1, cost)
        touch(key)
        enforceLimits()
    }
    
    private func touch(_ key: Key) {
        if let index = lru.firstIndex(of: key) {
            lru.remove(at: index)
        }
        lru.append(key)
        if var item = memory[key] {
            item.lastAccess = Date()
            memory[key] = item
        }
    }
    
    private func enforceLimits() {
        while currentBytes > maxMemoryBytes || memory.count > maxItems {
            guard let oldest = lru.first else { break }
            lru.removeFirst()
            if let removed = memory.removeValue(forKey: oldest) {
                currentBytes -= removed.cost
            }
        }
    }
    
    private func estimateCost(for image: CIImage) -> Int {
        let extent = image.extent
        guard !extent.isInfinite, !extent.isNull, extent.width > 0, extent.height > 0 else { return 0 }
        let pixels = Int(extent.width * extent.height)
        let bytesPerPixel = 8 // RGBAh
        return pixels * bytesPerPixel
    }
    
    func evict(amount: Int) -> Int {
        return queue.sync {
            var freed = 0
            while freed < amount, let oldest = lru.first {
                lru.removeFirst()
                if let removed = memory.removeValue(forKey: oldest) {
                    freed += removed.cost
                    currentBytes -= removed.cost
                }
            }
            return freed
        }
    }
    
    func clearAll() {
        queue.sync {
            memory.removeAll()
            lru.removeAll()
            currentBytes = 0
        }
    }
}

internal final class DiskStore {
    private struct DiskEntry {
        let url: URL
        let size: Int
        let lastAccess: Date
    }
    
    private let queue = DispatchQueue(label: "ImageCore.ProxyCache.disk")
    private let maxDiskBytes: Int
    private var currentBytes: Int = 0
    private var entries: [String: DiskEntry] = [:]
    private let directory: URL
    private let context: CIContext
    
    init(maxDiskBytes: Int) {
        self.maxDiskBytes = maxDiskBytes
        let baseURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        self.directory = baseURL.appendingPathComponent("capture-uncompile-proxies", isDirectory: true)
        
        let options: [CIContextOption: Any] = [
            .workingFormat: CIFormat.RGBAh,
            .workingColorSpace: CGColorSpaceCreateDeviceRGB(),
            .cacheIntermediates: false,
            .useSoftwareRenderer: false
        ]
        
        if let device = MTLCreateSystemDefaultDevice() {
            self.context = CIContext(mtlDevice: device, options: options)
        } else {
            var softwareOptions = options
            softwareOptions[.useSoftwareRenderer] = true
            self.context = CIContext(options: softwareOptions)
        }
        
        queue.sync {
            createDirectoryIfNeeded()
            rebuildIndex()
        }
    }
    
    func loadImage(for source: ProxyCache.Key) -> CIImage? {
        let key = diskKey(for: source)
        let fileURL = fileURLForKey(key)
        return queue.sync {
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
            touch(fileURL: fileURL, key: key)
            return CIImage(contentsOf: fileURL)
        }
    }
    
    func storeImage(_ image: CIImage, for source: ProxyCache.Key) {
        let key = diskKey(for: source)
        let fileURL = fileURLForKey(key)
        
        queue.async {
            guard let data = self.context.tiffRepresentation(of: image,
                                                             format: .RGBAh,
                                                             colorSpace: CGColorSpaceCreateDeviceRGB(),
                                                             options: [:]) else { return }
            do {
                try data.write(to: fileURL, options: .atomic)
                self.updateEntry(for: fileURL, key: key)
                self.enforceLimits()
            } catch {
                print("[ProxyCache] Failed to write proxy to disk: \(error)")
            }
        }
    }
    
    private func createDirectoryIfNeeded() {
        if !FileManager.default.fileExists(atPath: directory.path) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }
    
    private func rebuildIndex() {
        entries.removeAll()
        currentBytes = 0
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        for file in files {
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
            let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
            let lastAccess = (attributes?[.modificationDate] as? Date) ?? Date()
            currentBytes += size
            entries[file.lastPathComponent] = DiskEntry(url: file, size: size, lastAccess: lastAccess)
        }
    }
    
    private func updateEntry(for fileURL: URL, key: String) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        entries[key] = DiskEntry(url: fileURL, size: size, lastAccess: Date())
        currentBytes = entries.values.reduce(0) { $0 + $1.size }
    }
    
    private func touch(fileURL: URL, key: String) {
        let now = Date()
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: fileURL.path)
        if var entry = entries[key] {
            entry = DiskEntry(url: entry.url, size: entry.size, lastAccess: now)
            entries[key] = entry
        } else {
            updateEntry(for: fileURL, key: key)
        }
    }
    
    private func enforceLimits() {
        guard currentBytes > maxDiskBytes else { return }
        let sorted = entries.values.sorted { $0.lastAccess < $1.lastAccess }
        var bytes = currentBytes
        for entry in sorted {
            guard bytes > maxDiskBytes else { break }
            try? FileManager.default.removeItem(at: entry.url)
            entries.removeValue(forKey: entry.url.lastPathComponent)
            bytes -= entry.size
        }
        currentBytes = bytes
    }
    
    private func diskKey(for source: ProxyCache.Key) -> String {
        // Never reuse a persisted EXIF-oriented proxy in raw coordinates.
        let identity = (source.usesRawAxes ? "raw-axes\n" : "") + source.url.absoluteString
        let digest = SHA256.hash(data: Data(identity.utf8))
        return digest.map { String(format: "%02x", $0) }.joined() + ".tiff"
    }
    
    private func fileURLForKey(_ key: String) -> URL {
        directory.appendingPathComponent(key, isDirectory: false)
    }
}
