import Foundation
import ImageCore

extension OutputRecipeManager {
    /// Appends a Capture One XML recipe. A failed import leaves the library untouched.
    @discardableResult
    public func importRecipe(from url: URL, context: ObjectContext = ObjectContext()) throws -> OutputRecipe {
        let fields = try NativeOutputRecipe.fields(from: Data(contentsOf: url))
        let identifier = fields["uniqueIdentifier"].flatMap { id in
            id.isEmpty || recipes.contains { $0.id == id } ? nil : id
        }
        let recipe = try NativeOutputRecipe.makeRecipe(
            fields: fields, name: url.deletingPathExtension().lastPathComponent,
            identifier: identifier, context: context
        )
        addRecipe(recipe)
        return recipe
    }
}

private enum NativeOutputRecipe {
    private enum ImportError: LocalizedError {
        case invalidRecipe
        case invalidSetting(String)
        case unsupportedFormat(Int)
        case unsupportedNameToken

        var errorDescription: String? {
            switch self {
            case .invalidRecipe: return "This file is not a Capture One export recipe."
            case .invalidSetting(let name): return "The recipe has an invalid or unsupported setting for \(name)."
            case .unsupportedFormat(8): return "QuickProof export recipes require Capture One previews."
            case .unsupportedFormat(9): return "Copy Original Files is a separate export workflow."
            case .unsupportedFormat(let format): return "Export format \(format) is currently unsupported."
            case .unsupportedNameToken: return "The recipe uses an unsupported naming token."
            }
        }
    }

    static func fields(from data: Data) throws -> [String: String] {
        let document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        guard document.dtd == nil, let root = document.rootElement(), root.name == "OR" else {
            throw ImportError.invalidRecipe
        }
        var fields: [String: String] = [:]
        for case let entry as XMLElement in root.children ?? [] {
            guard entry.name == "E", let key = entry.attribute(forName: "K")?.stringValue, !key.isEmpty,
                  let value = entry.attribute(forName: "V")?.stringValue, fields[key] == nil else {
                throw ImportError.invalidRecipe
            }
            fields[key] = value
        }
        return fields
    }

