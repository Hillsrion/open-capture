import AppCoreShared
import AppKit
import DataCore
import ImageCore

/// A pick is only a raw point on this source and owned Cover, not a layer edit.
/// It can outlive a presentation (e.g. zoom), but cannot retarget to another
/// variant, layer, asset, file revision or document.
struct NativeRepairManualSource {
    private weak var variant: VariantBase?
    private weak var layer: LayerBase?
    private weak var image: ImageBase?
    private let frame: RawImageEngine.NativeViewerFrame
    private let documentGeneration: UUID
    let point: NativeCoverArrow.Point
    let asset: NativeMaskAsset

    init?(variant: VariantBase, layer: LayerBase, asset: NativeMaskAsset,
          frame: RawImageEngine.NativeViewerFrame, point: NativeCoverArrow.Point) {
        guard let image = variant.image, variant.isAlive, !variant.isReadOnly,
              variant.activeLayer === layer, layer.nativeMaskAsset == asset,
              frame.sourceURL.path == image.path, frame.isCurrentSource() else { return nil }
        self.variant = variant; self.layer = layer; self.image = image
        self.frame = frame; self.point = point; self.asset = asset
        documentGeneration = DataCoreManager.shared.databaseGeneration
    }

    func matches(variant: VariantBase, layer: LayerBase) -> Bool {
        self.variant === variant && self.layer === layer && variant.activeLayer === layer
            && variant.image === image && variant.image?.path == frame.sourceURL.path
            && variant.isAlive && !variant.isReadOnly && layer.nativeMaskAsset == asset
            && documentGeneration == DataCoreManager.shared.databaseGeneration && frame.isCurrentSource()
    }
}

struct NativeRepairSourcePickGesture {
    let generation: UInt64
    let viewport: GradientMaskViewportState
    let asset: NativeMaskAsset
    private var lastPoint: CGPoint
    private(set) var travel: CGFloat = 0

    init(generation: UInt64, viewport: GradientMaskViewportState, asset: NativeMaskAsset, start: CGPoint) {
        self.generation = generation; self.viewport = viewport; self.asset = asset
        lastPoint = start
    }

    static func isSourceModifier(_ flags: NSEvent.ModifierFlags) -> Bool {
        // VariantLABaseLayer click: masks 0xfffe0000 and compares exact Option.
        flags.rawValue & 0xfffe0000 == NSEvent.ModifierFlags.option.rawValue
    }

    /// SwiftUI shares the pointer recognizer with brushing. Never turn an
    /// Option drag (including an out-and-back drag) into a source click.
    mutating func advance(to point: CGPoint) -> Bool {
        travel += abs(point.x - lastPoint.x) + abs(point.y - lastPoint.y)
        lastPoint = point
        return travel.isFinite && travel <= 6
    }
}
