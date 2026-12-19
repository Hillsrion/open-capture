import Foundation
import CoreGraphics
import AppCoreShared
import DataCore
import ImageCore

/// UUIDs survive Undo and document reopening; they cannot identify an in-flight edit.
struct GradientMaskInteractionTarget {
    private weak var variant: VariantBase?
    private weak var layer: LayerBase?
    private weak var image: ImageBase?
    private let hadImage: Bool
    private let generation: UUID

    init(variant: VariantBase, layer: LayerBase) {
        self.variant = variant
        self.layer = layer
        image = variant.image
        hadImage = variant.image != nil
        generation = DataCoreManager.shared.databaseGeneration
    }

    func matches(_ current: VariantBase?) -> Bool {
        guard let variant, let layer else { return false }
        return current === variant && variant.activeLayer === layer && variant.image === image
            && (!hadImage || image != nil)
            && variant.isAlive && !variant.isReadOnly && layer.type == .adjustment
            && generation == DataCoreManager.shared.databaseGeneration
    }
}

/// A drag freezes its coordinate system. Changes cancel it rather than applying
/// an old source/viewer transform to newly displayed handles.
struct GradientMaskViewportState: Equatable {
    let sourceSize: CGSize
    let viewerSize: CGSize
    let zoom: Double
    let viewport: CGRect
    let geometry: [Double]
    let nativeOrientation: NativeRawCanvasGeometry.Orientation?
    let distortionProfile: LensDistortionProfile?
    let hideDistortedAreas: Bool

    init(settings: IC_ProcessSettings, sourceSize: CGSize, viewerSize: CGSize,
         zoom: Double, viewport: CGRect) {
        self.sourceSize = sourceSize
        self.viewerSize = viewerSize
        self.zoom = zoom
        self.viewport = viewport
        let g = settings.geometry
        nativeOrientation = g.nativeCanvasOrientation
        distortionProfile = settings.lensCorrection.distortionProfile
        hideDistortedAreas = settings.lensCorrection.hideDistortedAreas
        geometry = [g.rotation, Double(g.cropRect.minX), Double(g.cropRect.minY),
                    Double(g.cropRect.width), Double(g.cropRect.height),
                    settings.flipHorizontal ? 1 : 0, settings.flipVertical ? 1 : 0,
                    Double(g.keystoneTiltX), Double(g.keystoneTiltY), Double(g.keystoneAmount),
                    Double(g.keystoneAspect), Double(g.keystoneSkew), Double(g.keystoneFocalLength),
                    Double(settings.lensCorrection.distortion)]
    }
}
