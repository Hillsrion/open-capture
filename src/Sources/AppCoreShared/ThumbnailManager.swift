import Foundation
import QuickLookThumbnailing
import AppKit
import ImageCore

/// Reconstructed high-speed thumbnail management logic.
/// Utilizes QuickLookThumbnailing for performant extraction of RAW and standard image previews.

public class ThumbnailCache {
    public static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, NSData>()
    
    private init() {
        cache.countLimit = 500 // Limit to 500 thumbnails in memory
    }
    
    public func thumbnail(for identifier: String) -> NSData? {
        return cache.object(forKey: identifier as NSString)
    }
    
    public func setThumbnail(_ data: NSData, for identifier: String) {
        cache.setObject(data, forKey: identifier as NSString)
    }
}

public class ThumbnailManager {
    
    public static let shared = ThumbnailManager()
    private let cache = ThumbnailCache.shared
    
    /// Global state guard to prevent idle thumbnailing and preloading without a document. (WF-507)
    public var activeDocumentID: String?
    
    private init() {}
    
    /// Logic recovery: Request a thumbnail for an image path.
    /// Returns cached data immediately if available, otherwise triggers asynchronous extraction.
    public func requestThumbnail(for path: String, size: CGSize, completion: @escaping (NSImage?) -> Void) {
        let url = URL(fileURLWithPath: path)
        let useImageIO = OriginalImageInput.isPackage(url) || PhotoshopImageDocument.matchesExtension(url)
        let identifier = thumbnailKey(url: url, size: size, tracksOriginal: useImageIO)
        
        // 1. Check Memory Cache
        if let cachedData = cache.thumbnail(for: identifier) {
            completion(NSImage(data: cachedData as Data))
            return
        }
        
        if useImageIO {
            DispatchQueue.global(qos: .utility).async {
                let maximumSize = Int(max(size.width, size.height).rounded(.up))
                let image = OriginalImageInput.thumbnail(at: url, maximumSize: maximumSize)
                    .map { NSImage(cgImage: $0, size: .zero) }
                if let thumbnailData = image?.tiffRepresentation {
                    self.cache.setThumbnail(NSData(data: thumbnailData), for: identifier)
                }
                DispatchQueue.main.async { completion(image) }
            }
            return
        }

        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: 1.0, representationTypes: .thumbnail)
        
        QLThumbnailGenerator.shared.generateRepresentations(for: request) { (representation, type, error) in
            if let thumbnail = representation?.nsImage {
                // Store in cache
                if let tiffData = thumbnail.tiffRepresentation {
                    self.cache.setThumbnail(NSData(data: tiffData), for: identifier)
                }
                DispatchQueue.main.async {
                    completion(thumbnail)
                }
            } else {
                print("[System] Thumbnail extraction failed for \(path): \(error?.localizedDescription ?? "Unknown error")")
                DispatchQueue.main.async {
                    completion(nil)
                }
            }
        }
    }

    private func thumbnailKey(url: URL, size: CGSize, tracksOriginal: Bool) -> String {
        let identifier = "\(url.path)_\(Int(size.width))_\(Int(size.height))"
        guard tracksOriginal, let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let date = attributes[.modificationDate] as? Date,
              let fileNumber = attributes[.systemFileNumber] as? NSNumber else { return identifier }
        return "\(identifier)_\(date.timeIntervalSince1970)_\(fileNumber)"
    }
    
    /// Preloads and caches thumbnails ahead of scroll.
    /// Explicitly aborts if no document is actively set (WF-507 guard).
    public func prefetchThumbnails(for paths: [String], size: CGSize) {
        guard activeDocumentID != nil else {
            print("[Warning] Aborted prefetch: No active document.")
            return
        }
        
        for path in paths { requestThumbnail(for: path, size: size) { _ in } }
    }
}
