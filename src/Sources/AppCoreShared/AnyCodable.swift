import Foundation

/// Reconstructed AnyCodable for type-safe adjustment storage.
public struct AnyCodable: Codable {
    public let value: Any
    
    public init(_ value: Any) {
        self.value = value
    }
    
    public init(from decoder: Decoder) throws {
        if let tagged = try? decoder.container(keyedBy: CodingKeys.self),
           let type = try tagged.decodeIfPresent(String.self, forKey: .type) {
            switch type {
            case "data":
                value = try tagged.decode(Data.self, forKey: .value)
            case "integer":
                value = try tagged.decode(Int.self, forKey: .value)
            case "int64":
                value = try tagged.decode(Int64.self, forKey: .value)
            case "unsignedInteger":
                value = try tagged.decode(UInt.self, forKey: .value)
            case "uint64":
                value = try tagged.decode(UInt64.self, forKey: .value)
            case "double":
                value = try tagged.decode(Double.self, forKey: .value)
            case "float":
                value = try tagged.decode(Float.self, forKey: .value)
            case "array":
                value = try tagged.decode([AnyCodable].self, forKey: .value).map(\.value)
            case "dictionary":
                value = try tagged.decode([String: AnyCodable].self, forKey: .value)
                    .mapValues(\.value)
            default:
                throw DecodingError.dataCorruptedError(
                    forKey: .type,
                    in: tagged,
                    debugDescription: "Unsupported AnyCodable tagged type: \(type)"
                )
            }
            return
        }

        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            value = NSNull()
        } else if let decoded = try? container.decode(Bool.self) {
            value = decoded
        } else if let decoded = try? container.decode(Double.self) {
            value = decoded
        } else if let decoded = try? container.decode(String.self) {
            value = decoded
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "AnyCodable value cannot be decoded"
            )
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        switch value {
        case is NSNull:
            var container = encoder.singleValueContainer()
            try container.encodeNil()
        case let value as Bool:
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case let value as Int:
            try encodeTagged(value, type: "integer", to: encoder)
        case let value as Int8:
            try encodeTagged(Int(value), type: "integer", to: encoder)
        case let value as Int16:
            try encodeTagged(Int(value), type: "integer", to: encoder)
        case let value as Int32:
            try encodeTagged(Int(value), type: "integer", to: encoder)
        case let value as Int64:
            try encodeTagged(value, type: "int64", to: encoder)
        case let value as UInt:
            try encodeTagged(value, type: "unsignedInteger", to: encoder)
        case let value as UInt8:
            try encodeTagged(UInt(value), type: "unsignedInteger", to: encoder)
        case let value as UInt16:
            try encodeTagged(UInt(value), type: "unsignedInteger", to: encoder)
        case let value as UInt32:
            try encodeTagged(UInt(value), type: "unsignedInteger", to: encoder)
        case let value as UInt64:
            try encodeTagged(value, type: "uint64", to: encoder)
        case let value as Double:
            try encodeTagged(value, type: "double", to: encoder)
        case let value as Float:
            try encodeTagged(value, type: "float", to: encoder)
        case let value as String:
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case let value as Data:
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode("data", forKey: .type)
            try container.encode(value, forKey: .value)
        case let value as [Any]:
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode("array", forKey: .type)
            try container.encode(value.map(AnyCodable.init), forKey: .value)
        case let value as [String: Any]:
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode("dictionary", forKey: .type)
            try container.encode(value.mapValues(AnyCodable.init), forKey: .value)
        default:
            throw EncodingError.invalidValue(
                value,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "Unsupported AnyCodable value type: \(type(of: value))"
                )
            )
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type = "$type"
        case value
    }

    private func encodeTagged<Value: Encodable>(
        _ value: Value,
        type: String,
        to encoder: Encoder
    ) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        try container.encode(value, forKey: .value)
    }
}
