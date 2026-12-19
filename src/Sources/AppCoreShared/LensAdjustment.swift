import DataCore
import Foundation
import ImageCore

/// The complete calibrated distortion group for one variant. LensGeoAbr is
/// a curve, not a percent. Never infer a curve from an unknown revision.
package struct LensAdjustment: Equatable {
    package let profile: LensDistortionProfile
    package let amount: Double
    package let hideDistortedAreas: Bool

    static let nativeKeys: Set<String> = ["LensIdGuid", "LensRevisionIdGuid", "LensGeoAbr", "GeometryCanvasClipping"]
    static let keys = Set(nativeKeys.compactMap { NativeScalarAdjustments.storedColumns[$0] })

    package init?(profile: LensDistortionProfile, amount: Double, hideDistortedAreas: Bool) {
        guard (0...100).contains(amount) else { return nil }
        self.profile = profile
        self.amount = amount
        self.hideDistortedAreas = hideDistortedAreas
    }

    /// The observed Settings153 defaults, only on the measured sensor.
    static func automatic(original: URL, metadata: MetadataSynchronizer.OriginalMetadata) -> Self? {
        guard ["cr3", "eip"].contains(original.pathExtension.lowercased()),
              metadata.cameraModel == "Canon EOS R" else { return nil }
        switch metadata.lensModel {
        case "RF35mm F1.8 MACRO IS STM": return Self(profile: .rf35Macro, amount: 0, hideDistortedAreas: true)
        case "RF85mm F2 MACRO IS STM": return Self(profile: .rf85Macro, amount: 100, hideDistortedAreas: true)
        default: return nil
        }
    }

    var fields: [String: String] {
        // The nonlocalized formatter follows printf. A localized formatter
        // rounds the last significant digit of two RF coordinates differently.
        func coordinate(_ v: Float) -> String { String(format: "%.15g", Double(v)) }
        let nodes = profile.nodes.map { coordinate($0.0) + "," + coordinate($0.1) }.joined(separator: ";")
        let dose = String(format: "%.6f", amount)
        return ["LensIdGuid": profile.rawValue, "LensRevisionIdGuid": profile.revision,
                "LensGeoAbr": nodes + "|" + dose + "|1|100|-1", "GeometryCanvasClipping": hideDistortedAreas ? "2" : "1"]
    }

    var columns: [String: Any] {
        fields.reduce(into: [:]) { result, pair in
            if let column = NativeScalarAdjustments.storedColumns[pair.key] {
                result[column] = NativeScalarAdjustments.databaseValue(pair.value, for: pair.key)
            }
        }
    }

    package static func hasProfile(_ properties: [String: Any]) -> Bool {
        ["ZLENSIDGUID", "ZLENSREVISIONIDGUID", "ZLENSDISTORTION"].contains {
            guard let value = properties[$0] as? String else { return false }
            return !value.isEmpty
        }
    }

    // The RAW/proxy loader already identifies the camera for the white
    // balance calibration. Lens IDs alone say nothing about sensor pitch.
    package static func current(on variant: VariantBase) -> Self? {
        guard let fields = variant.mcVariant?.properties, let lens = read(fields),
              variant.image?.originalWhiteBalance?.profile.cameraModel == "Canon EOS R" else { return nil }
        return lens
    }

    package static func read(_ properties: [String: Any]) -> Self? {
        guard let id = properties["ZLENSIDGUID"] as? String,
              let profile = LensDistortionProfile(rawValue: id.uppercased()),
              (properties["ZLENSREVISIONIDGUID"] as? String)?.uppercased() == profile.revision,
              let text = properties["ZLENSDISTORTION"] as? String, text.utf8.count <= 1024 else { return nil }
        let parts = text.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 5, let amount = Double(parts[1]), parts[2] == "1", parts[3] == "100", parts[4] == "-1" else {
            return nil
        }
        let nodes = parts[0].split(separator: ";", omittingEmptySubsequences: false)
        guard nodes.count == profile.nodes.count else { return nil }
        for (pair, expected) in zip(nodes, profile.nodes) {
            let xy = pair.split(separator: ",", omittingEmptySubsequences: false)
            guard xy.count == 2, Float(xy[0]) == expected.0, Float(xy[1]) == expected.1 else { return nil }
        }
        let clipping = VariantCanvasGeometry.number(properties["ZGEOMETRYCANVASCLIPPING"]) ?? 2
        guard clipping == 1 || clipping == 2 else { return nil }
        return Self(profile: profile, amount: amount, hideDistortedAreas: clipping == 2)
    }

    // ImageCore leaves amounts below one percent inactive.
    var renderAmount: Float { amount < 1 ? 0 : Float(amount) }

    static func install(_ state: NativeScalarAdjustments, on model: MCVariant) {
        model.properties.removeValue(forKey: ZLENS_DISTORTION)
        for key in nativeKeys {
            if let column = NativeScalarAdjustments.storedColumns[key] {
                model.properties[column] = NativeScalarAdjustments.databaseValue(state.effectiveValue(for: key), for: key)
            }
        }
    }

    package static func apply(_ value: Self, to variant: VariantBase) throws {
        guard !variant.isReadOnly, let model = variant.mcVariant, var state = variant.nativeScalarAdjustments,
              variant.hasLoadedPersistedLayers, DataCoreManager.shared.db != nil,
              let document = variant.persistedDocumentURL, document == DataCoreManager.shared.documentURL?.standardizedFileURL else {
            throw NSError(domain: "LensAdjustment", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Open the image in a writable session or catalog to edit its lens profile."])
        }
        if read(model.properties) == value { return }
        try validateCamera(on: variant)
        try DataCoreManager.shared.writer().requireIndependentTransaction()
        state.setLens(value)
        try commit(state, on: variant, model: model, name: "Lens Correction") {
            install(state, on: model)
        }
    }

    static func validateCamera(on variant: VariantBase) throws {
        guard let image = variant.image, !image.isOffline, !image.isMissing,
              let camera = image.originalWhiteBalance, camera.cachedGeometry == nil,
              camera.profile.cameraModel == "Canon EOS R" else {
            throw NSError(domain: "LensAdjustment", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "These profiles require an available Canon EOS R original."])
        }
    }

    /// Clipboard application can replace both calibration groups. Publish
    /// the companion file, scalar layers and history as one transaction.
    static func commit(_ state: NativeScalarAdjustments, on variant: VariantBase, model: MCVariant,
                       name: String, install: () -> Void) throws {
        let previous = model.properties
        let modified = variant.isModified
        var failure: Error?
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: name) {
            install()
            variant.isModified = true
            do { try LayerStackPersistence.saveScalarState(state, on: variant) }
            catch {
                model.properties = previous
                variant.isModified = modified
                failure = error
            }
        }
        if let failure { throw failure }
    }
}
