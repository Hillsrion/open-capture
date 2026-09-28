import XCTest
@testable import AppCoreShared

final class SequenceManagerTests: XCTestCase {
    func testRecoveredMultiShotRawValuesMatchOriginalModelCoreEnum() {
        XCTAssertEqual(SequenceType.undefined.rawValue, -1)
        XCTAssertEqual(SequenceType.bracketingShutterTime.rawValue, 0)
        XCTAssertEqual(SequenceType.bracketingAperture.rawValue, 1)
        XCTAssertEqual(SequenceType.bracketingISO.rawValue, 2)
        XCTAssertEqual(SequenceType.hyperfocal.rawValue, 3)
        XCTAssertEqual(SequenceType.timeLapse.rawValue, 4)
        XCTAssertEqual(SequenceType.hdr.rawValue, 5)
        XCTAssertEqual(SequenceType.focusStacking.rawValue, 6)
    }

    func testDetectsSequenceFromOriginalDatabaseColumns() throws {
        let image = ImageBase(imageUUID: "image", path: "/missing.iiq", context: nil)
        image.mcImage = MCImage(dictionary: [
            "ZMULTISHOT_SEQUENCEID": "SEQ-42",
            "ZMULTISHOT_TYPE": 6,
            "ZMULTISHOT_COUNT": 3,
            "ZMULTISHOT_TOTAL": 7
        ])
        let variant = VariantBase(variantUUID: "variant", image: image, context: nil)

        let sequence = try XCTUnwrap(SequenceManager.shared.detectSequence(in: variant))
        XCTAssertEqual(sequence.sequenceID, "SEQ-42")
        XCTAssertEqual(sequence.type, .focusStacking)
        XCTAssertEqual(sequence.currentShotNumber, 3)
        XCTAssertEqual(sequence.totalShots, 7)
        XCTAssertEqual(sequence.progressDescription, "3 / 7 (Focus Stacking)")
        XCTAssertFalse(sequence.isComplete)
    }

    func testSupportsImageCoreMetadataAliasesAndStringNumbers() throws {
        let sequence = try XCTUnwrap(SequenceManager.shared.detectSequence(in: [
            "{MakerApple}": [
                "IB_S_MULTISHOT_SEQUENCEID": "HDR-9",
                "IB_I_MULTISHOT_TYPE": "5",
                "IB_I_MULTISHOT_COUNT": "3",
                "IB_I_MULTISHOT_TOTAL": "3"
            ]
        ]))

        XCTAssertEqual(sequence.type, .hdr)
        XCTAssertTrue(sequence.isComplete)
        XCTAssertEqual(
            SequenceManager.shared.databaseMetadata(from: [
                "MultiShotSequenceID": "HDR-9",
                "MultiShotType": 5,
                "MultiShotCount": 3,
                "MultiShotTotal": 3
            ])["ZMULTISHOT_SEQUENCEID"] as? String,
            "HDR-9"
        )
    }

    func testRejectsInvalidOrIncompleteSequenceMetadata() {
        XCTAssertNil(SequenceManager.shared.detectSequence(in: [
            "ZMULTISHOT_SEQUENCEID": "BAD",
            "ZMULTISHOT_TYPE": 7,
            "ZMULTISHOT_COUNT": 4,
            "ZMULTISHOT_TOTAL": 3
        ]))
        XCTAssertNil(SequenceManager.shared.detectSequence(in: [
            "ZMULTISHOT_TYPE": 5,
            "ZMULTISHOT_COUNT": 1,
            "ZMULTISHOT_TOTAL": 3
        ]))
    }

    func testExportNamingUsesCameraSequenceIDBeforeQueueFallback() {
        let image = ImageBase(imageUUID: "image", path: "/Photos/frame.iiq", context: nil)
        image.mcImage = MCImage(dictionary: [
            "multishot_sequenceid": "FS-2026",
            "multishot_type": 6,
            "multishot_count": 1,
            "multishot_total": 5
        ])
        let variant = VariantBase(variantUUID: "variant", image: image, context: nil)

        XCTAssertEqual(
            ExportNaming().evaluate(format: "[Image Name]_[Sequence ID]", for: variant, sequenceIndex: 12),
            "frame_FS-2026"
        )

        image.mcImage = nil
        XCTAssertEqual(
            ExportNaming().evaluate(format: "[Image Name]_[Sequence ID]", for: variant, sequenceIndex: 12),
            "frame_012"
        )
    }
}
