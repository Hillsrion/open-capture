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

/// SAX parser for the RDF containers used by Capture One and Adobe-compatible sidecars.
public final class XMPParser: NSObject, XMLParserDelegate {
    public private(set) var metadata: [String: Any] = [:]

    private var elementStack: [String] = []
    private var textStack: [String] = []
    private var creators: [String] = []
    private var keywords: [String] = []
    private var hierarchicalKeywords: [String] = []
    private var parseError: Error?

    /// Compatibility API used by older callers. Invalid XML returns an empty dictionary.
    public func parse(xmp: Data) -> [String: Any] {
        (try? parseThrowing(xmp: xmp)) ?? [:]
    }

    public func parseThrowing(xmp: Data) throws -> [String: Any] {
        reset()
        let parser = Foundation.XMLParser(data: xmp)
        parser.delegate = self
        guard parser.parse() else {
            throw XMPParserError.invalidXML(parseError ?? parser.parserError)
        }
        if let creator = creators.first { metadata["creator"] = creator }
        if !creators.isEmpty { metadata["creators"] = creators }
        if !keywords.isEmpty { metadata["keywords"] = keywords }
        if !hierarchicalKeywords.isEmpty { metadata["hierarchicalKeywords"] = hierarchicalKeywords }
        return metadata
    }

    public func parser(
        _ parser: Foundation.XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        elementStack.append(qName ?? elementName)
        textStack.append("")

        if let rating = attribute(attributeDict, named: "Rating"), let value = Int(rating) {
            metadata["rating"] = value
        }
        if let label = attribute(attributeDict, named: "Label") {
            metadata["colorTag"] = label
        }
    }

    public func parser(_ parser: Foundation.XMLParser, foundCharacters string: String) {
        guard !textStack.isEmpty else { return }
        textStack[textStack.count - 1] += string
    }

    public func parser(
        _ parser: Foundation.XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard let element = elementStack.popLast(), let rawText = textStack.popLast() else { return }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        if localName(element) == "li" {
            let ancestors = elementStack.map(localName)
            if ancestors.contains("creator") {
                creators.append(text)
            } else if ancestors.contains("rights") {
                setFirst(text, forKey: "copyright")
            } else if ancestors.contains("description") {
                setFirst(text, forKey: "description")
            } else if ancestors.contains("title") {
                setFirst(text, forKey: "title")
            } else if elementStack.contains(where: { $0.hasSuffix(":hierarchicalSubject") || $0 == "hierarchicalSubject" }) {
                hierarchicalKeywords.append(text)
            } else if ancestors.contains("subject") {
                keywords.append(text)
            }
            return
        }

        switch localName(element) {
        case "creator": setFirst(text, forKey: "creator")
        case "rights": setFirst(text, forKey: "copyright")
        case "description": setFirst(text, forKey: "description")
        case "title": setFirst(text, forKey: "title")
        case "Headline": setFirst(text, forKey: "headline")
        case "TransmissionReference": setFirst(text, forKey: "jobIdentifier")
        case "City": setFirst(text, forKey: "city")
        case "State": setFirst(text, forKey: "state")
        case "Country": setFirst(text, forKey: "country")
        case "CountryCode": setFirst(text, forKey: "countryCode")
        case "Location": setFirst(text, forKey: "location")
        default: break
        }
    }

    public func parser(_ parser: Foundation.XMLParser, parseErrorOccurred parseError: Error) {
        self.parseError = parseError
    }

    private func reset() {
        metadata = [:]
        elementStack = []
        textStack = []
        creators = []
        keywords = []
        hierarchicalKeywords = []
        parseError = nil
    }

    private func attribute(_ attributes: [String: String], named name: String) -> String? {
        attributes.first { localName($0.key) == name }?.value
    }

    private func localName(_ qualifiedName: String) -> String {
        qualifiedName.split(separator: ":").last.map(String.init) ?? qualifiedName
    }

    private func setFirst(_ value: String, forKey key: String) {
        if metadata[key] == nil { metadata[key] = value }
    }
}
