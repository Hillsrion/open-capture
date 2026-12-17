import AppCoreShared
import DataCore
import ImageCore
import XCTest
@testable import CaptureOneUI

final class RetouchSelectionTests: XCTestCase {
    typealias Keys = CORetouchFaceDetectionManager.SettingsKeys
    typealias Columns = Keys.FaceRecord
    private let left = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
    private let right = CGRect(x: 0.6, y: 0.2, width: 0.3, height: 0.4)

    private func pair() -> VariantBase {
        let variant = VariantBase(variantUUID: UUID().uuidString, image: nil, context: ObjectContext())
        // Storage order need not match the horizontal order of the thumbnails.
        let records: [[String: Any]] = [
            [Keys.face: right, Columns.skinEveningAmount: 44.0, Columns.teethWhiteningBrightness: 12.0],
            [Keys.face: left, Columns.skinEveningAmount: 7.0, Columns.teethWhiteningBrightness: 28.0]
        ]
        variant.mcVariant = MCVariant(dictionary: [Keys.retouchingLayers: records, Keys.skinEveningAmount: 18.0])
        return variant
    }

    private func values(_ variant: VariantBase, _ key: String) throws -> [Double] {
        let records = try XCTUnwrap(variant.mcVariant?.objectForKey(Keys.retouchingLayers) as? [[String: Any]])
        return records.map { ($0[key] as? NSNumber)?.doubleValue ?? 0 }
    }

    func testExposureDoesNotFlattenIndividualFaceAmounts() throws {
        let variant = pair()
        let controller = AdjustmentToolController()
        controller.bind(to: variant)
        controller.exposure = 0.3
        controller.flushPendingAdjustments()
        XCTAssertEqual(try values(variant, Columns.skinEveningAmount), [44, 7])
        XCTAssertEqual(try values(variant, Columns.teethWhiteningBrightness), [12, 28])
    }

    func testFaceSelectionIsTransientAndTracksStorageOrderAcrossUndoAndVariantSwitch() throws {
        let a = pair(), b = pair()
        let controller = AdjustmentToolController()
        controller.bind(to: a)
        XCTAssertEqual(controller.retouchTargets.map(\.id), [1, 0])
        controller.selectRetouchFace(0)
        XCTAssertEqual(controller.evenSkinAmount, 7)
        XCTAssertEqual(controller.retouchTeethBrightness, 28)
        controller.selectRetouchFace(9)
        XCTAssertEqual(controller.selectedRetouchFaceIndex, 0)
        XCTAssertFalse(a.isModified)
        XCTAssertFalse(COUndoRedoManager.shared.stack(for: a).canUndo)
        controller.blemishAmount = 34
        controller.selectRetouchFace(1)
        XCTAssertEqual(controller.blemishAmount, 0)
        XCTAssertEqual(controller.evenSkinAmount, 44)
        controller.evenSkinAmount = 61
        controller.evenSkinTexture = 22
        controller.bind(to: b)
        XCTAssertNil(controller.selectedRetouchFaceIndex)
        XCTAssertEqual(controller.evenSkinAmount, 18)
        XCTAssertEqual(try values(a, Columns.blemishRemovalAmount), [0, 34])
        XCTAssertEqual(try values(a, Columns.skinEveningAmount), [61, 7])
        XCTAssertEqual(try values(a, Columns.skinEveningTexture), [22, 0])
        XCTAssertEqual(try values(b, Columns.skinEveningAmount), [44, 7])
        XCTAssertFalse(b.isModified)
        controller.bind(to: a)
        XCTAssertEqual(controller.selectedRetouchFaceIndex, 1)
        XCTAssertEqual(controller.evenSkinAmount, 61)
        COUndoRedoManager.shared.undo(for: a)
        XCTAssertEqual(controller.evenSkinAmount, 44)
        XCTAssertEqual(try values(a, Columns.blemishRemovalAmount), [0, 34])
        COUndoRedoManager.shared.redo(for: a)
        XCTAssertEqual(controller.evenSkinAmount, 61)
        controller.selectRetouchFace(nil)
        XCTAssertEqual(controller.evenSkinAmount, 18)
        controller.retouchTeethBrightness = 43
        controller.flushPendingAdjustments()
        XCTAssertEqual(try values(a, Columns.teethWhiteningBrightness), [43, 43])
        XCTAssertEqual(try values(a, Columns.skinEveningAmount), [61, 7])
        XCTAssertEqual(try values(a, Columns.blemishRemovalAmount), [0, 34])
    }
}

