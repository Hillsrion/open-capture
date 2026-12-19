import Foundation
import DataCore
import ImageCore
import ImageIO

/// Reconstructed XMP Sidecar Manager (MET-002).
/// Responsible for reading and writing .xmp files next to images.
/// Mimics SidecarManager and MetadataSynchronizationManager from AppCoreShared.
public class XMPManager {
    public static let shared = XMPManager()
    
    private init() {}
    
    /// Locates the XMP sidecar for a given image path.
    /// The native sidecar replaces the extension. Older reconstructed documents
    /// may already have sidecars written with the full filename as their stem.
    public func xmpURL(for imagePath: String) -> URL {
        let candidates = candidateURLs(for: URL(fileURLWithPath: imagePath))
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) } ?? candidates[0]
    }

    public func candidateURLs(for imageURL: URL) -> [URL] {
        let sidecar = nativeSidecarURL(for: imageURL)
        let legacy = imageURL.appendingPathExtension("xmp")
        return sidecar == legacy ? [sidecar] : [sidecar, legacy]
    }

    func nativeSidecarURL(for imageURL: URL) -> URL {
        imageURL.deletingPathExtension().appendingPathExtension("xmp")
    }

    public static let preferSidecarDefaultsKey = "PreferSidecarXmpOverEmbeddedMetadata"

    public var prefersSidecarMetadata: Bool {
        UserDefaults.standard.bool(forKey: Self.preferSidecarDefaultsKey)
    }

    public func readOriginalMetadata(at url: URL) -> MetadataSynchronizer.OriginalMetadata? {
        guard let source = OriginalImageInput.imageSource(at: url),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }
        return readOriginalMetadata(source: source, properties: properties)
    }

    /// Captures the embedded, sidecar and live variant metadata for a rendered export.
    func exportPacket(for variant: VariantBase) -> Data? {
        guard let path = variant.image?.path, !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path)
        let embedded = OriginalImageInput.imageSource(at: url)
            .flatMap { CGImageSourceCopyMetadataAtIndex($0, 0, nil) }
            .flatMap { CGImageMetadataCreateXMPData($0, nil) as Data? }
        let sidecar = try? Data(contentsOf: xmpURL(for: path))
        let base = prefersSidecarMetadata
            ? XMPNamespacePreserver.mergePackets(primary: sidecar, secondary: embedded)
            : XMPNamespacePreserver.mergePackets(primary: embedded, secondary: sidecar)

        let properties = variant.mcVariant?.properties ?? [:]
        var fields = Set<String>()
        func value(_ field: VariantBase.MetadataField, xmp: String) -> String? {
            guard let fieldValue = properties[field.rawValue] as? String else { return nil }
            fields.insert(xmp)
            return fieldValue
        }
        let creator = value(.creator, xmp: "creator")
        let rating = properties["ZRATING"] as? Int ?? properties["ZBASIC_RATING"] as? Int
        if rating != nil { fields.insert("Rating") }
        let color = properties["ZCOLOR_TAG"] == nil
            ? properties["ZBASIC_LABEL"] as? String : Self.exportLabel(for: variant.colorTag)
        if color != nil { fields.insert("Label") }
        let storedKeywords = properties["ZCONTENT_KEYWORDS"] as? String
        let paths = storedKeywords.map { payload in
            payload.split(separator: ",").compactMap {
                let path = $0.components(separatedBy: "||")[0].trimmingCharacters(in: .whitespacesAndNewlines)
                return path.isEmpty ? nil : path
            }
        } ?? variant.keywords.map(VariantBase.keywordPath)
        if storedKeywords != nil || !paths.isEmpty { fields.formUnion(["subject", "hierarchicalSubject"]) }
        var seen = Set<String>()
        let keywords = paths.compactMap { $0.split(separator: "|").last.map(String.init) }
            .filter { seen.insert($0).inserted }

        let metadata = XMPMetadata(
            rating: rating, colorLabel: color,
            creators: creator?.split(separator: ",").map(String.init) ?? [],
            copyright: value(.copyright, xmp: "rights"),
            description: value(.description, xmp: "description"),
            title: value(.title, xmp: "title"),
            headline: value(.headline, xmp: "Headline"),
            jobIdentifier: value(.jobIdentifier, xmp: "TransmissionReference"),
            keywords: keywords, hierarchicalKeywords: paths,
            city: value(.city, xmp: "City"), state: value(.state, xmp: "State"),
            country: value(.country, xmp: "Country"), countryCode: properties["ZIMAGE_ISOCOUNTRYCODE"] as? String,
            location: value(.location, xmp: "Location")
        )
        if metadata.countryCode != nil { fields.insert("CountryCode") }
        guard !fields.isEmpty else { return base }
        let packet = XMPNamespacePreserver.generateXMPPreservingForeignNamespaces(
            metadata: metadata, existingData: base, properties: fields, includeTimestamps: false
        )
        return Data(packet.utf8)
    }

    private static func exportLabel(for tag: VariantBase.ColorTag) -> String {
        tag == .none ? "" : String(describing: tag).capitalized
    }

    public func containedOriginalModificationDate(at url: URL) -> Date? {
        guard url.pathExtension.lowercased() == "eip" else { return nil }
        return try? EIPManager.shared.originalModificationDate(at: url)
    }

    func readOriginalMetadata(source: CGImageSource, properties: [String: Any]) -> MetadataSynchronizer.OriginalMetadata {
        let exposure = RawImageRep.ExposureMetadata(imageProperties: properties)
        var image = ImageBase.exposureProperties(exposure)
        if let width = properties[kCGImagePropertyPixelWidth as String] as? Int, width > 0 { image["ZWIDTH"] = width }
        if let height = properties[kCGImagePropertyPixelHeight as String] as? Int, height > 0 { image["ZHEIGHT"] = height }
        if let date = ImageBase.extractEXIFCaptureDate(from: properties) { image["ZEXP_DATE"] = date.timeIntervalSince1970 }

        let iptc = properties[kCGImagePropertyIPTCDictionary as String] as? [String: Any] ?? [:]
        var fields: [String: Any] = [:]
        let tags: [(String, CFString)] = [
            ("copyright", kCGImagePropertyIPTCCopyrightNotice), ("description", kCGImagePropertyIPTCCaptionAbstract),
            ("title", kCGImagePropertyIPTCObjectName), ("headline", kCGImagePropertyIPTCHeadline),
            ("jobIdentifier", kCGImagePropertyIPTCOriginalTransmissionReference), ("city", kCGImagePropertyIPTCCity),
            ("state", kCGImagePropertyIPTCProvinceState), ("country", kCGImagePropertyIPTCCountryPrimaryLocationName),
            ("countryCode", kCGImagePropertyIPTCCountryPrimaryLocationCode), ("location", kCGImagePropertyIPTCSubLocation)
        ]
        for (field, tag) in tags { fields[field] = iptc[tag as String] as? String }
        for (field, tag) in [("creators", kCGImagePropertyIPTCByline), ("keywords", kCGImagePropertyIPTCKeywords)] {
            if let values = iptc[tag as String] as? [String] {
                fields[field] = values
            } else if let value = iptc[tag as String] as? String {
                fields[field] = [value]
            }
        }

        if let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
           let packet = CGImageMetadataCreateXMPData(metadata, nil) as Data?,
           let parsed = try? XMPParser().parseThrowing(xmp: packet) {
            fields.merge(parsed) { _, embedded in embedded }
        }
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        return MetadataSynchronizer.OriginalMetadata(imageProperties: image, fields: fields,
            cameraModel: tiff?[kCGImagePropertyTIFFModel as String] as? String,
            lensModel: exif?[kCGImagePropertyExifLensModel as String] as? String,
            exifOrientation: (properties[kCGImagePropertyOrientation as String] as? NSNumber)?.int32Value)
    }
    
    /// Reads IPTC metadata from an XMP file.
    public func readMetadata(for imagePath: String) -> IPTCData? {
        let url = xmpURL(for: imagePath)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        
        guard let data = try? Data(contentsOf: url),
              let values = try? XMPParser().parseThrowing(xmp: data) else { return nil }

        var iptc = IPTCData()
        iptc.creator = values["creator"] as? String
        iptc.copyright = values["copyright"] as? String
        iptc.caption = values["description"] as? String
        iptc.headline = values["headline"] as? String
        iptc.jobIdentifier = values["jobIdentifier"] as? String
        iptc.keywords = values["keywords"] as? [String] ?? []
        iptc.city = values["city"] as? String
        iptc.state = values["state"] as? String
        iptc.country = values["country"] as? String
        return iptc
    }
    
    /// Writes IPTC metadata to an XMP sidecar file.
    public func writeMetadata(_ iptc: IPTCData, for imagePath: String) throws {
        let url = xmpURL(for: imagePath)
        
        var existing = XMPMetadata()
        let existingData = try? Data(contentsOf: url)
        if let data = existingData, let values = try? XMPParser().parseThrowing(xmp: data) {
            existing.rating = values["rating"] as? Int
            existing.colorLabel = values["colorTag"] as? String
            existing.title = values["title"] as? String
            existing.hierarchicalKeywords = values["hierarchicalKeywords"] as? [String] ?? []
            existing.countryCode = values["countryCode"] as? String
            existing.location = values["location"] as? String
        }
        existing.creators = iptc.creator.map { [$0] } ?? []
        existing.copyright = iptc.copyright
        existing.description = iptc.caption
        existing.headline = iptc.headline
        existing.jobIdentifier = iptc.jobIdentifier
        existing.keywords = iptc.keywords
        existing.city = iptc.city
        existing.state = iptc.state
        existing.country = iptc.country
        // Measured: the native's metadata sync writes sidecars through the XMP SDK's
        // open-merge-write (MetadataSynchronizationManager.performIteration:
        // forMetadataSyncToFileActivity: 0x1a230c routes the variant's sidecar through
        // loadMetadataInfo and the SDK writer, which loads the existing tree, sets the
        // known properties, and serializes everything). Third-party RDF namespaces
        // survive the rewrite; the preserver reproduces that by splicing the
        // regenerated properties into the existing document instead of regenerating
        // it from scratch.
        let xml = XMPNamespacePreserver.generateXMPPreservingForeignNamespaces(
            metadata: existing, existingData: existingData
        )
        try xml.write(to: url, atomically: true, encoding: .utf8)
    }
    
    /// Checks if the XMP file on disk is newer than the database state.
    /// Mimics the "Metadata Status" indicator in C1 (synchronized, remote changes).
    public func checkSyncStatus(for metadata: ImageMetadata) -> MetadataSyncStatus {
        let url = xmpURL(for: metadata.imagePath)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modDate = attributes[.modificationDate] as? Date else {
            return .synchronized
        }

        if modDate > metadata.lastSyncDate {
            return .remoteChanges
        }

        return .synchronized
    }

    // MARK: - Session XMP Auto-Sync Policy (measured)

    /// The tri-state defaults key measured in the original: the
    /// NSUserDefaults(Image) category reads one integer, "MetadataSyncing" -
    /// greater than 0 enables autoload, greater than 1 also enables autosync
    /// (category getters 0x1aa930 / 0x1aa954; MetadataSynchronizationManager
    /// autoloadEnabled 0x1a07e4 / autosyncEnabled 0x1a0838 both return false
    /// while the ignore window is active).
    public static let metadataSyncingDefaultsKey = "MetadataSyncing"

    /// XMP is loaded from sidecars into the document automatically.
    public var autoloadEnabled: Bool {
        MetadataSynchronizationManager.shared.autoloadEnabled
    }

    /// The document is also written back to XMP automatically.
    public var autosyncEnabled: Bool {
        MetadataSynchronizationManager.shared.autosyncEnabled
    }

    /// Suppresses both auto policies (measured: ignoreAutoSyncForVariants has no
    /// arguments - it opens a window during which the getters report disabled).
    public func ignoreAutoSync() {
        MetadataSynchronizationManager.shared.ignoreAutoSyncForVariants()
    }

    /// Ends the suppression window (measured: acknowledgeAutoSyncForVariants).
    public func acknowledgeAutoSync() {
        MetadataSynchronizationManager.shared.acknowledgeAutoSyncForVariants()
        NotificationCenter.default.post(name: .COXMPPolicyDidChange, object: self)
    }

    /// The policy tri-state as stored: 0 off, 1 load only, 2 load and sync.
    public var policyValue: Int {
        get { UserDefaults.standard.integer(forKey: Self.metadataSyncingDefaultsKey) }
        set {
            guard newValue != policyValue else { return }
            UserDefaults.standard.set(newValue, forKey: Self.metadataSyncingDefaultsKey)
            NotificationCenter.default.post(name: .COXMPPolicyDidChange, object: self)
        }
    }
}

public extension Notification.Name {
    static let COXMPPolicyDidChange = Notification.Name("COXMPPolicyDidChange")
}
