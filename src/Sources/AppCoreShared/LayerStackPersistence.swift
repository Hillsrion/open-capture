import DataCore
import Foundation
import ImageCore

/// Synchronizes the editable local-layer stack with ZVARIANTLAYER.
public enum LayerStackPersistence {
    package static func saveScalarAdjustments(_ values: [String: Double], localValues: [String: Double] = [:],
                                              whiteBalance: String? = nil, inputProfile: String? = nil,
                                              filmCurve: String? = nil, on variant: VariantBase) throws {
        guard let previous = variant.nativeScalarAdjustments else { return }
        var state = previous
        state.set(values)
        if let whiteBalance { state.setWhiteBalance(whiteBalance) }
        state.setBaseCharacteristics(profile: inputProfile, filmCurve: filmCurve)
        let layer = variant.activeLayer.flatMap { $0.type == .adjustment ? $0 : nil }
        let previousLocal = layer?.nativeLocalAdjustments
        var fields = previousLocal ?? [:]
        for (key, value) in localValues where NativeLocalAdjustments.columns[key] != nil && value.isFinite {
            fields[key] = NSNumber(value: value).stringValue
        }
        let changesLocal = layer != nil && !NativeLocalAdjustments.changedKeys(from: previousLocal ?? [:], to: fields).isEmpty
        guard state != previous || changesLocal || variant.portraitPersistence?.changed(on: variant) == true else { return }
        if changesLocal { layer?.nativeLocalAdjustments = fields }
        do {
            try saveScalarState(state, on: variant)
        } catch {
            if changesLocal { layer?.nativeLocalAdjustments = previousLocal }
            throw error
        }
    }

