import DataCore
import Foundation

/// Rebuilds the Browser's image/variant graph from persisted Capture One rows.
public enum DatabaseImageLoader {
    public static func loadImages(
        reader: DatabaseReader,
        databaseURL: URL,
        context: ObjectContext?
    ) throws -> [ImageBase] {
        let root = databaseURL.deletingLastPathComponent()
        let locations = try reader.fetchPathLocationRows().reduce(into: [Int: URL]()) { result, row in
            guard let id = row["Z_PK"] as? Int,
                  let location = resolveLocation(row, relativeTo: root) else { return }
            result[id] = location
        }

        let variants = try reader.fetchVariantRows()
        let variantsByImage = Dictionary(grouping: variants) { $0["ZIMAGE"] as? Int ?? -1 }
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

            image.variants = try (variantsByImage[imageID] ?? []).compactMap { variantRow in
                guard let uuid = variantRow["ZVARIANTUUID"] as? String, !uuid.isEmpty else { return nil }
                let variant = VariantBase(variantUUID: uuid, image: image, context: context)
                variant.image_rowid = UInt64(imageID)
                variant.defaultLayerRowID = Int64(variantRow["ZDEFAULTLAYER"] as? Int ?? 0)
                variant.adjustmentLayerRowID = Int64(variantRow["ZADJUSTMENTLAYER"] as? Int ?? 0)
                variant.combinedSettingsRowID = Int64(variantRow["ZCOMBINEDSETTINGS"] as? Int ?? 0)
                variant.isModified = (variantRow["ZISMODIFIED"] as? Int ?? 0) != 0

                var properties = try reader.fetchDefaultLayerSettings(uuid: uuid)
                let metadata = try reader.fetchVariantMetadata(uuid: uuid)
                properties["ZRATING"] = metadata["ZBASIC_RATING"] ?? 0
                properties["ZCOLOR_TAG"] = metadata["ZCOLOR_TAG_INDEX"] ?? 0
                for (key, value) in metadata where !["Z_ENT", "Z_PK", "ZLAYER"].contains(key) {
                    properties[key] = value
                }
                variant.mcVariant = MCVariant(dictionary: properties)
                // TODO(original parity): hydrate every ZVARIANTLAYER (including masks)
                // rather than only the default layer used by the Browser and viewer.
                return variant
            }
            return image
        }
    }

    private static func resolveLocation(_ row: [String: Any], relativeTo root: URL) -> URL? {
        let relativePath = row["ZRELATIVEPATH"] as? String ?? ""
        let macRoot = row["ZMACROOT"] as? String ?? ""
        if (row["ZISRELATIVE"] as? Int ?? 0) != 0 {
            return root.appendingPathComponent(relativePath, isDirectory: true).standardizedFileURL
        }
        if !macRoot.isEmpty {
            return URL(fileURLWithPath: macRoot, isDirectory: true)
                .appendingPathComponent(relativePath, isDirectory: true).standardizedFileURL
        }
        guard !relativePath.isEmpty else { return nil }
        return URL(fileURLWithPath: relativePath, isDirectory: true).standardizedFileURL
    }

    private static func resolveImagePath(
        _ row: [String: Any],
        root: URL,
        locations: [Int: URL]
    ) -> URL {
        let sidecarPath = row["ZSIDECARPATH"] as? String ?? ""
        if !sidecarPath.isEmpty {
            return ((sidecarPath as NSString).isAbsolutePath
                    ? URL(fileURLWithPath: sidecarPath)
                    : root.appendingPathComponent(sidecarPath)).standardizedFileURL
        }
        let fileName = row["ZIMAGEFILENAME"] as? String ?? ""
        if let locationID = row["ZIMAGELOCATION"] as? Int,
           let location = locations[locationID] {
            return location.appendingPathComponent(fileName).standardizedFileURL
        }
        let fallback = (row["ZISINSIDECATALOG"] as? Int ?? 0) != 0
            ? root.appendingPathComponent("Originals", isDirectory: true)
            : root
        return fallback.appendingPathComponent(fileName).standardizedFileURL
    }
}
