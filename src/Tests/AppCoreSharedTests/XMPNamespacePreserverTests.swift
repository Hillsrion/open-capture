@testable import AppCoreShared
import DataCore
import Foundation
import XCTest

/// The namespace-preservation law of the sidecar rewrite: the XMP SDK's
/// open-merge-write keeps third-party RDF namespaces, so the port's rewrite
/// must preserve every foreign property while replacing exactly the
/// properties the generator owns.
final class XMPNamespacePreserverTests: XCTestCase {
    private let sidecarWithForeignNamespaces = """
    <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
    <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Adobe XMP Core 5.6-c145">
      <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        <rdf:Description rdf:about=""
            xmlns:xmp="http://ns.adobe.com/xap/1.0/"
            xmlns:dc="http://purl.org/dc/elements/1.1/"
            xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/"
            xmlns:MicrosoftPhoto="http://ns.microsoft.com/photo/1.0"
            xmp:Rating="1"
            MicrosoftPhoto:DateAcquired="2020-01-01T12:00:00Z">
          <dc:subject>
            <rdf:Bag><rdf:li>old-keyword</rdf:li></rdf:Bag>
          </dc:subject>
          <photoshop:Credit>Agency</photoshop:Credit>
        </rdf:Description>
        <rdf:Description rdf:about=""
            xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
            crs:Sharpness="25">
          <crs:ToneCurveName>
            <rdf:Seq><rdf:li>Medium</rdf:li></rdf:Seq>
          </crs:ToneCurveName>
        </rdf:Description>
      </rdf:RDF>
    </x:xmpmeta>
    <?xpacket end="w"?>
    """

    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("XMPNamespacePreserverTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    private func rewriteSidecar(keywords: [String], creator: String) throws -> String {
        let sidecarURL = temporaryDirectory.appendingPathComponent("image.ARW.xmp")
        try sidecarWithForeignNamespaces.data(using: .utf8)?.write(to: sidecarURL)

        var iptc = IPTCData()
        iptc.creator = creator
        iptc.keywords = keywords
        try XMPManager.shared.writeMetadata(
            iptc, for: temporaryDirectory.appendingPathComponent("image.ARW").path
        )
        return try String(contentsOf: sidecarURL, encoding: .utf8)
    }

    func testForeignNamespacesSurviveTheRewrite() throws {
        let rewritten = try rewriteSidecar(keywords: ["new-keyword"], creator: "Studio")

        // The foreign attribute on the shared description survives.
        XCTAssertTrue(rewritten.contains("MicrosoftPhoto:DateAcquired=\"2020-01-01T12:00:00Z\""))
        // The foreign property in a namespace the generator knows survives:
        // the port never writes photoshop:Credit, so the merge keeps it.
        XCTAssertTrue(rewritten.contains("<photoshop:Credit>Agency</photoshop:Credit>"))
        // The whole foreign description block survives, attributes and children.
        XCTAssertTrue(rewritten.contains("crs:Sharpness=\"25\""))
        XCTAssertTrue(rewritten.contains("crs:ToneCurveName"))
        XCTAssertTrue(rewritten.contains("Medium"))
    }

    func testKnownPropertiesAreReplacedByTheRewrite() throws {
        let rewritten = try rewriteSidecar(keywords: ["new-keyword"], creator: "Studio")

        // The regenerated known properties replace the old ones. The rating was
        // carried over from the existing sidecar's parse (writeMetadata carries the
        // IPTC fields; the generator's other known values come from the sidecar).
        XCTAssertTrue(rewritten.contains("xmp:Rating=\"1\""))
        XCTAssertTrue(rewritten.contains("new-keyword"))
        XCTAssertFalse(rewritten.contains("old-keyword"))
        XCTAssertTrue(rewritten.contains("Studio"))
    }

    func testRewrittenSidecarStillParses() throws {
        _ = try rewriteSidecar(keywords: ["new-keyword"], creator: "Studio")
        let sidecarURL = temporaryDirectory.appendingPathComponent("image.ARW.xmp")
        let data = try Data(contentsOf: sidecarURL)
        let values = try XMPParser().parseThrowing(xmp: data)

        XCTAssertEqual(values["rating"] as? Int, 1)
        XCTAssertEqual((values["keywords"] as? [String]) ?? [], ["new-keyword"])
        XCTAssertEqual(values["creator"] as? String, "Studio")
    }

    func testNamespaceAliasesAndOtherSubjectsSurviveAPacketlessRewrite() throws {
        let rdf = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
        let dc = "http://purl.org/dc/elements/1.1/"
        let xmp = "http://ns.adobe.com/xap/1.0/"
        let existing = """
        <r:RDF xmlns:r="\(rdf)">
          <r:Description r:about="urn:other" xmlns:custom="urn:custom">
            <custom:Credit>Agency</custom:Credit>
          </r:Description>
          <r:Description r:about="" xmlns:d="\(dc)" xmlns:xap="\(xmp)"
                         xmlns:xmp="urn:custom" xmp:Rating="foreign" xap:Rating="1">
            <d:title><r:Alt><r:li xml:lang="x-default">Old title</r:li></r:Alt></d:title>
          </r:Description>
        </r:RDF>
        """
        let output = XMPNamespacePreserver.generateXMPPreservingForeignNamespaces(
            metadata: XMPMetadata(rating: 4, title: "New title"), existingData: Data(existing.utf8)
        )
        let xmlParser = XMLParser(data: Data(output.utf8))
        xmlParser.shouldProcessNamespaces = true
        XCTAssertTrue(xmlParser.parse())
        let document = try XMLDocument(xmlString: output)
        let descriptions = try XCTUnwrap(document.rootElement()).elements(forLocalName: "Description", uri: rdf)
        XCTAssertEqual(descriptions.count, 2)
        XCTAssertEqual(descriptions[0].elements(forLocalName: "Credit", uri: "urn:custom").first?.stringValue, "Agency")
        XCTAssertNil(descriptions[0].attribute(forLocalName: "Rating", uri: xmp))
        XCTAssertEqual(descriptions[1].attribute(forLocalName: "Rating", uri: xmp)?.stringValue, "4")
        XCTAssertEqual(descriptions[1].attribute(forLocalName: "Rating", uri: "urn:custom")?.stringValue, "foreign")
        XCTAssertEqual(descriptions[1].elements(forLocalName: "title", uri: dc).map(\.stringValue), ["New title"])
    }

    func testMissingExistingSidecarFallsBackToTheGenerator() {
        let generated = XMPNamespacePreserver.generateXMPPreservingForeignNamespaces(
            metadata: XMPMetadata(rating: 3), existingData: nil
        )
        XCTAssertEqual(generated, XMPGenerator.generateXMP(metadata: XMPMetadata(rating: 3)))
    }

    func testUnparseableExistingSidecarFallsBackToTheGenerator() {
        let generated = XMPNamespacePreserver.generateXMPPreservingForeignNamespaces(
            metadata: XMPMetadata(rating: 3), existingData: Data("not xml at all".utf8)
        )
        XCTAssertEqual(generated, XMPGenerator.generateXMP(metadata: XMPMetadata(rating: 3)))
    }
}
