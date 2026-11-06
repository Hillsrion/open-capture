import XCTest
import AppCoreShared
import ImageCore
@testable import CaptureOneUI

final class AdjustmentsClipboardTests: XCTestCase {
    func testCopiedPayloadIsImmutableAndAppliesOnlySelectedGroups() {
        let source = makeVariant(properties: [
            "ZEXPOSURE": 1.25,
            "ZSATURATION": 18.0,
            "ZSHARP_AMOUNT": 240.0,
            "ZCROP_X": 0.2
        ])
        let target = makeVariant(properties: [
            "ZEXPOSURE": -2.0,
            "ZSATURATION": -10.0,
            "ZSHARP_AMOUNT": 50.0,
            "ZCROP_X": 0.8
        ])
        let clipboard = COAdjustmentsClipboardController()
        clipboard.autoSelectAdjusted = false
        clipboard.copy(from: source)

        source.mcVariant?.setObject(3.5, forKey: "ZEXPOSURE")
        var selection = COToolCheckboxState()
        selection.exposure = true
        selection.details = true

        COAdjustmentApplicationService().apply(
            snapshot: clipboard.copiedSnapshot!,
            to: [target],
            state: selection
        )

        XCTAssertEqual(target.mcVariant?.objectForKey("ZEXPOSURE") as? Double, 1.25)
        XCTAssertEqual(target.mcVariant?.objectForKey("ZSHARP_AMOUNT") as? Double, 240)
        XCTAssertEqual(target.mcVariant?.objectForKey("ZSATURATION") as? Double, -10)
        XCTAssertEqual(target.mcVariant?.objectForKey("ZCROP_X") as? Double, 0.8)
    }

    func testApplyingNeutralSourceRemovesSelectedTargetValue() {
        let source = makeVariant(properties: [:])
        let target = makeVariant(properties: ["ZDEHAZE_AMOUNT": 42.0, "ZSATURATION": 9.0])
        var selection = COToolCheckboxState()
        selection.exposure = true

        COAdjustmentApplicationService().apply(from: source, to: [target], state: selection)

        XCTAssertNil(target.mcVariant?.objectForKey("ZDEHAZE_AMOUNT"))
        XCTAssertEqual(target.mcVariant?.objectForKey("ZSATURATION") as? Double, 9)
    }

    func testCropGroupCopiesNativeFieldsAndCanClearThemInOneUndoableEdit() {
        let (sourceImage, source) = makeNativeCropVariant(width: 640, height: 480)
        let (targetImage, target) = makeNativeCropVariant(width: 640, height: 480)
        let crop = "128;144;120;80"
        source.mcVariant?.properties = ["ZROTATION": 90, "ZFLIP": 1, "ZCROP": crop]
        target.mcVariant?.setObject(CGRect(x: 0, y: 0, width: 0.5, height: 0.5), forKey: "ZCROP_RECT")
        let clipboard = COAdjustmentsClipboardController()
        clipboard.copy(from: source)
        source.mcVariant?.setObject(nil, forKey: "ZCROP")
        var selection = COToolCheckboxState()
        selection.crop = true
        let service = COAdjustmentApplicationService()
        let history = COUndoRedoManager.shared
        defer { history.clearHistory(for: target) }
        withExtendedLifetime((sourceImage, targetImage)) {
            service.apply(snapshot: clipboard.copiedSnapshot!, to: [target], state: selection)
            XCTAssertEqual(target.mcVariant?.objectForKey("ZCROP") as? String, crop)
            XCTAssertNil(target.mcVariant?.objectForKey("ZCROP_RECT"))
            XCTAssertEqual(VariantCanvasGeometry(for: target).nativeOrientation, .init(rotation: 90, flip: .horizontal))

            service.apply(from: makeVariant(properties: [:]), to: [target], state: selection)
            XCTAssertNil(target.mcVariant?.objectForKey("ZCROP"))
            XCTAssertNil(target.mcVariant?.objectForKey("ZROTATION"))
            XCTAssertNil(target.mcVariant?.objectForKey("ZFLIP"))
            XCTAssertEqual(VariantCanvasGeometry(for: target).cropRect, .zero)
            history.undo(for: target)
            XCTAssertEqual(target.mcVariant?.objectForKey("ZCROP") as? String, crop)
        }
    }

    func testCropAcrossDifferentGridsTransfersProjectionNotSourcePixelCoordinates() {
        let (sourceImage, source) = makeNativeCropVariant(width: 640, height: 480)
        let (targetImage, target) = makeNativeCropVariant(width: 1200, height: 800)
        source.mcVariant?.setObject("128;144;120;80", forKey: "ZCROP")
        defer { COUndoRedoManager.shared.clearHistory(for: target) }
        withExtendedLifetime((sourceImage, targetImage)) {
            let expected = VariantCanvasGeometry(for: source)
            var selection = COToolCheckboxState()
            selection.crop = true
            COAdjustmentApplicationService().apply(from: source, to: [target], state: selection)
            XCTAssertNil(target.mcVariant?.objectForKey("ZCROP"))
            XCTAssertEqual(VariantCanvasGeometry(for: target).cropRect, expected.cropRect)
            XCTAssertEqual(VariantCanvasGeometry(for: target).nativeOrientation, expected.nativeOrientation)
        }
    }

