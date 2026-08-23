import Foundation

/// Reconstructed Style model (STY-001).
/// Based on .costyle XML structure discovered in AppCoreShared.
public struct COStyle: Identifiable, Codable {
    /// Capture One's embedded UUID when available, otherwise a deterministic content ID.
    /// Styles created in-app keep the legacy name-based ID for source compatibility.
    public var id: String
    public var name: String
    public var category: String
    public var sourceUUID: String?
    public var source: String?
    public var engineVersion: Int?
    
    /// The map of adjustments stored in the style.
    public var adjustments: [String: AnyCodable]
    
    public init(
        id: String? = nil,
        name: String,
        category: String = "User Styles",
        sourceUUID: String? = nil,
        source: String? = nil,
        engineVersion: Int? = nil,
        adjustments: [String: AnyCodable] = [:]
    ) {
        self.id = id ?? name
        self.name = name
        self.category = category
        self.sourceUUID = sourceUUID
        self.source = source
        self.engineVersion = engineVersion
        self.adjustments = adjustments
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case category
        case sourceUUID
        case source
        case engineVersion
        case adjustments
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? name
        category = try container.decodeIfPresent(String.self, forKey: .category) ?? "User Styles"
        sourceUUID = try container.decodeIfPresent(String.self, forKey: .sourceUUID)
        source = try container.decodeIfPresent(String.self, forKey: .source)
        engineVersion = try container.decodeIfPresent(Int.self, forKey: .engineVersion)
        adjustments = try container.decodeIfPresent([String: AnyCodable].self, forKey: .adjustments) ?? [:]
    }
}

/// A collection of styles (Folder).
public struct StylePack: Identifiable {
    public var id: String { name }
    public var name: String
    public var styles: [COStyle]
}
