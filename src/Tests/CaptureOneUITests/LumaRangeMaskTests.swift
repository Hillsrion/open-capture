import XCTest
import AppCoreShared
@testable import CaptureOneUI

final class LumaRangeMaskTests: XCTestCase {
    func testLumaRangeWritesDimensionedMaskAndParticipatesInUndo() throws {
        let variant = VariantBase(
            variantUUID: UUID().uuidString,
            image: nil,
            context: ObjectContext()
        )
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(
            uuid: UUID().uuidString,
            name: "Luma Range",
            type: .adjustment,
            context: variant.managedObjectContext
        )
        variant.layers = [layer]
        let history = COUndoRedoManager.shared
        history.clearHistory(for: variant)
        let controller = AdjustmentToolController()
        controller.bind(to: variant)

        controller.computeLumaRange(
            start: 0,
            end: 255,
            falloffStart: 0,
            falloffEnd: 255,
            radius: 0,
            sensitivity: 100
        )

        XCTAssertEqual(layer.mask?.count, 10_000)
        XCTAssertEqual(layer.maskSize, CGSize(width: 100, height: 100))
        XCTAssertTrue(layer.mask?.allSatisfy { $0 == 1 } == true)
        XCTAssertTrue(history.canUndo)

        history.undo(for: variant)
        let restored = try XCTUnwrap(variant.layers.first)
        XCTAssertNil(restored.mask)
        XCTAssertNil(restored.maskSize)
    }
}
