import DataCore
import XCTest
@testable import AppCoreShared
@testable import CaptureOneUI
@testable import ImageCore

final class LCCActionsTests: XCTestCase {
    @MainActor
    func testHeaderAndDetailsCopyKeepCalibrationAndUndoIndependently() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = root.appendingPathComponent("Test.cosessiondb")
        let manager = DataCoreManager.shared
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let directory = COWorkspaceManager.persistenceDirectoryOverride
        COWorkspaceManager.persistenceDirectoryOverride = root
        defer {
            manager.closeDatabase()
            COWorkspaceManager.persistenceDirectoryOverride = directory
            try? FileManager.default.removeItem(at: root)
        }
        try manager.createDatabase(at: db, for: 0)
        let writer = manager.writer()
        let raw = root.appendingPathComponent("a.CR3")
        try Data([1]).write(to: raw)
        let pk = try writer.registerImportedImage(uuid: UUID().uuidString, path: raw.path, fileName: raw.lastPathComponent,
                                                  copyIntoCatalog: false)
        for _ in 0..<2 { try writer.createVariant(uuid: UUID().uuidString, imagePK: pk) }
        func load() throws -> ImageBase {
            try XCTUnwrap(DatabaseImageLoader.loadImages(reader: manager.reader(), databaseURL: db, context: nil).first)
        }
        let image = try load()
        let a = try XCTUnwrap(image.variants.first)
        let b = try XCTUnwrap(image.variants.last)
        let controls = AdjustmentToolController.shared
        let previous = controls.currentVariant
        defer { controls.bind(to: previous) }
        controls.bind(to: a)
        let color = try XCTUnwrap(LCCColorCast(width: 6720, height: 4480, means: SIMD3(1100, 1200, 1000),
                                              gains: .init(repeating: 32768, count: 3816)))
        let light = try LCCLightModel(width: 6720, height: 4480, step: 280, words: .init(repeating: 32000, count: 1152))
        let bytes = try NativeLCCProfile.encode(LCCCalibration(color: color, light: light),
            metadata: .init(serial: "000000000000", timestamp: 1234567890, aperture: 1800, focal: 35000, distance: 1020),
            hash: Data(repeating: 0xab, count: 16))
        let profile = try LCCAdjustment(displayName: "Studio", data: bytes)
        try controls.commitLCC(profile, to: a)
        let commands = AppCommandCenter.shared
        commands.copyAdjustmentsForTool("LCC")
        let clipboard = COAdjustmentsClipboardController()
        clipboard.copy(from: a)
        XCTAssertTrue(clipboard.state.details)
        controls.changeLCC(color: false, uniform: true, amount: 25)
        XCTAssertNil(controls.toProcessSettings().lensCorrection.lccColorCast)
        XCTAssertNotNil(controls.toProcessSettings().lensCorrection.lccLightModel)
        XCTAssertEqual(controls.toProcessSettings().lensCorrection.lccLightFalloffAmount, 25)
        controls.bind(to: b)
        commands.pasteAdjustmentsForTool("LCC")
        XCTAssertTrue(controls.isLCCActive)
        XCTAssertFalse(controls.lccLightFalloffEnabled)
        XCTAssertEqual(try LCCAdjustment.current(on: b), profile)
        commands.resetTool("LCC")
        XCTAssertNil(controls.lccProfileUUID)
        var state = COToolCheckboxState()
        let service = COAdjustmentApplicationService()
        let snapshot = try XCTUnwrap(clipboard.copiedSnapshot)
        state.exposure = true
        service.apply(snapshot: snapshot, to: [b], state: state)
        XCTAssertNil(try LCCAdjustment.current(on: b))
        state.details = true
        service.apply(snapshot: snapshot, to: [b], state: state)
        func restored() throws -> LCCAdjustment? {
            let item = try load()
            return try LCCAdjustment.current(on: XCTUnwrap(item.variants.first { $0.variantUUID == b.variantUUID }))
        }
        XCTAssertEqual(try restored(), profile)
        COUndoRedoManager.shared.undo(for: b)
        XCTAssertNil(try restored())
        COUndoRedoManager.shared.redo(for: b)
        XCTAssertEqual(try restored(), profile)
        controls.beginLCCAnalysis(for: b, technical: false)
        XCTAssertNotNil(controls.lccTaskID)
        controls.bind(to: a)
        XCTAssertNil(controls.lccTaskID)
        XCTAssertEqual(controls.lccLightFalloffAmount, 25)
        controls.bind(to: nil)
        XCTAssertNil(controls.lccProfileUUID)
        XCTAssertNil(controls.lccName)
    }
}
