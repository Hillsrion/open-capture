import DataCore
import SQLite3
import XCTest
@testable import AppCoreShared
@testable import ImageCore

final class LensAdjustmentTests: XCTestCase {
    private let first = LensAdjustment(profile: .rf35Macro, amount: 0, hideDistortedAreas: true)!
    private let second = LensAdjustment(profile: .rf85Macro, amount: 100, hideDistortedAreas: true)!
    private let edited = LensAdjustment(profile: .rf35Macro, amount: 42, hideDistortedAreas: false)!

    func testNativeTextIncludesFloatCoordinatesAndRevision() throws {
        XCTAssertEqual(first.fields["LensGeoAbr"], "0,0;8191,-36.2999992370605;14130,-163.300003051758;22157,-512.5|0.000000|1|100|-1")
        XCTAssertEqual(second.fields["LensGeoAbr"], "0,0;10181.83984375,63.7000007629395;17547.419921875,290.320007324219;20255.359375,408.230010986328;22963.2890625,508.75|100.000000|1|100|-1")
        for lens in [first, second, edited] {
            XCTAssertEqual(LensAdjustment.read(lens.columns), lens)
            let entries = lens.fields.map { "<E K=\"\($0.key)\" V=\"\($0.value)\"/>" }.joined()
            let data = Data("<IMG><VAR><DL>\(entries)</DL><AL/></VAR></IMG>".utf8)
            let fields = try XCTUnwrap(NativeImageSettings(data: data)?.variants.first?.defaults)
            XCTAssertEqual(LensAdjustment.read(fields), lens)
        }
    }

