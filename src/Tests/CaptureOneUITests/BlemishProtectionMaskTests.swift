import XCTest
import AppCoreShared
import DataCore
import ImageCore
@testable import CaptureOneUI

/// The measured blemish protection-mask surface (Main 0x100f6aa84's
/// routing, CursorToolUtil's 0x32/0x33 tools, MOVariant's
/// retouchingBlemishProtectionMask / removeBlemishProtectionMask): the
/// protection cursor tools paint the VARIANT-OWNED protection mask - no
/// layer is resolved, selected or created - and the mask records its UUID
/// on the variant's ZRETOUCHINGBLEMISHPROTECTIONMASKUUID property.
@MainActor
final class BlemishProtectionMaskTests: XCTestCase {

    override func setUp() {
        super.setUp()
        let controller = AdjustmentToolController.shared
        controller.zoomLevel = 1
        controller.viewportRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        controller.maskVisibilityMode = 0
        var settings = BrushSettings()
        settings.size = 60
        settings.hardness = 100
        settings.opacity = 100
        settings.flow = 100
        BrushSettingsManager.shared.blemishProtectionBrushSettings = settings
        BrushSettingsManager.shared.blemishProtectionEraserSettings = settings
    }

    override func tearDown() {
        let controller = AdjustmentToolController.shared
        controller.bind(to: nil)
        super.tearDown()
    }

    private func makeVariant() -> (ImageBase, VariantBase, LayerBase) {
        let image = ImageBase(imageUUID: UUID().uuidString,
                              path: "/tmp/blemish-protection-test.raw", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 200, "ZHEIGHT": 100])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = LayerBase(uuid: UUID().uuidString, name: "Adjustment", type: .adjustment,
                               context: variant.managedObjectContext)
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        AdjustmentToolController.shared.bind(to: variant)
        return (image, variant, layer)
    }

    func testProtectionStrokePaintsTheVariantOwnedMaskAndRecordsItsUUID() {
        let (image, variant, layer) = makeVariant()
        XCTAssertNil(variant.blemishProtectionMaskUUID)
        let brush = COStandardBrushController.shared

        brush.handleProtectionMouseDown(at: CGPoint(x: 50, y: 50), in: image,
                                        canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        brush.handleProtectionMouseDrag(at: CGPoint(x: 60, y: 50), in: image,
                                        canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        brush.handleMouseUp(to: variant)

        // The raster materialized lazily on the raw grid and the UUID was
        // recorded through the variant property surface.
        XCTAssertEqual(variant.blemishProtectionMaskWidth, 200)
        XCTAssertEqual(variant.blemishProtectionMaskHeight, 100)
        XCTAssertNotNil(variant.blemishProtectionMask)
        let uuid = variant.blemishProtectionMaskUUID
        XCTAssertNotNil(uuid)
        XCTAssertEqual(
            variant.mcVariant?.objectForKey("ZRETOUCHINGBLEMISHPROTECTIONMASKUUID") as? String,
            uuid?.uuidString
        )
        // The stroke landed in the protection raster: the canvas center is
        // the raw grid's (100, 50) neighborhood - a dab above the zeroed base.
        let samples = variant.blemishProtectionMask ?? []
        XCTAssertEqual(samples.count, 200 * 100)
        XCTAssertGreaterThan(samples[50 * 200 + 100], 0.5)
        XCTAssertLessThan(samples[0], 0.001)
        // NO layer was resolved or touched - the measured routing never
        // paints a layer mask.
        XCTAssertNil(layer.mask)
        XCTAssertNil(layer.nativeMaskAsset)
    }

    func testProtectionEraserSubtractsFromThePaintedCoverage() {
        let (image, variant, _) = makeVariant()
        let brush = COStandardBrushController.shared
        brush.handleProtectionMouseDown(at: CGPoint(x: 50, y: 50), in: image,
                                        canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        brush.handleMouseUp(to: variant)
        let painted = variant.blemishProtectionMask ?? []
        XCTAssertGreaterThan(painted[50 * 200 + 100], 0.5)

        brush.handleProtectionMouseDown(at: CGPoint(x: 50, y: 50), in: image,
                                        canvasSize: CGSize(width: 100, height: 100), mode: .erase)
        brush.handleMouseUp(to: variant)

        let erased = variant.blemishProtectionMask ?? []
        XCTAssertLessThan(erased[50 * 200 + 100], painted[50 * 200 + 100])
        // The UUID survives the eraser - the mask still exists.
        XCTAssertNotNil(variant.blemishProtectionMaskUUID)
    }

    func testUndoRestoresThePreStrokeProtectionMask() throws {
        let (image, variant, _) = makeVariant()
        let brush = COStandardBrushController.shared
        brush.handleProtectionMouseDown(at: CGPoint(x: 50, y: 50), in: image,
                                        canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        brush.handleMouseUp(to: variant)
        XCTAssertNotNil(variant.blemishProtectionMaskUUID)

        COUndoRedoManager.shared.undo(for: variant)
        XCTAssertNil(variant.blemishProtectionMask)
        XCTAssertNil(variant.blemishProtectionMaskUUID)

        COUndoRedoManager.shared.redo(for: variant)
        XCTAssertNotNil(variant.blemishProtectionMask)
        XCTAssertNotNil(variant.blemishProtectionMaskUUID)
    }

    func testResetClearsTheMaskAndItsUUIDInOneHistoryGroup() {
        let (image, variant, _) = makeVariant()
        let brush = COStandardBrushController.shared
        brush.handleProtectionMouseDown(at: CGPoint(x: 50, y: 50), in: image,
                                        canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        brush.handleMouseUp(to: variant)
        let uuid = variant.blemishProtectionMaskUUID
        XCTAssertNotNil(uuid)

        // The measured reset: a nil UUID is a NO-OP, a set one clears both.
        variant.removeBlemishProtectionMask()
        XCTAssertNil(variant.blemishProtectionMask)
        XCTAssertNil(variant.blemishProtectionMaskUUID)
        XCTAssertNil(variant.mcVariant?.objectForKey("ZRETOUCHINGBLEMISHPROTECTIONMASKUUID"))

        // A no-UUID reset does not dirty the variant.
        let clean = makeVariant().1
        let before = clean.isModified
        clean.removeBlemishProtectionMask()
        XCTAssertEqual(clean.isModified, before)
        XCTAssertNil(clean.blemishProtectionMask)
    }

    func testHistorySnapshotRestoresTheVariantOwnedMask() {
        let (_, variant, _) = makeVariant()
        variant.ensureBlemishProtectionMask(width: 4, height: 4)
        variant.setBlemishProtectionMask([Float](repeating: 0.5, count: 16))
        let uuid = variant.blemishProtectionMaskUUID
        XCTAssertNotNil(uuid)

        let snapshot = COVariantHistorySnapshot(variant: variant)
        variant.removeBlemishProtectionMask()
        XCTAssertNil(variant.blemishProtectionMask)

        snapshot.apply(to: variant)
        XCTAssertEqual(variant.blemishProtectionMask, [Float](repeating: 0.5, count: 16))
        XCTAssertEqual(variant.blemishProtectionMaskWidth, 4)
        XCTAssertEqual(variant.blemishProtectionMaskHeight, 4)
        XCTAssertEqual(variant.blemishProtectionMaskUUID, uuid)
    }
}
