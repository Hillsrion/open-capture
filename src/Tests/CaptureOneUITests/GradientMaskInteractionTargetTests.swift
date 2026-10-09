import XCTest
import AppCoreShared
import DataCore
import ImageCore
@testable import CaptureOneUI

final class GradientMaskInteractionTargetTests: XCTestCase {
    func testSameUUIDDoesNotPermitReplacementVariantLayerOrImageToReceiveAnOldDrag() {
        let (variant, layer) = makeVariant()
        let target = GradientMaskInteractionTarget(variant: variant, layer: layer)
        XCTAssertTrue(target.matches(variant))
        let replacement = VariantBase(variantUUID: variant.variantUUID, image: variant.image, context: nil)
        replacement.layers = [layer]
        replacement.activeLayerIndex = 0
        XCTAssertFalse(target.matches(replacement))
        let newLayer = LayerBase(uuid: layer.uuid, name: layer.name, context: nil)
        variant.layers = [newLayer]
        XCTAssertFalse(target.matches(variant))
        variant.layers = [layer]
        let imageID = variant.image!.imageUUID
        variant.image = ImageBase(imageUUID: imageID, path: "/tmp/gradient-target.raw", context: nil)
        XCTAssertFalse(target.matches(variant))
        variant.image = nil
        XCTAssertFalse(target.matches(variant))
    }

    func testDocumentGenerationAndEditableStateInvalidateTheTarget() {
        let (variant, layer) = makeVariant()
        let target = GradientMaskInteractionTarget(variant: variant, layer: layer)
        variant.isReadOnly = true
        XCTAssertFalse(target.matches(variant))
        variant.isReadOnly = false
        variant.isAlive = false
        XCTAssertFalse(target.matches(variant))
        variant.isAlive = true
        layer.type = .heal
        XCTAssertFalse(target.matches(variant))
        layer.type = .adjustment
        XCTAssertTrue(target.matches(variant))
        DataCoreManager.shared.closeDatabase()
        XCTAssertFalse(target.matches(variant))
    }

    func testLosingTheOriginalImageDoesNotTurnItsWeakReferenceIntoAMatchingNilImage() {
        let (variant, layer) = makeVariant()
        let target = GradientMaskInteractionTarget(variant: variant, layer: layer)
        variant.image = nil
        XCTAssertFalse(target.matches(variant))
    }

    func testViewportSnapshotDetectsZoomPanResizeSourceAndEveryMappingInput() {
        let settings = IC_ProcessSettings()
        func state(_ settings: IC_ProcessSettings = IC_ProcessSettings(), zoom: Double = 1,
                   source: CGSize = CGSize(width: 6000, height: 4000),
                   viewer: CGSize = CGSize(width: 1100, height: 760),
                   viewport: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> GradientMaskViewportState {
            .init(settings: settings, sourceSize: source, viewerSize: viewer, zoom: zoom, viewport: viewport)
        }
        let initial = state(settings)
        XCTAssertEqual(initial, state(settings))
        XCTAssertNotEqual(initial, state(settings, zoom: 2))
        XCTAssertNotEqual(initial, state(settings, source: CGSize(width: 4000, height: 6000)))
        XCTAssertNotEqual(initial, state(settings, viewer: CGSize(width: 1000, height: 760)))
        XCTAssertNotEqual(initial, state(settings, viewport: CGRect(x: 0.1, y: 0, width: 1, height: 1)))
        let changes: [(inout IC_ProcessSettings) -> Void] = [
            { $0.geometry.rotation = 30 }, { $0.geometry.cropRect = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6) },
            { $0.flipHorizontal = true }, { $0.flipVertical = true },
            { $0.geometry.keystoneTiltX = 7 }, { $0.geometry.keystoneTiltY = -9 },
            { $0.geometry.keystoneAmount = 50 }, { $0.geometry.keystoneAspect = 3 },
            { $0.geometry.keystoneSkew = 4 }, { $0.geometry.keystoneFocalLength = 50 }
        ]
        for change in changes {
            var changed = settings
            change(&changed)
            XCTAssertNotEqual(initial, state(changed))
        }
        var unrelated = settings
        unrelated.exposure = 2
        XCTAssertEqual(initial, state(unrelated))
    }

    private func makeVariant() -> (VariantBase, LayerBase) {
        let image = ImageBase(imageUUID: UUID().uuidString, path: "/tmp/gradient-target.raw", context: nil)
        let variant = VariantBase(variantUUID: UUID().uuidString, image: image, context: nil)
        let layer = LayerBase(uuid: UUID().uuidString, name: "Gradient", context: nil)
        variant.layers = [layer]
        variant.activeLayerIndex = 0
        return (variant, layer)
    }
}