    func testInconsistentCurveIsNeverReplacedFromIdentifierAlone() throws {
        let curve = try XCTUnwrap(second.fields["LensGeoAbr"])
        for (key, value) in [
            ("ZLENSREVISIONIDGUID", first.profile.revision), ("ZLENSIDGUID", "unknown"),
            ("ZLENSDISTORTION", curve.replacingOccurrences(of: "63.700", with: "66.700")),
            ("ZLENSDISTORTION", curve.replacingOccurrences(of: "100.000000", with: "nan")),
            ("ZLENSDISTORTION", curve + "|"), ("ZLENSDISTORTION", curve + "-1"),
            ("ZGEOMETRYCANVASCLIPPING", "7")
        ] {
            var fields = second.columns
            fields[key] = value
            fields["ZLENS_DISTORTION"] = 25
            XCTAssertTrue(LensAdjustment.hasProfile(fields))
            XCTAssertNil(LensAdjustment.read(fields))
            let variant = VariantBase(variantUUID: UUID().uuidString, image: nil, context: ObjectContext())
            variant.mcVariant = MCVariant(dictionary: fields)
            XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: variant).lensCorrection.distortion, 0)
            XCTAssertEqual(variant.mcVariant?.properties[key] as? String, value)
        }
        XCTAssertNil(LensAdjustment(profile: .rf35Macro, amount: .infinity, hideDistortedAreas: true))
    }

    func testAutomaticRequiresRawAndExactCameraAndLens() {
        func detect(_ camera: String, _ lens: String, _ suffix: String) -> LensAdjustment? {
            LensAdjustment.automatic(original: URL(fileURLWithPath: "/tmp/example." + suffix),
                                      metadata: .init(imageProperties: [:], fields: [:], cameraModel: camera, lensModel: lens))
        }
        let name = "RF35mm F1.8 MACRO IS STM"
        XCTAssertEqual(detect("Canon EOS R", name, "CR3"), first)
        XCTAssertEqual(detect("Canon EOS R", "RF85mm F2 MACRO IS STM", "eip"), second)
        XCTAssertNil(detect("Canon EOS R5", name, "CR3"))
        XCTAssertNil(detect("Canon EOS R", name, "jpeg"))
        XCTAssertNil(detect("Canon EOS R", "RF35mm", "cr3"))
    }

    func testStyleEditsAndResetPreserveLowerProfileAndLCC() throws {
        var defaults = first.columns
        defaults["Z_PK"] = 1
        defaults["ZLENSLCC"] = "Studio"
        var style = second.columns
        style["Z_PK"] = 4
        var state = try XCTUnwrap(NativeScalarAdjustments(defaults: defaults, adjustments: ["Z_PK": 2],
                                                          styles: [style], combined: ["Z_PK": 3]))
        let old = state
        state.setLens(edited)
        let changes = state.updates(from: old)
        XCTAssertNil(changes[1])
        XCTAssertNil(changes[2])
        XCTAssertEqual(LensAdjustment.read(try XCTUnwrap(changes[3])), edited)
        XCTAssertEqual(state.styles[0].fields["StyleModified"], "1")
        state.reset(LensAdjustment.nativeKeys)
        for (key, value) in first.fields { XCTAssertTrue(NativeScalarAdjustments.equal(state.effectiveValue(for: key), value)) }
        XCTAssertEqual(state.effectiveValue(for: "LccID"), "Studio")
    }

    func testCropProjectsSensorCenterWithoutScalingStoredCanvasDimensions() throws {
        var properties = second.columns
        properties["ZCROP"] = "900;815;940;810"
        properties["ZROTATION"] = 90
        let actual = VariantCanvasGeometry(properties: properties, rawSize: CGSize(width: 6720, height: 4480))
        let map = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 6720, rawHeight: 4480, rotation: 90,
                                                         profile: .rf85Macro, distortion: 100, hideDistortedAreas: true))
        let center = try XCTUnwrap(map.topLeftCanvasPoint(fromRawPoint: CGPoint(x: 900, y: 815)))
        XCTAssertEqual(actual.cropRect.midX * map.canvasSize.width, center.x, accuracy: 1e-8)
        XCTAssertEqual(actual.cropRect.midY * map.canvasSize.height, center.y, accuracy: 1e-8)
        XCTAssertEqual(actual.cropRect.width * map.canvasSize.width, 940, accuracy: 1e-8)
        XCTAssertEqual(actual.cropRect.height * map.canvasSize.height, 810, accuracy: 1e-8)
    }

    func testDetachedEOSRDocuments() throws {
        guard let path = ProcessInfo.processInfo.environment["CAPTURE_LENS_FIXTURES"] else {
            throw XCTSkip("Set CAPTURE_LENS_FIXTURES to the detached RF 35 mm and 85 mm directory.")
        }
        let folder = URL(fileURLWithPath: path)
        for (file, expected) in [("2310.CR3", first), ("2420.CR3", second)] {
            let raw = folder.appendingPathComponent(file)
            let cos = folder.appendingPathComponent("settings/0D2A" + file + ".cos")
            let restored = try XCTUnwrap(NativeImageSettings(data: Data(contentsOf: cos)))
            XCTAssertEqual(LensAdjustment.read(try XCTUnwrap(restored.variants.first?.defaults)), expected)
            for (type, pack) in [(0, false), (1, false), (0, true)] {
                try checkDocument(type: Int16(type), raw: raw, packed: pack, restored: restored, expected: expected)
            }
        }
    }

    private func checkDocument(type: Int16, raw: URL, packed: Bool, restored: NativeImageSettings,
                               expected: LensAdjustment) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = folder.appendingPathComponent(type == 0 ? "Test.cosessiondb" : "Test.cocatalogdb")
        let manager = DataCoreManager.shared
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            manager.closeDatabase()
            try? FileManager.default.removeItem(at: folder)
        }
        let copy = folder.appendingPathComponent("test.CR3")
        try FileManager.default.copyItem(at: raw, to: copy)
        let original = packed ? folder.appendingPathComponent("test.eip") : copy
        if packed { try EIPManager.shared.packToEIP(rawURL: copy, settingsURL: nil, iccURL: nil, outputURL: original) }
        let metadata = try XCTUnwrap(XMPManager.shared.readOriginalMetadata(at: original))
        try manager.createDatabase(at: db, for: type)
        let writer = manager.writer()
        let pk = try writer.registerImportedImage(uuid: UUID().uuidString, path: original.path,
                                                  fileName: original.lastPathComponent, copyIntoCatalog: false)
        func create(_ settings: NativeImageSettings?) throws -> String {
            try XCTUnwrap(NativeImageSettings.createVariants(from: settings, imagePK: pk, writer: writer,
                                                              reader: manager.reader(), original: original, metadata: metadata).first?.uuid)
        }
        let autoID = try create(nil)
        let restoredID = try create(restored)
        func load() throws -> ImageBase {
            try XCTUnwrap(DatabaseImageLoader.loadImages(reader: manager.reader(), databaseURL: db, context: nil).first)
        }
        let image = try load()
        let a = try XCTUnwrap(image.variants.first { $0.variantUUID == autoID })
        let b = try XCTUnwrap(image.variants.first { $0.variantUUID == restoredID })
        func check(_ variant: VariantBase, _ lens: LensAdjustment, file: StaticString = #filePath, line: UInt = #line) throws {
            XCTAssertEqual(LensAdjustment.read(try XCTUnwrap(variant.mcVariant?.properties)), lens, file: file, line: line)
            for settings in [VariantProcessSettingsBuilder.makeSettings(for: variant),
                             VariantProcessSettingsBuilder.makeBeforeSettings(for: variant)] {
                XCTAssertEqual(settings.lensCorrection.distortionProfile, lens.profile, file: file, line: line)
                XCTAssertEqual(settings.lensCorrection.distortion, lens.renderAmount, file: file, line: line)
                XCTAssertEqual(settings.lensCorrection.hideDistortedAreas, lens.hideDistortedAreas, file: file, line: line)
            }
        }
        try check(a, expected)
        try check(b, expected)
        // The native VAR uses the sensor grid with a 270° pose. Fresh
        // imports must keep the same mask coordinates as the stored VAR.
        let restoredPose = VariantProcessSettingsBuilder.makeSettings(for: b).geometry.nativeCanvasOrientation
        XCTAssertEqual(restoredPose, .init(rotation: -270, flip: .none))
        XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: a).geometry.nativeCanvasOrientation, restoredPose)
        try LensAdjustment.apply(edited, to: a)
        try check(a, edited)
        try check(b, expected)
        let snapshot = try XCTUnwrap(EIPVariantExport(variant: a))
        COUndoRedoManager.shared.undo(for: a)
        try check(a, expected)
        COUndoRedoManager.shared.redo(for: a)
        try check(a, edited)
        try LensAdjustment.apply(second, to: b)
        COAdjustmentResetService.shared.reset(a, mode: .tool("LensCorrection"))
        try check(a, expected)
        try check(b, second)
        let output = folder.appendingPathComponent("snapshot.eip")
        try snapshot.write(original: original, to: output, iccURL: nil)
        let export = try XCTUnwrap(NativeImageSettings.read(for: output)?.variants.first)
        XCTAssertEqual(LensAdjustment.read(export.defaults.merging(export.adjustments) { _, v in v }), edited)
        XCTAssertEqual(LensAdjustment.read(export.defaults), expected)
        XCTAssertEqual((export.defaults["ZROTATION"] as? NSNumber)?.intValue, 270)
        if type == 0 {
            let settings = try XCTUnwrap(NativeImageSettings.read(for: original))
            let variant = try XCTUnwrap(settings.variants.first { $0.uuid == autoID })
            XCTAssertEqual(LensAdjustment.read(variant.defaults), expected)
            XCTAssertNil(variant.adjustments["ZLENSDISTORTION"])
        }
        manager.closeDatabase()
        try manager.openDatabase(at: db)
        let reopened = try load()
        let reopenedA = try XCTUnwrap(reopened.variants.first { $0.variantUUID == autoID })
        try check(reopenedA, expected)
        XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: reopenedA).geometry.nativeCanvasOrientation, restoredPose)
        try check(try XCTUnwrap(reopened.variants.first { $0.variantUUID == restoredID }), second)
        XCTAssertEqual(sqlite3_exec(manager.db, """
            CREATE TRIGGER reject_lens BEFORE UPDATE OF ZLENSDISTORTION ON ZVARIANTLAYER
            BEGIN SELECT RAISE(ABORT, 'reject lens'); END;
            """, nil, nil, nil), SQLITE_OK)
        let prior = try NativeImageSettings.read(for: original)?.variants.first?.adjustments["ZLENSDISTORTION"] as? String
        XCTAssertThrowsError(try LensAdjustment.apply(edited, to: reopenedA))
        try check(reopenedA, expected)
        XCTAssertEqual(try NativeImageSettings.read(for: original)?.variants.first?.adjustments["ZLENSDISTORTION"] as? String, prior)
        XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: raw))
    }
}
