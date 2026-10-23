import Foundation
import XCTest
@testable import ImageCore

final class NativeMaskMetadataTests: XCTestCase {
    func testOnlyTheThreeRecognizedGeneratorsRemoveBothTopLevelKeys() throws {
        for generator in ["AISubject", "AIBackground", "AISkin"] {
            let input = Data("""
            {"MaskGenerator":"\(generator)","SkinOptions":{"strength":0.5},"keep":"value"}
            """.utf8)
            let original = input
            let result = try NativeMaskMetadata.removingAI(from: input)
            let dictionary = try dictionary(from: result)
            XCTAssertNil(dictionary["MaskGenerator"], generator)
            XCTAssertNil(dictionary["SkinOptions"], generator)
            XCTAssertEqual(dictionary.count, 1, generator)
            XCTAssertEqual(dictionary["keep"] as? String, "value", generator)
            XCTAssertEqual(input, original, "Input must remain immutable")
            let expected = try JSONSerialization.data(
                withJSONObject: ["keep": "value"] as NSDictionary, options: .prettyPrinted
            )
            XCTAssertEqual(result, expected, generator)
        }
    }

    func testNonmatchingGeneratorsIncludingAISelectPreserveExactBytes() throws {
        for generator in ["AISelect", "Manual", "AI", "AISubject ", "aisubject", "AISKIN", "AIBackgroundExtra", ""] {
            let input = Data("""
              { "SkinOptions" : [1, null], "MaskGenerator" : "\(generator)", "keep" : "a\\/b" } \n
            """.utf8)
            XCTAssertEqual(try NativeMaskMetadata.removingAI(from: input), input, generator)
        }
    }

    func testMissingNonstringAndNullGeneratorsPreserveExactBytes() throws {
        let inputs = [
            "{}", "  {\"SkinOptions\":{\"AI\":true},\"keep\":1.00} \n",
            #"{"maskGenerator":"AISubject","SkinOptions":1}"#,
            #"{"MaskGenerator":null,"SkinOptions":1}"#,
            #"{"MaskGenerator":true,"SkinOptions":1}"#,
            #"{"MaskGenerator":1,"SkinOptions":1}"#,
            #"{"MaskGenerator":["AISubject"],"SkinOptions":1}"#,
            #"{"MaskGenerator":{"value":"AISubject"},"SkinOptions":1}"#,
            #"{"nested":{"MaskGenerator":"AISkin","SkinOptions":1}}"#
        ]
        for input in inputs.map({ Data($0.utf8) }) {
            XCTAssertEqual(try NativeMaskMetadata.removingAI(from: input), input)
        }
    }

    func testArraysAndScalarsAreNotMetadataDictionaries() throws {
        for text in ["[]", #"[{"MaskGenerator":"AISkin","SkinOptions":1}]"#,
                     #""AISubject""#, "null", "true", "false", "42", "-1.25e2"] {
            let input = Data(text.utf8)
            XCTAssertEqual(try NativeMaskMetadata.removingAI(from: input), input, text)
        }
    }

