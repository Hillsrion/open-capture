import DataCore
import Foundation
import ImageCore

/// Prepares copy-on-write native mask roots before SQL can reference them.
/// Old roots remain available to other variants, retouching and Undo/Redo.
enum LayerMaskPersistence {
    struct Binding {
        let layer: LayerBase
        let id: String
        let raster: NativeMaskArchive.Raster
        let parameters: NativeMaskArchive.ProceduralParameters?
        var asset: NativeMaskAsset? = nil
    }
    struct Plan {
        let bindings: [Binding]
        let files: [NativeMaskFileUpdate]
        let catalogStem: String?
        let marksVariantModified: Bool

        func publish() throws {
            for file in files { try file.publish() }
        }

        func rollback() throws {
            var failure: Error?
            for file in files.reversed() {
                do { try file.rollback() } catch { failure = failure ?? error }
            }
            if let failure { throw failure }
        }
    }

    static func usesSessionSettings(_ variant: VariantBase, documentType: Int?) -> Bool {
        guard documentType == 0, let original = variant.image?.maskingImageURL else { return false }
        if original.pathExtension.lowercased() == "eip" || FileManager.default.fileExists(atPath: original.path) { return true }
        // The native session writer resolves the COS from the image path. An
        // existing settings sidecar remains writable with the original offline.
        return NativeImageSettings.settingsFolder(for: original) != nil
    }

