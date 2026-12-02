import DataCore
import Foundation
import ImageCore

/// Rebuilds the Browser's image/variant graph from persisted Capture One rows.
public enum DatabaseImageLoader {
    public static func loadImages(
        reader: DatabaseReader,
        databaseURL: URL,
        context: ObjectContext?
    ) throws -> [ImageBase] {
        let root = databaseURL.deletingLastPathComponent()
        let documentType = try reader.fetchSessionInfo()["ZDOCUMENTTYPE"] as? Int
        let locations = try reader.fetchPathLocationRows().reduce(into: [Int: URL]()) { result, row in
            guard let id = row["Z_PK"] as? Int,
                  let location = resolveLocation(row, relativeTo: root) else { return }
            result[id] = location
        }

        let variants = try reader.fetchVariantRows()
        let variantsByImage = Dictionary(grouping: variants) { $0["ZIMAGE"] as? Int ?? -1 }
        let layerRows = try reader.fetchVariantLayerRows()
        let layersByVariant = Dictionary(grouping: layerRows) { $0["ZVARIANT"] as? Int ?? -1 }
        let layersByID = Dictionary(uniqueKeysWithValues: layerRows.compactMap { row -> (Int, [String: Any])? in
            guard let id = row["Z_PK"] as? Int else { return nil }
            return (id, row)
        })
        return try reader.fetchImageRows().compactMap { row in
            guard let imageID = row["Z_PK"] as? Int,
                  let imageUUID = row["ZIMAGEUUID"] as? String,
                  !imageUUID.isEmpty else { return nil }
            let path = resolveImagePath(row, root: root, locations: locations)
            let image = ImageBase(imageUUID: imageUUID, path: path.path, context: context)
            image.mcImage = MCImage(dictionary: row)
            image.displayName = row["ZDISPLAYNAME"] as? String ?? image.displayName
            image.imageFileName = row["ZIMAGEFILENAME"] as? String ?? image.imageFileName
            image.isInsideCatalog = (row["ZISINSIDECATALOG"] as? Int ?? 0) != 0
            image.isTrashed = (row["ZISTRASHED"] as? Int ?? 0) != 0
            image.isPacked = path.pathExtension.lowercased() == "eip"
            image.isMissing = !FileManager.default.fileExists(atPath: path.path)
            image.isOffline = image.isMissing

            var maskArchive: Result<NativeMaskArchive, Error>?
            var nativeMaskAssets: [UUID: Result<NativeMaskAsset, Error>] = [:]
            func hydrateMask(_ layer: LayerBase) {
                guard let text = layer.maskUUID, !text.isEmpty else { return }
                guard let id = UUID(uuidString: text) else {
                    layer.maskLoadingError = "Invalid native mask UUID: \(text)"
                    return
                }
                if maskArchive == nil {
                    maskArchive = Result {
                        try PersistedMaskLoader.load(imageRow: row, originalURL: path,
                                                     databaseURL: databaseURL, documentType: documentType)
                    }
                }
                do {
                    let archive = try maskArchive!.get()
                    if let cached = nativeMaskAssets[id] {
                        layer.setNativeMaskAsset(try cached.get())
                        return
                    }
                    if try archive.coverMetadata(for: id) != nil || archive.compositeMask(for: id) != nil || archive.lumaRangeParameters(for: id) != nil {
                        // Variants often share one source graph. Share its owned
                        // immutable bytes/raster rather than normalizing and
                        // retaining another full native snapshot per variant.
                        let asset = Result { try NativeMaskAsset(archive: archive, id: id) }
                        nativeMaskAssets[id] = asset
                        layer.setNativeMaskAsset(try asset.get())
                    } else {
                        let raster = try archive.raster(for: id)
                        layer.setMask(raster.pixels.map { Float($0) / 255 }, width: raster.width, height: raster.height)
                        try GradientMaskGeometry.hydrate(layer, parameters: archive.proceduralParameters(for: id))
                    }
                } catch {
                    // Preserve SQL controls/visibility/UUID and keep the Browser usable.
                    // RawImageEngine skips missing masks; never substitute a filled mask.
                    layer.maskLoadingError = String(describing: error)
                }
            }

            image.variants = try (variantsByImage[imageID] ?? []).compactMap { variantRow in
                guard let uuid = variantRow["ZVARIANTUUID"] as? String, !uuid.isEmpty else { return nil }
                let variant = VariantBase(variantUUID: uuid, image: image, context: context)
                variant.isReadOnly = image.isTrashed
                variant.image_rowid = UInt64(imageID)
                variant.defaultLayerRowID = Int64(variantRow["ZDEFAULTLAYER"] as? Int ?? 0)
                variant.adjustmentLayerRowID = Int64(variantRow["ZADJUSTMENTLAYER"] as? Int ?? 0)
                variant.combinedSettingsRowID = Int64(variantRow["ZCOMBINEDSETTINGS"] as? Int ?? 0)
                variant.isModified = (variantRow["ZISMODIFIED"] as? Int ?? 0) != 0

                let defaultID = variantRow["ZDEFAULTLAYER"] as? Int ?? 0
                let defaultProperties = layersByID[defaultID] ?? [:]
                variant.hasLoadedPersistedLayers = defaultID > 0 && layersByID[defaultID] != nil
                var properties = defaultProperties
                // The original ZCOMBINEDSETTINGS row is the saved effective
                // snapshot (0xced04..0xced54). Seed geometry once, never replace
                // live edits with that snapshot during settings construction.
                // TODO(original live geometry): merge style/adjustment layers.
                let geometryRows = [layersByID[Int(variant.combinedSettingsRowID)],
                                    layersByID[Int(variant.adjustmentLayerRowID)], defaultProperties]
                for key in VariantCanvasGeometry.persistedKeys {
                    if let value = geometryRows.lazy.compactMap({ $0?[key] }).first(where: { !($0 is NSNull) }) {
                        properties[key] = value
                    }
                }
                let metadata = try reader.fetchVariantMetadata(uuid: uuid)
                properties["ZRATING"] = metadata["ZBASIC_RATING"] ?? 0
                properties["ZCOLOR_TAG"] = metadata["ZCOLOR_TAG_INDEX"] ?? 0
                for (key, value) in metadata where !["Z_ENT", "Z_PK", "ZLAYER"].contains(key) {
                    properties[key] = value
                }
                let model = MCVariant(dictionary: properties)
                let background = LayerBase(uuid: "\(uuid):\(defaultID)", name: "Background",
                                           type: .background, context: context)
                background.databaseRowID = defaultID > 0 ? Int64(defaultID) : nil
                background.mcLayer = MCAdjLayer(dictionary: defaultProperties)
                background.mcLayer?.layerKey = defaultID > 0 ? String(defaultID) : nil

                let internalIDs = Set([
                    defaultID,
                    variantRow["ZADJUSTMENTLAYER"] as? Int ?? 0,
                    variantRow["ZCOMBINEDSETTINGS"] as? Int ?? 0
                ])
                let variantID = variantRow["Z_PK"] as? Int ?? -1
                let localRows = (layersByVariant[variantID] ?? []).filter {
                    guard let rowID = $0["Z_PK"] as? Int else { return false }
                    return !internalIDs.contains(rowID)
                }
                let localLayers = localRows.enumerated().map { index, row -> LayerBase in
                    let rowID = row["Z_PK"] as? Int ?? 0
                    let name = row["ZNAME"] as? String ?? "Layer \(index + 1)"
                    let layer = LayerBase(uuid: "\(uuid):\(rowID)", name: name,
                                          type: .adjustment, context: context)
                    layer.databaseRowID = Int64(rowID)
                    layer.maskUUID = row["ZMASKUUID"] as? String
                    // Native ZOPACITY is percent, including values below1.
                    // Divide in Double before Float conversion to preserve a
                    // saved runtime Float across the SQL percentage round-trip.
                    let storedOpacity = (row["ZOPACITY"] as? NSNumber)?.doubleValue ?? 100
                    layer.opacity = Float(min(max(storedOpacity / 100, 0), 1))
                    layer.isVisible = (row["ZENABLED"] as? Int ?? 1) != 0
                    layer.mcLayer = MCAdjLayer(dictionary: row)
                    layer.mcLayer?.layerKey = String(rowID)
                    layer.layerSelectPoint = Self.parseSelectPoint(row["ZLAYERSELECTPOINT"] as? String)
                    hydrateMask(layer)
                    // PARKED on real fixtures, schema measured: the spot payloads live
                    // in ZVARIANTLAYER's ZSPOTS / ZRELATIVESPOTS / ZCORRESPONDINGPOINTS
                    // VARCHAR columns, and the real Sarah document carries ZERO populated
                    // rows (280 layers, none with repair spots), so the payload layout
                    // cannot be verified. Face masks stay BLOCKED on the compiled engine,
                    // and cross-resolution/selected-submask editing needs the native
                    // resample law. LayerInspector exposes maskLoadingError for
                    // missing/unsupported assets rather than silently hiding
                    // incomplete effects.
                    return layer
                }
                variant.layers = [background] + localLayers
                model.layers = [background.mcLayer].compactMap { $0 } + localLayers.compactMap(\.mcLayer)
                variant.mcVariant = model
                return variant
            }
            return image
        }
    }

