import Foundation
import CoreGraphics

/// Reconstructed Data Model for Heal/Clone repair arrows (UI-006).
/// Based on disassembly of RepairArrow.
public class RepairArrow: Identifiable, Codable, ObservableObject {
    public let id: String
    @Published public var sourcePoint: CGPoint
    @Published public var destinationPoint: CGPoint
    public var type: ArrowType
    /// Radius relative to the image's longest edge.
    public var radius: CGFloat
    public var hardness: Float
    public var opacity: Float
    
    // Legacy renderer/UI roles, NOT IC_MaskCoverArrowType values. TODO(original
    // arrow integration): retain native Vec type/options/Float bits separately;
    // its runtime integer ID is regenerated on load and is not a saved Vec field.
    public enum ArrowType: Int, Codable {
        case heal = 0
        case clone = 1
    }
    
    enum CodingKeys: String, CodingKey {
        case id, sourcePoint, destinationPoint, type, radius, hardness, opacity
    }
    
    public init(
        id: String = UUID().uuidString,
        source: CGPoint,
        destination: CGPoint,
        type: ArrowType,
        radius: CGFloat = 0.02,
        hardness: Float = 0.5,
        opacity: Float = 1
    ) {
        self.id = id
        self.sourcePoint = source
        self.destinationPoint = destination
        self.type = type
        self.radius = radius
        self.hardness = hardness
        self.opacity = opacity
    }
    
    public required init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        sourcePoint = try container.decode(CGPoint.self, forKey: .sourcePoint)
        destinationPoint = try container.decode(CGPoint.self, forKey: .destinationPoint)
        type = try container.decode(ArrowType.self, forKey: .type)
        radius = try container.decodeIfPresent(CGFloat.self, forKey: .radius) ?? 0.02
        hardness = try container.decodeIfPresent(Float.self, forKey: .hardness) ?? 0.5
        opacity = try container.decodeIfPresent(Float.self, forKey: .opacity) ?? 1
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(sourcePoint, forKey: .sourcePoint)
        try container.encode(destinationPoint, forKey: .destinationPoint)
        try container.encode(type, forKey: .type)
        try container.encode(radius, forKey: .radius)
        try container.encode(hardness, forKey: .hardness)
        try container.encode(opacity, forKey: .opacity)
    }
}
