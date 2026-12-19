import DataCore
import Foundation
import ImageCore
import ImageIO

/// Immutable calibration plus per-variant switches. Preserve the actual XCon
/// bytes in history, so a redo never depends on reopening the reference RAW.
package struct LCCAdjustment: Sendable, Equatable {
    package let id: String
    package let displayName: String
    package let data: Data
    package let bitmapHash: String
    package let color: Bool
    package let dust: Bool
    package let hasDust: Bool
    package let uniform: Bool
    package let amount: Double

    static let maximumSize = 16 * 1024 * 1024
    static let nativeKeys: Set<String> = ["LccID", "LensLccBitmapHash", "ColorCastCorrection",
                                         "LensLccLightFalloff", "LensLccLightFalloffAmount", "LensLCCDustRemovalEnabled"]
    package static let keys: Set<String> = Set(nativeKeys.compactMap { NativeScalarAdjustments.storedColumns[$0] })
        .union(["ZLCC_PROFILE_UUID", "ZLCC_PROFILE_DATA", "ZLCC_PROFILE_NAME", "ZLCC_ACTIVE", "ZLCC_HAS_DUST",
                "ZLCC_LIGHTFALLOFF_ENABLED", "ZLCC_LIGHTFALLOFF_AMOUNT", "ZLCC_DUSTREMOVAL_ENABLED",
                "ZLCC_UNIFORMITY_ENABLED", "ZLCC_ERROR"])

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "LCCAdjustment", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func validate(_ name: String) throws {
        guard !name.isEmpty, name.utf8.count <= 200, name != ".", name != "..",
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil else {
            throw failure("Invalid LCC profile name.")
        }
    }

    package init(id: String = UUID().uuidString, displayName: String, data: Data,
                 color: Bool = true, dust: Bool = false, uniform: Bool = false, amount: Double = 100) throws {
        try Self.validate(id)
        try Self.validate(displayName)
        let profile = try NativeLCCProfile(data: data)
        guard profile.model == "Canon EOS R", profile.color.width == 6720, profile.color.height == 4480,
              (0...100).contains(amount) else { throw LCCColorCast.Failure.unsupported }
        guard !dust || profile.dust != nil else { throw Self.failure("The LCC profile has no dust removal data.") }
        self.hasDust = profile.dust != nil
        self.dust = dust
        self.id = id
        self.displayName = displayName
        self.data = data
        bitmapHash = profile.bitmapHash
        self.color = color
        self.uniform = uniform
        self.amount = amount
    }

    package static func current(on variant: VariantBase) throws -> Self? {
        guard let fields = variant.mcVariant?.properties else { return nil }
        return try read(fields)
    }

    package static func read(_ fields: [String: Any]) throws -> Self? {
        if let message = fields["ZLCC_ERROR"] as? String { throw failure(message) }
        guard let id = fields["ZLCC_PROFILE_UUID"] as? String else { return nil }
        guard let data = fields["ZLCC_PROFILE_DATA"] as? Data else { throw failure("Missing LCC profile.") }
        return try Self(id: id, displayName: fields["ZLCC_PROFILE_NAME"] as? String ?? id, data: data,
                        color: fields["ZLCC_ACTIVE"] as? Bool ?? true,
                        dust: fields["ZLCC_DUSTREMOVAL_ENABLED"] as? Bool ?? false,
                        uniform: fields["ZLCC_LIGHTFALLOFF_ENABLED"] as? Bool ?? false,
                        amount: fields["ZLCC_LIGHTFALLOFF_AMOUNT"] as? Double ?? 100)
    }

    static func install(_ profile: Self?, on model: MCVariant) {
        for key in keys { model.properties.removeValue(forKey: key) }
        guard let profile else { return }
        model.properties.merge([
            "ZLCC_PROFILE_UUID": profile.id, "ZLCC_PROFILE_NAME": profile.displayName,
            "ZLCC_PROFILE_DATA": profile.data, "ZLCC_ACTIVE": profile.color,
            "ZLCC_LIGHTFALLOFF_ENABLED": profile.uniform, "ZLCC_LIGHTFALLOFF_AMOUNT": profile.amount,
            "ZLCC_HAS_DUST": profile.hasDust, "ZLCC_DUSTREMOVAL_ENABLED": profile.dust,
            "ZLCC_UNIFORMITY_ENABLED": profile.uniform,
            "ZLENSLCC": profile.id, "ZLENSLCCBITMAPHASH": profile.bitmapHash,
            "ZLENSCOLORCASTENABLED": profile.color ? 1 : 0, "ZLENSDUSTREMOVALENABLED": profile.dust ? 1 : 0,
            "ZLENSLCCLIGHTFALLOFF": profile.uniform ? 1 : 0, "ZLENSLCCLIGHTFALLOFFAMOUNT": profile.amount
        ]) { _, new in new }
    }

    package static func apply(_ profile: Self?, to variant: VariantBase, lens: LensAdjustment? = nil) throws {
        guard !variant.isReadOnly, let model = variant.mcVariant, var state = variant.nativeScalarAdjustments,
              variant.hasLoadedPersistedLayers, DataCoreManager.shared.db != nil,
              let document = variant.persistedDocumentURL, document == DataCoreManager.shared.documentURL?.standardizedFileURL else {
            throw failure("Open the image in a session or catalog to edit its LCC profile.")
        }
        try DataCoreManager.shared.writer().requireIndependentTransaction()
        if let profile {
            guard let image = variant.image, let url = image.maskingImageURL,
                  ["cr3", "eip"].contains(url.pathExtension.lowercased()),
                  image.pixelWidth == 0 || image.pixelWidth == 6720,
                  image.pixelHeight == 0 || image.pixelHeight == 4480 else {
                throw LCCColorCast.Failure.unsupported
            }
            if profile.id != model.properties["ZLCC_PROFILE_UUID"] as? String,
               let source = OriginalImageInput.imageSource(at: url, options: [kCGImageSourceShouldCache: false] as CFDictionary),
               let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
               let camera = tiff[kCGImagePropertyTIFFModel] as? String, camera != "Canon EOS R" {
                throw LCCColorCast.Failure.unsupported
            }
        }
        if let lens {
            try LensAdjustment.validateCamera(on: variant)
            state.setLens(lens)
        }
        state.setLCC(profile)
        guard state != variant.nativeScalarAdjustments else { return }
        try LensAdjustment.commit(state, on: variant, model: model, name: "LCC") {
            install(profile, on: model)
            if lens != nil { LensAdjustment.install(state, on: model) }
        }
    }

    private static func location(id: String, original: URL, database: URL, type: Int?, reading: Bool) throws
        -> PersistedMaskLoader.Location {
        try validate(id)
        switch type {
        case 0:
            let folder = reading ? NativeImageSettings.settingsFolder(for: original) ?? "Settings1674" : "Settings1674"
            return .init(rootURL: original.deletingLastPathComponent(),
                         relativePath: "CaptureOne/\(folder)/\(original.lastPathComponent).\(id).lcc")
        case 1:
            return .init(rootURL: database.deletingLastPathComponent(), relativePath: "Adjustments/LCC/\(id).lcc")
        default: throw failure("Unknown LCC storage layout.")
        }
    }

    static func hydrate(_ variant: VariantBase, original: URL, database: URL, type: Int?, reader: DatabaseReader) {
        guard let model = variant.mcVariant, let state = variant.nativeScalarAdjustments else { return }
        func value(_ key: String) -> String? { state.effectiveValue(for: key) ?? state.combined.fields[key] }
        let id = value("LccID") ?? ""
        let hash = value("LensLccBitmapHash") ?? ""
        guard !id.isEmpty || !hash.isEmpty else { return }
        do {
            guard !id.isEmpty else { throw failure("LCC bitmap has no associated profile name.") }
            try validate(id)
            guard let dust = Double(value("LensLCCDustRemovalEnabled") ?? "0"), dust == 0 || dust == 1 else {
                throw failure("Invalid LCC dust removal setting.")
            }
            let registration = try reader.lccRegistration(name: id)
            let data: Data
            if type == 0, original.pathExtension.lowercased() == "eip" {
                data = try EIPManager.shared.lccData(id: id, in: EIPZIPDirectory(url: original))
            } else {
                let source = try location(id: id, original: original, database: database, type: type, reading: true)
                let file = try CatalogExportProfiles.requiredFile(root: source.rootURL, path: source.relativePath,
                                                                  fileManager: .default)
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                data = try PersistedMaskLoader.read(handle, limit: maximumSize)
            }
            if let registration, registration.hash != CatalogExportProfiles.lccRegistrationHash(profileData: data) {
                throw failure("The registered LCC file has changed.")
            }
            let profile = try Self(id: id, displayName: registration?.displayName ?? id, data: data,
                                   color: Double(value("ColorCastCorrection") ?? "1") != 0,
                                   dust: dust == 1,
                                   uniform: Double(value("LensLccLightFalloff") ?? "0") != 0,
                                   amount: Double(value("LensLccLightFalloffAmount") ?? "100") ?? .nan)
            guard hash.isEmpty || profile.bitmapHash == hash.uppercased() else {
                throw failure("The LCC reference bitmap does not match.")
            }
            install(profile, on: model)
        } catch {
            model.properties["ZLCC_ERROR"] = error.localizedDescription
            model.properties["ZLCC_PROFILE_UUID"] = id.isEmpty ? hash : id
        }
    }

    static func changed(_ current: NativeScalarAdjustments, from previous: NativeScalarAdjustments) -> Bool {
        nativeKeys.contains { current.effectiveValue(for: $0) != previous.effectiveValue(for: $0) }
    }

    /// Once the current COS exists the session reader stops consulting older
    /// folders. Carry every referenced profile, including disabled adjustments,
    /// defaults and overridden styles on siblings. Never scan by prefix.
    static func migrateProfiles(settings: Data, from previous: URL, original: URL,
                                replacing: Self?, reader: DatabaseReader) throws -> [NativeMaskFileUpdate] {
        guard let parsed = NativeImageSettings(data: settings) else { throw failure("Invalid migrated settings.") }
        var references: [String: Set<String>] = [:]
        for variant in parsed.variants {
            let layers = [variant.defaults, variant.adjustments] + variant.styles + variant.locals.map(\.1)
            for layer in layers {
                guard let id = layer["ZLENSLCC"] as? String, !id.isEmpty else { continue }
                try validate(id)
                let hash = (layer["ZLENSLCCBITMAPHASH"] as? String ?? "").uppercased()
                references[id, default: []].insert(hash)
            }
        }
        let root = original.deletingLastPathComponent()
        let older = previous.deletingLastPathComponent().lastPathComponent
        var files: [NativeMaskFileUpdate] = []
        for (id, hashes) in references.sorted(by: { $0.key < $1.key }) {
            let name = original.lastPathComponent + "." + id + ".lcc"
            let previousPath = "CaptureOne/\(older)/\(name)"
            if let replacing, replacing.id == id {
                guard hashes.allSatisfy({ $0.isEmpty || $0 == replacing.bitmapHash }) else {
                    throw failure("Conflicting LCC bitmap references in the migrated settings.")
                }
                do {
                    let source = try CatalogExportProfiles.requiredFile(root: root, path: previousPath, fileManager: .default)
                    let handle = try FileHandle(forReadingFrom: source)
                    defer { try? handle.close() }
                    guard try PersistedMaskLoader.read(handle, limit: maximumSize) == replacing.data else {
                        throw failure("The old settings folder already has a different profile for this LCC name.")
                    }
                } catch CatalogExportProfiles.ResolutionError.missingProfile {
                    // A newly assigned ID has no previous file.
                }
                // The scalar transaction stages this exact profile separately.
                continue
            }
            let source = try CatalogExportProfiles.requiredFile(root: root, path: previousPath, fileManager: .default)
            let current = CatalogExportAuxiliaries.defaultSettingsFolderName
            let target = PersistedMaskLoader.Location(rootURL: root, relativePath: "CaptureOne/\(current)/\(name)",
                                                       fallbackFile: source)
            let file = try NativeMaskFileUpdate(location: target, maximumSize: maximumSize)
            guard let bytes = file.originalBytes else { throw failure("Missing previous LCC profile.") }
            if !file.needsCopy {
                let handle = try FileHandle(forReadingFrom: source)
                defer { try? handle.close() }
                guard try PersistedMaskLoader.read(handle, limit: maximumSize) == bytes else {
                    throw failure("A different LCC profile already exists in the current settings folder.")
                }
            }
            if let registration = try reader.lccRegistration(name: id),
               registration.hash != CatalogExportProfiles.lccRegistrationHash(profileData: bytes) {
                throw failure("The previous LCC profile differs from its registration.")
            }
            let bitmap = try NativeLCCProfile(data: bytes).bitmapHash
            guard hashes.allSatisfy({ $0.isEmpty || $0 == bitmap }) else {
                throw failure("The previous LCC profile differs from its bitmap reference.")
            }
            if file.needsCopy {
                try file.stage(bytes)
                files.append(file)
            }
        }
        return files
    }

    func stage(original: URL, database: URL, type: Int?, writer: DatabaseWriter) throws -> NativeMaskFileUpdate? {
        try writer.registerLCC(name: id, displayName: displayName,
                               fileHash: CatalogExportProfiles.lccRegistrationHash(profileData: data))
        if type == 0, original.pathExtension.lowercased() == "eip" { return nil }
        let target = try Self.location(id: id, original: original, database: database, type: type, reading: false)
        let file = try NativeMaskFileUpdate(location: target, maximumSize: Self.maximumSize)
        if let existing = file.originalBytes {
            guard existing == data else { throw Self.failure("Another LCC profile already exists at this location.") }
            return nil
        }
        try file.stage(data)
        return file
    }
}
