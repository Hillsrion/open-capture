import Foundation

/// Binds EACH copied local-layer mask, not one UUID map shared by an entire image.
/// Native clipboard 0x266350 clones options=1 once per layer; two source layers can
/// share a UUID and still require two distinct destination masks.
public struct CatalogExportMaskBindings {
    public struct Reference: Equatable {
        public let layerRowID: Int
        public let variantRowID: Int
        public let imageRowID: Int
        public let sourceID: UUID
    }

    public enum BindingError: Error, Equatable {
        case invalidReference
        case unsupportedLayer(Int)
        case incompleteCoverage
        case reusedSourceID
        case duplicateDestinationID
        case sourceRevisionMismatch
    }

    public let replacements: [Int: UUID]
    private let expectedReferences: [Int: Reference]

    public init(graph: CatalogExportGraph, replacements: [Int: UUID]) throws {
        let references = try Self.references(in: graph)
        let expected = Dictionary(uniqueKeysWithValues: references.map { ($0.layerRowID, $0.sourceID) })
        guard Set(replacements.keys) == Set(expected.keys) else { throw BindingError.incompleteCoverage }
        var sourceIDs = Set(expected.values)
        // Native containerByApplyingRetouchingLayersList:masks: (0x112250) keeps
        // source retouch mask objects and UUIDs; never turn them into local clones.
        for face in graph.retouchingLayers {
            for (key, value) in face where key.hasSuffix("MASKUUID") {
                if let id = try Self.uuid(value) { sourceIDs.insert(id) }
            }
        }
        guard sourceIDs.isDisjoint(with: replacements.values) else { throw BindingError.reusedSourceID }
        guard Set(replacements.values).count == replacements.count else { throw BindingError.duplicateDestinationID }
        self.expectedReferences = Dictionary(uniqueKeysWithValues: references.map { ($0.layerRowID, $0) })
        self.replacements = replacements
    }

    /// Deterministic layer order; a repeated source ID deliberately remains repeated.
    public static func references(in graph: CatalogExportGraph) throws -> [Reference] {
        var owners: [Int: Int] = [:]
        let imageIDs = Set(graph.originals.map(\.imageRowID))
        for variant in graph.variants {
            guard let id = variant["Z_PK"] as? Int, id > 0,
                  let image = variant["ZIMAGE"] as? Int, imageIDs.contains(image),
                  owners.updateValue(image, forKey: id) == nil else { throw BindingError.invalidReference }
        }
        var result: [Reference] = []
        var seen = Set<Int>()
        for layer in graph.layers {
            guard let id = layer["Z_PK"] as? Int, id > 0, seen.insert(id).inserted else { throw BindingError.invalidReference }
            guard let sourceID = try uuid(layer["ZMASKUUID"]) else { continue }
            // Measured BLOCKED(original parity): ENT43 is CloneLayer in the measured
            // ZENTITIES registry, but its export binding - and the nonlocal/internal
            // layer mask handling - needs a real exported catalog with clone layers to
            // migrate against; they fail closed rather than being treated as ENT23 masks.
            guard (layer["Z_ENT"] as? Int) == 23 else { throw BindingError.unsupportedLayer(id) }
            guard let owner = layer["ZVARIANT"] as? Int, let image = owners[owner] else { throw BindingError.invalidReference }
            result.append(Reference(layerRowID: id, variantRowID: owner, imageRowID: image, sourceID: sourceID))
        }
        return result.sorted { $0.layerRowID < $1.layerRowID }
    }

    func validate(sourceReferences: [Int: Reference]) throws {
        guard sourceReferences == expectedReferences else { throw BindingError.sourceRevisionMismatch }
    }

    static func uuid(_ value: Any?) throws -> UUID? {
        guard let value, !(value is NSNull) else { return nil }
        guard let string = value as? String else { throw BindingError.invalidReference }
        if string.isEmpty { return nil }
        guard string.utf8.count == 36, let id = UUID(uuidString: string),
              id.uuidString.lowercased() == string.lowercased() else { throw BindingError.invalidReference }
        return id
    }
}
