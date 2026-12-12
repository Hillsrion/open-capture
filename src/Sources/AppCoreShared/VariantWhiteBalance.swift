import DataCore
import Foundation
import ImageCore

/// Resolves the same White Balance values for the tool and the render snapshot.
package enum VariantWhiteBalance {
    package static func values(for variant: VariantBase) -> KelvinTint {
        resolved(for: variant).0
    }

    package static func presets(for variant: VariantBase) -> [CameraWhiteBalancePreset] {
        variant.image?.originalWhiteBalance?.presets ?? []
    }

    package static func cachedProxy(for variant: VariantBase) -> URL? {
        variant.image.flatMap { cachedProxy(for: $0) }
    }

    static func cachedProxy(for image: ImageBase) -> URL? {
        guard let original = image.maskingImageURL,
              original.pathExtension.lowercased() == "cr3" else { return nil }
        return cachedFiles(for: image)?.files.first { $0.kind == .proxy }?.sourceURL
    }

    package static func cachedFiles(for image: ImageBase) -> CatalogExportAuxiliaries.Inventory? {
        guard let original = image.maskingImageURL else { return nil }
        let database = DataCoreManager.shared
        let source: CatalogExportAuxiliaries.Source
        switch database.documentType {
        case 0:
            source = .session()
        case 1:
            guard let catalog = database.documentURL?.deletingLastPathComponent(),
                  let row = image.mcImage?.settings,
                  let sidecar = PersistedMaskLoader.nativeCatalogStem(row["ZSIDECARPATH"] as? String,
                                                                      originalURL: original, catalog: catalog),
                  let importDate = (row["ZIMPORTDATE"] as? NSNumber)?.doubleValue,
                  importDate.isFinite, importDate != 0 else { return nil }
            source = .catalog(.init(containingFolderURL: catalog, sidecarPath: sidecar, hasImportDate: true))
        default:
            return nil
        }
        return try? CatalogExportAuxiliaries.inventory(originalURL: original, source: source, options: [.proxies])
    }

    package static func mode(for variant: VariantBase) -> CameraWhiteBalancePreset.Mode? {
        let model = variant.mcVariant
        guard model?.objectForKey("ZKELVIN") == nil, model?.objectForKey("ZTINT") == nil else { return nil }
        guard let current = model?.objectForKey("ZWHITEBALANCE") else { return .shot }
        guard let gains = current as? String else { return nil }
        return presets(for: variant).first { $0.matches(gains: gains) }?.mode
    }

    static func resolved(for variant: VariantBase) -> (KelvinTint, RAWWhiteBalance?) {
        resolved(model: variant.mcVariant, variant: variant)
    }

    /// The comparison tool's Before image. WhiteBalance is not one of the
    /// geometry keys CompareBeforeSettingsProvider keeps (AppCoreShared
    /// 0x1ba524), so the stored balance is one of the reset keys and the
    /// camera's as-shot value applies.
    static func before(for variant: VariantBase) -> (KelvinTint, RAWWhiteBalance?) {
        resolved(model: nil, variant: variant)
    }

    private static func resolved(model: MCVariant?, variant: VariantBase) -> (KelvinTint, RAWWhiteBalance?) {
        let stored = model?.objectForKey("ZWHITEBALANCE")
        let camera = variant.image?.originalWhiteBalance
        let profile = camera?.profile
        let shot = camera?.presets.first { $0.mode == .shot }?.gains
        let cameraDefault = shot ?? variant.nativeScalarAdjustments?.defaults.fields["WhiteBalance"]
        let legacy = (stored as? Data).flatMap(oldValues)
        let asShot = cameraDefault.flatMap { profile?.kelvinTint(from: $0) }
        let currentGains = (stored as? String) ?? (stored == nil ? shot : nil)
        let native = currentGains.flatMap { profile?.kelvinTint(from: $0) }
        let values = KelvinTint(kelvin: number(model?.objectForKey("ZKELVIN")) ?? native?.kelvin ?? legacy?.kelvin ?? 5_000,
                                tint: number(model?.objectForKey("ZTINT")) ?? native?.tint ?? legacy?.tint ?? 0)
        guard native != nil || (legacy != nil && asShot != nil) else { return (values, nil) }
        return (values, RAWWhiteBalance(target: values, asShot: asShot))
    }

    package static func editedGains(for variant: VariantBase, kelvin: Float, tint: Float) -> String? {
        guard variant.nativeScalarAdjustments != nil,
              let profile = variant.image?.originalWhiteBalance?.profile,
              resolved(for: variant).1 != nil else { return nil }
        return profile.gains(for: KelvinTint(kelvin: kelvin, tint: tint))
    }

    private static func oldValues(_ data: Data) -> KelvinTint? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: NSNumber],
              let kelvin = number(object["kelvin"]), let tint = number(object["tint"]) else { return nil }
        return KelvinTint(kelvin: kelvin, tint: tint)
    }

    private static func number(_ value: Any?) -> Float? {
        let parsed = (value as? NSNumber)?.floatValue ?? (value as? String).flatMap(Float.init)
        guard let value = parsed, value.isFinite else { return nil }
        return value
    }
}
