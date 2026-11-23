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
              let coveredPixels = NativeRepairReadback.RawRect.coverage(of: raster),
              let x = NativeSimpleClone.shift(from: arrow.sourceX, to: arrow.destinationX, scale: 1),
              let y = NativeSimpleClone.shift(from: arrow.sourceY, to: arrow.destinationY, scale: 1) else { return nil }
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
        self.coveredPixels = coveredPixels
        source = .init(xBits: arrow.sourceXBits, yBits: arrow.sourceYBits)
        destination = .init(xBits: arrow.destinationXBits, yBits: arrow.destinationYBits)
        shiftX = x; shiftY = y
    }
}

package enum NativeRepairRenderInput {
    case clone(NativeSingleRepairInput)
    case heal(NativeSingleRepairInput)
    case zonedHeal(NativeZonedHealInput)
    case unsupported

    var single: NativeSingleRepairInput? {
        switch self {
        case let .clone(input) where input.kind == .clone: return input
        case let .heal(input) where input.kind == .heal: return input
        default: return nil
        }
    }

    var raster: NativeMaskArchive.Raster? {
        if case let .zonedHeal(input) = self { return input.raster }
        return single?.raster
    }

    var requiresHealBasis: Bool {
        switch self {
        case .heal, .zonedHeal: return true
        default: return false
        }
    }

    package var isRenderable: Bool { raster != nil }
}

extension IC_ProcessSettings {
    var nativeRepairLayer: (input: NativeRepairRenderInput, opacity: Float)? {
        var repair: (NativeRepairRenderInput, Float)?
        for layer in localAdjustments where layer.isVisible && layer.opacity > 0 {
            // Inter-layer ordering (including legacy circles) is a separate
            // contract from the weighted candidates within one native Cover.
            if !layer.repairArrows.isEmpty { return nil }
            guard let native = layer.nativeRepair else { continue }
            guard native.isRenderable, repair == nil, layer.opacity <= 1 else { return nil }
            repair = (native, layer.opacity)
        }
        return repair
    }
}
