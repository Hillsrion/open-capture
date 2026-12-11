import Foundation

/// Merges generated XMP properties into the document's RDF subject while
/// preserving properties in other namespaces and on other subjects.
public enum XMPNamespacePreserver {
    static let rdfURI = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
    private static let ownedProperties: [String: Set<String>] = [
        "http://ns.adobe.com/xap/1.0/": ["MetadataDate", "ModifyDate", "Rating", "Label"],
        "http://purl.org/dc/elements/1.1/": ["creator", "rights", "description", "title", "subject"],
        "http://ns.adobe.com/lightroom/1.0/": ["hierarchicalSubject"],
        "http://ns.adobe.com/photoshop/1.0/": [
            "Headline", "TransmissionReference", "City", "State", "Country",
        ],
        "http://iptc.org/std/Iptc4xmpCore/1.0/xmlns/": ["CountryCode", "Location"],
    ]

    public static func generateXMPPreservingForeignNamespaces(
        metadata: XMPMetadata, existingData: Data?, timestamp: Date = Date(),
        properties: Set<String>? = nil, includeTimestamps: Bool = true
    ) -> String {
        let regenerated = XMPGenerator.generateXMP(
            metadata: metadata, timestamp: timestamp, explicitCollections: properties ?? [],
            includeTimestamps: includeTimestamps
        )
        guard let existingData,
              let existingDocument = try? XMLDocument(data: existingData, options: [.nodeLoadExternalEntitiesNever]),
              let existingRDF = rdfElement(of: existingDocument),
              let generatedDocument = try? XMLDocument(xmlString: regenerated),
              let generatedRDF = rdfElement(of: generatedDocument),
              let generatedDescription = documentDescriptions(in: generatedRDF).first else {
            return regenerated
        }

        func replaces(_ node: XMLNode) -> Bool {
            guard isOwnedProperty(node), let name = node.localName else { return false }
            if name == "MetadataDate" || name == "ModifyDate" { return includeTimestamps }
            return properties?.contains(name) != false
        }

        let descriptions = documentDescriptions(in: existingRDF)
        for description in descriptions {
            for attribute in description.attributes ?? [] where replaces(attribute) {
                if let name = attribute.name { description.removeAttribute(forName: name) }
            }
            for child in (description.children ?? []).reversed() where replaces(child) {
                description.removeChild(at: child.index)
            }
        }

        let target: XMLElement
        if let description = descriptions.first {
            target = description
        } else {
            target = XMLElement(name: qualifiedName(for: generatedDescription, in: existingRDF))
            existingRDF.addChild(target)
        }
        for attribute in generatedDescription.attributes ?? [] where replaces(attribute) {
            target.addAttribute(copyAttribute(attribute, declaringNamespacesOn: target))
        }
        for element in (generatedDescription.children ?? []).compactMap({ $0 as? XMLElement }) where replaces(element) {
            target.addChild(copyElement(element, declaringNamespacesOn: target))
        }
        return existingDocument.xmlString(options: [.nodePrettyPrint])
    }

    /// XMP fields already present in the preferred packet take precedence over the same fields in the other packet.
    public static func mergePackets(primary: Data?, secondary: Data?) -> Data? {
        func read(_ data: Data?) -> (XMLDocument, XMLElement)? {
            guard let data, let document = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]),
                  document.dtd == nil, let graph = rdfElement(of: document) else { return nil }
            return (document, graph)
        }
        guard let (document, graph) = read(primary) else { return read(secondary)?.0.xmlData() }
        guard let (_, incoming) = read(secondary) else { return document.xmlData() }
        let target = documentDescriptions(in: graph).first ?? XMLElement(name: "rdf:Description", uri: rdfURI)
        if target.parent == nil { graph.addChild(target) }

        func property(_ node: XMLNode) -> String? {
            guard let uri = node.uri, uri != rdfURI, let name = node.localName else { return nil }
            return "\(uri)\u{0}\(name)"
        }
        var names = Set(documentDescriptions(in: graph).flatMap {
            ($0.attributes ?? []) + ($0.children ?? [])
        }.compactMap(property))
        for description in documentDescriptions(in: incoming) {
            for attribute in description.attributes ?? [] {
                guard let name = property(attribute), names.insert(name).inserted else { continue }
                target.addAttribute(copyAttribute(attribute, declaringNamespacesOn: target))
            }
            for element in (description.children ?? []).compactMap({ $0 as? XMLElement }) {
                guard let name = property(element), names.insert(name).inserted else { continue }
                target.addChild(copyElement(element, declaringNamespacesOn: target))
            }
        }
        return document.xmlData()
    }

    static func containsRDF(_ data: Data) -> Bool {
        guard let document = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]) else { return false }
        return rdfElement(of: document) != nil
    }

    static func rdfElement(of document: XMLDocument) -> XMLElement? {
        guard let root = document.rootElement() else { return nil }
        if root.uri == rdfURI, root.localName == "RDF" { return root }
        return root.elements(forLocalName: "RDF", uri: rdfURI).first
    }

    static func documentDescriptions(in rdf: XMLElement) -> [XMLElement] {
        rdf.elements(forLocalName: "Description", uri: rdfURI).filter { description in
            let attributes = description.attributes ?? []
            let identity = attributes.first {
                $0.uri == rdfURI && ["about", "ID", "nodeID"].contains($0.localName ?? "")
            }
            return identity == nil || (identity?.localName == "about" && identity?.stringValue == "")
        }
    }

    private static func isOwnedProperty(_ node: XMLNode) -> Bool {
        guard let uri = node.uri, let localName = node.localName else { return false }
        return ownedProperties[uri]?.contains(localName) == true
    }

    private static func qualifiedName(for node: XMLNode, in target: XMLElement) -> String {
        guard let uri = node.uri, let local = node.localName,
              let preferredPrefix = node.prefix, !preferredPrefix.isEmpty else {
            return node.name ?? ""
        }
        if preferredPrefix == "xml" { return "xml:\(local)" }

        var prefix = preferredPrefix
        var suffix = 1
        while let existing = target.resolveNamespace(forName: "\(prefix):\(local)")?.stringValue {
            if existing == uri { return "\(prefix):\(local)" }
            prefix = "\(preferredPrefix)\(suffix)"
            suffix += 1
        }
        if let namespace = XMLNode.namespace(withName: prefix, stringValue: uri) as? XMLNode {
            target.addNamespace(namespace)
        }
        return "\(prefix):\(local)"
    }

    private static func copyAttribute(_ attribute: XMLNode, declaringNamespacesOn target: XMLElement) -> XMLNode {
        let copy = XMLNode(kind: .attribute)
        copy.name = qualifiedName(for: attribute, in: target)
        copy.stringValue = attribute.stringValue
        return copy
    }

    private static func copyElement(_ element: XMLElement, declaringNamespacesOn target: XMLElement) -> XMLElement {
        let copy = XMLElement(name: qualifiedName(for: element, in: target))
        for attribute in element.attributes ?? [] {
            copy.addAttribute(copyAttribute(attribute, declaringNamespacesOn: target))
        }
        for child in element.children ?? [] {
            if let nested = child as? XMLElement {
                copy.addChild(copyElement(nested, declaringNamespacesOn: target))
            } else if let node = child.copy() as? XMLNode {
                copy.addChild(node)
            }
        }
        return copy
    }
}
