import Foundation

/// Numeric settings supported by both the native local layer and the COS codec.
enum NativeLocalAdjustments {
    typealias Fields = [String: String]

    struct Saved {
        let rowID: Int64
        let fields: Fields
    }

    static let columns = NativeScalarAdjustments.columns.filter { _, column in
        legacyKeys.contains(String(column.dropFirst()).lowercased())
    }

    private static let legacyKeys = Set(LayerBase.modelCoreKeysByLegacyKey.keys.map { $0.lowercased() })
    // The supported numeric subset of +[POLocalAdjLayer keysWithDefaultSettings].
    static let defaultBackedKeys: Set<String> = ["ClarityMethod", "UsmRadius", "UsmThreshold", "UsmHaloControl"]

    static func rows(_ rows: [[String: Any]], excluding internalIDs: Set<Int>) -> [[String: Any]] {
        rows.filter { row in
            guard let id = row["Z_PK"] as? Int else { return false }
            return !internalIDs.contains(id) && row["Z_ENT"] as? Int != 19
        }
    }

    static func fields(from properties: [String: Any]) -> Fields {
        var properties = properties
        for (alias, column) in nativeLayerColumnsByToolKey {
            if let value = properties[alias] { properties[column] = value }
        }
        return columns.reduce(into: [:]) { result, field in
            if let value = properties[field.value] as? NSNumber, value.doubleValue.isFinite {
                result[field.key] = value.stringValue
            }
        }
    }

    static func changedKeys(from before: Fields, to after: Fields) -> Set<String> {
        Set(before.keys).union(after.keys).filter { !NativeScalarAdjustments.equal(before[$0], after[$0]) }
    }

    static func databaseValues(for keys: Set<String>, in fields: Fields) -> [String: Any] {
        keys.reduce(into: [:]) { result, key in
            if let column = columns[key] {
                result[column] = fields[key].flatMap(Double.init).map { $0 as Any } ?? NSNull()
            }
        }
    }
}
