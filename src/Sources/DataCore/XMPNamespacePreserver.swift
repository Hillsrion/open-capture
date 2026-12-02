import Foundation

/// Preserves foreign RDF namespaces when a sidecar is rewritten, matching the
/// XMP SDK's open-merge-write behavior Capture One uses for metadata sync
/// (the SDK loads the existing tree, sets the known properties, and serializes
/// everything, so third-party namespaces survive). The generator alone would
/// regenerate the file from scratch and drop them.
public enum XMPNamespacePreserver {
    /// The qualified names of everything ``XMPGenerator`` writes. Exactly these
    /// properties are replaced on the existing main description; everything else
    /// in the document survives untouched.
    private static let knownAttributes: Set<String> = [
        "xmp:MetadataDate", "xmp:ModifyDate", "photoshop:DateCreated",
        "xmp:Rating", "xmp:Label",
    ]
    private static let knownElements: Set<String> = [
        "dc:creator", "dc:rights", "dc:description", "dc:title", "dc:subject",
        "lr:hierarchicalSubject", "photoshop:Headline", "photoshop:TransmissionReference",
        "photoshop:City", "photoshop:State", "photoshop:Country",
        "Iptc4xmpCore:CountryCode", "Iptc4xmpCore:Location",
    ]

    /// Returns the regenerated sidecar for `metadata`, spliced into the existing
    /// document when one is given: the existing main description keeps every
    /// foreign property (other namespaces, foreign Description blocks, foreign
    /// attributes and children), while the known properties are replaced with the
    /// regenerated ones. Unparseable or missing existing content falls back to the
    /// plain generator output.
    public static func generateXMPPreservingForeignNamespaces(
        metadata: XMPMetadata, existingData: Data?, timestamp: Date = Date()
    ) -> String {
        let regenerated = XMPGenerator.generateXMP(metadata: metadata, timestamp: timestamp)
        guard let existingData,
              let existingDocument = try? XMLDocument(data: existingData, options: []),
              let existingRDF = rdfElement(of: existingDocument),
              let portDocument = try? XMLDocument(xmlString: regenerated),
              let portDescription = mainDescription(of: portDocument)
        else {
            return regenerated
        }

        if let oldDescription = mainDescription(of: existingDocument) {
            replaceKnownProperties(on: oldDescription, with: portDescription)
        } else {
            // No main description to splice into: attach the regenerated one
            // (self-contained, with its own xmlns declarations), detached from
            // the scratch document first.
            if let parent = portDescription.parent as? XMLElement {
                let index = portDescription.index
                if index >= 0 {
                    parent.removeChild(at: index)
                }
            }
            existingRDF.addChild(portDescription)
        }
        return serialized(existingDocument)
    }

    private static func rdfElement(of node: XMLNode) -> XMLElement? {
        for rootChild in node.children ?? [] {
            if isRDF(rootChild) { return rootChild as? XMLElement }
            for nested in rootChild.children ?? [] where isRDF(nested) {
                return nested as? XMLElement
            }
        }
        return nil
    }

    private static func isRDF(_ node: XMLNode) -> Bool {
        node.name?.hasSuffix(":RDF") == true
    }

    private static func mainDescription(of node: XMLNode) -> XMLElement? {
        guard let rdf = rdfElement(of: node) else { return nil }
        var firstDescription: XMLElement?
        for child in rdf.children ?? [] {
            guard let element = child as? XMLElement,
                  element.name?.hasSuffix(":Description") == true else { continue }
            let about = element.attribute(forName: "rdf:about")?.stringValue
                ?? element.attribute(forName: "about")?.stringValue
            if about == nil || about == "" { return element }
            if firstDescription == nil { firstDescription = element }
        }
        return firstDescription
    }

    private static func replaceKnownProperties(on old: XMLElement, with port: XMLElement) {
        for attribute in old.attributes ?? [] where knownAttributes.contains(attribute.name ?? "") {
            old.removeAttribute(forName: attribute.name ?? "")
        }
        var indicesToRemove: [Int] = []
        for (index, child) in (old.children ?? []).enumerated() {
            guard let name = child.name, knownElements.contains(name) else { continue }
            indicesToRemove.append(index)
        }
        for index in indicesToRemove.reversed() {
            old.removeChild(at: index)
        }

        // The regenerated description is self-contained (its xmlns declarations
        // live on itself), but the old description may already declare some of
        // the same prefixes - re-declaring would be a duplicate attribute.
        var declaredPrefixes: Set<String> = []
        for attribute in old.attributes ?? [] where attribute.name?.hasPrefix("xmlns:") == true {
            declaredPrefixes.insert(String((attribute.name ?? "").dropFirst("xmlns:".count)))
        }
        for attribute in port.attributes ?? [] {
            guard let name = attribute.name, let value = attribute.stringValue else { continue }
            if name.hasPrefix("xmlns:") {
                let prefix = String(name.dropFirst("xmlns:".count))
                if declaredPrefixes.contains(prefix) { continue }
                declaredPrefixes.insert(prefix)
            }
            if name == "rdf:about" || name == "about" { continue }
            if let copy = XMLNode.attribute(withName: name, stringValue: value) as? XMLNode {
                old.addAttribute(copy)
            }
        }
        // The regenerated children belong to the scratch document's description;
        // detach them there before attaching, since a node cannot hold two parents.
        let portChildren = port.children ?? []
        for index in portChildren.indices.reversed() {
            port.removeChild(at: index)
        }
        for child in portChildren {
            old.addChild(child)
        }
    }

    private static func serialized(_ document: XMLDocument) -> String {
        let xml = document.xmlString(options: [.nodePrettyPrint])
        if xml.contains("<?xpacket") { return xml }
        let header = "<?xpacket begin=\"\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>\n"
        return header + xml + "\n<?xpacket end=\"w\"?>"
    }
}
