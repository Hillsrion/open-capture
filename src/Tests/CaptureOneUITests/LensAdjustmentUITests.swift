import DataCore
import ImageCore
import XCTest
@testable import AppCoreShared
@testable import CaptureOneUI

final class LensAdjustmentUITests: XCTestCase {
    @MainActor
    func testLensPanelEditsGlobalGeometryWhileLocalIsActive() throws {
        guard let path = ProcessInfo.processInfo.environment["CAPTURE_LENS_FIXTURES"] else {
            throw XCTSkip("Set CAPTURE_LENS_FIXTURES to the detached RF 85 mm directory.")
        }
        let source = URL(fileURLWithPath: path).appendingPathComponent("2420.CR3")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let raw = folder.appendingPathComponent("copy.CR3")
        let db = folder.appendingPathComponent("Test.cosessiondb")
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let data = DataCoreManager.shared
        let controller = AdjustmentToolController.shared
        let history = COUndoRedoManager.shared
        defer {
            controller.bind(to: nil)
            data.closeDatabase()
            try? fm.removeItem(at: folder)
        }
        try fm.copyItem(at: source, to: raw)
        try data.createDatabase(at: db, for: 0)
        let writer = data.writer()
        let pk = try writer.registerImportedImage(uuid: UUID().uuidString, path: raw.path, fileName: raw.lastPathComponent,
                                                  copyIntoCatalog: false)
        let lens = try XCTUnwrap(LensAdjustment(profile: .rf85Macro, amount: 100, hideDistortedAreas: true))
        let fields = lens.fields.map { "<E K=\"\($0.key)\" V=\"\($0.value)\"/>" }.joined()
        let xml = Data("""
            <IMG>
            <VAR><DL>\(fields)</DL><AL/><LA><E K="Name" V="Sky"/><E K="Exposure" V="0.5"/></LA></VAR>
            <VAR><DL>\(fields)</DL><AL/></VAR>
            </IMG>
            """.utf8)
        let variants = try NativeImageSettings.createVariants(from: NativeImageSettings(data: xml), imagePK: pk,
                                                              writer: writer, reader: data.reader())
        func load() throws -> ImageBase {
            try XCTUnwrap(DatabaseImageLoader.loadImages(reader: data.reader(), databaseURL: db, context: nil).first)
        }
        let image = try load()
        let a = try XCTUnwrap(image.variants.first { $0.variantUUID == variants[0].uuid })
        let b = try XCTUnwrap(image.variants.first { $0.variantUUID == variants[1].uuid })
        defer {
            history.clearHistory(for: a)
            history.clearHistory(for: b)
        }
        a.activeLayerIndex = 1
        controller.bind(to: a)
        XCTAssertEqual(controller.exposure, 0.5)
        XCTAssertEqual(controller.lensProfile, .rf85Macro)
        XCTAssertTrue(controller.clipDistortedEdges)
        XCTAssertEqual(controller.lensDistortion, 100)
        let defaults = COVariantHistorySnapshot(variant: a)
        XCTAssertNil(defaults.lensOverride)
        controller.exposure = 0.75
        controller.changeLens(profile: .rf35Macro)
        XCTAssertNil(controller.lensMessage)
        XCTAssertEqual(controller.lensProfile, .rf35Macro)
        controller.changeLens(amount: 25)
        controller.changeLens(hide: false)
        XCTAssertEqual(controller.toProcessSettings().lensCorrection.distortionProfile, .rf35Macro)
        XCTAssertFalse(controller.toProcessSettings().lensCorrection.hideDistortedAreas)
        XCTAssertEqual(controller.toProcessSettings().lensCorrection.distortion, 25)
        XCTAssertNil(a.activeLayer?.mcLayer?.properties["ZLENS_DISTORTION"])
        XCTAssertNil(a.activeLayer?.mcLayer?.properties["ZLENSDISTORTION"])
        XCTAssertEqual((a.activeLayer?.mcLayer?.properties["ZEXPOSURE"] as? NSNumber)?.doubleValue, 0.75)
        history.undo(for: a)
        XCTAssertTrue(controller.clipDistortedEdges)
        history.undo(for: a)
        XCTAssertEqual(controller.lensDistortion, 100)
        history.redo(for: a)
        history.redo(for: a)
        XCTAssertFalse(controller.clipDistortedEdges)
        let clipboard = COAdjustmentsClipboardController()
        clipboard.copy(from: a)
        let snapshot = try XCTUnwrap(clipboard.copiedSnapshot)
        XCTAssertTrue(clipboard.state.details)
        XCTAssertEqual(snapshot.lensOverride?.amount, 25)
        AppCommandCenter.shared.copyAdjustmentsForTool("LensCorrection")
        AppCommandCenter.shared.resetTool("LensCorrection")
        XCTAssertEqual(controller.lensProfile, .rf85Macro)
        XCTAssertTrue(controller.clipDistortedEdges)
        XCTAssertEqual(controller.exposure, 0.75)
        controller.bind(to: b)
        b.isReadOnly = true
        controller.changeLens(amount: 12)
        XCTAssertEqual(controller.lensDistortion, 100)
        b.isReadOnly = false
        AppCommandCenter.shared.pasteAdjustmentsForTool("LensCorrection")
        XCTAssertEqual(LensAdjustment.current(on: b), snapshot.lensOverride)
        XCTAssertEqual(controller.exposure, 0)
        controller.resetLens()
        XCTAssertEqual(LensAdjustment.current(on: b), lens)
        var state = COToolCheckboxState()
        let service = COAdjustmentApplicationService()
        service.apply(snapshot: snapshot, to: [b], state: state)
        XCTAssertEqual(LensAdjustment.current(on: b), lens)
        state.details = true
        service.apply(snapshot: snapshot, to: [b], state: state)
        XCTAssertEqual(LensAdjustment.current(on: b), snapshot.lensOverride)
        service.apply(snapshot: defaults, to: [b], state: state)
        XCTAssertEqual(LensAdjustment.current(on: b), snapshot.lensOverride)
        let persisted = try load()
        XCTAssertEqual(LensAdjustment.current(on: try XCTUnwrap(persisted.variants.first { $0.variantUUID == b.variantUUID })),
                       snapshot.lensOverride)
        XCTAssertEqual(LensAdjustment.current(on: a), lens)
        controller.bind(to: b)
        try data.execute(query: """
            CREATE TRIGGER reject_lens BEFORE UPDATE OF ZLENSDISTORTION ON ZVARIANTLAYER
            BEGIN SELECT RAISE(ABORT, 'reject lens'); END;
            """)
        controller.changeLens(amount: 75)
        XCTAssertNotNil(controller.lensMessage)
        XCTAssertEqual(controller.lensDistortion, 25)
        controller.bind(to: a)
        XCTAssertNil(controller.lensMessage)
        XCTAssertEqual(controller.lensDistortion, 100)
        XCTAssertEqual(try Data(contentsOf: raw), try Data(contentsOf: source))
    }
}