    static func makeRecipe(
        fields: [String: String], name: String, identifier: String?, context: ObjectContext
    ) throws -> OutputRecipe {
        guard let formatCode = fields["OutputFileFormat"].flatMap(Int.init) else {
            throw ImportError.invalidRecipe
        }
        let formats: [Int: OutputRecipe.FileFormat] = [1: .jpeg, 2: .tiff, 3: .dng, 4: .png, 5: .psd, 10: .psb]
        guard let format = formats[formatCode] else { throw ImportError.unsupportedFormat(formatCode) }

        let nativeName = fields["name"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let recipe = OutputRecipe(
            name: nativeName.isEmpty ? name : nativeName, nativeID: identifier, nativeFields: fields, context: context
        )
        recipe.format = format
        recipe.isEnabled = fields["enabled"] != "0"
        recipe.neverUpscale = fields["neverUpscale"] != "0"
        recipe.jpegQuality = try integer("jpegQuality", in: fields, default: 80)
        recipe.includeCopyrightMetadata = fields["MetadataIncludeCopyright"] != "0"
        recipe.includeCameraMetadata = fields["MetadataIncludeCameraData"] != "0"
        recipe.includeGPSMetadata = fields["MetadataIncludeGPS"] == "1"
        recipe.includeAnnotations = fields["IncludeAnnotations"] == "1"
        recipe.includeMasksAsAlphaChannels = fields["IncludeMasksAsAlphaChannels"] == "1"
        try applyResolution(fields, to: recipe)
        try applyScaling(fields, to: recipe)

        var notes: [String] = []
        if let profile = fields["outputProfile"], !profile.isEmpty {
            recipe.iccProfile = profile
            if !["srgb color space profile.icm", "adobe rgb (1998).icm", "srgb", "adobe rgb (1998)"]
                .contains(profile.lowercased()) {
                notes.append("Verify the output profile in OpenC1 before exporting.")
            }
        }
        switch format {
        case .jpeg:
            recipe.bitsPerChannel = 8
        case .tiff, .psd, .psb, .png:
            // Native Photoshop presets store depth in tiffBits. PNG exports use 8 bits.
            if format != .png {
                let bits = try integer("tiffBits", in: fields, default: format == .tiff ? 16 : 8)
                guard bits == 8 || bits == 16 else { throw ImportError.invalidSetting("bit depth") }
                recipe.bitsPerChannel = bits
            }
            if format == .tiff {
                let compression: [Int: OutputRecipe.TIFFCompression] = [0: .none, 1: .lzw, 2: .zip]
                let code = try integer("tiffCompression", in: fields, default: 0)
                guard let method = compression[code] else { throw ImportError.invalidSetting("TIFF compression") }
                recipe.tiffCompression = method
            }
        case .dng:
            notes.append("Canon EOS R exports retain sensor data. Other sources currently export as linear DNG.")
        }

        if let format = fields["fileName"], !format.isEmpty {
            do {
                let decoded = try namingFormat(format, isSubfolder: false)
                if !decoded.isEmpty { recipe.fileNameTokens = decoded }
            } catch {
                notes.append("Some filename tokens are unsupported. The filename defaults to Image Name.")
            }
        }
        if let format = fields["destinationSubFolder"], !format.isEmpty {
            do {
                recipe.outputSubfolder = try namingFormat(format, isSubfolder: true)
            } catch {
                notes.append("Some subfolder tokens are unsupported. Choose an output subfolder before exporting.")
            }
        }
        if let destination = fields["outputRootFolder"], destination != "0" {
            notes.append("Review the output location. The native destination mode is unavailable.")
        }
        if let crop = fields["cropExportMethod"], !["0", "1"].contains(crop) {
            notes.append("The native crop export mode is unavailable. The variant crop will be applied.")
        }
        if let sharpening = fields["SharpeningOutputControl"],
           Int(sharpening).flatMap(ExportSharpening.Mode.init(rawValue:)) == nil {
            notes.append(OutputRecipe.unsupportedOutputSharpening)
        }
        if let watermark = fields["WatermarkType"], watermark != "0" {
            notes.append("Review the watermark before exporting. The native watermark settings were preserved for reference.")
        }
        recipe.recordImportNotes(notes)
        return recipe
    }

    private static func applyResolution(_ fields: [String: String], to recipe: OutputRecipe) throws {
        let unit = try integer("resolutionUnit", in: fields, default: 1)
        let inchesPerUnit = [1: 1.0, 2: 25.4, 3: 2.54]
        guard let multiplier = inchesPerUnit[unit],
              let value = Float(fields["resolution"] ?? "300"), value.isFinite, value > 0 else {
            throw ImportError.invalidSetting("resolution")
        }
        let dpi = Float(Double(value) * multiplier)
        guard dpi.isFinite else { throw ImportError.invalidSetting("resolution") }
        recipe.resolution = Double(dpi)
    }

    private static func applyScaling(_ fields: [String: String], to recipe: OutputRecipe) throws {
        let modes: [(type: OutputRecipe.ScaleType, key: String, dimension: String)] = [
            (.width, "widthScale", "width"), (.height, "heightScale", "height"),
            (.boundingBox, "boundingBoxScale", "width"), (.widthAndHeight, "widthByHeightScale", "width"),
            (.longEdge, "longEdgeScale", "length"), (.shortEdge, "shortEdgeScale", "length")
        ]
        let method = try integer("scaleMethod", in: fields, default: 0)
        guard (0...modes.count).contains(method) else { throw ImportError.invalidSetting("scale mode") }
        var selectedType: OutputRecipe.ScaleType = .fixed
        if let fixed = fields["fixedScale"] {
            if let amount = positiveNumber(components(fixed)["amount"]), (amount * 100).isFinite {
                recipe.scaleType = .percentage
                recipe.scaleValue = amount * 100
                if method == 0 && amount != 1 { selectedType = .percentage }
            } else if method == 0 {
                throw ImportError.invalidSetting("scale percentage")
            }
        }

        for (index, mode) in modes.enumerated() {
            let active = method == index + 1
            let dimensions = components(fields[mode.key] ?? "")
            let height = positiveNumber(dimensions["height"])
            guard let unit = dimensions["unit"].flatMap(Int.init).flatMap(ExportScaleUnit.init(rawValue:)),
                  let value = positiveNumber(dimensions[mode.dimension]),
                  !mode.type.usesTwoDimensions || height != nil else {
                if active { throw ImportError.invalidSetting(mode.key) }
                continue
            }
            recipe.scaleType = mode.type
            recipe.scaleUnit = unit
            recipe.scaleValue = value
            if mode.type.usesTwoDimensions, let height { recipe.scaleHeight = height }
            if active { selectedType = mode.type }
        }
        recipe.scaleType = selectedType
    }

    private static func components(_ value: String) -> [String: String] {
        var components: [String: String] = [:]
        for entry in value.split(separator: ";") {
            let pair = entry.split(separator: ":", maxSplits: 1)
            if pair.count == 2 { components[String(pair[0])] = String(pair[1]) }
        }
        return components
    }

    private static func integer(_ key: String, in fields: [String: String], default fallback: Int) throws -> Int {
        guard let value = fields[key] else { return fallback }
        guard let number = Int(value) else { throw ImportError.invalidSetting(key) }
        return number
    }

    private static func positiveNumber(_ value: String?) -> Double? {
        guard let value, let number = Double(value), number.isFinite, number > 0 else { return nil }
        return number
    }

    private static func namingFormat(_ value: String, isSubfolder: Bool) throws -> String {
        guard value.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") else { return value }
        let document = try XMLDocument(xmlString: value, options: [.nodeLoadExternalEntitiesNever])
        guard document.dtd == nil, let root = document.rootElement(), root.name == "TokenName" else {
            throw ImportError.unsupportedNameToken
        }
        return try (root.children ?? []).compactMap { node in
            guard let token = node as? XMLElement else { return nil }
            guard token.name == "Token" else { throw ImportError.unsupportedNameToken }
            switch token.attribute(forName: "Type")?.stringValue {
            case "1": return ExportNaming.Token.imageName.rawValue
            case "6": return ExportNaming.Token.jobName.rawValue
            case "12": return token.elements(forName: "Value").first?.stringValue ?? ""
            case "20": return ExportNaming.Token.recipeName.rawValue
            case "86" where !isSubfolder: return ExportNaming.Token.fileFormat.rawValue
            default: throw ImportError.unsupportedNameToken
            }
        }.joined()
    }
}
