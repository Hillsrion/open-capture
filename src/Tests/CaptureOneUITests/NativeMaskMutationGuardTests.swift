import AppCoreShared
import CoreGraphics
import ImageCore
import ImageIO
import XCTest
@testable import CaptureOneUI

@MainActor
final class NativeMaskMutationGuardTests: XCTestCase {
    private var imageURL: URL!

    override func setUpWithError() throws {
        imageURL = FileManager.default.temporaryDirectory.appendingPathComponent("NativeMaskGuard-\(UUID().uuidString).png")
        let bytes = [UInt8](repeating: 128, count: 8 * 8 * 4)
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        let image = try XCTUnwrap(CGImage(width: 8, height: 8, bitsPerComponent: 8, bitsPerPixel: 32,
                                        bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(imageURL as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    override func tearDownWithError() throws {
        AdjustmentToolController.shared.cancelGradientPreview()
        AdjustmentToolController.shared.bind(to: nil)
        BrushSettingsManager.shared.activeVariant = nil
        if let imageURL { try FileManager.default.removeItem(at: imageURL) }
    }

    func testLegacyRetouchCannotEditOwnedCoverOrRedirectItsSelection() throws {
        // Native Save64 zero-arrow Cover2, not a synthetic runtime repair.
        let data = Data(base64Encoded:
            "BFhDb27AQga+uv7KAAIEVFlQRcAAD0NhcHR1cmVPbmUgTWFza/4YA1ZFUgAAAgMA/gr//whNYXNrSW5mbwAiAANIZHIAIv8Y" +
            "AQAAAAMAAAACAAAADAAAAAAAAAAAAAAA/iH//wlNYXNrSW5kZXgAIv///wQAAAAACFVzZXJJbmZvACIABEluZm8AIiQxMTEx" +
            "MTExMS0xMTExLTQxMTEtODExMS0xMTExMTExMTExMTH+Lf//BE5hbWUAIgD+Cf5BR////whNYXNrVHlwZQAiBAAAAAD+Ef//" +
            "CUNvbXBQYXJhbQAi////EAEAAAAAAIA/AAAAAAAAAAD+IQNNYXAAAAIA//4K////BUNvdmVyACIA////A0hkcgAi/wwCAAAA" +
            "AgAAAAAAAAD+Ff4j/kNJ/kN8//8DQmxrACIA/wNIZHIAIv8QAAAAAAAAAAAAAAAAAAAAAP4Z//8DSWR4ACIA/ggDZGF0AAAA" +
            "/gj+N/5FbQ=="
        )!
        let asset = try NativeMaskAsset(archive: NativeMaskArchive(data: data),
            id: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!)
        let (_, variant, layer) = makeTarget(asset: asset)
        let legacy = LayerBase(uuid: "legacy", name: "Legacy Heal", type: .heal, context: nil)
        variant.layers.append(legacy)
        let controller = AdjustmentToolController.shared, manager = BrushSettingsManager.shared
        manager.activeVariant = variant
        let baseline = COUndoRedoManager.shared.stack(for: variant).currentItem?.id
        for tool in [CursorToolType.heal, .clone] { XCTAssertNil(manager.appropriateLayerForCursorTool(tool)) }
        controller.addRepairArrow(at: CGPoint(x: 0.5, y: 0.5), type: .heal)
        variant.addRepairArrow(source: .zero, destination: CGPoint(x: 0.5, y: 0.5), type: .heal)
        CORetouchBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), canvasSize: CGSize(width: 100, height: 100), mode: .heal)
        CORetouchBrushController.shared.handleMouseUp(at: CGPoint(x: 50, y: 50), canvasSize: CGSize(width: 100, height: 100), mode: .heal)
        XCTAssertTrue(layer.repairArrows.isEmpty)
        XCTAssertEqual(layer.nativeMaskAsset, asset)
        XCTAssertEqual(variant.activeLayerIndex, 0)
        XCTAssertEqual(variant.layers.count, 2)
        XCTAssertFalse(variant.isModified)
        XCTAssertEqual(COUndoRedoManager.shared.stack(for: variant).currentItem?.id, baseline)
        variant.activeLayerIndex = 1
        XCTAssertNil(manager.appropriateLayerForCursorTool(.heal))
        XCTAssertEqual(variant.activeLayerIndex, 1)
        variant.activeLayerIndex = 0

        // Even direct legacy state injection must not leak into either render
        // snapshot. A diagnostic string alone is not a capability boundary.
        let arrow = RepairArrow(source: CGPoint(x: 0.2, y: 0.3), destination: CGPoint(x: 0.5, y: 0.6), type: .heal)
        layer.repairArrows = [arrow]
        let owner = UUID()
        XCTAssertTrue(layer.setMaskPreview(Array(repeating: 1, count: 6), width: 3, height: 2, owner: owner))
        for previews in [false, true] {
            let config = VariantProcessSettingsBuilder.makeSettings(for: variant, includeMaskPreviews: previews).localAdjustments[0]
            XCTAssertTrue(config.repairArrows.isEmpty)
            XCTAssertNil(config.maskData)
            XCTAssertEqual(config.maskWidth, 0); XCTAssertEqual(config.maskHeight, 0)
        }
        controller.resetRetouching(); controller.autoPickSource(for: arrow)
        controller.beginRepairArrowEditing(); controller.repairArrowDidChange(); controller.endRepairArrowEditing()
        XCTAssertEqual(layer.repairArrows.count, 1)
        XCTAssertEqual(arrow.sourcePoint, CGPoint(x: 0.2, y: 0.3))
        XCTAssertFalse(variant.isModified)
        layer.clearMaskPreview(owner: owner)
    }

    func testNativeProducersRefuseBeforeHistorySelectionDirtyFlagOrPreview() throws {
        for asset in try assets() {
            let (image, variant, layer) = makeTarget(asset: asset)
            let drawing = LayerBase(uuid: UUID().uuidString, name: "Other drawing", context: nil)
            variant.layers.append(drawing)
            let history = COUndoRedoManager.shared.stack(for: variant)
            let baseline = history.currentItem?.id
            let pixels = layer.mask
            let controller = AdjustmentToolController.shared
            let manager = BrushSettingsManager.shared
            manager.activeVariant = variant

            // The standard brush now edits a compound's SELECTED component
            // (the measured native loop; CompoundBrushInteractionTests pins the
            // stroke). Here only the non-compound roots keep the flat refusal.
            let brushableCompound = asset.kind == .composite
            XCTAssertEqual(manager.supportsLegacyMaskBrush(in: variant), brushableCompound)
            for tool in [CursorToolType.drawMask, .eraseMask] {
                XCTAssertEqual(manager.appropriateLayerForCursorTool(tool) != nil, brushableCompound)
            }
            if !brushableCompound {
                for mode in [COStandardBrushController.BrushMode.draw, .erase] {
                    COStandardBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image,
                        canvasSize: CGSize(width: 100, height: 100), mode: mode)
                    COStandardBrushController.shared.handleMouseUp(to: variant)
                }
            }
            // The Magic Brush is likewise a measured PRODUCER on a
            // compound: the auto-mask family is refused on the root (the
            // 202 law), so the gesture strokes the selected drawing
            // component instead (MagicBrushCompoundTests pins the commit).
            // The cached-Luma root is a measured PRODUCER too (the
            // luma-deposit golden: the deposit converts the 257 into a
            // drawing at the COMMIT), but this previewless abort leaves
            // no history item, no dirty flag and no mutation - only the
            // cover keeps the flat refusal here.
            if !brushableCompound {
                COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 4, y: 4), in: image)
                COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: false)
            }
            // The gradient tool is now a measured PRODUCER on every native
            // asset in this fixture set: compounds take the update-or-add
            // dispatch and the flat Luma root composes into a compound
            // (GradientToolCompoundTests pins both). Its refusal scope here
            // is empty; the remaining producers below still refuse.
            controller.computeLumaRange(start: 0, end: 255, falloffStart: 0, falloffEnd: 255, radius: 0)
            controller.runSubjectMasking()
            // Refine/Feather is now a measured PRODUCER on a compound: the
            // session resolves its SELECTED component input
            // (selectedMaskForOperationClass 6/7, Main presentDialog) and
            // only Apply - gated by the rasterize alert for a gradient
            // selection - rewrites that child through the archive. Creating
            // and dismissing the session mutates nothing (the compound leg
            // of MaskRefinementSessionTests pins the Apply/Cancel law); the
            // flat cached-Luma root keeps the flat refusal here.
            if asset.kind == .composite {
                let session = try XCTUnwrap(MaskRefinementSession(variant: variant, layer: layer))
                session.cancel()
            } else {
                XCTAssertNil(MaskRefinementSession(variant: variant, layer: layer))
            }