extension RetouchSelectionTests {
    func testStyleHoverAndApplicationCannotTransferFaceRecordsAcrossVariants() throws {
        let a = pair(), b = pair()
        let controls = AdjustmentToolController()
        let style = COStyle(name: "Foreign faces", adjustments: [
            "ZEXPOSURE": AnyCodable(0.7),
            Keys.retouchingLayers: AnyCodable(detectedPair()),
            "RetouchingLayers": AnyCodable(detectedPair())
        ])
        controls.bind(to: a)
        controls.selectRetouchFace(1)
        controls.evenSkinAmount = 65
        controls.temporarilyApplyCOStyle(style)
        XCTAssertEqual(try values(a, Columns.skinEveningAmount), [65, 7])
        controls.bind(to: b)
        XCTAssertFalse(a.isPreviewing)
        XCTAssertNotEqual((a.mcVariant?.objectForKey("ZEXPOSURE") as? NSNumber)?.floatValue, 0.7)
        controls.temporarilyApplyCOStyle(nil)
        controls.applyCOStyle(style)
        XCTAssertEqual(controls.exposure, 0.7)
        XCTAssertEqual(try values(b, Columns.skinEveningAmount), [44, 7])
        XCTAssertNil(b.mcVariant?.objectForKey("RetouchingLayers"))
    }

    func testResetSingleFaceInheritsGroupAndCanBeUndone() throws {
        let variant = pair()
        let controller = AdjustmentToolController()
        controller.bind(to: variant)
        controller.selectRetouchFace(0)
        controller.resetIndividualRetouch()
        XCTAssertEqual(controller.evenSkinAmount, 18)
        XCTAssertEqual(controller.retouchTeethBrightness, 0)
        XCTAssertEqual(try values(variant, Columns.skinEveningAmount), [44, 0])
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(controller.evenSkinAmount, 7)
        XCTAssertEqual(controller.retouchTeethBrightness, 28)
        variant.isReadOnly = true
        controller.resetIndividualRetouch()
        controller.evenSkinAmount = 32
        controller.flushPendingAdjustments()
        XCTAssertEqual(try values(variant, Columns.skinEveningAmount), [44, 7])
    }

    private func detectedPair() -> [[String: Any]] {
        var faces = [left, right].map { rect in
            CORetouchFaceDetectionManager.FaceLandmarks(
                faceRect: rect,
                leftEye: CGPoint(x: rect.midX - 0.06, y: 0.3),
                rightEye: CGPoint(x: rect.midX + 0.06, y: 0.3),
                nose: CGPoint(x: rect.midX, y: 0.4), mouth: CGPoint(x: rect.midX, y: 0.5), blemishes: [])
        }
        // Mix a Core ML result and an older record without the additional landmarks.
        faces[0].sizeRatio = 0.125
        faces[0].mouthLeft = CGPoint(x: 0.22, y: 0.5)
        faces[0].mouthRight = CGPoint(x: 0.28, y: 0.5)
        faces[0].head = CGPoint(x: 0.25, y: 0.3)
        faces[0].confidence = 0.98
        return CORetouchFaceDetectionManager.makeRecords(faces: faces, imageSize: CGSize(width: 720, height: 480))
    }

    func testRetouchPersistsAcrossSessionAndCatalogReopen() throws {
        for kind: Int16 in [0, 1] {
            try checkPersistence(documentType: kind)
        }
    }

