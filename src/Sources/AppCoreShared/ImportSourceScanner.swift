import Foundation
import ImageCore

/// Reconstructed logic for scanning import sources.
public class ImportSourceScanner {
    
    public static let rawExtensions: Set<String> = [
        "arw", "cr2", "cr3", "nef", "nrw", "orf", "raf", "rw2", "pef", "dng" // RAW
    ]

    public static let eipExtensions: Set<String> = ["eip"]

    public static let jpegExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heif", "heic"
    ]

    public static let tiffExtensions: Set<String> = [
        "tif", "tiff"
    ]

    public static let videoExtensions: Set<String> = [
        "mov", "mp4", "m4v", "avi", "mpg", "mpeg"
    ]
    
    public init() {}
    
    /// Scans a directory for supportable image files.
    /// Based on disassembly of _ICP_ScanFolderForImages.
    public func scan(url: URL, includeSubfolders: Bool, settings: ImportSettings) -> [URL] {
        let fileManager = FileManager.default
        var results: [URL] = []
        
        let options: FileManager.DirectoryEnumerationOptions = includeSubfolders ? [] : [.skipsSubdirectoryDescendants]
        
        guard let enumerator = fileManager.enumerator(at: url,
                                                   includingPropertiesForKeys: [.isRegularFileKey],
                                                   options: options) else {
            return []
        }
        
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
                  values.isRegularFile == true else {
                continue
            }
            let pathExtension = fileURL.pathExtension.lowercased()
            if isExtensionAllowed(pathExtension, settings: settings),
               !PhotoshopImageDocument.matchesExtension(fileURL) || PhotoshopImageDocument.hasComposite(at: fileURL) {
                results.append(fileURL)
            }
        }
        
        return results
    }

    /// Compatibility entry point for callers that accept the default import filters.
    public func scan(url: URL, includeSubfolders: Bool) -> [URL] {
        scan(url: url, includeSubfolders: includeSubfolders, settings: ImportSettings())
    }

    private func isExtensionAllowed(_ ext: String, settings: ImportSettings) -> Bool {
        if settings.includeRAW
            && (ImportSourceScanner.rawExtensions.contains(ext)
                || ImportSourceScanner.eipExtensions.contains(ext)) {
            return true
        }
        if settings.includeJPEG && ImportSourceScanner.jpegExtensions.contains(ext) {
            return true
        }
        if settings.includeTIFF && ImportSourceScanner.tiffExtensions.contains(ext) {
            return true
        }
        if settings.includePhotoshop && PhotoshopImageDocument.filenameExtensions.contains(ext) {
            return true
        }
        if settings.includeVideo && ImportSourceScanner.videoExtensions.contains(ext) {
            return true
        }
        return false
    }
}
