import Foundation

/// Immutable runtime/history ownership of native semantics, not just pixels.
/// Persistence and equality exclude unrelated roots and unreferenced blocks.
public struct NativeMaskAsset: Equatable {
    public enum Kind: Equatable {
        case composite
        case luma
        case cover(NativeMaskArchive.CoverMetadata)
    }

    public let id: UUID
    public let archive: NativeMaskArchive
    /// Raw drawing coverage for Cover, NOT its repair/GetCover render result.
    public let raster: NativeMaskArchive.Raster
    public let kind: Kind
    public let data: Data
    package let nativeRepair: NativeRepairRenderInput?
    public var coverMetadata: NativeMaskArchive.CoverMetadata? {
        if case let .cover(metadata) = kind { return metadata }
        return nil
    }

    /// The stored repair zone's per-arrow ownership boxes - [left, right,
    /// top, bottom] in raw top-down pixels - the mode-101 analysis input
    /// (the deferred Heal stroke's auto-source search).
    public func storedRepairZoneBoxes() -> [SIMD4<Int32>] {
        (try? archive.storedRepairZoneMap(for: id))?.boxes ?? []
    }

    public init(archive: NativeMaskArchive, id: UUID, maximumPixels: Int = 64 * 1024 * 1024) throws {
        let isolated = try archive.isolatingMask(id, maximumPixels: maximumPixels)
        if let cover = try isolated.coverMetadata(for: id) {
            kind = .cover(cover)
            raster = try isolated.coveredDrawingRaster(for: id, maximumPixels: maximumPixels)
            let map = try isolated.storedRepairZoneMap(for: id)
            if ((cover.type == 1 || cover.type == 2) && cover.arrows.isEmpty)
                || map?.tiles.allSatisfy({ $0 == nil }) == true {
                // Clear or Delete can leave an owned repair layer without
                // any contributors, even when its drawing contains residue.
                nativeRepair = nil
            } else if let repair = NativeSingleRepairInput(cover: cover, raster: raster, storedZone: map?.simpleZone) {
                nativeRepair = repair.kind == .clone ? .clone(repair) : .heal(repair)
            } else if let map, let repair = NativeZonedRepairInput(cover: cover, raster: raster, map: map) {
                nativeRepair = repair.kind == .clone ? .zonedClone(repair) : .zonedHeal(repair)
            } else {
                nativeRepair = .unsupported
            }
        } else if let composite = try isolated.compositeMask(for: id, maximumPixels: maximumPixels) {
            kind = .composite
            raster = try composite.rawRaster(maximumPixels: maximumPixels)
            nativeRepair = nil
        } else if let luma = try isolated.cachedLumaMask(for: id, maximumPixels: maximumPixels) {
            kind = .luma
            raster = luma.raster
            nativeRepair = nil
        } else {
            throw NativeMaskArchive.RasterError.unsupportedRaster
        }
        self.id = id
        self.archive = isolated
        data = isolated.serialized()
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.data == rhs.data
    }
}
