import DataCore
import Foundation
import ImageCore

/// Optimistic context for an operation that will reconcile the complete local
/// stack. Revalidate SQL INSIDE the write transaction and native roots against
/// the descriptor-bound file read used to prepare publication.
public struct LayerStackPersistenceExpectation {
    private let uuid: String
    private let variantRow: [String: Any]
    private let rows: [[String: Any]]
    private let metadata: [String: Any]
    private let roots: [UUID: Data]

    static func capture(for variant: VariantBase) throws -> Self? {
        guard variant.hasLoadedPersistedLayers else { return nil }
        let reader = DataCoreManager.shared.reader()
        let state = try read(uuid: variant.variantUUID, reader: reader)
        let reserved = Set(["ZDEFAULTLAYER", "ZADJUSTMENTLAYER", "ZCOMBINEDSETTINGS"].compactMap { state.0[$0] as? Int })
        let localRows = state.1.filter { !reserved.contains($0["Z_PK"] as? Int ?? 0) }
        let locals = variant.layers.filter { $0.type != .background }
        guard locals.count == localRows.count else { throw failure() }
        for (index, pair) in zip(locals, localRows).enumerated() {
            let (layer, row) = pair
            let stored = (row["ZOPACITY"] as? NSNumber)?.doubleValue ?? 100
            let opacity = Float(min(max(stored / 100, 0), 1))
            let sqlBinding = row["ZMASKUUID"] as? String
            guard row["ZMASKUUID"] == nil || row["ZMASKUUID"] is NSNull || sqlBinding != nil else { throw failure() }
            guard layer.databaseRowID == (row["Z_PK"] as? Int).map(Int64.init),
                  sameBinding(layer.maskUUID, sqlBinding),
                  layer.opacity == opacity, layer.isVisible == ((row["ZENABLED"] as? Int ?? 1) != 0),
                  layer.name == (row["ZNAME"] as? String ?? "Layer \(index + 1)") else {
                throw failure()
            }
        }
        let archive = try LayerMaskPersistence.committedArchive(for: variant)
        var roots: [UUID: Data] = [:]
        for layer in locals where layer.mask != nil || layer.nativeMaskAsset != nil || layer.linearGradient != nil || layer.radialGradient != nil {
            guard let id = layer.maskUUID.flatMap(UUID.init(uuidString:)) else { throw failure() }
            let owned = try archive.isolatingMask(id)
            if let asset = layer.nativeMaskAsset {
                guard owned.serialized() == asset.data else { throw failure() }
            } else {
                let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
                guard try owned.raster(for: id).pixels.map({ Float($0) / 255 }) == layer.mask,
                      try owned.proceduralParameters(for: id) == GradientMaskGeometry.parameters(for: layer, dimensions: size) else {
                    throw failure()
                }
            }
            roots[id] = owned.serialized()
        }
        return Self(uuid: variant.variantUUID, variantRow: state.0, rows: state.1, metadata: state.2, roots: roots)
    }

    func validateSQL(reader: DatabaseReader) throws {
        let current = try Self.read(uuid: uuid, reader: reader)
        guard NSDictionary(dictionary: variantRow).isEqual(to: current.0),
              rows.count == current.1.count,
              zip(rows, current.1).allSatisfy({ NSDictionary(dictionary: $0.0).isEqual(to: $0.1) }),
              NSDictionary(dictionary: metadata).isEqual(to: current.2) else { throw Self.failure() }
    }

    func validateNativeRoots(in archive: NativeMaskArchive?) throws {
        guard let archive else { if roots.isEmpty { return }; throw Self.failure() }
        for (id, bytes) in roots {
            guard try archive.isolatingMask(id).serialized() == bytes else { throw Self.failure() }
        }
    }

    private static func read(uuid: String, reader: DatabaseReader) throws -> ([String: Any], [[String: Any]], [String: Any]) {
        let row = try reader.fetchVariantRow(uuid: uuid)
        guard row["Z_PK"] as? Int != nil else { throw failure() }
        let rows = try reader.fetchVariantLayerRows(variantUUID: uuid)
        return (row, rows, try reader.fetchVariantMetadata(uuid: uuid))
    }

    private static func failure() -> NSError {
        NSError(domain: "NativeMaskPersistence", code: 1, userInfo: [NSLocalizedDescriptionKey:
            "The persisted layer stack changed or has unpublished edits; save/reload it before editing native vectors."])
    }

    private static func sameBinding(_ left: String?, _ right: String?) -> Bool {
        if let a = left.flatMap(UUID.init(uuidString:)), let b = right.flatMap(UUID.init(uuidString:)) { return a == b }
        // Two different invalid strings are not both "no binding". Keep opaque
        // references intact even when their mask cannot currently be loaded.
        return left == right
    }
}
