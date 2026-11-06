import AppCoreShared
import XCTest
@testable import CaptureOneUI

final class CropInteractionTests: XCTestCase {
    func testRepeatedRotationHandleEventsDoNotOverwriteReprojectedNativeCrop() throws {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/synthetic-crop.nef", context: nil)
        image.mcImage = MCImage(dictionary: ["ZWIDTH": 640, "ZHEIGHT": 480])
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        variant.mcVariant = MCVariant(dictionary: ["ZROTATION": 0, "ZCROP": "300;240;120;80"])
        let controller = AdjustmentToolController()
        controller.bind(to: variant)
        defer { controller.bind(to: nil); COUndoRedoManager.shared.clearHistory(for: variant) }

        let size = image.size
        let start = CGPoint(x: controller.cropRect.minX * size.width - 12,
                            y: controller.cropRect.minY * size.height - 12)
        let original = controller.cropRect
        var anchor = CGRect.zero
        var zone = CropRectHitboxCalculator.InteractionZone.none
        for angle in [15.0, 30, 45] {
            COCropController.shared.handleDrag(start: start, translation: CGSize(width: angle, height: 0), size: size,
                                              controller: controller, activeZone: &zone, startRect: &anchor)
            XCTAssertEqual(zone, .rotateTopLeft)
            controller.rotationAngle = angle
            controller.commitChanges(to: variant)
            XCTAssertNil(variant.mcVariant?.objectForKey("ZCROP_RECT"))
            XCTAssertEqual(controller.cropRect, VariantCanvasGeometry(for: variant).cropRect)
            XCTAssertNotEqual(controller.cropRect, original)
        }
    }
}
