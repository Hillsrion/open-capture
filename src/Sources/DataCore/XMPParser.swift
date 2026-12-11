import Foundation

public enum XMPParserError: LocalizedError {
    case invalidXML(Error?)

    public var errorDescription: String? {
        switch self {
        case .invalidXML(let error):
            return error.map { "Invalid XMP document: \($0.localizedDescription)" } ?? "Invalid XMP document."
        }
    }
}

/// Reads the document-level RDF properties used by Capture One and Adobe sidecars.
public final class XMPParser {
    public private(set) var metadata: [String: Any] = [:]

    private static let xmp = "http://ns.adobe.com/xap/1.0/"
    private static let dc = "http://purl.org/dc/elements/1.1/"
    private static let lightroom = "http://ns.adobe.com/lightroom/1.0/"
    private static let photoshop = "http://ns.adobe.com/photoshop/1.0/"
    private static let iptc = "http://iptc.org/std/Iptc4xmpCore/1.0/xmlns/"
    private static let xml = "http://www.w3.org/XML/1998/namespace"

    public init() {}

    public func parse(xmp: Data) -> [String: Any] {
        (try? parseThrowing(xmp: xmp)) ?? [:]
    }

    public func parseThrowing(xmp: Data) throws -> [String: Any] {
        metadata = [:]
        let document: XMLDocument
        do {
            document = try XMLDocument(data: xmp, options: [.nodeLoadExternalEntitiesNever])
        } catch {
            throw XMPParserError.invalidXML(error)
        }
        guard let rdf = XMPNamespacePreserver.rdfElement(of: document) else { return metadata }
        let descriptions = XMPNamespacePreserver.documentDescriptions(in: rdf)

        func property(_ name: String, _ namespace: String) -> XMLNode? {
            for description in descriptions {
                if let attribute = description.attribute(forLocalName: name, uri: namespace) { return attribute }
                if let element = description.elements(forLocalName: name, uri: namespace).first { return element }
            }
            return nil
        }

        func text(_ node: XMLNode) -> String {
            (node.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func listItems(_ node: XMLNode) -> [XMLElement] {
            let rdfURI = XMPNamespacePreserver.rdfURI
            guard let element = node as? XMLElement,
                  let container = (element.children ?? []).compactMap({ $0 as? XMLElement }).first,
                  container.uri == rdfURI, ["Alt", "Bag", "Seq"].contains(container.localName ?? "") else { return [] }
            return container.elements(forLocalName: "li", uri: rdfURI)
        }

        func scalar(_ node: XMLNode) -> String {
            let items = listItems(node)
            let preferred = items.first {
                $0.attribute(forLocalName: "lang", uri: Self.xml)?.stringValue == "x-default"
            }
            return text(preferred ?? items.first ?? node)
        }

        func array(_ node: XMLNode) -> [String] {
            let items = listItems(node)
            let values = items.isEmpty ? [text(node)] : items.map(text)
            return values.filter { !$0.isEmpty }
        }

        if let rating = property("Rating", Self.xmp), let value = Int(scalar(rating)) {
            metadata["rating"] = value
        }
        if let creator = property("creator", Self.dc) {
            let creators = array(creator)
            metadata["creators"] = creators
            metadata["creator"] = creators.first ?? ""
        }
        if let keywords = property("subject", Self.dc) { metadata["keywords"] = array(keywords) }
        if let hierarchy = property("hierarchicalSubject", Self.lightroom) {
            metadata["hierarchicalKeywords"] = array(hierarchy)
        }

        let fields = [
            ("colorTag", "Label", Self.xmp), ("copyright", "rights", Self.dc),
            ("description", "description", Self.dc), ("title", "title", Self.dc),
            ("headline", "Headline", Self.photoshop), ("jobIdentifier", "TransmissionReference", Self.photoshop),
            ("city", "City", Self.photoshop), ("state", "State", Self.photoshop),
            ("country", "Country", Self.photoshop), ("countryCode", "CountryCode", Self.iptc),
            ("location", "Location", Self.iptc)
        ]
        for (key, name, namespace) in fields {
            if let node = property(name, namespace) { metadata[key] = scalar(node) }
        }
        return metadata
    }
}
