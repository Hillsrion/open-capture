import Foundation
import ImageIO

struct RenderedExportMetadata {
    let properties: [CFString: Any]
    let xmp: Data?
    let imageIOMetadata: CGImageMetadata?

    init(source: CGImageSource, sourceProperties: [CFString: Any], settings: IC_ExportSettings) {
        let originalPacket = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
            .flatMap { CGImageMetadataCreateXMPData($0, nil) as Data? }
        let filtered = Self.filter(packet: settings.metadataXMP ?? originalPacket, settings: settings)
        let embedded = filtered.flatMap { CGImageMetadataCreateFromXMPData($0 as CFData) }
        xmp = filtered
        imageIOMetadata = embedded

        var properties = settings.includeOtherMetadata ? sourceProperties : [:]
        // ImageIO uses the source depth to quantize the rendered image if provided.
        properties.removeValue(forKey: kCGImagePropertyDepth)
        properties[kCGImagePropertyOrientation] = CGImagePropertyOrientation.up.rawValue
        properties[kCGImagePropertyDPIWidth] = settings.resolution
        properties[kCGImagePropertyDPIHeight] = settings.resolution
        properties[kCGImageDestinationLossyCompressionQuality] = min(max(Double(settings.quality) / 100, 0), 1)

        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyExifAuxDictionary] {
            properties[key] = settings.includeCameraMetadata ? sourceProperties[key] : nil
        }
        properties[kCGImagePropertyGPSDictionary] = settings.includeGPSMetadata
            ? sourceProperties[kCGImagePropertyGPSDictionary] : nil
        if !settings.includeCameraMetadata || !settings.includeGPSMetadata {
            for key in properties.keys.filter({ ($0 as String).hasPrefix("{Maker") }) {
                properties.removeValue(forKey: key)
            }
            if var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                exif.removeValue(forKey: kCGImagePropertyExifMakerNote)
                properties[kCGImagePropertyExifDictionary] = exif
            }
        }

        func containsXMPValue(for dictionary: CFString, key: CFString) -> Bool {
            guard let embedded else { return false }
            return CGImageMetadataCopyTagMatchingImageProperty(embedded, dictionary, key) != nil
        }
        let sourceIPTC = sourceProperties[kCGImagePropertyIPTCDictionary] as? [CFString: Any] ?? [:]
        let iptc = sourceIPTC.filter { key, _ in
            if containsXMPValue(for: kCGImagePropertyIPTCDictionary, key: key) { return false }
            if key == kCGImagePropertyIPTCCopyrightNotice { return settings.includeCopyrightMetadata }
            if key == kCGImagePropertyIPTCKeywords { return settings.includeKeywordsMetadata }
            if key == kCGImagePropertyIPTCStarRating { return settings.includeRatingMetadata }
            return settings.includeOtherMetadata
        }
        properties[kCGImagePropertyIPTCDictionary] = iptc.isEmpty ? nil : iptc

        let sourceTIFF = sourceProperties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let cameraKeys = Set([
            kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFDateTime
        ])
        var tiff = sourceTIFF.filter { key, _ in
            if containsXMPValue(for: kCGImagePropertyTIFFDictionary, key: key) { return false }
            if key == kCGImagePropertyTIFFCopyright { return settings.includeCopyrightMetadata }
            if cameraKeys.contains(key) { return settings.includeCameraMetadata }
            return settings.includeOtherMetadata
        }
        tiff[kCGImagePropertyTIFFOrientation] = CGImagePropertyOrientation.up.rawValue
        if settings.format == 1 { tiff[kCGImagePropertyTIFFCompression] = Int(settings.compression) }
        properties[kCGImagePropertyTIFFDictionary] = tiff
        self.properties = properties
    }

    private static let rdf = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
    private static let dc = "http://purl.org/dc/elements/1.1/"
    private static let xmpNamespace = "http://ns.adobe.com/xap/1.0/"
    private static let tiff = "http://ns.adobe.com/tiff/1.0/"
    private static let exif = "http://ns.adobe.com/exif/1.0/"
    private static let cameraNamespaces: Set<String> = [
        tiff, exif, "http://ns.adobe.com/exif/1.0/aux/", "http://cipa.jp/exif/1.0/",
    ]
    private static let renderedTIFFProperties: Set<String> = [
        "ImageWidth", "ImageLength", "Orientation", "BitsPerSample", "SamplesPerPixel",
        "Compression", "PhotometricInterpretation", "PlanarConfiguration", "XResolution", "YResolution",
        "ResolutionUnit", "YCbCrPositioning", "YCbCrSubSampling",
    ]

    private static func filter(packet: Data?, settings: IC_ExportSettings) -> Data? {
        guard let packet, let document = try? XMLDocument(data: packet, options: [.nodeLoadExternalEntitiesNever]),
              document.dtd == nil, let root = document.rootElement(),
              let graph = root.uri == rdf ? root : root.elements(forLocalName: "RDF", uri: rdf).first else { return nil }
        let descriptions = graph.elements(forLocalName: "Description", uri: rdf)
        func containsDublinCore(_ field: String) -> Bool {
            descriptions.contains { description in
                (description.attributes ?? []).contains { $0.uri == dc && $0.localName == field }
                    || !description.elements(forLocalName: field, uri: dc).isEmpty
            }
        }
        let hasRights = containsDublinCore("rights")
        let hasCreator = containsDublinCore("creator")
        func keep(_ node: XMLNode) -> Bool {
            guard let namespace = node.uri, let field = node.localName else { return settings.includeOtherMetadata }
            switch (namespace, field) {
            case (rdf, _): return true
            case (dc, "rights"): return settings.includeCopyrightMetadata
            case (tiff, "Copyright"): return settings.includeCopyrightMetadata && !hasRights
            case (dc, "subject"), ("http://ns.adobe.com/lightroom/1.0/", "hierarchicalSubject"):
                return settings.includeKeywordsMetadata
            case (xmpNamespace, "Rating"), (xmpNamespace, "Label"): return settings.includeRatingMetadata
            case (xmpNamespace, "CreatorTool"),
                 ("http://ns.adobe.com/xap/1.0/rights/", "Marked"),
                 ("http://ns.adobe.com/xap/1.0/rights/", "WebStatement"):
                return true
            case (tiff, "Artist"): return settings.includeOtherMetadata && !hasCreator
            case (tiff, _) where renderedTIFFProperties.contains(field): return false
            case (exif, "PixelXDimension"), (exif, "PixelYDimension"): return false
            case (exif, _) where field.hasPrefix("GPS"): return settings.includeGPSMetadata
            case (_, _) where cameraNamespaces.contains(namespace): return settings.includeCameraMetadata
            default: return settings.includeOtherMetadata
            }
        }
        for description in descriptions {
            for attribute in description.attributes ?? [] where !keep(attribute) {
                if let name = attribute.name { description.removeAttribute(forName: name) }
            }
            for child in ((description.children ?? []).compactMap { $0 as? XMLElement }).reversed() where !keep(child) {
                description.removeChild(at: child.index)
            }
        }
        // ImageIO accepts the XMP element payload without Foundation's standalone XML declaration.
        return Data(root.xmlString.utf8)
    }
}