    func testLayersMasksAndRetouchingAreDeepCopiedWithFreshIdentity() throws {
        let source = makeVariant(properties: [:])
        let sourceLayer = VariantMagicBrushLayer(
            uuid: "source-layer",
            name: "Magic Retouch",
            type: .heal,
            context: source.managedObjectContext
        )
        sourceLayer.mask = [0, 0.5, 1, 0.25]
        sourceLayer.repairArrows = [RepairArrow(
            id: "source-arrow",
            source: CGPoint(x: 0.1, y: 0.2),
            destination: CGPoint(x: 0.3, y: 0.4),
            type: .heal,
            radius: 0.07,
            hardness: 0.65,
            opacity: 0.8
        )]
        sourceLayer.mcLayer = MCAdjLayer(dictionary: ["ZEXPOSURE": 0.75])
        sourceLayer.mcLayer?.layerKey = "source-model-layer"
        source.layers.append(sourceLayer)
        source.mcVariant?.layers = [sourceLayer.mcLayer!]

        let target = makeVariant(properties: [:])
        let oldTargetLayer = LayerBase(uuid: "old-target", name: "Old", type: .adjustment, context: nil)
        target.layers.append(oldTargetLayer)
        var selection = COToolCheckboxState()
        selection.layers = true

        COAdjustmentApplicationService().apply(from: source, to: [target], state: selection)

        let copied = try XCTUnwrap(target.layers.last as? VariantMagicBrushLayer)
        XCTAssertNotEqual(copied.uuid, sourceLayer.uuid)
        XCTAssertEqual(copied.mask ?? [], sourceLayer.mask ?? [])
        XCTAssertNotEqual(copied.repairArrows.first?.id, sourceLayer.repairArrows.first?.id)
        XCTAssertEqual(copied.repairArrows.first?.radius, 0.07)
        XCTAssertEqual(copied.repairArrows.first?.hardness, 0.65)
        XCTAssertEqual(copied.repairArrows.first?.opacity, 0.8)
        XCTAssertNotEqual(copied.mcLayer?.layerKey, sourceLayer.mcLayer?.layerKey)
        XCTAssertEqual(copied.mcLayer?.objectForKey("ZEXPOSURE") as? Double, 0.75)
        XCTAssertFalse(target.layers.contains(where: { $0.uuid == oldTargetLayer.uuid }))

        copied.mask?[0] = 1
        XCTAssertEqual(sourceLayer.mask?.first, 0)
    }

    func testLayerApplicationIsUndoableAsOneTransaction() {
        let source = makeVariant(properties: [:])
        source.layers.append(LayerBase(uuid: "source-local", name: "Copied", type: .adjustment, context: nil))
        let target = makeVariant(properties: [:])
        let manager = COUndoRedoManager.shared
        manager.clearHistory(for: target)
        var selection = COToolCheckboxState()
        selection.layers = true

        COAdjustmentApplicationService().apply(from: source, to: [target], state: selection)
        XCTAssertEqual(target.layers.map(\.name), ["Background", "Copied"])

        manager.undo(for: target)
        XCTAssertEqual(target.layers.map(\.name), ["Background"])
        manager.redo(for: target)
        XCTAssertEqual(target.layers.map(\.name), ["Background", "Copied"])
    }

    func testAnnotationsAreCopiedIndependentlyFromLayers() {
        let source = makeVariant(properties: [:])
        source.annotations.notes = [MCAnnotationsNote(
            id: "source-note",
            text: "Retouch here",
            position: CGPoint(x: 10, y: 20)
        )]
        let target = makeVariant(properties: [:])
        target.annotations.lines = [MCAnnotationsLine(
            id: "old-line",
            points: [.zero, CGPoint(x: 1, y: 1)]
        )]
        var selection = COToolCheckboxState()
        selection.annotations = true

        COAdjustmentApplicationService().apply(from: source, to: [target], state: selection)

        XCTAssertEqual(target.annotations.notes.map(\.id), ["source-note"])
        XCTAssertTrue(target.annotations.lines.isEmpty)
        XCTAssertEqual(target.layers.count, 1)
    }

    func testAutoSelectDetectsDetailsLayersAndMetadataButLeavesCropOff() {
        let source = makeVariant(properties: [
            "ZNR_LUMINANCE": 35.0,
            "ZSTATUS_COPYRIGHTNOTICE": "Copyright",
            "ZCROP_X": 0.1
        ])
        let local = LayerBase(uuid: "masked", name: "Masked", type: .adjustment, context: nil)
        local.mask = [1]
        source.layers.append(local)
        source.annotations.lines = [MCAnnotationsLine(id: "line", points: [.zero])]
        let clipboard = COAdjustmentsClipboardController()

        clipboard.copy(from: source)

        XCTAssertTrue(clipboard.state.details)
        XCTAssertTrue(clipboard.state.layers)
        XCTAssertTrue(clipboard.state.metadata)
        XCTAssertTrue(clipboard.state.annotations)
        XCTAssertFalse(clipboard.state.crop)
    }

    private func makeNativeCropVariant(width: Int, height: Int) -> (ImageBase, VariantBase) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/clipboard-crop.nef", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": width, "ZHEIGHT": height])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        variant.mcVariant = MCVariant(dictionary: [:])
        return (image, variant)
    }

    private func makeVariant(properties: [String: Any]) -> VariantBase {
        let variant = VariantBase(
            variantUUID: UUID().uuidString,
            image: nil,
            context: ObjectContext()
        )
        variant.mcVariant = MCVariant(dictionary: properties)
        return variant
    }
}
