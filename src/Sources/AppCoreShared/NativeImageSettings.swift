import DataCore
import Foundation
import ImageCore

/// Session and EIP settings written by MCImagePersistency. Each VAR carries
/// technical layers plus a separate ordered stack of masked adjustments.
struct NativeImageSettings {
    struct Variant {
        let uuid: String?
        let engine: Int?
        let defaults: [String: Any]
        let adjustments: [String: Any]
        let styles: [[String: Any]]
        let metadata: [String: Any]
        let locals: [(LocalLayerRecord, [String: Any])]
    }

    let variants: [Variant]

    init?(data: Data) {
        guard let xml = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]),
              let root = xml.rootElement(), root.name == "IMG", xml.dtd == nil else { return nil }
        variants = root.elements(forName: "VAR").map { variant in
            let defaults = Self.entries(in: variant.elements(forName: "DL").first)
            let adjustments = Self.entries(in: variant.elements(forName: "AL").first)
            let styles = variant.elements(forName: "SL").map { Self.entries(in: $0) }
            let effective = ([adjustments] + styles).reduce(defaults) { current, next in
                current.merging(next) { _, later in later }
            }
            return Variant(
                uuid: Self.entries(in: variant)["UUID"].flatMap(UUID.init(uuidString:))?.uuidString,
                engine: variant.attribute(forName: "Engine")?.stringValue.flatMap(Int.init),
                defaults: Self.layerValues(defaults),
                adjustments: Self.layerValues(adjustments),
                styles: styles.map(Self.layerValues),
                metadata: Self.metadata(effective),
                locals: variant.elements(forName: "LA").enumerated().map { index, element in
                    let values = Self.entries(in: element)
                    let opacity = values["Opacity"].flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } ?? 100
                    let row = LocalLayerRecord(rowID: nil, index: index, name: values["Name"] ?? "Layer \(index + 1)",
                                               opacity: opacity / 100, isVisible: values["Enabled"] != "0",
                                               maskUUID: values["MaskUUID"], selectPoint: values["LayerSelectPoint"])
                    return (row, Self.layerValues(values))
                }
            )
        }
    }

    static func read(for original: URL) throws -> NativeImageSettings? {
        if original.pathExtension.lowercased() == "eip" {
            return try EIPManager.shared.adjustmentData(at: original, kind: .settings).flatMap(Self.init(data:))
        }
        guard let folder = settingsFolder(for: original) else { return nil }
        let inventory = try CatalogExportAuxiliaries.inventory(
            originalURL: original, source: .session(hasDocument: false), settingsFolderName: folder, options: .settings
        )
        return try inventory.files.first.flatMap { try read(file: $0.sourceURL) }
    }

    static func settingsFolder(for original: URL) -> String? {
        let directory = original.deletingLastPathComponent().appendingPathComponent("CaptureOne", isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.path) else { return nil }
        let name = original.lastPathComponent + ".cos"
        // ImagePathUtilities.imageSettingsFoldersByPriority on the 16.7 binary.
        let folders = ["Settings1674", "Settings1670", "Settings1665", "Settings1664", "Settings166", "Settings165",
                       "Settings153", "Settings152", "Settings141", "Settings140", "Settings131", "Settings130",
                       "Settings120", "Settings110", "Settings100", "Settings91", "Settings90", "Settings82",
                       "Settings81", "Settings80", "Settings70", "Settings50", "Settings45", "Settings"]
        return folders.first { folder in
            let url = directory.appendingPathComponent(folder, isDirectory: true).appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: url.path)
        }
    }

    private static func read(file: URL) throws -> NativeImageSettings? {
        try readSettingsData(at: file).flatMap(Self.init(data:))
    }

    static func readSettingsData(at file: URL) throws -> Data? {
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return nil }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let limit = EIPManager.AdjustmentKind.settings.maximumSize
        var data = Data()
        while let chunk = try handle.read(upToCount: min(1_048_576, limit + 1 - data.count)), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= limit else { return nil }
        }
        return data
    }

    struct ImportedVariant {
        let uuid: String
        let source: Variant?
    }

    static func createVariants(
        from settings: NativeImageSettings?, imagePK: Int, writer: DatabaseWriter, reader: DatabaseReader,
        original: URL? = nil, metadata: MetadataSynchronizer.OriginalMetadata? = nil
    ) throws -> [ImportedVariant] {
        guard let variants = settings?.variants, !variants.isEmpty else {
            let uuid = UUID().uuidString
            if let original, let metadata, let lens = LensAdjustment.automatic(original: original, metadata: metadata) {
                // Store the native pose with the calibration. Otherwise the
                // decoder rotates pixels before the mask graph while the
                // viewer's tools still address the unrotated sensor grid.
                var defaults = lens.columns
                if let exif = metadata.exifOrientation, (1...8).contains(exif) {
                    let pose = NativeRawCanvasGeometry.Orientation(exif: exif)
                    defaults["ZROTATION"] = (360 - Int(pose.rotation)) % 360
                    defaults["ZFLIP"] = pose.flip.rawValue
                }
                try writer.createRestoredVariant(uuid: uuid, imagePK: imagePK, index: 0, engine: nil,
                                                 defaults: defaults, adjustments: [:], styles: [], locals: [])
            } else {
                try writer.createVariant(uuid: uuid, imagePK: imagePK)
            }
            return [ImportedVariant(uuid: uuid, source: nil)]
        }
        return try variants.enumerated().map { index, variant in
            let desired = variant.uuid ?? UUID().uuidString
            // Copies can share the source settings UUID. Each catalog variant
            // still needs its own identity within the current document.
            let uuid = try reader.containsVariant(uuid: desired) ? UUID().uuidString : desired
            // COS lists the top adjustment first. ZINDEX and the processing
            // stack run from the bottom layer toward the top.
            let locals = variant.locals.reversed().enumerated().map { index, layer in
                var record = layer.0
                record.index = index
                return (record, layer.1)
            }
            try writer.createRestoredVariant(uuid: uuid, imagePK: imagePK, index: index, engine: variant.engine,
                                             defaults: variant.defaults, adjustments: variant.adjustments,
                                             styles: variant.styles, locals: locals)
            return ImportedVariant(uuid: uuid, source: variant)
        }
    }

    static func entries(in element: XMLElement?) -> [String: String] {
        (element?.elements(forName: "E") ?? []).reduce(into: [:]) { result, entry in
            guard let key = entry.attribute(forName: "K")?.stringValue,
                  let value = entry.attribute(forName: "V")?.stringValue else { return }
            result[key] = value
        }
    }

    private static func metadata(_ entries: [String: String]) -> [String: Any] {
        entries.reduce(into: [:]) { result, pair in
            let key = pair.key.lowercased()
            guard MOVariant.metadataKeys.contains(key) else { return }
            if key == "basic_rating" || key == "color_tag_index" {
                if let value = Int(pair.value) { result["Z" + key.uppercased()] = value }
            } else {
                result["Z" + key.uppercased()] = pair.value
            }
        }
    }

    static let numericKeys: Set<String> = [
        "LensLccLightFalloff", "LensLccLightFalloffAmount",
        "BlackRecovery", "Brightness", "BwBlue", "BwCyan", "BwEnabled", "BwGreen", "BwMagenta", "BwRed", "BwYellow",
        "Clarity", "ClarityMethod", "ClarityStructure", "CleanLongExposureAmount", "CnrAmount", "Contrast",
        "CropOutsideImage", "DehazeAmount", "Exposure", "FilmGrainAmount", "FilmGrainDensity", "FilmGrainGranularity",
        "FilmGrainType", "Flip", "GeometryCanvasClipping", "GeometryKeystoneAmount", "GeometryKeystoneAspect",
        "GeometryKeystoneFocalLength", "GeometryKeystoneSkew", "GeometryKeystoneTiltX", "GeometryKeystoneTiltY",
        "NoiseDetailsAmount", "Rotation", "Saturation", "ShadowRecovery", "SurfaceSmoothnessAmount", "UsmAmount",
        "UsmHaloControl", "UsmMethod", "UsmRadius", "UsmThreshold", "WhiteRecovery"
    ]
    static let numericAliases = [
        "ColorCastCorrection": "ZLENSCOLORCASTENABLED", "LensLCCDustRemovalEnabled": "ZLENSDUSTREMOVALENABLED",
        "BwDarkHue": "ZBWDARKTONEHUE", "BwDarkSaturation": "ZBWDARKTONESATURATION",
        "BwLightHue": "ZBWLIGHTTONEHUE", "BwLightSaturation": "ZBWLIGHTTONESATURATION",
        "HighlightRecoveryEx": "ZHIGHLIGHTRECOVERY", "NrAmount": "ZNOISEREDUCTIONAMOUNT",
        "PurpleFringingAmount": "ZLENSPURPLEFRINGINGAMOUNT"
    ]
    static let textKeys: Set<String> = [
        "LccID", "LensLccBitmapHash", "LensGeoAbr", "LensIdGuid", "LensRevisionIdGuid",
        "CanvasSize", "ColorBalance", "ColorBalanceHighlight", "ColorBalanceMidtone", "ColorBalanceShadow", "Crop",
        "CropAspectRatioName", "FilmCurve", "GradationCurve", "GradationCurveBlue", "GradationCurveGreen",
        "GradationCurveRed", "GradationCurveY", "ICCProfile", "ImageDimensions", "StyleSource", "WhiteBalance"
    ]

    private static func layerValues(_ entries: [String: String]) -> [String: Any] {
        entries.reduce(into: [:]) { result, entry in
            let column = NativeScalarAdjustments.storedColumns[entry.key] ?? "Z" + entry.key.uppercased()
            if numericKeys.contains(entry.key) || numericAliases[entry.key] != nil {
                if let value = Int(entry.value) { result[column] = value }
                else if let value = Double(entry.value), value.isFinite { result[column] = value }
            } else if textKeys.contains(entry.key) {
                result[column] = entry.value
            } else if entry.key == "StyleModified" {
                result[column] = Int(entry.value)
            } else if entry.key == "UUID", let uuid = UUID(uuidString: entry.value) {
                result["ZSTYLEUUID"] = uuid.uuidString
            }
        }
    }
}
