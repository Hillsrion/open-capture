import DataCore
import Foundation
import ImageCore

/// Synchronizes the editable local-layer stack with ZVARIANTLAYER.
public enum LayerStackPersistence {
    /// Returns false for detached variants that do not belong to the active document.
    @discardableResult
    public static func synchronize(_ variant: VariantBase, canonicalizingDrawingLayers: Set<String> = [],
                                   rasterizingDrawingLayers: Set<String> = [], cleaningAIMetadataLayers: Set<String> = [],
                                   nativePrimitiveReplacements: [String: NativeMaskArchive] = [:],
                                   expectedStack: LayerStackPersistenceExpectation? = nil) throws -> Bool {
        guard variant.hasLoadedPersistedLayers,
              DataCoreManager.shared.db != nil,
              try DataCoreManager.shared.reader().containsVariant(uuid: variant.variantUUID) else {
            return false
        }
        let locals = variant.layers.filter { $0.type != .background }
        guard Set(locals.map(\.id)).count == locals.count else {
            throw NSError(domain: "NativeMaskPersistence", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Local layers must have distinct runtime identities."])
        }
        guard Set(nativePrimitiveReplacements.keys).isSubset(of: Set(locals.map(\.id))) else {
            throw NSError(domain: "NativeMaskPersistence", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "A native mask replacement has no local layer owner."])
        }
        let writer = DataCoreManager.shared.writer()
        let hasMasks = !nativePrimitiveReplacements.isEmpty || locals.contains {
            $0.mask != nil || $0.linearGradient != nil || $0.radialGradient != nil || $0.nativeMaskAsset != nil
        }
        if hasMasks { try writer.requireIndependentTransaction() }
        var plan: LayerMaskPersistence.Plan?
        let rowIDs: [Int64]
        do {
            rowIDs = try writer.performTransaction {
                try expectedStack?.validateSQL(reader: DataCoreManager.shared.reader())
                if hasMasks {
                    guard let databaseURL = DataCoreManager.shared.documentURL else {
                        throw NSError(domain: "NativeMaskPersistence", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: "Native mask saving requires the active document path."])
                    }
                    plan = try LayerMaskPersistence.prepare(variant: variant, locals: locals,
                                                           reader: DataCoreManager.shared.reader(), databaseURL: databaseURL,
                                                           documentType: DataCoreManager.shared.documentType.map(Int.init),
                                                           canonicalizingDrawingLayers: canonicalizingDrawingLayers,
                                                           rasterizingDrawingLayers: rasterizingDrawingLayers,
                                                           cleaningAIMetadataLayers: cleaningAIMetadataLayers,
                                                           nativePrimitiveReplacements: nativePrimitiveReplacements,
                                                           expectedStack: expectedStack)
                    try plan?.file?.publish()
                }
                let bindings = Dictionary(uniqueKeysWithValues: (plan?.bindings ?? []).map { ($0.layer.id, $0.id) })
                let records = locals.enumerated().map { index, layer in LocalLayerRecord(
                rowID: layer.databaseRowID,
                index: index,
                name: layer.name,
                opacity: Double(layer.opacity),
                isVisible: layer.isVisible,
                maskUUID: bindings[layer.id] ?? layer.maskUUID,
                selectPoint: layer.layerSelectPoint.map { point in
                    String(format: "%.6f;%.6f", point.x, point.y)
                }
                ) }
                return try writer.synchronizeLocalLayers(variantUUID: variant.variantUUID, layers: records,
                                                         isModified: variant.isModified || plan?.file != nil)
            }
        } catch {
            do { try plan?.file?.rollback() } catch let rollbackError {
                throw NSError(domain: "NativeMaskPersistence", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "Layer save failed and the mask backup needs recovery: \(rollbackError.localizedDescription)",
                    NSUnderlyingErrorKey: error
                ])
            }
            throw error
        }
        plan?.file?.finish()
        // Allocation/type-only changes are real image edits even when coverage
        // is identical. Publish their dirty flag in SQL, but mutate the runtime
        // flag only AFTER success so a failed save leaves a clean variant clean.
        if plan?.file != nil { variant.isModified = true }
        for binding in plan?.bindings ?? [] {
            binding.layer.maskUUID = binding.id
            if let asset = binding.asset, asset.coverMetadata != nil {
                binding.layer.setNativeMaskAsset(asset)
                continue
            }
            binding.layer.setMask(binding.raster.pixels.map { Float($0) / 255 },
                                  width: binding.raster.width, height: binding.raster.height)
            do {
                try GradientMaskGeometry.hydrate(binding.layer, parameters: binding.parameters)
                binding.layer.nativeMaskAsset = binding.asset
            } catch {
                // prepare validated geometry before publication. An unexpected UI
                // hydration failure cannot roll back already committed SQL/files.
                binding.layer.maskLoadingError = error.localizedDescription
            }
        }
        for (layer, rowID) in zip(locals, rowIDs) {
            layer.databaseRowID = rowID
            if layer.mcLayer == nil { layer.mcLayer = MCAdjLayer(dictionary: [:]) }
            layer.mcLayer?.layerKey = String(rowID)
            layer.mcLayer?.setObject(layer.name, forKey: "ZNAME")
            layer.mcLayer?.setObject(Double(layer.opacity * 100), forKey: "ZOPACITY")
            layer.mcLayer?.setObject(layer.isVisible ? 1 : 0, forKey: "ZENABLED")
            layer.mcLayer?.setObject(layer.maskUUID, forKey: "ZMASKUUID")
        }
        if let background = variant.layers.first(where: { $0.type == .background }), background.mcLayer == nil {
            background.mcLayer = MCAdjLayer(dictionary: variant.mcVariant?.properties ?? [:])
        }
        variant.mcVariant?.layers = variant.layers.compactMap(\.mcLayer)
        // The layer's point-select address now persists (ZLAYERSELECTPOINT, the
        // measured "x;y" form - see LayerBase.layerSelectPoint). Still open: face
        // masks stay BLOCKED on the compiled engine, cross-resolution masks need the
        // native resample law, and repair-arrow payloads stay PARKED on the spot
        // columns that the real Sarah document leaves empty (ZSPOTS has no
        // populated rows, so the payload layout is unverified).
        return true
    }
}
