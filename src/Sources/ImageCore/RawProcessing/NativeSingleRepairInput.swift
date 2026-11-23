/// The supported single-Vec native Cover. Gray8 is its drawing, not an
/// adjustment mask or a synthetic repair circle.
package struct NativeSingleRepairInput {
    enum Kind { case clone, heal }
    let kind: Kind
    let raster: NativeMaskArchive.Raster
    let coveredPixels: NativeRepairReadback.RawRect
    let source, destination: NativeCoverArrow.Point
    let shiftX: Int32
    let shiftY: Int32
    let zone: NativeRepairSimpleZone?

    init?(cover: NativeMaskArchive.CoverMetadata, raster: NativeMaskArchive.Raster,
          storedZone: NativeRepairSimpleZone? = nil) {
        guard cover.type == 1 || cover.type == 2, cover.arrows.count == 1,
              cover.hasZoneMap == (storedZone != nil), cover.cachedGains.isEmpty || storedZone != nil,
              let arrow = cover.arrows.first, arrow.rawType == cover.type, arrow.options & ~0x10 == 0,
              (1...Int(Int32.max) / 2).contains(raster.width), (1...Int(Int32.max) / 2).contains(raster.height),
              raster.pixels.count == raster.width * raster.height,
              let x = NativeSimpleClone.shift(from: arrow.sourceX, to: arrow.destinationX, scale: 1),
              let y = NativeSimpleClone.shift(from: arrow.sourceY, to: arrow.destinationY, scale: 1) else { return nil }
        var left = raster.width, top = raster.height, right = 0, bottom = 0
        for (i, value) in raster.pixels.enumerated() where value != 0 {
            let x = i % raster.width, y = i / raster.width
            left = min(left, x); right = max(right, x + 1)
            top = min(top, y); bottom = max(bottom, y + 1)
        }
        guard right > left, bottom > top,
              (right - left) * (bottom - top) <= NativeRepairReadback.maximumPatchPixels else { return nil }
        if cover.type == 2 {
            guard let zone = storedZone ?? NativeRepairSimpleZone(drawing: raster),
                  zone.width == raster.width, zone.height == raster.height else { return nil }
            kind = .heal
            self.zone = zone
        } else {
            // TODO(native parity): obtain a saved zoned Clone render
            // reference before using the Heal blending branch for it.
            guard storedZone == nil else { return nil }
            kind = .clone
            zone = nil
        }
        self.raster = raster
        coveredPixels = .init(left: left, top: top, width: right - left, height: bottom - top)
        source = .init(xBits: arrow.sourceXBits, yBits: arrow.sourceYBits)
        destination = .init(xBits: arrow.destinationXBits, yBits: arrow.destinationYBits)
        shiftX = x; shiftY = y
    }
}

package enum NativeRepairRenderInput {
    case clone(NativeSingleRepairInput)
    case heal(NativeSingleRepairInput)
    case unsupported

    var single: NativeSingleRepairInput? {
        switch self {
        case let .clone(input) where input.kind == .clone: return input
        case let .heal(input) where input.kind == .heal: return input
        default: return nil
        }
    }

    package var isRenderable: Bool { single != nil }
}

extension IC_ProcessSettings {
    var simpleNativeRepair: (input: NativeSingleRepairInput, opacity: Float)? {
        var repair: (NativeSingleRepairInput, Float)?
        for layer in localAdjustments where layer.isVisible && layer.opacity > 0 {
            // Mixed repairs rely on native zone maps and overlap ordering.
            if !layer.repairArrows.isEmpty { return nil }
            guard let native = layer.nativeRepair else { continue }
            guard let input = native.single, repair == nil, layer.opacity <= 1 else { return nil }
            repair = (input, layer.opacity)
        }
        return repair
    }
}
