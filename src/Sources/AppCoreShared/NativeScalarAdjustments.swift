import DataCore
import Foundation

/// The editable native layers behind a variant's effective scalar values.
/// Retaining each layer lets Undo restore an overridden style or a removed key.
struct NativeScalarAdjustments: Equatable {
    struct Layer: Equatable {
        let rowID: Int
        let styleID: String?
        let styleSource: String?
        var fields: [String: String]

        init?(row: [String: Any]) {
            guard let rowID = row["Z_PK"] as? Int else { return nil }
            self.rowID = rowID
            styleID = row["ZSTYLEUUID"] as? String
            styleSource = row["ZSTYLESOURCE"] as? String
            fields = NativeScalarAdjustments.columns.reduce(into: [:]) { result, field in
                if let value = row[field.value] as? NSNumber, value.doubleValue.isFinite {
                    result[field.key] = value.stringValue
                }
            }
            for (key, column) in NativeScalarAdjustments.textColumns {
                if let value = row[column] as? String { fields[key] = value }
            }
            if let flag = row["ZSTYLEMODIFIED"] as? NSNumber { fields["StyleModified"] = flag.stringValue }
        }

        fileprivate func differences(from old: Layer) -> [String: Any] {
            Set(fields.keys).union(old.fields.keys).reduce(into: [:]) { result, key in
                if !NativeScalarAdjustments.equal(fields[key], old.fields[key]),
                   let column = key == "StyleModified" ? "ZSTYLEMODIFIED" : NativeScalarAdjustments.storedColumns[key] {
                    result[column] = NativeScalarAdjustments.databaseValue(fields[key], for: key) ?? NSNull()
                }
            }
        }
    }

    static let columns = Dictionary(uniqueKeysWithValues:
        NativeImageSettings.numericKeys.map { ($0, "Z" + $0.uppercased()) })
        .merging(NativeImageSettings.numericAliases) { _, alias in alias }
    private static let textColumns = ["WhiteBalance": "ZWHITEBALANCE", "ICCProfile": "ZICCPROFILE", "FilmCurve": "ZFILMCURVE",
                                      "LensIdGuid": "ZLENSIDGUID", "LensRevisionIdGuid": "ZLENSREVISIONIDGUID",
                                      "LensGeoAbr": "ZLENSDISTORTION",
                                      "LccID": "ZLENSLCC", "LensLccBitmapHash": "ZLENSLCCBITMAPHASH"]
    static let storedColumns = columns.merging(textColumns) { _, text in text }

    let defaults: Layer
    var adjustments: Layer
    var styles: [Layer]
    let combined: Layer

    init?(defaults: [String: Any], adjustments: [String: Any], styles: [[String: Any]], combined: [String: Any]) {
        guard let defaults = Layer(row: defaults), let adjustments = Layer(row: adjustments),
              let combined = Layer(row: combined) else { return nil }
        self.defaults = defaults
        self.adjustments = adjustments
        self.styles = styles.compactMap(Layer.init(row:))
        self.combined = combined
    }

    static func read(for variant: VariantBase, reader: DatabaseReader) throws -> Self? {
        let rows = try reader.fetchVariantLayerRows(variantUUID: variant.variantUUID)
        func row(_ id: Int64) -> [String: Any] {
            rows.first { ($0["Z_PK"] as? Int).map(Int64.init) == id } ?? [:]
        }
        return Self(defaults: row(variant.defaultLayerRowID), adjustments: row(variant.adjustmentLayerRowID),
                    styles: rows.filter { $0["Z_ENT"] as? Int == 19 }, combined: row(variant.combinedSettingsRowID))
    }

    func hasSameRows(as old: Self) -> Bool {
        defaults.rowID == old.defaults.rowID && adjustments.rowID == old.adjustments.rowID
            && combined.rowID == old.combined.rowID && styles.map(\.rowID) == old.styles.map(\.rowID)
    }

    func effectiveValue(for key: String) -> String? {
        styles.reversed().lazy.compactMap { $0.fields[key] }.first ?? adjustments.fields[key] ?? defaults.fields[key]
    }

    mutating func set(_ values: [String: Double]) {
        for (key, value) in values where Self.columns[key] != nil && value.isFinite {
            set(NSNumber(value: value).stringValue, for: key)
        }
    }

    mutating func setLens(_ lens: LensAdjustment) {
        for (key, value) in lens.fields { set(value, for: key) }
    }

    mutating func setLCC(_ profile: LCCAdjustment?) {
        guard let profile else {
            reset(LCCAdjustment.nativeKeys)
            return
        }
        set(profile.id, for: "LccID")
        set(profile.bitmapHash, for: "LensLccBitmapHash")
        set(profile.color ? "1" : "0", for: "ColorCastCorrection")
        set(profile.uniform ? "1" : "0", for: "LensLccLightFalloff")
        set(NSNumber(value: profile.amount).stringValue, for: "LensLccLightFalloffAmount")
        set(profile.dust ? "1" : "0", for: "LensLCCDustRemovalEnabled")
    }

    mutating func setWhiteBalance(_ value: String) {
        set(value, for: "WhiteBalance")
    }

    mutating func setBaseCharacteristics(profile: String?, filmCurve: String?) {
        if let profile { set(profile, for: "ICCProfile") }
        if let filmCurve { set(filmCurve, for: "FilmCurve") }
    }

    private mutating func set(_ value: String, for key: String) {
        guard !Self.equal(effectiveValue(for: key), value) else { return }
        if let index = styles.lastIndex(where: { $0.fields[key] != nil }) {
            styles[index].fields[key] = value
            styles[index].fields["StyleModified"] = "1"
        } else {
            adjustments.fields[key] = value
        }
    }

    mutating func reset(_ keys: Set<String>) {
        for key in keys {
            adjustments.fields.removeValue(forKey: key)
            for index in styles.indices where styles[index].fields.removeValue(forKey: key) != nil {
                styles[index].fields["StyleModified"] = "1"
            }
        }
    }

    func updates(from old: Self) -> [Int: [String: Any]] {
        let editable = [adjustments] + styles
        let previous = [old.adjustments] + old.styles
        var updates: [Int: [String: Any]] = [:]
        var combinedUpdates: [String: Any] = [:]
        for (layer, stored) in zip(editable, previous) {
            let patch = layer.differences(from: stored)
            if !patch.isEmpty { updates[layer.rowID] = patch }
            for (key, column) in Self.storedColumns where patch[column] != nil {
                combinedUpdates[column] = Self.databaseValue(effectiveValue(for: key), for: key) ?? NSNull()
            }
        }
        if !combinedUpdates.isEmpty { updates[combined.rowID] = combinedUpdates }
        return updates
    }

    static func databaseValue(_ value: String?, for key: String) -> Any? {
        if textColumns[key] != nil { return value }
        return value.flatMap(Double.init)
    }

    static func equal(_ a: String?, _ b: String?) -> Bool {
        if let a, let b, let left = Double(a), let right = Double(b) { return left == right }
        return a == b
    }
}
