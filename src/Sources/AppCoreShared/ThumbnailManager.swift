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

/// Only the main queue accesses pending requests and calls the extractor.
/// Prefetch admission is shared with background clients under documentLock.
public final class ThumbnailManager: @unchecked Sendable {
    
    public static let shared = ThumbnailManager()
    private let cache = ThumbnailCache.shared
    
    /// Global state guard to prevent idle thumbnailing and preloading without a document. (WF-507)
    private let documentLock = NSLock()
    private var documentID: String?
    public var activeDocumentID: String? {
        get { documentLock.withLock { documentID } }
        set { documentLock.withLock { documentID = newValue } }
    }
    
    typealias Completion = (NSImage?) -> Void
    typealias Extractor = (URL, CGSize, @escaping Completion) -> Void
    private let extract: Extractor

    // Request registration and delivery both run on the main queue. A file
    // can be replaced while its old representation is still being decoded.
    private final class Pending {
        var completions: [Completion] = []
    }
    private var pending: [String: Pending] = [:]

    init(extract: @escaping Extractor = ThumbnailManager.extractImage) {
        self.extract = extract
    }

    /// Cache hits on the UI thread remain synchronous. Every other caller
    /// receives its one result on the main queue, including failed requests.
    public func requestThumbnail(for path: String, size: CGSize, completion: @escaping (NSImage?) -> Void) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.requestThumbnail(for: path, size: size, completion: completion) }
            return
        }
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              max(size.width, size.height) < CGFloat(Int.max) else {
            completion(nil)
            return
        }
        let url = URL(fileURLWithPath: path)
        let version = Self.version(of: url)
        let identifier = thumbnailKey(url: url, size: size, version: version)
        if let request = pending[identifier] {
            request.completions.append(completion)
            return
        }
        if version != nil, let bytes = cache.thumbnail(for: identifier), let image = NSImage(data: bytes as Data) {
            completion(image)
            return
        }

        let request = Pending()
        request.completions.append(completion)
        pending[identifier] = request
        extract(url, size) { image in
            let data = image?.tiffRepresentation
            DispatchQueue.main.async {
                guard self.pending[identifier] === request else { return }
                self.pending.removeValue(forKey: identifier)
                let current = Self.version(of: url) == version
                if current, version != nil, let data {
                    self.cache.setThumbnail(data as NSData, for: identifier)
                }
                // Remove the entry before invoking callbacks. A failed
                // request may be retried synchronously by its consumer.
                let callbacks = request.completions
                request.completions.removeAll()
                for callback in callbacks { callback(current ? image : nil) }
            }
        }
    }

    private static func extractImage(at url: URL, size: CGSize, completion: @escaping Completion) {
        if OriginalImageInput.isPackage(url) || PhotoshopImageDocument.matchesExtension(url) {
            DispatchQueue.global(qos: .utility).async {
                let maximumSize = Int(max(size.width, size.height).rounded(.up))
                let image = OriginalImageInput.thumbnail(at: url, maximumSize: maximumSize)
                    .map { NSImage(cgImage: $0, size: .zero) }
                completion(image)
            }
            return
        }

        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: 1.0, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, error in
            if let thumbnail = representation?.nsImage {
                completion(thumbnail)
            } else {
                print("[System] Thumbnail extraction failed for \(url.path): \(error?.localizedDescription ?? "Unknown error")")
                completion(nil)
            }
        }
    }

    private static func version(of url: URL) -> RawImageEngine.SourceVersion? {
        // Preserve the submitted path for Quick Look and track the actual
        // target of a symlink when checking for a replacement.
        RawImageEngine.SourceVersion(at: url) ?? RawImageEngine.SourceVersion(at: url.resolvingSymlinksInPath())
    }

    private func thumbnailKey(url: URL, size: CGSize, version: RawImageEngine.SourceVersion?) -> String {
        let dimensions = "\(size.width.bitPattern)x\(size.height.bitPattern)"
        guard let version else { return "missing/\(dimensions)/\(url.path)" }
        return "\(version.volume)/\(version.fileNumber)/\(version.byteCount)/"
            + "\(version.modified.timeIntervalSinceReferenceDate.bitPattern)/\(dimensions)/\(url.path)"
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
