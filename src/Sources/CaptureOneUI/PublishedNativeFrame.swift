import AppCoreShared
import CoreGraphics
import Foundation
import ImageCore

/// The Viewer's published native frame identity: the developed repair frame
/// plus the render provenance the repair gestures validate their context
/// against (the source, the variant, the layer, the pose and the settings
/// that produced the pixels).
struct PublishedNativeFrame {
    let frame: RawImageEngine.NativeViewerFrame
    let generation: UInt64
    let image: ObjectIdentifier
    let variant: ObjectIdentifier
    let layer: ObjectIdentifier
    let documentGeneration: UUID
    let pose: GradientMaskViewportState
    let asset: NativeMaskAsset
    let settings: IC_ProcessSettings

    /// True when the frame is current for the given render request and
    /// depicts the given image, variant, document state and pose.
    func isCurrent(generation: UInt64,
                   image: ObjectIdentifier,
                   variant: ObjectIdentifier,
                   documentGeneration: UUID,
                   pose: GradientMaskViewportState) -> Bool {
        self.generation == generation
            && self.image == image
            && self.variant == variant
            && self.documentGeneration == documentGeneration
            && self.pose == pose
    }

    /// True when the frame already serves the given repair layer: the frame
    /// published for the freshly authored layer (the synchronous
    /// first-stroke frame). The develop renders every visible layer's Cover
    /// in layer order, so a frame current for the active repair layer needs
    /// no re-render on a pure selection change.
    func serves(layer: LayerBase?, generation: UInt64) -> Bool {
        guard let layer else { return false }
        return self.generation == generation
            && self.layer == ObjectIdentifier(layer)
            && asset == layer.nativeMaskAsset
    }

    /// THE SYNCHRONOUS FIRST-STROKE FRAME adoption (native parity: the
    /// original paints the first stroke on a freshly authored repair layer
    /// within the same press). The develop renders every visible layer's
    /// Cover in layer order, so the fresh EMPTY Cover leaves the displayed
    /// pixels untouched: the current frame serves the new layer verbatim
    /// once its identity is rebound (the new layer, its empty asset and
    /// the settings that now include the new layer).
    func reboundForFirstStroke(layer: LayerBase, asset: NativeMaskAsset,
                               settings: IC_ProcessSettings) -> PublishedNativeFrame {
        PublishedNativeFrame(frame: frame,
                             generation: generation,
                             image: image,
                             variant: variant,
                             layer: ObjectIdentifier(layer),
                             documentGeneration: documentGeneration,
                             pose: pose,
                             asset: asset,
                             settings: settings)
    }
}