    /// ZLAYERSELECTPOINT's measured form: two doubles separated by ";", six
    /// decimals ("4512.303223;2191.478760" from the real Sarah document's
    /// Dodge layers). Anything else decodes as no point.
    static func parseSelectPoint(_ raw: String?) -> CGPoint? {
        guard let raw else { return nil }
        let parts = raw.split(separator: ";", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let x = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let y = Double(parts[1].trimmingCharacters(in: .whitespaces)) else { return nil }
        return CGPoint(x: x, y: y)
    }

    static func resolveLocation(_ row: [String: Any], relativeTo root: URL) -> URL? {
        PathLocationResolver.resolve(row, documentFolder: root)
    }

    static func resolveImagePath(
        _ row: [String: Any],
        root: URL,
        locations: [Int: URL]
    ) -> URL {
        let fileName = row["ZIMAGEFILENAME"] as? String ?? ""
        if let locationID = row["ZIMAGELOCATION"] as? Int,
           let location = locations[locationID], !fileName.isEmpty {
            return location.appendingPathComponent(fileName).standardizedFileURL
        }
        // Legacy reconstructed documents stored the original's path in the sidecar field.
        let sidecarPath = row["ZSIDECARPATH"] as? String ?? ""
        if !sidecarPath.isEmpty,
           fileName.isEmpty || (sidecarPath as NSString).lastPathComponent == fileName {
            return ((sidecarPath as NSString).isAbsolutePath
                    ? URL(fileURLWithPath: sidecarPath)
                    : root.appendingPathComponent(sidecarPath)).standardizedFileURL
        }
        let fallback = (row["ZISINSIDECATALOG"] as? Int ?? 0) != 0
            ? root.appendingPathComponent("Originals", isDirectory: true)
            : root
        return fallback.appendingPathComponent(fileName).standardizedFileURL
    }
}
