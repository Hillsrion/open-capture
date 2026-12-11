import Foundation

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
              let arrow = cover.arrows.first, arrow.rawType == cover.type, arrow.canRenderPersistedRepair,
              let coveredPixels = NativeRepairReadback.RawRect.coverage(of: raster),
              let x = NativeSimpleClone.shift(from: arrow.sourceX, to: arrow.destinationX, scale: 1),
              let y = NativeSimpleClone.shift(from: arrow.sourceY, to: arrow.destinationY, scale: 1) else { return nil }
        if cover.type == 2 {
            guard let zone = storedZone ?? NativeRepairSimpleZone(drawing: raster),
                  zone.width == raster.width, zone.height == raster.height else { return nil }
            kind = .heal
            self.zone = zone
        } else {
            // A Clone with a stored map uses the zone compositor, even if
            // only one arrow survives a deletion.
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

    func placingSource(_ point: NativeCoverArrow.Point) -> Self? {
        guard let dx = NativeSimpleClone.shift(from: point.x, to: destination.x, scale: 1),
              let dy = NativeSimpleClone.shift(from: point.y, to: destination.y, scale: 1) else { return nil }
        return Self(copying: self, source: point, dx: dx, dy: dy)
    }

    /// The measured destination placement keeps the source bits; only the
    /// sampling shift re-anchors (NATIVE_REPAIR_DESTINATION_MOVE_NOTES.md).
    func placingDestination(_ point: NativeCoverArrow.Point) -> Self? {
        guard let dx = NativeSimpleClone.shift(from: source.x, to: point.x, scale: 1),
              let dy = NativeSimpleClone.shift(from: source.y, to: point.y, scale: 1) else { return nil }
        return Self(copying: self, destination: point, dx: dx, dy: dy)
    }

    private init(copying input: Self, source: NativeCoverArrow.Point, dx: Int32, dy: Int32) {
        kind = input.kind; raster = input.raster; coveredPixels = input.coveredPixels
        destination = input.destination; zone = input.zone
        self.source = source; shiftX = dx; shiftY = dy
    }

    private init(copying input: Self, destination: NativeCoverArrow.Point, dx: Int32, dy: Int32) {
        kind = input.kind; raster = input.raster; coveredPixels = input.coveredPixels
        source = input.source; zone = input.zone
        self.destination = destination; shiftX = dx; shiftY = dy
    }
}

package enum NativeRepairRenderInput {
    case clone(NativeSingleRepairInput)
    case heal(NativeSingleRepairInput)
    case zonedClone(NativeZonedRepairInput)
    case zonedHeal(NativeZonedRepairInput)
    case unsupported

    var single: NativeSingleRepairInput? {
        switch self {
        case let .clone(input) where input.kind == .clone: return input
        case let .heal(input) where input.kind == .heal: return input
        default: return nil
        }
    }

    var zoned: NativeZonedRepairInput? {
        switch self {
        case let .zonedClone(input), let .zonedHeal(input): return input
        default: return nil
        }
    }

    var raster: NativeMaskArchive.Raster? { zoned?.raster ?? single?.raster }

    var requiresHealBasis: Bool {
        switch self {
        case .heal: return true
        case let .zonedClone(input), let .zonedHeal(input): return input.requiresHealBasis
        default: return false
        }
    }

    package var isRenderable: Bool { raster != nil }
}

extension IC_ProcessSettings {
    /// The renderable native Covers of the visible layers, in original layer
    /// order. The original runs one CloneBlend over all layer slots in index
    /// order: every layer samples the immutable pre-repair source and blends
    /// into the accumulated output. A zero-opacity or hidden layer is inert
    /// and must not suppress the stack (measured multi-layer-dng golden).
    package var nativeRepairLayers: [(input: NativeRepairRenderInput, opacity: Float, owner: UUID?)] {
        var repairs: [(NativeRepairRenderInput, Float, UUID?)] = []
        for layer in localAdjustments where layer.isVisible && layer.opacity > 0 {
            // Inter-layer ordering (including legacy circles) is a separate
            // contract from the weighted candidates within one native Cover.
            if !layer.repairArrows.isEmpty { return [] }
            guard let native = layer.nativeRepair else { continue }
            guard native.isRenderable, layer.opacity <= 1 else { return [] }
            repairs.append((native, layer.opacity, layer.nativeRepairOwner))
        }
        return repairs
    }
}