    static func saveScalarState(_ state: NativeScalarAdjustments, on variant: VariantBase) throws {
        let previous = variant.nativeScalarAdjustments
        variant.nativeScalarAdjustments = state
        do {
            guard try synchronize(variant) else {
                throw NSError(domain: "NativeAdjustmentPersistence", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "The variant no longer belongs to the open document."])
            }
        } catch {
            variant.nativeScalarAdjustments = previous
            throw error
        }
    }

    /// Returns false for detached variants that do not belong to the active document.
    @discardableResult
    public static func synchronize(_ variant: VariantBase, canonicalizingDrawingLayers: Set<String> = [],
                                   rasterizingDrawingLayers: Set<String> = [], cleaningAIMetadataLayers: Set<String> = [],
                                   nativePrimitiveReplacements: [String: NativeMaskArchive] = [:],
                                   expectedStack: LayerStackPersistenceExpectation? = nil) throws -> Bool {
        try DataCoreManager.shared.withAdjustmentDatabase { database in
            try synchronizeLocked(variant, database: database, canonicalizingDrawingLayers: canonicalizingDrawingLayers,
                                  rasterizingDrawingLayers: rasterizingDrawingLayers,
                                  cleaningAIMetadataLayers: cleaningAIMetadataLayers,
                                  nativePrimitiveReplacements: nativePrimitiveReplacements, expectedStack: expectedStack)
        }
    }

    private static func synchronizeLocked(_ variant: VariantBase, database: OpaquePointer,
                                          canonicalizingDrawingLayers: Set<String>, rasterizingDrawingLayers: Set<String>,
                                          cleaningAIMetadataLayers: Set<String>,
                                          nativePrimitiveReplacements: [String: NativeMaskArchive],
                                          expectedStack: LayerStackPersistenceExpectation?) throws -> Bool {
        guard variant.hasLoadedPersistedLayers,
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
        let documentType = DataCoreManager.shared.documentType.map(Int.init)
        let hasFileChanges = hasMasks || LayerMaskPersistence.usesSessionSettings(variant, documentType: documentType)
        let hasAdjustmentChanges = variant.nativeScalarAdjustments != variant.savedNativeScalarAdjustments
        let localFields = locals.map { layer in
            layer.nativeLocalAdjustments ?? NativeLocalAdjustments.fields(from: layer.mcLayer?.properties ?? [:])
        }
        var localUpdates: [Int: [String: Any]] = [:]
        var localKeys: [String: Set<String>] = [:]
        for (index, layer) in locals.enumerated() {
            let saved = variant.savedLocalAdjustments[layer.id]?.fields ?? [:]
            let keys = NativeLocalAdjustments.changedKeys(from: saved, to: localFields[index])
            if !keys.isEmpty {
                localKeys[layer.id] = keys
                localUpdates[index] = NativeLocalAdjustments.databaseValues(for: keys, in: localFields[index])
            }
        }
        var portrait = variant.portraitPersistence
        if hasFileChanges || hasAdjustmentChanges || !localUpdates.isEmpty || portrait?.changed(on: variant) == true {
            try writer.requireIndependentTransaction()
        }
        var plan: LayerMaskPersistence.Plan?
        var recovery: AdjustmentRecovery?
        let rowIDs: [Int64]
        do {
            rowIDs = try writer.performTransaction {
                let reader = DataCoreManager.shared.reader()
                try expectedStack?.validateSQL(reader: reader)
                if !localUpdates.isEmpty {
                    let rows = try reader.fetchVariantLayerRows(variantUUID: variant.variantUUID)
                    for index in localUpdates.keys {
                        guard let saved = variant.savedLocalAdjustments[locals[index].id] else { continue }
                        guard let row = rows.first(where: { ($0["Z_PK"] as? Int).map(Int64.init) == saved.rowID }),
                              NativeLocalAdjustments.changedKeys(from: saved.fields, to: NativeLocalAdjustments.fields(from: row)).isEmpty else {
                            throw NSError(domain: "NativeAdjustmentPersistence", code: 1,
                                          userInfo: [NSLocalizedDescriptionKey: "The local layer's adjustments changed on disk."])
                        }
                    }
                }
                var previousAdjustments: NativeScalarAdjustments?
                var adjustmentUpdates: [Int: [String: Any]] = [:]
                if hasAdjustmentChanges, let current = variant.nativeScalarAdjustments {
                    guard let saved = variant.savedNativeScalarAdjustments,
                          let prior = try NativeScalarAdjustments.read(for: variant, reader: reader),
                          current.hasSameRows(as: prior), saved.hasSameRows(as: prior),
                          prior.defaults.fields == saved.defaults.fields, prior.updates(from: saved).isEmpty else {
                        throw NSError(domain: "NativeAdjustmentPersistence", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: "The variant’s adjustment stack changed on disk."])
                    }
                    adjustmentUpdates = current.updates(from: prior)
                    if !adjustmentUpdates.isEmpty { previousAdjustments = prior }
                }
                var lcc: LCCAdjustment?
                var profileFile: NativeMaskFileUpdate?
                if let previousAdjustments, let current = variant.nativeScalarAdjustments,
                   LCCAdjustment.changed(current, from: previousAdjustments) {
                    guard let database = DataCoreManager.shared.documentURL, variant.persistedDocumentURL == database.standardizedFileURL,
                          let original = variant.image?.maskingImageURL,
                          documentType != 0 || LayerMaskPersistence.usesSessionSettings(variant, documentType: documentType) else {
                        throw NSError(domain: "LCCAdjustment", code: 2, userInfo: [
                            NSLocalizedDescriptionKey: "The LCC profile destination is offline."])
                    }
                    lcc = try LCCAdjustment.current(on: variant)
                    guard lcc?.id == current.effectiveValue(for: "LccID") else {
                        throw NSError(domain: "LCCAdjustment", code: 3, userInfo: [
                            NSLocalizedDescriptionKey: "The profile and the variant's LCC settings disagree."])
                    }
                    profileFile = try lcc?.stage(original: original, database: database, type: documentType, writer: writer)
                }
                if hasFileChanges {
                    guard let databaseURL = DataCoreManager.shared.documentURL else {
                        throw NSError(domain: "NativeMaskPersistence", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: "Native mask saving requires the active document path."])
                    }
                    plan = try LayerMaskPersistence.prepare(variant: variant, locals: locals,
                                                           reader: reader, writer: writer, databaseURL: databaseURL,
                                                           documentType: documentType,
                                                           canonicalizingDrawingLayers: canonicalizingDrawingLayers,
                                                           rasterizingDrawingLayers: rasterizingDrawingLayers,
                                                           cleaningAIMetadataLayers: cleaningAIMetadataLayers,
                                                           nativePrimitiveReplacements: nativePrimitiveReplacements,
                                                           expectedStack: expectedStack,
                                                           previousAdjustments: previousAdjustments, localAdjustmentKeys: localKeys, lcc: lcc)
                }
                if let profileFile {
                    plan = .init(bindings: plan?.bindings ?? [], files: [profileFile] + (plan?.files ?? []),
                                 catalogStem: plan?.catalogStem, marksVariantModified: plan?.marksVariantModified ?? false)
                }
                if let file = try portrait?.stage(variant) {
                    plan = .init(bindings: plan?.bindings ?? [], files: (plan?.files ?? []) + [file],
                                 catalogStem: plan?.catalogStem, marksVariantModified: plan?.marksVariantModified ?? false)
                }
                if let plan, !plan.files.isEmpty {
                    recovery = try AdjustmentRecovery(database: database, variant: variant.variantUUID,
                                                       files: plan.files.map { try $0.publication() })
                    try plan.publish()
                }
                if !adjustmentUpdates.isEmpty {
                    try writer.updateScalarAdjustmentLayers(variantUUID: variant.variantUUID, updates: adjustmentUpdates)
                }
                let bindings = Dictionary(uniqueKeysWithValues: (plan?.bindings ?? []).map { ($0.layer.id, $0.id) })
                let records = locals.enumerated().map { index, layer in LocalLayerRecord(
                rowID: variant.savedLocalAdjustments[layer.id]?.rowID
                    ?? (layer.nativeLocalAdjustments == nil ? layer.databaseRowID : nil),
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
                                                         isModified: variant.isModified || plan?.marksVariantModified == true,
                                                         adjustmentUpdates: localUpdates)
            }
        } catch {
            do { try plan?.rollback() } catch let rollbackError {
                throw NSError(domain: "NativeMaskPersistence", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "Layer save failed and the mask backup needs recovery: \(rollbackError.localizedDescription)",
                    NSUnderlyingErrorKey: error
                ])
            }
            recovery?.finish()
            throw error
        }
        plan?.files.forEach { $0.finish() }
        recovery?.finish()
        variant.portraitPersistence = portrait
        variant.savedNativeScalarAdjustments = variant.nativeScalarAdjustments
        if let stem = plan?.catalogStem { variant.image?.mcImage?.settings["ZSIDECARPATH"] = stem }
        // Allocation/type-only changes are real image edits even when coverage
        // is identical. Publish their dirty flag in SQL, but mutate the runtime
        // flag only AFTER success so a failed save leaves a clean variant clean.
        if plan?.marksVariantModified == true { variant.isModified = true }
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
        var savedLocals: [String: NativeLocalAdjustments.Saved] = [:]
        for (index, layer) in locals.enumerated() {
            let rowID = rowIDs[index]
            layer.databaseRowID = rowID
            layer.nativeLocalAdjustments = localFields[index]
            savedLocals[layer.id] = .init(rowID: rowID, fields: localFields[index])
            if layer.mcLayer == nil { layer.mcLayer = MCAdjLayer(dictionary: [:]) }
            layer.mcLayer?.layerKey = String(rowID)
            layer.mcLayer?.setObject(layer.name, forKey: "ZNAME")
            layer.mcLayer?.setObject(Double(layer.opacity * 100), forKey: "ZOPACITY")
            layer.mcLayer?.setObject(layer.isVisible ? 1 : 0, forKey: "ZENABLED")
            layer.mcLayer?.setObject(layer.maskUUID, forKey: "ZMASKUUID")
        }
        variant.savedLocalAdjustments = savedLocals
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
