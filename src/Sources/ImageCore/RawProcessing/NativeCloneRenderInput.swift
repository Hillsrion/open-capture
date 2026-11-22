import CoreGraphics

/// The verified simple branch of a native Cover. This is not an adjustment
/// mask, nor a legacy repair circle; the persisted Gray8 samples are its alpha.
package struct NativeCloneRenderInput {
    // TODO: native tile/zone-map dispatch for widely scattered coverage.
    private static let maximumPatchPixels = 4 * 1024 * 1024
    let raster: NativeMaskArchive.Raster
    let coveredPixels: CGRect
    let shiftX: Int32
    let shiftY: Int32

    init?(cover: NativeMaskArchive.CoverMetadata, raster: NativeMaskArchive.Raster) {
        // NativeMaskAsset admits structured Hdr/Vec only, not a populated
        // analysis/zone map. CloneBlend's other branches are not simple Clone.
        guard cover.type == 1, cover.arrows.count == 1,
              let arrow = cover.arrows.first, arrow.rawType == 1, arrow.options & ~0x10 == 0,
              let x = NativeSimpleClone.shift(from: arrow.sourceX, to: arrow.destinationX, scale: 1),
              let y = NativeSimpleClone.shift(from: arrow.sourceY, to: arrow.destinationY, scale: 1) else { return nil }
        var left = raster.width, top = raster.height, right = 0, bottom = 0
        for (i, value) in raster.pixels.enumerated() where value != 0 {
            let x = i % raster.width, y = i / raster.width
            left = min(left, x); right = max(right, x + 1)
            top = min(top, y); bottom = max(bottom, y + 1)
        }
        guard right > left, bottom > top, (right - left) * (bottom - top) <= Self.maximumPatchPixels else { return nil }
        self.raster = raster
        coveredPixels = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        shiftX = x; shiftY = y
    }
}

package enum NativeRepairRenderInput {
    case clone(NativeCloneRenderInput)
    case unsupported
}

extension IC_ProcessSettings {
    var simpleNativeClone: (input: NativeCloneRenderInput, opacity: Float)? {
        var clone: (NativeCloneRenderInput, Float)?
        for layer in localAdjustments where layer.isVisible && layer.opacity > 0 {
            // Mixed repairs rely on native zone maps and overlap ordering.
            if !layer.repairArrows.isEmpty { return nil }
            guard let native = layer.nativeRepair else { continue }
            guard case .clone(let input) = native, clone == nil, layer.opacity <= 1 else { return nil }
            clone = (input, layer.opacity)
        }
        return clone
    }
}