    static func prepare(variant: VariantBase, locals: [LayerBase], reader: DatabaseReader, writer: DatabaseWriter,
                        databaseURL: URL, documentType: Int?, canonicalizingDrawingLayers: Set<String> = [],
                        rasterizingDrawingLayers: Set<String> = [], cleaningAIMetadataLayers: Set<String> = [],
                        nativePrimitiveReplacements: [String: NativeMaskArchive] = [:],
                        expectedStack: LayerStackPersistenceExpectation? = nil,
                        previousAdjustments: NativeScalarAdjustments? = nil,
                        localAdjustmentKeys: [String: Set<String>] = [:], lcc: LCCAdjustment? = nil) throws -> Plan {
        let sessionSettings = usesSessionSettings(variant, documentType: documentType)
        let needsMasks = !nativePrimitiveReplacements.isEmpty || locals.contains(where: {
            $0.mask != nil || $0.linearGradient != nil || $0.radialGradient != nil || $0.nativeMaskAsset != nil
        })
        let internalIDs = Set([variant.defaultLayerRowID, variant.adjustmentLayerRowID, variant.combinedSettingsRowID].map(Int.init))
        let rows = sessionSettings ? try NativeLocalAdjustments.rows(reader.fetchVariantLayerRows(variantUUID: variant.variantUUID),
                                                                     excluding: internalIDs) : []
        let stackChanged = sessionSettings && localStackChanged(locals, rows: rows)
        let adjustmentsChanged = sessionSettings && (previousAdjustments != nil || !localAdjustmentKeys.isEmpty)
        guard stackChanged || needsMasks || adjustmentsChanged else {
            return Plan(bindings: [], files: [], catalogStem: nil, marksVariantModified: false)
        }
        let location = try location(variant: variant, reader: reader, databaseURL: databaseURL,
                                    documentType: documentType, catalogWriter: writer, sessionSettings: sessionSettings)
        let file = try NativeMaskFileUpdate(location: location)
        var archive = try file.originalBytes.map(NativeMaskArchive.init(data:))
        if let legacy = location.fallbackFile, !file.needsCopy {
            let previous = try NativeMaskArchive(data: PersistedMaskLoader.read(legacy))
            for mask in previous.masks {
                guard let archive, archive.masks.contains(where: { $0.id == mask.id }),
                      try archive.isolatingMask(mask.id).serialized() == previous.isolatingMask(mask.id).serialized() else {
                    throw failure("The current session archive cannot preserve all roots from its previous Settings folder.")
                }
            }
        }
        try expectedStack?.validateNativeRoots(in: archive)
        var bindings: [Binding] = []
        var changed = false
        for layer in locals {
            guard layer.mask != nil || layer.linearGradient != nil || layer.radialGradient != nil || layer.nativeMaskAsset != nil
                    || nativePrimitiveReplacements[layer.id] != nil else { continue }
            let cover = layer.nativeMaskAsset?.coverMetadata
            guard layer.type == .adjustment || cover != nil else {
                // TODO(native parity): composite/face/clone/heal and differing
                // resolutions require separate native semantics, not flattening.
                throw failure("Only adjustment-layer masks have a proven native save format.")
            }
            let size: GradientMaskGeometry.Dimensions
            if let asset = layer.nativeMaskAsset, cover != nil {
                size = .init(width: asset.raster.width, height: asset.raster.height)
                let imageSize = variant.image?.size ?? .zero
                if imageSize != .zero, imageSize != CGSize(width: size.width, height: size.height) {
                    throw failure("Native Cover transfer requires the same source image grid.")
                }
            } else { size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image) }
            if let replacement = nativePrimitiveReplacements[layer.id] {
                // An explicit graph command may collapse to a primitive. Import
                // its exact cache/CompParam/Name instead of quantizing coverage
                // or copying metadata from the previous compound root.
                guard replacement.masks.count == 1, let sourceID = replacement.masks.first?.id,
                      layer.nativeMaskAsset == nil,
                      !canonicalizingDrawingLayers.contains(layer.id), !rasterizingDrawingLayers.contains(layer.id),
                      !cleaningAIMetadataLayers.contains(layer.id),
                      try replacement.compositeMask(for: sourceID) == nil,
                      try replacement.lumaRangeParameters(for: sourceID) == nil else {
                    throw failure("A primitive replacement must contain exactly one supported drawing or gradient.")
                }
                let parameters = try replacement.proceduralParameters(for: sourceID)
                let raster = try replacement.raster(for: sourceID)
                guard size.width == raster.width, size.height == raster.height,
                      layer.mask == raster.pixels.map({ Float($0) / 255 }),
                      try GradientMaskGeometry.parameters(for: layer, dimensions: size) == parameters else {
                    throw failure("Primitive replacement and runtime mask must describe the same source grid and geometry.")
                }
                if let parameters {
                    if parameters.kind == .linear { _ = try GradientMaskGeometry.linear(parameters, dimensions: size) }
                    if parameters.kind == .radial { _ = try GradientMaskGeometry.radial(parameters, dimensions: size) }
                }
                let imported: NativeMaskArchive.CloneResult
                if let current = archive { imported = try current.importingMask(from: replacement, id: sourceID) }
                else { imported = try replacement.cloningMaskIDs() }
                guard let id = imported.idMap[sourceID] else { throw failure("Primitive cloning did not return a binding.") }
                archive = imported.archive
                bindings.append(Binding(layer: layer, id: id.uuidString, raster: raster, parameters: parameters))
                changed = true
                continue
            }
            if let asset = layer.nativeMaskAsset {
                guard layer.nativeProceduralParameters == nil, layer.linearGradient == nil, layer.radialGradient == nil,
                      size.width == asset.raster.width, size.height == asset.raster.height,
                      (cover != nil ? layer.mask == nil && layer.maskWidth == 0 && layer.maskHeight == 0 && layer.repairArrows.isEmpty
                        : layer.mask == asset.raster.pixels.map({ Float($0) / 255 })) else {
                    throw failure("Native mask coverage and graph must describe the same source grid.")
                }
                // TODO(original selected-submask commands): Fill/Invert/Refine/
                // Rasterize must target the correct native component, not erase
                // the editable graph just because Gray8 coverage is available.
                guard !canonicalizingDrawingLayers.contains(layer.id), !rasterizingDrawingLayers.contains(layer.id),
                      !cleaningAIMetadataLayers.contains(layer.id) else {
                    throw failure("This operation needs a native component or Cover-aware target.")
                }
                if let current = archive, layer.maskUUID.flatMap(UUID.init(uuidString:)) == asset.id,
                   current.masks.contains(where: { $0.id == asset.id }),
                   try current.isolatingMask(asset.id).serialized() == asset.data {
                    // Opacity/visibility/settings saves and Undo/Redo reuse an
                    // existing immutable root, even if other pack roots changed.
                    // Equal exact compressed content was already validated by
                    // the asset; do not develop/rasterize it again on every save.
                    bindings.append(Binding(layer: layer, id: asset.id.uuidString, raster: asset.raster,
                                            parameters: nil, asset: asset))
                    continue
                }
                let installed: NativeMaskAsset
                if let current = archive {
                    let imported = try current.importingMask(from: asset.archive, id: asset.id)
                    guard let id = imported.idMap[asset.id] else { throw failure("Native root cloning did not return a binding.") }
                    archive = imported.archive
                    installed = try NativeMaskAsset(archive: imported.archive, id: id)
                } else {
                    let cloned = try asset.archive.cloningMaskIDs()
                    guard let id = cloned.idMap[asset.id] else { throw failure("Native root cloning did not return a binding.") }
                    archive = cloned.archive
                    installed = try NativeMaskAsset(archive: cloned.archive, id: id)
                }
                bindings.append(Binding(layer: layer, id: installed.id.uuidString, raster: installed.raster,
                                        parameters: nil, asset: installed))
                changed = true
                continue
            }
            let parameters = try GradientMaskGeometry.parameters(for: layer, dimensions: size)
            // Gray8 storage is proven. TODO(native brush parity): compare the
            // reconstructed Float kernel's coverage/rounding with native stamps;
            // a save/load pixel match does not prove identical brush mathematics.
            let raster: NativeMaskArchive.Raster
            if let parameters {
                raster = try parameters.raster(width: size.width, height: size.height)
                // Validate editing-handle hydration before file/SQL publication.
                if parameters.kind == .linear { _ = try GradientMaskGeometry.linear(parameters, dimensions: size) }
                if parameters.kind == .radial { _ = try GradientMaskGeometry.radial(parameters, dimensions: size) }
            } else {
                guard let samples = layer.mask, samples.allSatisfy(\.isFinite),
                      samples.count == size.width * size.height else {
                    throw failure("Drawing masks require finite samples and known dimensions.")
                }
                let pixels = samples.map { UInt8((min(max($0, 0), 1) * 255).rounded()) }
                raster = NativeMaskArchive.Raster(width: size.width, height: size.height, pixels: pixels)
            }
            var cleanedName: Data?
            var metadataOnlySource: UUID?
            if let id = layer.maskUUID.flatMap(UUID.init(uuidString:)), let archive,
               archive.masks.contains(where: { $0.id == id }) {
                // A legacy pixel-only producer cannot implicitly convert a
                // compound/Luma into drawing. An explicit native command must
                // prepare that transition and preserve the old graph for Undo.
                if try archive.compositeMask(for: id) != nil || archive.lumaRangeParameters(for: id) != nil {
                    throw failure("Editing this native mask requires a component-aware graph operation.")
                }
                // Unsupported/corrupt roots are errors, not permission to flatten them.
                let oldParameters = try archive.proceduralParameters(for: id)
                let old = try archive.raster(for: id)
                guard old.width == raster.width, old.height == raster.height else {
                    throw failure("Native mask resizing requires a proven cross-resolution transform.")
                }
                var sameRepresentation = true
                if canonicalizingDrawingLayers.contains(layer.id) {
                    sameRepresentation = false
                    if oldParameters == nil {
                        sameRepresentation = try archive.drawingAllocation(for: id) == raster.canonicalDrawingAllocation()
                    }
                }
                if rasterizingDrawingLayers.contains(layer.id) { sameRepresentation = oldParameters == nil }
                if cleaningAIMetadataLayers.contains(layer.id) {
                    let originalName = try archive.nameData(for: id)
                    let cleaned = try NativeMaskMetadata.removingAI(from: originalName)
                    if cleaned != originalName { cleanedName = cleaned }
                }
                let sameMask = parameters != nil ? oldParameters == parameters : (old == raster && sameRepresentation)
                if sameMask, cleanedName == nil {
                    // Geometry changes matter even when Gray8 pixels coincide.
                    // No-op pixel saves retain the original procedural parameters.
                    bindings.append(Binding(layer: layer, id: id.uuidString, raster: raster,
                                            parameters: parameters ?? oldParameters))
                    continue
                }
                if sameMask { metadataOnlySource = id }
            }
            // Each changed layer receives its own immutable version. SQL never sees
            // a new ID before its pack is published. A crash before SQL COMMIT leaves
            // only unreferenced roots; all old SQL UUIDs still have their old pixels.
            let id = UUID()
            if let metadataOnlySource, let current = archive {
                // Native metadata updates copy the existing drawing rather than
                // canonicalizing its map. In particular, allocated zero blocks
                // must survive metadata-only Rasterize and subsequent Fill.
                archive = try current.copyingMask(metadataOnlySource, to: id, nameData: cleanedName)
            } else if let parameters {
                let procedural = NativeMaskArchive.ProceduralMask(id: id, width: size.width, height: size.height,
                                                                 parameters: parameters)
                if let current = archive {
                    let sourceID = layer.maskUUID.flatMap(UUID.init(uuidString:)).flatMap { id in
                        current.masks.contains(where: { $0.id == id }) ? id : nil
                    }
                    archive = try current.settingProceduralMask(procedural, copyingMetadataFrom: sourceID)
                }
                else { archive = try NativeMaskArchive.proceduralMasks([procedural]) }
            } else {
                let drawing = NativeMaskArchive.DrawingMask(id: id, raster: raster,
                                                           zeroPadEdges: rasterizingDrawingLayers.contains(layer.id))
                if let current = archive {
                    let sourceID = layer.maskUUID.flatMap(UUID.init(uuidString:)).flatMap { id in
                        current.masks.contains(where: { $0.id == id }) ? id : nil
                    }
                    archive = try current.settingDrawingMask(drawing, copyingMetadataFrom: sourceID)
                }
                else { archive = try NativeMaskArchive.drawingMasks([drawing]) }
            }
            if metadataOnlySource == nil, let cleanedName, let current = archive {
                archive = try current.settingNameData(cleanedName, for: id)
            }
            bindings.append(Binding(layer: layer, id: id.uuidString, raster: raster, parameters: parameters))
            changed = true
        }
        let saveSettings = sessionSettings && (changed || stackChanged || adjustmentsChanged)
        let copyingMask = file.needsCopy && (saveSettings || location.fallbackPackage != nil)
        let maskBytes = changed ? try archive?.serialized() : (copyingMask ? file.originalBytes : nil)
        var files: [NativeMaskFileUpdate] = []
        var settings: Data?
        var cosFile: NativeMaskFileUpdate?
        if saveSettings {
            let maskIDs = Dictionary(uniqueKeysWithValues: bindings.map { ($0.layer.id, $0.id) })
            let slots = Dictionary(uniqueKeysWithValues: rows.enumerated().compactMap { index, row -> (Int64, EIPVariantExport.LocalSlot)? in
                guard let rowID = row["Z_PK"] as? Int else { return nil }
                return (Int64(rowID), .init(index: index, name: row["ZNAME"] as? String, maskID: row["ZMASKUUID"] as? String))
            })
            guard let snapshot = EIPVariantExport(variant: variant, maskBindings: maskIDs,
                                                  localSlots: slots, localAdjustmentKeys: localAdjustmentKeys) else {
                throw failure("Cannot serialize the working variant's settings.")
            }
            if !location.embedded {
                let path = (location.relativePath as NSString).deletingPathExtension + ".cos"
                let cosLocation = PersistedMaskLoader.Location(rootURL: location.rootURL, relativePath: path,
                                                               fallbackFile: location.legacySettings)
                cosFile = try NativeMaskFileUpdate(location: cosLocation, maximumSize: EIPManager.AdjustmentKind.settings.maximumSize)
            }
            settings = try snapshot.settingsData(prior: cosFile?.originalBytes ?? file.originalSettings,
                                                 preservingOtherVariants: true, previousAdjustments: previousAdjustments)
        }
        if maskBytes != nil || (location.embedded && settings != nil) {
            try file.stage(maskBytes, settings: location.embedded ? settings : nil, lcc: location.embedded ? lcc : nil)
            files.append(file)
        }
        // Publish the companion mask roots before COS can point to them.
        if let cosFile, let settings {
            if let previous = location.legacySettings, let original = variant.image?.maskingImageURL {
                files += try LCCAdjustment.migrateProfiles(settings: settings, from: previous, original: original,
                                                            replacing: lcc, reader: reader)
            }
            try cosFile.stage(settings)
            files.append(cosFile)
        }
        // TODO(native parity): collect obsolete root versions only once no live layer,
        // retouch reference or undo/history state owns them. Never drop unrelated roots.
        // Updating the COS for an Undo/Redo snapshot preserves that snapshot's
        // dirty flag. New roots and first catalog mask saves mark a variant dirty.
        return Plan(bindings: bindings, files: files, catalogStem: location.catalogStem,
                    marksVariantModified: changed || (copyingMask && location.fallbackPackage != nil))
    }

    private static func localStackChanged(_ locals: [LayerBase], rows: [[String: Any]]) -> Bool {
        guard rows.count == locals.count else { return true }
        return zip(rows, locals).contains { row, layer in
            (row["Z_PK"] as? Int).map(Int64.init) != layer.databaseRowID
                || row["ZNAME"] as? String != layer.name
                || row["ZMASKUUID"] as? String != layer.maskUUID
                || Float(((row["ZOPACITY"] as? NSNumber)?.doubleValue ?? 100) / 100) != layer.opacity
                || ((row["ZENABLED"] as? Int ?? 1) != 0) != layer.isVisible
                || DatabaseImageLoader.parseSelectPoint(row["ZLAYERSELECTPOINT"] as? String) != layer.layerSelectPoint
        }
    }

    static func drawingAllocation(layer: LayerBase, variant: VariantBase, matching raster: NativeMaskArchive.Raster) throws
        -> NativeMaskArchive.DrawingAllocation? {
        guard variant.hasLoadedPersistedLayers, let id = layer.maskUUID.flatMap(UUID.init(uuidString:)) else { return nil }
        guard let databaseURL = DataCoreManager.shared.documentURL else { throw failure("The native mask document is no longer open.") }
        let location = try location(variant: variant, reader: DataCoreManager.shared.reader(), databaseURL: databaseURL,
                                    documentType: DataCoreManager.shared.documentType.map(Int.init))
        let archive = try NativeMaskArchive(data: PersistedMaskLoader.read(location))
        // A changed pixel producer has already rasterized its source. Otherwise
        // retain the native allocation flags, including referenced all-zero blocks.
        guard try archive.proceduralParameters(for: id) == nil else { return nil }
        guard try archive.raster(for: id) == raster else { return nil }
        return try archive.drawingAllocation(for: id)
    }

    /// Read-only acquisition for initial native composition. Ordinary layers do
    /// not own raw Name/CompParam/compressed storage in memory, so their Float
    /// coverage must never be used as a substitute for the committed root.
    static func ownedPrimitiveMask(layer: LayerBase, variant: VariantBase) throws -> NativeMaskArchive {
        guard variant.hasLoadedPersistedLayers, let rowID = layer.databaseRowID,
              let id = layer.maskUUID.flatMap(UUID.init(uuidString:)),
              let databaseURL = DataCoreManager.shared.documentURL else {
            // TODO(original detached primitives/new empty layers): retain owned
            // native storage before enabling initial attachment without a binding.
            throw failure("Initial mask composition requires a committed native layer binding.")
        }
        let reader = DataCoreManager.shared.reader()
        guard let variantRow = try reader.fetchVariantRows().first(where: { $0["ZVARIANTUUID"] as? String == variant.variantUUID }),
              let variantID = variantRow["Z_PK"] as? Int,
              let layerRow = try reader.fetchVariantLayerRows().first(where: { ($0["Z_PK"] as? Int).map(Int64.init) == rowID }),
              layerRow["ZVARIANT"] as? Int == variantID,
              (layerRow["ZMASKUUID"] as? String).flatMap(UUID.init(uuidString:)) == id else {
            throw failure("The source layer binding no longer belongs to this variant.")
        }
        let location = try location(variant: variant, reader: reader, databaseURL: databaseURL,
                                    documentType: DataCoreManager.shared.documentType.map(Int.init))
        let archive = try NativeMaskArchive(data: PersistedMaskLoader.read(location))
        guard try archive.compositeMask(for: id) == nil, try archive.lumaRangeParameters(for: id) == nil else {
            throw failure("The native graph descriptor is missing; reload this layer before editing it.")
        }
        let raster = try archive.raster(for: id)
        let parameters = try archive.proceduralParameters(for: id)
        let size = try GradientMaskGeometry.dimensions(layer: layer, image: variant.image)
        guard size.width == raster.width, size.height == raster.height,
              layer.mask == raster.pixels.map({ Float($0) / 255 }),
              try GradientMaskGeometry.parameters(for: layer, dimensions: size) == parameters else {
            throw failure("The runtime mask has unsaved pixel or geometry changes.")
        }
        return try archive.isolatingMask(id)
    }

    static func validateEmptyBinding(layer: LayerBase, variant: VariantBase) throws {
        guard variant.hasLoadedPersistedLayers else { return }
        let reader = DataCoreManager.shared.reader()
        guard let row = try reader.fetchVariantRows().first(where: { $0["ZVARIANTUUID"] as? String == variant.variantUUID }),
              let variantID = row["Z_PK"] as? Int else { throw failure("The empty mask's document is no longer active.") }
        guard let rowID = layer.databaseRowID else { return } // Newly created unsaved local layer.
        let reserved = ["ZDEFAULTLAYER", "ZADJUSTMENTLAYER", "ZCOMBINEDSETTINGS"].compactMap { row[$0] as? Int }
        guard !reserved.contains(where: { Int64($0) == rowID }),
              let local = try reader.fetchVariantLayerRows().first(where: { ($0["Z_PK"] as? Int).map(Int64.init) == rowID }),
              local["ZVARIANT"] as? Int == variantID,
              local["ZMASKUUID"] == nil || local["ZMASKUUID"] is NSNull else {
            throw failure("The empty layer acquired a different native binding; reload it before editing.")
        }
    }

    /// Native arrow commands must not overwrite an externally rebound SQL row
    /// or a changed same-UUID root using a stale in-memory descriptor.
    static func validateOwnedAssetBinding(_ asset: NativeMaskAsset, layer: LayerBase, variant: VariantBase) throws {
        guard variant.hasLoadedPersistedLayers else { return }
        guard let rowID = layer.databaseRowID,
              layer.maskUUID.flatMap(UUID.init(uuidString:)) == asset.id,
              let databaseURL = DataCoreManager.shared.documentURL else {
            throw failure("Publish this native layer before editing its repair vectors.")
        }
        let reader = DataCoreManager.shared.reader()
        guard let row = try reader.fetchVariantRows().first(where: { $0["ZVARIANTUUID"] as? String == variant.variantUUID }),
              let variantID = row["Z_PK"] as? Int,
              let imageID = row["ZIMAGE"] as? Int, imageID > 0, UInt64(imageID) == variant.image_rowid,
              let local = try reader.fetchVariantLayerRows().first(where: { ($0["Z_PK"] as? Int).map(Int64.init) == rowID }),
              local["ZVARIANT"] as? Int == variantID,
              (local["ZMASKUUID"] as? String).flatMap(UUID.init(uuidString:)) == asset.id,
              !["ZDEFAULTLAYER", "ZADJUSTMENTLAYER", "ZCOMBINEDSETTINGS"].contains(where: {
                  (row[$0] as? Int).map(Int64.init) == rowID
              }) else { throw failure("The native repair layer binding changed; reload it before editing.") }
        let location = try location(variant: variant, reader: reader, databaseURL: databaseURL,
                                    documentType: DataCoreManager.shared.documentType.map(Int.init))
        let current = try NativeMaskArchive(data: PersistedMaskLoader.read(location))
        guard try current.isolatingMask(asset.id).serialized() == asset.data else {
            throw failure("The native repair source changed on disk; reload it before editing.")
        }
    }

    static func committedArchive(for variant: VariantBase) throws -> NativeMaskArchive {
        guard let databaseURL = DataCoreManager.shared.documentURL else {
            throw failure("The native mask document is no longer open.")
        }
        let location = try location(variant: variant, reader: DataCoreManager.shared.reader(), databaseURL: databaseURL,
                                    documentType: DataCoreManager.shared.documentType.map(Int.init))
        return try NativeMaskArchive(data: PersistedMaskLoader.read(location))
    }

    private static func location(variant: VariantBase, reader: DatabaseReader, databaseURL: URL,
                                 documentType: Int?, catalogWriter: DatabaseWriter? = nil, sessionSettings: Bool = false) throws
        -> PersistedMaskLoader.Location {
        let variantRow = try reader.fetchVariantRow(uuid: variant.variantUUID)
        guard let imageID = variantRow["ZIMAGE"] as? Int,
              var imageRow = try reader.fetchImageRow(id: imageID) else {
            throw failure("Mask variant does not have a persisted image owner.")
        }
        let locations = try reader.fetchPathLocationRows().reduce(into: [Int: URL]()) { result, row in
            if let id = row["Z_PK"] as? Int, let url = DatabaseImageLoader.resolveLocation(row, relativeTo: databaseURL.deletingLastPathComponent()) {
                result[id] = url
            }
        }
        let catalog = databaseURL.deletingLastPathComponent()
        let original = DatabaseImageLoader.resolveImagePath(imageRow, root: catalog, locations: locations)
        if sessionSettings, original.pathExtension.lowercased() != "eip" {
            return try PersistedMaskLoader.sessionWriteLocation(for: original)
        }
        if let writer = catalogWriter, documentType == 1, original.pathExtension.lowercased() == "eip",
           PersistedMaskLoader.nativeCatalogStem(imageRow["ZSIDECARPATH"] as? String, originalURL: original, catalog: catalog) == nil {
            let date = (imageRow["ZIMPORTDATE"] as? Double).flatMap { interval in
                interval.isFinite && interval != 0 ? Date(timeIntervalSince1970: interval) : nil
            } ?? Date()
            let counter = try reader.fetchSessionInfo()["ZIMPORTCONFLICTCOUNTER"] as? Int
            let allocation = try CatalogExportPathPlanner.allocateSidecarPath(
                for: original, managed: (imageRow["ZISINSIDECATALOG"] as? Int) == 1, package: catalog, date: date,
                counter: counter, occupied: reader.fetchImageRows().compactMap { $0["ZSIDECARPATH"] as? String }
            )
            try writer.assignCatalogMaskSidecar(allocation.path, imageID: imageID, counter: allocation.counter)
            imageRow["ZSIDECARPATH"] = allocation.path
        }
        return try PersistedMaskLoader.location(imageRow: imageRow, originalURL: original,
                                                databaseURL: databaseURL, documentType: documentType, requiresMask: false)
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NativeMaskPersistence", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
