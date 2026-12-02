import Foundation
import ImageCore
import AppKit
import ImageIO

/// Reconstructed Base class for Image entities in AppCoreShared.
/// Based on version 16.5.9.7 metadata.
public class ImageBase: BaseObject, ICImageMetadataProvider, SmartSelectionImageProvider, Identifiable {
    
    public var id: String { imageUUID }
    // MARK: - Properties (Core Identity)
    public let imageUUID: String
    @Published public var path: String
    @Published public var displayName: String
    @Published public var imageFileName: String
    private var cachedCaptureDate: Date?
    private var cachedLumaPlane: LumaPlane?

    private struct LumaPlane {
        let path: String
        let width: Int
        let height: Int
        let samples: [Float]
    }

    public var maskingImageURL: URL? {
        path.isEmpty ? nil : URL(fileURLWithPath: path)
    }

    public var captureDate: Date? {
        if let cached = cachedCaptureDate { return cached }
        if let settings = mcImage?.settings {
            for key in ["ZEXP_DATE", "ZIMPORTDATE"] {
                if let timestamp = settings[key] as? NSNumber, timestamp.doubleValue > 0 {
                    let date = Date(timeIntervalSince1970: timestamp.doubleValue)
                    cachedCaptureDate = date
                    return date
                }
            }
        }
        let date = Self.extractCaptureDate(from: path)
        cachedCaptureDate = date
        return date
    }

    // MARK: - Images (UI-204)
    public var previewImage: NSImage? {
        // In a real app, this would load from the Cache/Previews folder
        // For the reconstruction, we return a placeholder or the actual file if it's a small JPEG
        return NSImage(contentsOfFile: path)
    }

    public var fullImage: NSImage? {
        return NSImage(contentsOfFile: path)
    }

    // MARK: - Internal Row State (Placeholders)
    internal var row: Any?
    
    // MARK: - Methods

    /// Renames the original, adjacent sidecars, database row, and model as one operation.
    public func renameFile(to newName: String) throws {
        let oldURL = URL(fileURLWithPath: path)
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = oldURL.pathExtension.isEmpty ? "" : ".\(oldURL.pathExtension)"
        let baseName = !suffix.isEmpty && trimmed.lowercased().hasSuffix(suffix.lowercased())
            ? String(trimmed.dropLast(suffix.count)) : trimmed
        guard !baseName.isEmpty, baseName != ".", baseName != "..",
              !baseName.contains("/"), !baseName.contains("\\"), !baseName.contains("\0") else {
            throw NSError(domain: "AppCoreShared", code: 30,
                          userInfo: [NSLocalizedDescriptionKey: "Enter a valid image name without path separators."])
        }
        if baseName == displayName && oldURL.lastPathComponent == imageFileName { return }

        let newURL = try TrashManager.shared.renameImageThrowing(self, baseName: baseName)
        path = newURL.path
        displayName = baseName
        imageFileName = newURL.lastPathComponent
        cachedCaptureDate = nil
        NotificationCenter.default.post(name: .DCImageNameDidPersist, object: self, userInfo: [
            "uuid": imageUUID,
            "displayName": baseName,
            "fileName": newURL.lastPathComponent,
            "path": newURL.path
        ])
    }
    
    // MARK: - State Flags
    @objc public var isTrashed: Bool {
        willSet { willChangeValue(forKey: "isTrashed") }
        didSet { didChangeValue(forKey: "isTrashed") }
    }
    
    public var isOffline: Bool
    public var isMissing: Bool
    public var processable: Bool
    public var isMovie: Bool
    public var isPacked: Bool
    public var isCloud: Bool
    public var isCloudOnly: Bool
    /// MOImage isDrawingMask (the image-level master-mask state, KVO-observed
    /// in the original and default false): the submask menu's Luma Range kind
    /// silently does nothing while the image's mask is a drawing mask
    /// (Main 0x100227e38..0x100227e58) - measured with the menu's kind-0
    /// dispatch.
    public var isDrawingMask = false
    
    // MARK: - Reconstructed State (v16.5)
    public var isInsideCatalog: Bool = true
    public var gpsLatitude: Double = 0.0
    public var gpsAltitude: Double = 0.0
    public var rawFileQuickHash: String?
    
    // EXIF Properties (mapped from ZIMAGE or ZMETADATA)
    public var iso: Int { (mcImage?.objectForKey("ZISO") as? Int) ?? 0 }
    public var aperture: Double { (mcImage?.objectForKey("ZAPERTURE") as? Double) ?? 0.0 }
    public var shutter: Double { (mcImage?.objectForKey("ZSHUTTER") as? Double) ?? 0.0 }
    public var focalLength: Int { (mcImage?.objectForKey("ZFOCALLENGTH") as? Int) ?? 0 }
    public var pixelWidth: Int { (mcImage?.objectForKey("ZWIDTH") as? Int) ?? 0 }
    public var pixelHeight: Int { (mcImage?.objectForKey("ZHEIGHT") as? Int) ?? 0 }
    