    func testEmptyMalformedInvalidUTF8AndOpaqueBlobsRemainVerbatim() throws {
        let inputs = [
            Data(), Data(" \t\r\n".utf8), Data([0xff, 0xfe, 0x80, 0x00]),
            Data((0...255).map { UInt8($0) }),
            Data("MaskGenerator AISubject SkinOptions".utf8),
            Data(#"{"MaskGenerator":"AISubject","SkinOptions":"#.utf8),
            Data(#"{"MaskGenerator":"AISkin"} garbage"#.utf8),
            Data(#"{"MaskGenerator":"AISkin","bad":"\uZZZZ"}"#.utf8),
            Data(#"{"MaskGenerator":"AISubject","bad":""#.utf8) + Data([0xff]) + Data(#""}"#.utf8),
            Data([0, 1, 2]) + Data(#"{"MaskGenerator":"AISkin"}"#.utf8)
        ]
        for input in inputs {
            XCTAssertEqual(try NativeMaskMetadata.removingAI(from: input), input)
        }
    }

    func testTrailingCommaAcceptanceFollowsFoundationReadingOptionsZero() throws {
        // Foundation accepts some JSON extensions; do not substitute a stricter
        // parser or assume that a trailing comma necessarily means opaque data.
        for text in [
            #"{"MaskGenerator":"AISubject","SkinOptions":null,}"#,
            #"{"MaskGenerator":"AISkin","keep":[1,2,],}"#,
            #"{"MaskGenerator":"AISelect","SkinOptions":1,}"#
        ] {
            try assertFollowsFoundation(Data(text.utf8))
        }
    }

    func testUnknownNestedUnicodeAndNumericValuesFollowBothSetterRoundTrips() throws {
        let input = Data(#"""
        {
          "MaskGenerator":"AIBackground",
          "SkinOptions":{"remove":"all"},
          "unknown":{"MaskGenerator":"AISkin","SkinOptions":null,"list":[true,false,null,{},[]]},
          "unicode":"\u00e9\u0301 \ud83d\ude80 \u2028 \u2029",
          "escaping":"https:\/\/example.invalid\/a\n\t\"\\",
          "numbers":[0,-0,1.00,-1.25,1e-20,1e20,9007199254740993,18446744073709551615]
        }
        """#.utf8)
        let result = try NativeMaskMetadata.removingAI(from: input)
        let actual = try dictionary(from: result)
        let original = try dictionary(from: input)
        XCTAssertEqual(actual.count, original.count - 2)
        XCTAssertNil(actual["MaskGenerator"])
        XCTAssertNil(actual["SkinOptions"])
        for key in ["unknown", "unicode", "escaping", "numbers"] {
            let value = try XCTUnwrap(actual[key] as? NSObject)
            XCTAssertTrue(value.isEqual(original[key]), key)
        }
        let nested = try XCTUnwrap(actual["unknown"] as? NSDictionary)
        XCTAssertEqual(nested["MaskGenerator"] as? String, "AISkin")
        XCTAssertTrue(nested["SkinOptions"] is NSNull)
        try assertFollowsFoundation(input)
    }

    func testRecognizedGeneratorWithAbsentOrAnySkinOptionsValueStillSerializes() throws {
        let inputs = [
            #"{"MaskGenerator":"AISkin","keep":true}"#,
            #"{"MaskGenerator":"AISkin","SkinOptions":null,"keep":true}"#,
            #"{"MaskGenerator":"AISkin","SkinOptions":false,"keep":true}"#,
            #"{"MaskGenerator":"AISkin","SkinOptions":[1,"future"],"keep":true}"#,
            #"{"MaskGenerator":"AISkin","SkinOptions":"opaque","keep":true}"#
        ]
        let expected = try JSONSerialization.data(
            withJSONObject: ["keep": true] as NSDictionary, options: .prettyPrinted
        )
        for input in inputs.map({ Data($0.utf8) }) {
            XCTAssertEqual(try NativeMaskMetadata.removingAI(from: input), expected)
        }
    }

    func testEmptyResultIsFoundationPrettyPrintedDictionaryNotEmptyData() throws {
        let expected = try JSONSerialization.data(withJSONObject: NSDictionary(), options: .prettyPrinted)
        XCTAssertFalse(expected.isEmpty)
        for text in [#"{"MaskGenerator":"AISubject"}"#,
                     #"{"MaskGenerator":"AISkin","SkinOptions":{"anything":1}}"#] {
            let result = try NativeMaskMetadata.removingAI(from: Data(text.utf8))
            XCTAssertEqual(result, expected)
            XCTAssertEqual(try dictionary(from: result).count, 0)
        }
    }

    func testRemovalIsByteIdempotentForMatchedAndUnchangedData() throws {
        for text in [#"{"MaskGenerator":"AISubject","SkinOptions":1,"keep":[1,2]}"#,
                     #"{"MaskGenerator":"AIBackground"}"#,
                     #"{"MaskGenerator":"AISkin","SkinOptions":null}"#,
                     #" { "MaskGenerator": "AISelect", "SkinOptions": 1 } "#, "opaque", ""] {
            let first = try NativeMaskMetadata.removingAI(from: Data(text.utf8))
            XCTAssertEqual(try NativeMaskMetadata.removingAI(from: first), first)
        }
    }

    func testExtremeNumbersFollowFoundationIncludingSerializationErrors() throws {
        // If Foundation accepts a number that its writer cannot emit, the
        // matched path must throw, not return original or partially edited data.
        for number in ["1e400", "-1e400", "1e-400", "18446744073709551616", "1.0000000000000000001"] {
            let input = Data("{\"MaskGenerator\":\"AISubject\",\"keep\":\(number)}".utf8)
            try assertFollowsFoundation(input)
            let nonmatching = Data("{\"MaskGenerator\":\"AISelect\",\"keep\":\(number)}".utf8)
            XCTAssertEqual(try NativeMaskMetadata.removingAI(from: nonmatching), nonmatching)
        }
    }

    func testOversizedOpaqueInputIsReturnedUnparsedAndUnchanged() throws {
        let input = Data(repeating: 0xff, count: 64 * 1024 * 1024 + 1)
        XCTAssertEqual(try NativeMaskMetadata.removingAI(from: input), input)
    }

    func testOversizedJSONIsAlsoPreservedRatherThanSpeculativelyStripped() throws {
        var input = Data(#"{"MaskGenerator":"AISubject","SkinOptions":1}"#.utf8)
        input.append(Data(repeating: 0x20, count: 64 * 1024 * 1024 + 1 - input.count))
        XCTAssertEqual(try NativeMaskMetadata.removingAI(from: input), input)
    }

    func testParsingLimitIsInclusive() throws {
        var input = Data(#"{"MaskGenerator":"AISkin"}"#.utf8)
        input.append(Data(repeating: 0x20, count: 64 * 1024 * 1024 - input.count))
        let expected = try JSONSerialization.data(withJSONObject: NSDictionary(), options: .prettyPrinted)
        XCTAssertEqual(try NativeMaskMetadata.removingAI(from: input), expected)
    }

    private func dictionary(from data: Data) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data, options: []) as? NSDictionary)
    }

    private func assertFollowsFoundation(
        _ input: Data, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        guard let object = try? JSONSerialization.jsonObject(with: input, options: []),
              let metadata = object as? NSDictionary,
              let generator = metadata["MaskGenerator"] as? String,
              ["AISubject", "AIBackground", "AISkin"].contains(generator) else {
            XCTAssertEqual(try NativeMaskMetadata.removingAI(from: input), input, file: file, line: line)
            return
        }
        let expected: Data
        do {
            var bytes = input
            for key in ["MaskGenerator", "SkinOptions"] {
                let parsed = try dictionary(from: bytes)
                let updated = try XCTUnwrap(parsed.mutableCopy() as? NSMutableDictionary)
                updated.removeObject(forKey: key)
                guard JSONSerialization.isValidJSONObject(updated) else {
                    XCTAssertThrowsError(try NativeMaskMetadata.removingAI(from: input), file: file, line: line)
                    return
                }
                bytes = try JSONSerialization.data(withJSONObject: updated, options: .prettyPrinted)
            }
            expected = bytes
        } catch {
            XCTAssertThrowsError(try NativeMaskMetadata.removingAI(from: input), file: file, line: line)
            return
        }
        let actual = try NativeMaskMetadata.removingAI(from: input)
        XCTAssertTrue(try dictionary(from: actual).isEqual(dictionary(from: expected)), file: file, line: line)
    }
}