            XCTAssertEqual(history.currentItem?.id, baseline)
            XCTAssertFalse(history.canUndo)
            XCTAssertFalse(variant.isModified)
            XCTAssertEqual(variant.layers.count, 2)
            XCTAssertTrue(variant.activeLayer === layer)
            XCTAssertEqual(layer.nativeMaskAsset, asset)
            XCTAssertEqual(layer.mask, pixels)
            XCTAssertNil(layer.maskPreviewOwner)
            XCTAssertFalse(COMagicBrushController.shared.isInteracting)
            XCTAssertNil(COMagicBrushController.shared.currentSelectionPreview)
        }
    }

    func testNativeFallbackIsNotSelectedAndDoesNotCreateAReplacementLayer() throws {
        for asset in try assets() {
            let (image, variant, native) = makeTarget(asset: asset)
            let background = LayerBase(uuid: UUID().uuidString, name: "Background", type: .background, context: nil)
            let drawing = LayerBase(uuid: UUID().uuidString, name: "Drawing", context: nil)
            variant.layers = [background, native, drawing]
            let manager = BrushSettingsManager.shared
            manager.activeVariant = variant
            for index in [0, 2] {
                variant.activeLayerIndex = index
                COUndoRedoManager.shared.clearHistory(for: variant)
                let history = COUndoRedoManager.shared.stack(for: variant)
                let baseline = history.currentItem?.id
                if index == 0 {
                    XCTAssertNil(manager.appropriateLayerForCursorTool(.drawMask))
                    COStandardBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image,
                        canvasSize: CGSize(width: 100, height: 100), mode: .draw)
                    COStandardBrushController.shared.handleMouseUp(to: variant)
                }
                COMagicBrushController.shared.handleMouseDown(at: CGPoint(x: 4, y: 4), in: image)
                COMagicBrushController.shared.handleMouseUp(to: variant, isErasing: true)
                // The measured resolution (switchToOrCreateAppropriateLayer
                // -> findAppropriateLayer -> setActiveLocalAdjustmentLayer)
                // REDIRECTS to the first adjustment-type layer when the
                // active layer is not one: from the background the magic
                // brush lands on the native layer (index 1). The redirected
                // compound takes the component path, the redirected luma
                // takes the commit-gated conversion (the luma-deposit
                // golden), and the redirected cover refuses - and this
                // previewless mouse-up commits nothing on every one of
                // them, leaving no history item at all.
                XCTAssertEqual(variant.activeLayerIndex, index == 0 ? 1 : index)
                XCTAssertEqual(variant.layers.count, 3)
                XCTAssertEqual(history.currentItem?.id, baseline)
                XCTAssertFalse(variant.isModified)
                XCTAssertFalse(COMagicBrushController.shared.isInteracting)
                XCTAssertNil(COMagicBrushController.shared.currentSelectionPreview)
            }
        }
    }

    func testNativeOperandsRejectCombineAndFeatureReplacementWithoutPartialEdits() throws {
        for asset in try assets() {
            let (_, variant, native) = makeTarget(asset: asset)
            native.mcLayer = MCAdjLayer(dictionary: [CORetouchFaceDetectionManager.featureRoleKey:
                CORetouchFaceDetectionManager.FeatureRole.faceSkin.rawValue])
            let drawing = LayerBase(uuid: UUID().uuidString, name: "Drawing", context: nil)
            drawing.setMask(Array(repeating: 1, count: 64), width: 8, height: 8)
            variant.layers.append(drawing)
            COUndoRedoManager.shared.clearHistory(for: variant)
            let history = COUndoRedoManager.shared.stack(for: variant)
            let baseline = history.currentItem?.id
            for createNew in [false, true] {
                for operation in [COBooleanMaskOperator.add, .intersect, .subtract] {
                    XCTAssertFalse(COMaskCompositionEngine.applyLegacyCombination(to: variant,
                        layerIDs: [native.id, drawing.id], operation: operation, createNewLayer: createNew))
                }
            }
            CORetouchFaceDetectionManager.shared.installFeatureLayers(for: variant, faces: [face])
            var completionCount: Int?
            CORetouchFaceDetectionManager.shared.runAIPortraitRetouch(for: variant) { completionCount = $0 }
            XCTAssertEqual(completionCount, 0)
            XCTAssertEqual(history.currentItem?.id, baseline)
            XCTAssertFalse(variant.isModified)
            XCTAssertEqual(variant.layers.count, 2)
            XCTAssertEqual(native.nativeMaskAsset, asset)
            XCTAssertEqual(drawing.mask, Array(repeating: Float(1), count: 64))
        }
    }

    func testRefineCallbacksRejectAnAssetAttachedAfterRequestWithIdenticalPixels() throws {
        for asset in try assets() {
            for applying in [false, true] {
                let (_, variant, layer) = makeTarget()
                layer.setMask(asset.raster.pixels.map { Float($0) / 255 }, width: 8, height: 8)
                let session = try XCTUnwrap(MaskRefinementSession(variant: variant, layer: layer))
                let request = try XCTUnwrap(session.request(mode: .feather, amount: 1, applying: applying, luminanceGuide: nil))
                layer.setNativeMaskAsset(asset, bindingIdentity: false)
                let history = COUndoRedoManager.shared.stack(for: variant)
                let baseline = history.currentItem?.id
                let pixels = layer.mask
                if applying {
                    XCTAssertEqual(session.apply(Array(repeating: 0, count: 64), for: request), false)
                } else {
                    XCTAssertFalse(session.showPreview(Array(repeating: 0, count: 64), for: request))
                }
                XCTAssertEqual(layer.nativeMaskAsset, asset)
                XCTAssertEqual(layer.mask, pixels)
                XCTAssertNil(layer.maskPreviewOwner)
                XCTAssertFalse(variant.isModified)
                XCTAssertEqual(history.currentItem?.id, baseline)
            }
        }
    }

    func testDrawingProducersRemainAvailable() throws {
        let (image, variant, layer) = makeTarget()
        let manager = BrushSettingsManager.shared
        manager.activeVariant = variant
        XCTAssertTrue(manager.supportsLegacyMaskBrush(in: variant))
        XCTAssertTrue(manager.appropriateLayerForCursorTool(.drawMask) === layer)
        let session = try XCTUnwrap(MaskRefinementSession(variant: variant, layer: layer))
        let request = try XCTUnwrap(session.request(mode: .feather, amount: 1, applying: false, luminanceGuide: nil))
        XCTAssertTrue(session.showPreview(Array(repeating: 1, count: 64), for: request))
        session.cancel()
        var settings = BrushSettings()
        settings.size = 20
        settings.hardness = 100
        settings.flow = 100
        settings.opacity = 100
        let oldSettings = manager.drawBrushSettings
        defer { manager.drawBrushSettings = oldSettings }
        manager.drawBrushSettings = settings
        COStandardBrushController.shared.handleMouseDown(at: CGPoint(x: 50, y: 50), in: image,
            canvasSize: CGSize(width: 100, height: 100), mode: .draw)
        COStandardBrushController.shared.handleMouseUp(to: variant)
        XCTAssertGreaterThan(layer.mask?.max() ?? 0, 0)
        XCTAssertTrue(try GradientMaskEditor.applyLinear(LinearGradientMask(start: .zero, end: CGPoint(x: 1, y: 1)), to: variant))
        XCTAssertTrue(COMaskCompositionEngine.applyLegacyCombination(to: variant, layerIDs: [layer.id],
            operation: .add, createNewLayer: true))
        XCTAssertEqual(variant.layers.count, 2)
        XCTAssertTrue(variant.layers.allSatisfy { $0.nativeMaskAsset == nil })
    }

    func testIndependentNewAIFeatureLayersDoNotReplaceOrBlockUnrelatedNativeAsset() throws {
        let asset = try XCTUnwrap(assets().first)
        let (_, variant, native) = makeTarget(asset: asset)
        CORetouchFaceDetectionManager.shared.installFeatureLayers(for: variant, faces: [face])
        XCTAssertGreaterThan(variant.layers.count, 1)
        XCTAssertTrue(variant.layers.first === native)
        XCTAssertEqual(native.nativeMaskAsset, asset)
        XCTAssertTrue(variant.layers.dropFirst().allSatisfy { $0.nativeMaskAsset == nil && $0.mask != nil })
    }

    private func makeTarget(asset: NativeMaskAsset? = nil) -> (ImageBase, VariantBase, VariantMagicBrushLayer) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: imageURL.path, context: nil)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: ObjectContext())
        variant.mcVariant = MCVariant(dictionary: [:])
        let layer = VariantMagicBrushLayer(uuid: UUID().uuidString, name: "Mask", type: .adjustment, context: nil)
        if let asset { layer.setNativeMaskAsset(asset) }
        else { layer.setMask(Array(repeating: 0, count: 64), width: 8, height: 8) }
        variant.layers = [layer]
        AdjustmentToolController.shared.bind(to: variant)
        COUndoRedoManager.shared.clearHistory(for: variant)
        variant.isModified = false
        return (image, variant, layer)
    }

    private func assets() throws -> [NativeMaskAsset] {
        let lumaID = UUID(), drawingID = UUID(), rootID = UUID()
        let raster = NativeMaskArchive.Raster(width: 8, height: 8, pixels: Array(repeating: 128, count: 64))
        let parameters = try NativeLumaRangeParameters(start: 64, end: 192, falloffStart: 0, falloffEnd: 255)
        var archive = try NativeMaskArchive.cachedLumaMasks([.init(id: lumaID, raster: raster, parameters: parameters)])
        let luma = try NativeMaskAsset(archive: archive, id: lumaID)
        archive = try archive.settingDrawingMask(.init(id: drawingID, raster: raster))
        archive = try archive.composingMask(rootID, components: [
            .init(sourceID: drawingID, id: UUID()),
            .init(sourceID: lumaID, id: UUID(), composition: try NativeMaskCompositionParameters(mode: .intersect))
        ])
        return [luma, try NativeMaskAsset(archive: archive, id: rootID)]
    }

    private var face: CORetouchFaceDetectionManager.FaceLandmarks {
        .init(faceRect: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8),
              leftEye: CGPoint(x: 0.3, y: 0.4), rightEye: CGPoint(x: 0.7, y: 0.4),
              nose: CGPoint(x: 0.5, y: 0.55), mouth: CGPoint(x: 0.5, y: 0.7), blemishes: [])
    }
}