    // MARK: - Capabilities (Inferred from MOImage metadata)
    @objc public var canApplyLensCorrection: Bool {
        // In original, this checks if the image is RAW or has lens profile support
        return true
    }
    
    @objc public var canApplyChromaticAberration: Bool {
        return true
    }
    
    @objc public var canApplyPurpleDeFringe: Bool {
        return true
    }
    
    // MARK: - Relationships
    public var mcImage: MCImage?
    public var variants: [VariantBase] = []
    public var primaryVariant: VariantBase? {
        return variants.first
    }
    
    // MARK: - Initialization
    public init(imageUUID: String, path: String, context: ObjectContext?) {
        self.imageUUID = imageUUID
        self.path = path
        let name = (path as NSString).lastPathComponent
        self.displayName = name
        self.imageFileName = name
        self.isTrashed = false
        self.isOffline = false
        self.isMissing = false
        self.processable = true
        self.isMovie = false
        self.isPacked = false
        self.isCloud = false
        self.isCloudOnly = false
        super.init(managedObjectContext: context)
    }
    
    // MARK: - SmartSelectionImageProvider
    
    public var size: CGSize {
        if pixelWidth > 0, pixelHeight > 0 {
            return CGSize(width: pixelWidth, height: pixelHeight)
        }
        guard !path.isEmpty,
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
            return .zero
        }
        return CGSize(width: width.doubleValue, height: height.doubleValue)
    }

    public var lumaBufferSize: CGSize {
        guard let plane = loadLumaPlane() else { return .zero }
        return CGSize(width: plane.width, height: plane.height)
    }

    public func getLumaBuffer() -> [Float] {
        loadLumaPlane()?.samples ?? []
    }

    private func loadLumaPlane() -> LumaPlane? {
        if let cachedLumaPlane, cachedLumaPlane.path == path {
            return cachedLumaPlane
        }
        guard !path.isEmpty,
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2_048,
            kCGImageSourceShouldCacheImmediately: true
        ]
        // BLOCKED on the compiled engine, measured: the native computes luma and
        // histograms over the DEVELOPED preview texture (adjustments applied) inside
        // ImageCore's C++ (ICP_AddHistogramJob exported at 0x11cde30 in the
        // ImageCore slice, reached through ICPackageHistogramJob; POHistogram
        // 0x66e660 is only the value holder). Until the port's development pipeline
        // is exposed here, decode the oriented source image rather than fabricating
        // a luminance plane.
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        var rgba = [UInt8](repeating: 0, count: bytesPerRow * height)
        let rendered = rgba.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return nil }

        var samples = [Float](repeating: 0, count: width * height)
        for pixelIndex in samples.indices {
            let offset = pixelIndex * 4
            let alpha = Float(rgba[offset + 3]) / 255
            guard alpha > 0 else { continue }
            let red = linearize(Float(rgba[offset]) / 255 / alpha)
            let green = linearize(Float(rgba[offset + 1]) / 255 / alpha)
            let blue = linearize(Float(rgba[offset + 2]) / 255 / alpha)
            samples[pixelIndex] = min(1, max(0, 0.2126 * red + 0.7152 * green + 0.0722 * blue))
        }

        let plane = LumaPlane(path: path, width: width, height: height, samples: samples)
        cachedLumaPlane = plane
        return plane
    }

    private func linearize(_ component: Float) -> Float {
        let clamped = min(1, max(0, component))
        if clamped <= 0.04045 { return clamped / 12.92 }
        return pow((clamped + 0.055) / 1.055, 2.4)
    }

    private static func extractCaptureDate(from path: String) -> Date? {
        let url = URL(fileURLWithPath: path)

        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] {
            if let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
               let dateString = (exif[kCGImagePropertyExifDateTimeOriginal as String] as? String)
                ?? (exif[kCGImagePropertyExifDateTimeDigitized as String] as? String) {
                if let date = exifDateFormatter.date(from: dateString) {
                    return date
                }
            }

            if let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any],
               let dateString = tiff[kCGImagePropertyTIFFDateTime as String] as? String,
               let date = exifDateFormatter.date(from: dateString) {
                return date
            }
        }

        if let attributes = try? FileManager.default.attributesOfItem(atPath: path) {
            if let created = attributes[.creationDate] as? Date {
                return created
            }
            if let modified = attributes[.modificationDate] as? Date {
                return modified
            }
        }

        return nil
    }

    private static let exifDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        return formatter
    }()
}
