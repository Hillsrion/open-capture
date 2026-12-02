import Foundation
import DataCore

/// Reconstructed XMP Sidecar Manager (MET-002).
/// Responsible for reading and writing .xmp files next to images.
/// Mimics SidecarManager and MetadataSynchronizationManager from AppCoreShared.
public class XMPManager {
    public static let shared = XMPManager()
    
    private init() {}
    
    /// Locates the XMP sidecar for a given image path.
    /// Original C1 logic: image.arw -> image.arw.xmp or image.xmp
    public func xmpURL(for imagePath: String) -> URL {
        let imageURL = URL(fileURLWithPath: imagePath)
        // Capture One usually appends .xmp to the full filename
        return imageURL.appendingPathExtension("xmp")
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
}
