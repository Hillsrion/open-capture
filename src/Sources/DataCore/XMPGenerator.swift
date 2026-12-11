import Foundation

public struct XMPMetadata: Equatable, Sendable {
    public var rating: Int?
    public var colorLabel: String?
    public var creators: [String]
    public var copyright: String?
    public var description: String?
    public var title: String?
    public var headline: String?
    public var jobIdentifier: String?
    public var keywords: [String]
    public var hierarchicalKeywords: [String]
    public var city: String?
    public var state: String?
    public var country: String?
    public var countryCode: String?
    public var location: String?

    public init(
        rating: Int? = nil,
        colorLabel: String? = nil,
        creators: [String] = [],
        copyright: String? = nil,
        description: String? = nil,
        title: String? = nil,
        headline: String? = nil,
        jobIdentifier: String? = nil,
        keywords: [String] = [],
        hierarchicalKeywords: [String] = [],
        city: String? = nil,
        state: String? = nil,
        country: String? = nil,
        countryCode: String? = nil,
        location: String? = nil
    ) {
        self.rating = rating
        self.colorLabel = colorLabel
        self.creators = creators
        self.copyright = copyright
        self.description = description
        self.title = title
        self.headline = headline
        self.jobIdentifier = jobIdentifier
        self.keywords = keywords
        self.hierarchicalKeywords = hierarchicalKeywords
        self.city = city
        self.state = state
        self.country = country
        self.countryCode = countryCode
        self.location = location
    }
}

/// Generates Adobe-compatible RDF/XMP without interpolating unescaped user metadata.
public enum XMPGenerator {
    public static func generateXMP(
        metadata: XMPMetadata, timestamp: Date = Date(), explicitCollections: Set<String> = [],
        includeTimestamps: Bool = true
    ) -> String {
        var attributes: [String] = []
        if includeTimestamps {
            let date = escape(ISO8601DateFormatter().string(from: timestamp), attribute: true)
            attributes = [
                "xmp:MetadataDate=\"\(date)\"",
                "xmp:ModifyDate=\"\(date)\"",
                "photoshop:DateCreated=\"\(date)\""
            ]
        }
        if let rating = metadata.rating {
            attributes.append("xmp:Rating=\"\(rating)\"")
        }
        if let label = metadata.colorLabel {
            attributes.append("xmp:Label=\"\(escape(label, attribute: true))\"")
        }

        var body: [String] = []
        appendSequence(name: "dc:creator", values: metadata.creators, container: "rdf:Seq", to: &body)
        appendAlternative(name: "dc:rights", value: metadata.copyright, to: &body)
        appendAlternative(name: "dc:description", value: metadata.description, to: &body)
        appendAlternative(name: "dc:title", value: metadata.title, to: &body)
        appendBag(name: "dc:subject", values: metadata.keywords, to: &body)
        appendBag(name: "lr:hierarchicalSubject", values: metadata.hierarchicalKeywords, to: &body)
        if metadata.creators.isEmpty, explicitCollections.contains("creator") {
            body.append("<dc:creator><rdf:Seq/></dc:creator>")
        }
        if metadata.keywords.isEmpty, explicitCollections.contains("subject") {
            body.append("<dc:subject><rdf:Bag/></dc:subject>")
        }
        if metadata.hierarchicalKeywords.isEmpty, explicitCollections.contains("hierarchicalSubject") {
            body.append("<lr:hierarchicalSubject><rdf:Bag/></lr:hierarchicalSubject>")
        }
        appendElement(name: "photoshop:Headline", value: metadata.headline, to: &body)
        appendElement(name: "photoshop:TransmissionReference", value: metadata.jobIdentifier, to: &body)
        appendElement(name: "photoshop:City", value: metadata.city, to: &body)
        appendElement(name: "photoshop:State", value: metadata.state, to: &body)
        appendElement(name: "photoshop:Country", value: metadata.country, to: &body)
        appendElement(name: "Iptc4xmpCore:CountryCode", value: metadata.countryCode, to: &body)
        appendElement(name: "Iptc4xmpCore:Location", value: metadata.location, to: &body)

        let attributeBlock = attributes.map { "        \($0)" }.joined(separator: "\n")
        let bodyBlock = body.map { "      \($0)" }.joined(separator: "\n")
        return """
        <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Capture One Reconstructed">
          <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about=""
                xmlns:xmp="http://ns.adobe.com/xap/1.0/"
                xmlns:dc="http://purl.org/dc/elements/1.1/"
                xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/"
                xmlns:Iptc4xmpCore="http://iptc.org/std/Iptc4xmpCore/1.0/xmlns/"
                xmlns:lr="http://ns.adobe.com/lightroom/1.0/"
        \(attributeBlock)>
        \(bodyBlock)
            </rdf:Description>
          </rdf:RDF>
        </x:xmpmeta>
        <?xpacket end="w"?>
        """
    }

    public static func generateXMP(
        rating: Int,
        colorTag: String,
        creator: String,
        copyright: String,
        description: String,
        keywords: [String]
    ) -> String {
        generateXMP(metadata: XMPMetadata(
            rating: rating,
            colorLabel: colorTag,
            creators: nonEmpty(creator).map { [$0] } ?? [],
            copyright: copyright,
            description: description,
            keywords: keywords
        ))
    }

    private static func appendSequence(name: String, values: [String], container: String, to body: inout [String]) {
        let values = values.compactMap(nonEmpty)
        guard !values.isEmpty else { return }
        let items = values.map { "<rdf:li>\(escape($0))</rdf:li>" }.joined()
        body.append("<\(name)><\(container)>\(items)</\(container)></\(name)>")
    }

    private static func appendBag(name: String, values: [String], to body: inout [String]) {
        appendSequence(name: name, values: values, container: "rdf:Bag", to: &body)
    }

    private static func appendAlternative(name: String, value: String?, to body: inout [String]) {
        guard let value else { return }
        body.append("<\(name)><rdf:Alt><rdf:li xml:lang=\"x-default\">\(escape(value))</rdf:li></rdf:Alt></\(name)>")
    }

    private static func appendElement(name: String, value: String?, to body: inout [String]) {
        guard let value else { return }
        body.append("<\(name)>\(escape(value))</\(name)>")
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private static func escape(_ value: String, attribute: Bool = false) -> String {
        var escaped = value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        if attribute {
            escaped = escaped
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "'", with: "&apos;")
        }
        return escaped
    }
}