    func testVisibilityHidesOnlyTheSelectedPersonAndRecoversTheGroupOnUndo() throws {
        let variant = pair()
        variant.mcVariant = MCVariant(dictionary: [Keys.retouchingLayers: detectedPair()])
        let controller = AdjustmentToolController()
        controller.bind(to: variant)
        controller.retouchEyesBothIris = 65
        controller.flushPendingAdjustments()
        func masks() -> Int {
            VariantProcessSettingsBuilder.makeSettings(for: variant).portraitAdjustments.count
        }
        XCTAssertEqual(masks(), 4)
        controller.selectRetouchFace(1)
        controller.toggleRetouchVisibility()
        XCTAssertEqual(controller.retouchVisible, false)
        XCTAssertEqual(controller.retouchEyesBothIris, 65)
        XCTAssertEqual(masks(), 2)
        controller.selectRetouchFace(0)
        XCTAssertEqual(controller.retouchVisible, true)
        controller.selectRetouchFace(nil)
        controller.toggleRetouchVisibility()
        XCTAssertEqual(masks(), 0)
        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertEqual(masks(), 2)
        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertEqual(masks(), 0)
        variant.isReadOnly = true
        controller.toggleRetouchVisibility()
        XCTAssertEqual(masks(), 0)
        variant.isReadOnly = false
        controller.toggleRetouchVisibility()
        XCTAssertEqual(masks(), 4)
    }

