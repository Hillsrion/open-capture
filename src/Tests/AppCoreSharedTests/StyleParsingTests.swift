import XCTest
@testable import AppCoreShared

final class StyleParsingTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    func testParsesObservedCaptureOneXMLTypesAndMetadata() throws {
        let url = try writeStyle(
            named: "sample.costyle",
            xml: """
            <?xml version="1.0"?>
            <SL Engine="1300">
                <E K="Name" V="Film &amp; Curve" />
                <E K="StyleSource" V="Styles" />
                <E K="UUID" V="90FA258E-8F19-402C-83EE-2E673CC2FABE" />
                <E K="Exposure" V="2.270711" />
                <E K="ClarityMethod" V="3" />
                <E K="BwEnabled" V="1" />
                <E K="FilmCurve" V="PhaseOneIQ180-Linear Response.fcrv" />
                <E K="GradationCurve" V="0,0;0.486,0.474;1,1" />
                <E K="WhiteBalanceTemperature" V="1916.214" />
                <E K="HighlightRecoveryEx" V="43.5" />
            </SL>
            """
        )

        let style = try XCTUnwrap(COStyleManager.shared.parseStyle(at: url))

        XCTAssertEqual(style.id, "90fa258e-8f19-402c-83ee-2e673cc2fabe")
        XCTAssertEqual(style.sourceUUID, style.id)
        XCTAssertEqual(style.name, "Film & Curve")
        XCTAssertEqual(style.source, "Styles")
        XCTAssertEqual(style.engineVersion, 1300)
        XCTAssertEqual(style.category, temporaryDirectory.lastPathComponent)
        XCTAssertEqual(style.adjustments["ZEXPOSURE"]?.value as? Double, 2.270711)
        XCTAssertEqual(style.adjustments["ZCLARITYMETHOD"]?.value as? Int, 3)
        XCTAssertEqual(style.adjustments["ZBWENABLED"]?.value as? Bool, true)
        XCTAssertEqual(
            style.adjustments["ZFILMCURVE"]?.value as? String,
            "PhaseOneIQ180-Linear Response.fcrv"
        )
        XCTAssertEqual(
            style.adjustments["ZGRADATIONCURVE"]?.value as? String,
            "0,0;0.486,0.474;1,1"
        )
        XCTAssertEqual(style.adjustments["ZKELVIN"]?.value as? Double, 1916.214)
        XCTAssertEqual(style.adjustments["ZHIGHLIGHTRECOVERY"]?.value as? Double, 43.5)
        XCTAssertNil(style.adjustments["ZNAME"])
        XCTAssertNil(style.adjustments["ZUUID"])
    }

    func testExplicitTypesAndElementTextPreserveRepresentableValues() throws {
        let url = try writeStyle(
            named: "typed.costyle",
            xml: """
            <SL Engine="1400">
                <E K="Name">Typed Style</E>
                <E K="Enabled" Type="boolean" V="false" />
                <E K="Count" T="integer" V="42" />
                <E K="MaskData" T="data" V="AQIDBA==" />
                <E K="CustomPayload" Type="string" V="001.00" />
            </SL>
            """
        )

        let style = try XCTUnwrap(COStyleManager.shared.parseStyle(at: url))

        XCTAssertEqual(style.name, "Typed Style")
        XCTAssertEqual(style.adjustments["ZENABLED"]?.value as? Bool, false)
        XCTAssertEqual(style.adjustments["ZCOUNT"]?.value as? Int, 42)
        XCTAssertEqual(style.adjustments["ZMASKDATA"]?.value as? Data, Data([1, 2, 3, 4]))
        XCTAssertEqual(style.adjustments["ZCUSTOMPAYLOAD"]?.value as? String, "001.00")
    }

    func testMissingUUIDUsesStableContentIdentifierIndependentOfFileName() throws {
        let xml = "<SL Engine=\"1000\"><E K=\"Name\" V=\"No UUID\"/><E K=\"Exposure\" V=\"1\"/></SL>"
        let first = try writeStyle(named: "first.costyle", xml: xml)
        let second = try writeStyle(named: "second.costyle", xml: xml)

        let firstStyle = try XCTUnwrap(COStyleManager.shared.parseStyle(at: first))
        let secondStyle = try XCTUnwrap(COStyleManager.shared.parseStyle(at: second))

        XCTAssertTrue(firstStyle.id.hasPrefix("costyle:"))
        XCTAssertEqual(firstStyle.id, secondStyle.id)
        XCTAssertNotEqual(firstStyle.id, firstStyle.name)
        XCTAssertNil(firstStyle.sourceUUID)
    }

    func testStyleCodableSupportsNewValuesAndLegacyDocuments() throws {
        let original = COStyle(
            id: "stable-id",
            name: "Round Trip",
            sourceUUID: "uuid",
            source: "Styles",
            engineVersion: 1300,
            adjustments: [
                "ZCOUNT": AnyCodable(4),
                "ZINTEGRALDOUBLE": AnyCodable(20.0),
                "ZENABLED": AnyCodable(true),
                "ZDATA": AnyCodable(Data([0, 1, 2])),
                "ZCURVE": AnyCodable("0,0;1,1")
            ]
        )

        let decoded = try JSONDecoder().decode(COStyle.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded.id, "stable-id")
        XCTAssertEqual(decoded.adjustments["ZCOUNT"]?.value as? Int, 4)
        XCTAssertEqual(decoded.adjustments["ZINTEGRALDOUBLE"]?.value as? Double, 20.0)
        XCTAssertEqual(decoded.adjustments["ZENABLED"]?.value as? Bool, true)
        XCTAssertEqual(decoded.adjustments["ZDATA"]?.value as? Data, Data([0, 1, 2]))
        XCTAssertEqual(decoded.adjustments["ZCURVE"]?.value as? String, "0,0;1,1")

        let legacy = Data(#"{"name":"Legacy","category":"User Styles","adjustments":{"ZEXPOSURE":1.5}}"#.utf8)
        let legacyStyle = try JSONDecoder().decode(COStyle.self, from: legacy)
        XCTAssertEqual(legacyStyle.id, "Legacy")
        XCTAssertEqual(legacyStyle.adjustments["ZEXPOSURE"]?.value as? Double, 1.5)
    }

    func testRejectsMalformedOrUnrelatedXML() throws {
        let malformed = try writeStyle(named: "malformed.costyle", xml: "<SL><E K=\"Exposure\" V=\"1\"></SL>")
        let unrelated = try writeStyle(named: "unrelated.costyle", xml: "<plist><dict/></plist>")

        XCTAssertNil(COStyleManager.shared.parseStyle(at: malformed))
        XCTAssertNil(COStyleManager.shared.parseStyle(at: unrelated))
    }

    func testParsesAllCaptureOneSamplesAvailableInRepository() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let resources = repositoryRoot
            .appendingPathComponent("Capture One.app")
            .appendingPathComponent("Contents/Resources")

        guard FileManager.default.fileExists(atPath: resources.path) else {
            throw XCTSkip("Capture One resource samples are not present in this checkout")
        }

        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: resources, includingPropertiesForKeys: nil))
        let files = enumerator.compactMap { $0 as? URL }
            .filter { $0.pathExtension.lowercased() == "costyle" }
        XCTAssertFalse(files.isEmpty)

        let styles = files.compactMap { COStyleManager.shared.parseStyle(at: $0) }
        XCTAssertEqual(styles.count, files.count)
        XCTAssertTrue(styles.allSatisfy { !$0.adjustments.isEmpty })
        XCTAssertEqual(Set(styles.map(\.id)).count, styles.count)
        XCTAssertTrue(styles.allSatisfy { $0.sourceUUID != nil })
    }

    private func writeStyle(named name: String, xml: String) throws -> URL {
        let url = temporaryDirectory.appendingPathComponent(name)
        try Data(xml.utf8).write(to: url)
        return url
    }
}
