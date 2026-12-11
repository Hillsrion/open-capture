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
    private var cachedExposure: (path: String, metadata: RawImageRep.ExposureMetadata)?
    private var cachedViewerAxes: (path: String, modified: Date, swapped: Bool)?
    private var cachedLumaPlane: LumaPlane?
    private var cachedWhiteBalance: (path: String, modified: Date, settings: OriginalWhiteBalance?)?

    var originalWhiteBalance: OriginalWhiteBalance? {
        guard let url = maskingImageURL else { return nil }
        let originalDate = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let source = originalDate == nil ? VariantWhiteBalance.cachedProxy(for: self) : url
        guard let source,
              let modified = originalDate ?? (try? source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        else { return nil }
        if let cachedWhiteBalance, cachedWhiteBalance.path == source.path,
           cachedWhiteBalance.modified == modified { return cachedWhiteBalance.settings }
        let settings = originalDate == nil ? OriginalWhiteBalance(cachedProxy: source) : OriginalWhiteBalance(at: source)
        cachedWhiteBalance = (source.path, modified, settings)
        return settings
    }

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
                if let value = (settings[key] as? NSNumber)?.doubleValue, value.isFinite, value != 0 {
                    let date = Date(timeIntervalSince1970: value)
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
        let url = URL(fileURLWithPath: path)
        if OriginalImageInput.isPackage(url) || PhotoshopImageDocument.matchesExtension(url) {
            return OriginalImageInput.thumbnail(at: url, maximumSize: 2048).map { NSImage(cgImage: $0, size: .zero) }
        }
        // In a real app, this would load from the Cache/Previews folder
        // For the reconstruction, we return a placeholder or the actual file if it's a small JPEG
        return NSImage(contentsOfFile: path)
    }

    public var fullImage: NSImage? {
        let url = URL(fileURLWithPath: path)
        if OriginalImageInput.isPackage(url) || PhotoshopImageDocument.matchesExtension(url) {
            guard let source = OriginalImageInput.imageSource(at: url),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            return NSImage(cgImage: image, size: .zero)
        }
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
    
    // The native ZIMAGE row holds the exposure data used by the inspector.
    public var iso: Int { (mcImage?.objectForKey("ZISO") as? Int) ?? 0 }
    public var exifISO: Int { iso > 0 ? iso : exposureFromOriginal?.iso ?? 0 }
    public var aperture: Double {
        exposureValue("ZEXP_APERTURE", legacy: "ZAPERTURE") ?? exposureFromOriginal?.aperture ?? 0
    }
    public var shutter: Double {
        exposureValue("ZEXP_SHUTTERSPEED", legacy: "ZSHUTTER") ?? exposureFromOriginal?.shutterSpeed ?? 0
    }
    public var exifFocalLength: Double {
        exposureValue("ZEXP_FOCALLENGTH", legacy: "ZFOCALLENGTH") ?? exposureFromOriginal?.focalLength ?? 0
    }
    public var focalLength: Int { Int(exactly: exifFocalLength.rounded()) ?? 0 }
    public var pixelWidth: Int { (mcImage?.objectForKey("ZWIDTH") as? Int) ?? 0 }
    public var pixelHeight: Int { (mcImage?.objectForKey("ZHEIGHT") as? Int) ?? 0 }

    static func exposureProperties(_ exposure: RawImageRep.ExposureMetadata) -> [String: Any] {
        var properties: [String: Any] = [:]
        properties["ZISO"] = exposure.iso
        properties["ZEXP_APERTURE"] = exposure.aperture
        properties["ZEXP_SHUTTERSPEED"] = exposure.shutterSpeed
        properties["ZEXP_FOCALLENGTH"] = exposure.focalLength
        return properties
    }

    public func applyOriginalMetadata(_ values: [String: Any]) {
        guard !values.isEmpty else { return }
        objectWillChange.send()
        if mcImage == nil { mcImage = MCImage(dictionary: [:]) }
        mcImage?.settings.merge(values) { _, value in value }
        cachedCaptureDate = nil
        cachedExposure = nil
        cachedViewerAxes = nil
        cachedLumaPlane = nil
    }

    private func exposureValue(_ key: String, legacy: String) -> Double? {
        for candidate in [key, legacy] {
            if let value = (mcImage?.objectForKey(candidate) as? NSNumber)?.doubleValue,
               value.isFinite, value > 0 { return value }
        }
        return nil
    }

    private var exposureFromOriginal: RawImageRep.ExposureMetadata? {
        guard !isMissing, !isOffline, !path.isEmpty else { return nil }
        if let cachedExposure, cachedExposure.path == path { return cachedExposure.metadata }
        let metadata = RawImageRep.ExposureMetadata(contentsOf: URL(fileURLWithPath: path))
        cachedExposure = (path, metadata)
        return metadata
    }
    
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
        if isOffline, let cachedSize = originalWhiteBalance?.cachedGeometry?.size { return cachedSize }
        guard !path.isEmpty,
              let source = OriginalImageInput.imageSource(at: URL(fileURLWithPath: path)),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
            return .zero
        }
        return CGSize(width: width.doubleValue, height: height.doubleValue)
    }

    /// Full-size decode applies EXIF before the variant geometry unless
    /// the variant carries its own raw-axis rotation and flip.
    package func viewerInputSize(using settings: IC_ProcessSettings) -> CGSize {
        let raw = size
        guard settings.geometry.nativeCanvasOrientation == nil, !isOffline, !isMissing,
              let url = maskingImageURL,
              let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        else { return raw }
        if cachedViewerAxes?.path != path || cachedViewerAxes?.modified != modified {
            guard let source = OriginalImageInput.imageSource(at: url),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            else { return raw }
            let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            cachedViewerAxes = (path, modified, (5...8).contains(orientation))
        }
        return cachedViewerAxes?.swapped == true ? CGSize(width: raw.height, height: raw.width) : raw
    }

    var isViewOnlyPhotoshop: Bool {
        let url = URL(fileURLWithPath: path)
        guard PhotoshopImageDocument.matchesExtension(url) else { return false }
        let dimensions = size
        return dimensions != .zero && !PhotoshopImageDocument.canEdit(dimensions)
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
              let source = OriginalImageInput.imageSource(at: URL(fileURLWithPath: path)) else {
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

        if let source = OriginalImageInput.imageSource(at: url),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] {
            if let date = extractEXIFCaptureDate(from: properties) { return date }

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

    static func extractEXIFCaptureDate(from properties: [String: Any]) -> Date? {
        guard let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let dateString = (exif[kCGImagePropertyExifDateTimeOriginal as String] as? String)
                ?? (exif[kCGImagePropertyExifDateTimeDigitized as String] as? String) else { return nil }
        return exifDateFormatter.date(from: dateString)
    }

    private static let exifDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        return formatter
    }()
}
