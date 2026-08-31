import DataCore
import XCTest

final class XMPCodecTests: XCTestCase {
    func testGeneratedXMPIsValidAndRoundTripsRDFContainers() throws {
        let metadata = XMPMetadata(
            rating: 4,
            colorLabel: "Green & Ready",
            creators: ["Alice & Bob", "Chloé"],
            copyright: "© Studio <2026>",
            description: "Portrait \"hero\" & detail",
            title: "Campaign",
            headline: "Launch <Day>",
            jobIdentifier: "JOB-42",
            keywords: ["portrait", "R&D"],
            hierarchicalKeywords: ["People|Portrait"],
            city: "Paris",
            state: "Île-de-France",
            country: "France",
            countryCode: "FRA",
            location: "Studio A"
        )

        let xml = XMPGenerator.generateXMP(
            metadata: metadata,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000)
        )
        XCTAssertTrue(xml.contains("Alice &amp; Bob"))
        XCTAssertTrue(xml.contains("xmp:Label=\"Green &amp; Ready\""))

        let parsed = try XMPParser().parseThrowing(xmp: Data(xml.utf8))
        XCTAssertEqual(parsed["rating"] as? Int, 4)
        XCTAssertEqual(parsed["colorTag"] as? String, "Green & Ready")
        XCTAssertEqual(parsed["creators"] as? [String], ["Alice & Bob", "Chloé"])
        XCTAssertEqual(parsed["copyright"] as? String, "© Studio <2026>")
        XCTAssertEqual(parsed["description"] as? String, "Portrait \"hero\" & detail")
        XCTAssertEqual(parsed["title"] as? String, "Campaign")
        XCTAssertEqual(parsed["headline"] as? String, "Launch <Day>")
        XCTAssertEqual(parsed["jobIdentifier"] as? String, "JOB-42")
        XCTAssertEqual(parsed["keywords"] as? [String], ["portrait", "R&D"])
        XCTAssertEqual(parsed["hierarchicalKeywords"] as? [String], ["People|Portrait"])
        XCTAssertEqual(parsed["city"] as? String, "Paris")
        XCTAssertEqual(parsed["state"] as? String, "Île-de-France")
        XCTAssertEqual(parsed["country"] as? String, "France")
        XCTAssertEqual(parsed["countryCode"] as? String, "FRA")
        XCTAssertEqual(parsed["location"] as? String, "Studio A")
    }

    func testParserDoesNotTreatCreatorAndDescriptionItemsAsKeywords() throws {
        let xml = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
          <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description xmlns:dc="http://purl.org/dc/elements/1.1/">
              <dc:creator><rdf:Seq><rdf:li>Alice</rdf:li></rdf:Seq></dc:creator>
              <dc:description><rdf:Alt><rdf:li xml:lang="x-default">Caption</rdf:li></rdf:Alt></dc:description>
              <dc:subject><rdf:Bag><rdf:li>actual keyword</rdf:li></rdf:Bag></dc:subject>
            </rdf:Description>
          </rdf:RDF>
        </x:xmpmeta>
        """
        let parsed = try XMPParser().parseThrowing(xmp: Data(xml.utf8))
        XCTAssertEqual(parsed["creator"] as? String, "Alice")
        XCTAssertEqual(parsed["description"] as? String, "Caption")
        XCTAssertEqual(parsed["keywords"] as? [String], ["actual keyword"])
    }

    func testParserResetsStateAndReportsMalformedXML() throws {
        let parser = XMPParser()
        _ = try parser.parseThrowing(xmp: Data("<root xmlns:xmp=\"urn:x\" xmp:Rating=\"5\"/>".utf8))
        let second = try parser.parseThrowing(xmp: Data("<root/>".utf8))
        XCTAssertNil(second["rating"])
        XCTAssertThrowsError(try parser.parseThrowing(xmp: Data("<root>".utf8)))
    }
}
