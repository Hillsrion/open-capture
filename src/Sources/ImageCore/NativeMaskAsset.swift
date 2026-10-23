import Foundation

/// Immutable runtime/history ownership of a native graph, not just its pixels.
/// Persistence and equality exclude unrelated roots and unreferenced blocks.
public struct NativeMaskAsset: Equatable {
    public enum Kind: Equatable {
        case composite
        case luma
    }

    public let id: UUID
    public let archive: NativeMaskArchive
    public let raster: NativeMaskArchive.Raster
    public let kind: Kind
    public let data: Data

    public init(archive: NativeMaskArchive, id: UUID, maximumPixels: Int = 64 * 1024 * 1024) throws {
        let isolated = try archive.isolatingMask(id, maximumPixels: maximumPixels)
        if let composite = try isolated.compositeMask(for: id, maximumPixels: maximumPixels) {
            kind = .composite
            raster = try composite.rawRaster(maximumPixels: maximumPixels)
        } else if let luma = try isolated.cachedLumaMask(for: id, maximumPixels: maximumPixels) {
            kind = .luma
            raster = luma.raster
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