    private func checkPersistence(documentType: Int16) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = folder.appendingPathComponent(documentType == 0 ? "Test.cosessiondb" : "Test.cocatalogdb")
        let manager = DataCoreManager.shared
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            manager.closeDatabase()
            try? FileManager.default.removeItem(at: folder)
        }
        try manager.createDatabase(at: file, for: documentType)
        let writer = manager.writer()
        let pk = try writer.registerImportedImage(uuid: UUID().uuidString, path: folder.appendingPathComponent("two.CR3").path,
                                                  fileName: "two.CR3", copyIntoCatalog: false)
        let uuid = UUID().uuidString
        try writer.createVariant(uuid: uuid, imagePK: pk)
        try writer.createVariant(uuid: UUID().uuidString, imagePK: pk)
        func load() throws -> ImageBase {
            try XCTUnwrap(DatabaseImageLoader.loadImages(reader: manager.reader(), databaseURL: file, context: nil).first)
        }
        func edited(_ image: ImageBase) throws -> VariantBase {
            try XCTUnwrap(image.variants.first { $0.variantUUID == uuid })
        }
        let first = try load()
        let a = try edited(first)
        a.mcVariant?.setObject(detectedPair(), forKey: Keys.retouchingLayers)
        let controls = AdjustmentToolController()
        controls.bind(to: a)
        controls.selectRetouchFace(1)
        controls.retouchTeethBrightness = 48
        controls.selectRetouchFace(0)
        controls.evenSkinAmount = 36
        controls.includeNeckInSkinEvening = true
        controls.flushPendingAdjustments()
        XCTAssertEqual(try values(edited(load()), Columns.skinEveningAmount), [36, 0])
        let undo = COUndoRedoManager.shared
        undo.undo(for: a)
        XCTAssertEqual(try values(edited(load()), Columns.skinEveningAmount), [0, 0])
        XCTAssertEqual(try values(edited(load()), Columns.teethWhiteningBrightness), [0, 48])
        undo.redo(for: a)
        XCTAssertEqual(try values(edited(load()), Columns.skinEveningAmount), [36, 0])
        controls.toggleRetouchVisibility()
        XCTAssertEqual(controls.retouchVisible, false)
        XCTAssertEqual(VariantProcessSettingsBuilder.makeSettings(for: a).portraitAdjustments.count, 1)
        controls.bind(to: nil)
        undo.clearHistory(for: a)
        manager.closeDatabase()
        try manager.openDatabase(at: file)
        let second = try load()
        let b = try edited(second)
        XCTAssertNil(b.portraitLoadingError)
        let rows = try XCTUnwrap(Keys.records(in: b.mcVariant))
        XCTAssertEqual(rows.compactMap { $0[Keys.faceSizeRatio] as? Double }, [0.125, Double(right.height)])
        let untouched = try XCTUnwrap(second.variants.first { $0 !== b })
        XCTAssertNil(untouched.mcVariant?.objectForKey(Keys.retouchingLayers))
        XCTAssertEqual(b.layers.count, 1)
        controls.bind(to: b)
        XCTAssertNil(controls.selectedRetouchFaceIndex)
        controls.selectRetouchFace(0)
        XCTAssertEqual(controls.retouchVisible, false)
        controls.toggleRetouchVisibility()
        XCTAssertEqual(controls.retouchVisible, true)
        XCTAssertEqual(controls.evenSkinAmount, 36)
        XCTAssertTrue(controls.includeNeckInSkinEvening)
        controls.selectRetouchFace(1)
        XCTAssertFalse(controls.includeNeckInSkinEvening)
        XCTAssertEqual(controls.retouchTeethBrightness, 48)
        let settings = VariantProcessSettingsBuilder.makeSettings(for: b)
        XCTAssertEqual(settings.portraitAdjustments.count, 3)
        XCTAssertTrue(VariantProcessSettingsBuilder.makeBeforeSettings(for: b).portraitAdjustments.isEmpty)
        let alternative = try load()
        let conflict = try edited(alternative)
        controls.retouchTeethBrightness = 63
        controls.flushPendingAdjustments()
        controls.bind(to: conflict)
        controls.selectRetouchFace(1)
        controls.retouchTeethBrightness = 70
        controls.flushPendingAdjustments()
        XCTAssertEqual(controls.retouchTeethBrightness, 48)
        XCTAssertEqual(try values(edited(load()), Columns.teethWhiteningBrightness), [0, 63])
        controls.bind(to: b)
        undo.clearHistory(for: b)
        try manager.execute(query: """
            CREATE TRIGGER reject_portrait_update BEFORE UPDATE ON ZVARIANT
            BEGIN SELECT RAISE(ABORT, 'rejected by test'); END;
            """)
        controls.retouchTeethBrightness = 85
        controls.flushPendingAdjustments()
        XCTAssertEqual(controls.retouchTeethBrightness, 63)
        XCTAssertEqual(try values(edited(load()), Columns.teethWhiteningBrightness), [0, 63])
        XCTAssertFalse(undo.stack(for: b).canUndo)
        try manager.execute(query: "DROP TRIGGER reject_portrait_update")
        COAdjustmentResetService.shared.reset(b, mode: .exceptGeometry)
        XCTAssertNil(try edited(load()).mcVariant?.objectForKey(Keys.retouchingLayers))
        undo.undo(for: b)
        XCTAssertEqual(try values(edited(load()), Columns.teethWhiteningBrightness), [0, 63])
        COAdjustmentResetService.shared.reset(b, mode: .all)
        XCTAssertNil(try edited(load()).mcVariant?.objectForKey(Keys.retouchingLayers))
        undo.undo(for: b)
        XCTAssertEqual(try values(edited(load()), Columns.teethWhiteningBrightness), [0, 63])
        let directory = folder.appendingPathComponent(".\(file.lastPathComponent).OpenC1/Portraits")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        let companion = try XCTUnwrap(files.first)
        let invalid = Data("invalid".utf8)
        try invalid.write(to: companion)
        let corrupt = try load()
        let recovered = try edited(corrupt)
        XCTAssertNotNil(recovered.portraitLoadingError)
        controls.bind(to: recovered)
        controls.retouchTeethBrightness = 33
        controls.flushPendingAdjustments()
        XCTAssertEqual(controls.retouchTeethBrightness, 0)
        XCTAssertEqual(try Data(contentsOf: companion), invalid)
    }
}
