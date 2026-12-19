import Foundation
import ImageCore

public struct COVariantHistorySnapshot {
    public let properties: [String: Any]
    public let sourceSizeForNativeCrop: CGSize?
    fileprivate let modelLayers: [ModelLayerSnapshot]
    fileprivate let layers: [LayerSnapshot]
    fileprivate let activeLayerIndex: Int
    fileprivate let isModified: Bool
    private let nativeScalarAdjustments: NativeScalarAdjustments?

    /// Never transfer an automatic camera default just because another
    /// Details setting was copied. Only include an explicit calibration edit.
    package var lensOverride: LensAdjustment? {
        guard let state = nativeScalarAdjustments, LensAdjustment.nativeKeys.contains(where: {
            !NativeScalarAdjustments.equal(state.effectiveValue(for: $0), state.defaults.fields[$0])
        }) else { return nil }
        return LensAdjustment.read(properties)
    }
    fileprivate let annotations: Data?
    /// The variant-owned blemish protection mask (the measured variant-level
    /// datum the protection strokes and the reset must restore on undo).
    fileprivate let blemishProtectionMask: [Float]?
    fileprivate let blemishProtectionMaskWidth: Int
    fileprivate let blemishProtectionMaskHeight: Int
    fileprivate let blemishProtectionMaskUUID: UUID?

    /// Recreates the persisted adjustment-layer graph captured with this snapshot.
    public func makeModelLayerCopies(regeneratingKeys: Bool = false) -> [MCAdjLayer] {
        modelLayers.map { snapshot in
            let layer = MCAdjLayer(dictionary: snapshot.properties)
            if regeneratingKeys, snapshot.layerKey != nil {
                layer.layerKey = UUID().uuidString
            } else {
                layer.layerKey = snapshot.layerKey
            }
            return layer
        }
    }

    /// Recreates detached runtime layers for clipboard/style application.
    public func makeLayerCopies(
        context: ObjectContext?,
        regeneratingIdentifiers: Bool = false
    ) -> [LayerBase] {
        layers.map {
            $0.makeLayer(
                context: context,
                uuid: regeneratingIdentifiers ? UUID().uuidString : nil
            )
        }
    }

    /// Returns a detached copy of a persisted layer's settings for selective clipboard groups.
    public func modelLayerProperties(at index: Int) -> [String: Any]? {
        guard modelLayers.indices.contains(index) else { return nil }
        return modelLayers[index].properties
    }

    public func makeAnnotationsCopy() -> MCAnnotations {
        guard let annotations,
              let decoded = try? JSONDecoder().decode(MCAnnotations.self, from: annotations) else {
            return MCAnnotations()
        }
        return decoded
    }

    public init(variant: VariantBase) {
        properties = variant.mcVariant?.properties ?? [:]
        sourceSizeForNativeCrop = properties["ZCROP"] is String ? variant.image?.size : nil
        modelLayers = variant.mcVariant?.layers.map(ModelLayerSnapshot.init) ?? []
        layers = variant.layers.map(LayerSnapshot.init)
        activeLayerIndex = variant.activeLayerIndex
        isModified = variant.isModified
        nativeScalarAdjustments = variant.nativeScalarAdjustments
        annotations = encodeHistory(variant.annotations)
        blemishProtectionMask = variant.blemishProtectionMask
        blemishProtectionMaskWidth = variant.blemishProtectionMaskWidth
        blemishProtectionMaskHeight = variant.blemishProtectionMaskHeight
        blemishProtectionMaskUUID = variant.blemishProtectionMaskUUID
    }

    fileprivate init(properties: [String: Any]) {
        self.properties = properties
        sourceSizeForNativeCrop = nil
        modelLayers = []
        layers = []
        activeLayerIndex = 0
        isModified = true
        nativeScalarAdjustments = nil
        annotations = nil
        blemishProtectionMask = nil
        blemishProtectionMaskWidth = 0
        blemishProtectionMaskHeight = 0
        blemishProtectionMaskUUID = nil
    }

    public func apply(to variant: VariantBase) {
        if variant.mcVariant == nil { variant.mcVariant = MCVariant(dictionary: [:]) }
        variant.mcVariant?.properties = properties
        variant.mcVariant?.layers = modelLayers.map { snapshot in
            let layer = MCAdjLayer(dictionary: snapshot.properties)
            layer.layerKey = snapshot.layerKey
            return layer
        }
        variant.layers = layers.map { $0.makeLayer(context: variant.managedObjectContext) }
        variant.activeLayerIndex = variant.layers.isEmpty
            ? 0
            : min(max(activeLayerIndex, 0), variant.layers.count - 1)
        variant.isModified = isModified
        if let nativeScalarAdjustments { variant.nativeScalarAdjustments = nativeScalarAdjustments }
        if let annotations,
           let decoded = try? JSONDecoder().decode(MCAnnotations.self, from: annotations) {
            variant.annotations = decoded
        }
        if blemishProtectionMaskUUID != variant.blemishProtectionMaskUUID
            || blemishProtectionMaskWidth != variant.blemishProtectionMaskWidth
            || blemishProtectionMaskHeight != variant.blemishProtectionMaskHeight
            || blemishProtectionMask != variant.blemishProtectionMask {
            variant.restoreBlemishProtectionMaskState(
                uuid: blemishProtectionMaskUUID,
                width: blemishProtectionMaskWidth,
                height: blemishProtectionMaskHeight,
                samples: blemishProtectionMask
            )
        }
        variant.objectWillChange.send()
    }

    /// Committed state only: transient mask previews are intentionally excluded.
    public func isEquivalent(to other: COVariantHistorySnapshot) -> Bool {
        dictionariesEqual(properties, other.properties)
            && modelLayers.elementsEqual(other.modelLayers, by: { $0.isEquivalent(to: $1) })
            && layers.elementsEqual(other.layers, by: { $0.isEquivalent(to: $1) })
            && activeLayerIndex == other.activeLayerIndex
            && isModified == other.isModified
            && nativeScalarAdjustments == other.nativeScalarAdjustments
            && annotations == other.annotations
    }
}

private struct ModelLayerSnapshot {
    let properties: [String: Any]
    let layerKey: String?

    init(layer: MCAdjLayer) {
        properties = layer.properties
        layerKey = layer.layerKey
    }

    func isEquivalent(to other: ModelLayerSnapshot) -> Bool {
        layerKey == other.layerKey && dictionariesEqual(properties, other.properties)
    }
}

private struct LayerSnapshot {
    let uuid: String
    let name: String
    let opacity: Float
    let isVisible: Bool
    let type: LayerBase.LayerType
    let databaseRowID: Int64?
    let nativeLocalAdjustments: NativeLocalAdjustments.Fields?
    let maskUUID: String?
    let maskLoadingError: String?
    let mask: [Float]?
    let maskWidth: Int
    let maskHeight: Int
    let repairArrows: Data?
    let linearGradient: Data?
    let radialGradient: Data?
    let nativeProceduralParameters: Data?
    let nativeMaskAsset: NativeMaskAsset?
    let modelProperties: [String: Any]?
    let modelLayerKey: String?
    let magicBrushSettings: MagicBrushSettingsSnapshot?
    let magicEraserSettings: MagicBrushSettingsSnapshot?

    init(layer: LayerBase) {
        uuid = layer.uuid
        name = layer.name
        opacity = layer.opacity
        isVisible = layer.isVisible
        type = layer.type
        databaseRowID = layer.databaseRowID
        nativeLocalAdjustments = layer.nativeLocalAdjustments
        maskUUID = layer.maskUUID
        maskLoadingError = layer.maskLoadingError
        mask = layer.mask
        maskWidth = layer.maskWidth
        maskHeight = layer.maskHeight
        repairArrows = encodeHistory(layer.repairArrows)
        linearGradient = layer.linearGradient.flatMap(encodeHistory)
        radialGradient = layer.radialGradient.flatMap(encodeHistory)
        nativeProceduralParameters = layer.nativeProceduralParameters.flatMap(encodeHistory)
        nativeMaskAsset = layer.nativeMaskAsset
        modelProperties = layer.mcLayer?.properties
        modelLayerKey = layer.mcLayer?.layerKey
        if let magicLayer = layer as? VariantMagicBrushLayer {
            magicBrushSettings = MagicBrushSettingsSnapshot(settings: magicLayer.magicBrushSettings)
            magicEraserSettings = MagicBrushSettingsSnapshot(settings: magicLayer.magicEraserSettings)
        } else {
            magicBrushSettings = nil
            magicEraserSettings = nil
        }
    }

    func makeLayer(context: ObjectContext?, uuid replacementUUID: String? = nil) -> LayerBase {
        let restoredUUID = replacementUUID ?? uuid
        let layer: LayerBase
        if magicBrushSettings != nil || magicEraserSettings != nil {
            let magicLayer = VariantMagicBrushLayer(
                uuid: restoredUUID,
                name: name,
                type: type,
                context: context
            )
            magicBrushSettings?.apply(to: magicLayer.magicBrushSettings)
            magicEraserSettings?.apply(to: magicLayer.magicEraserSettings)
            layer = magicLayer
        } else {
            layer = LayerBase(uuid: restoredUUID, name: name, type: type, context: context)
        }
        layer.opacity = opacity
        layer.isVisible = isVisible
        layer.databaseRowID = replacementUUID == nil ? databaseRowID : nil
        layer.nativeLocalAdjustments = nativeLocalAdjustments
        layer.maskUUID = replacementUUID == nil ? maskUUID : nil
        if maskWidth > 0, maskHeight > 0 {
            layer.setMask(mask, width: maskWidth, height: maskHeight)
        } else {
            layer.mask = mask
        }
        layer.maskLoadingError = replacementUUID == nil ? maskLoadingError : nil
        let restoredRepairArrows = repairArrows.flatMap {
            try? JSONDecoder().decode([RepairArrow].self, from: $0)
        } ?? []
        layer.repairArrows = replacementUUID == nil
            ? restoredRepairArrows
            : restoredRepairArrows.map {
                RepairArrow(
                    source: $0.sourcePoint,
                    destination: $0.destinationPoint,
                    type: $0.type,
                    radius: $0.radius,
                    hardness: $0.hardness,
                    opacity: $0.opacity
                )
            }
        layer.linearGradient = linearGradient.flatMap { try? JSONDecoder().decode(LinearGradientMask.self, from: $0) }
        layer.radialGradient = radialGradient.flatMap { try? JSONDecoder().decode(RadialGradientMask.self, from: $0) }
        layer.nativeProceduralParameters = nativeProceduralParameters.flatMap {
            try? JSONDecoder().decode(NativeMaskArchive.ProceduralParameters.self, from: $0)
        }
        // Reattach only AFTER pixels and UUIDs; their setters invalidate native
        // descriptors. Detached clipboard copies retain the graph but no binding.
        if let nativeMaskAsset, nativeMaskAsset.coverMetadata != nil {
            layer.setNativeMaskAsset(nativeMaskAsset, bindingIdentity: false)
        } else { layer.nativeMaskAsset = nativeMaskAsset }
        if let modelProperties {
            layer.mcLayer = MCAdjLayer(dictionary: modelProperties)
            layer.mcLayer?.layerKey = replacementUUID != nil && modelLayerKey != nil
                ? UUID().uuidString
                : modelLayerKey
        }
        return layer
    }

    func isEquivalent(to other: LayerSnapshot) -> Bool {
        uuid == other.uuid
            && name == other.name
            && opacity == other.opacity
            && isVisible == other.isVisible
            && type == other.type
            && databaseRowID == other.databaseRowID
            && nativeLocalAdjustments == other.nativeLocalAdjustments
            && maskUUID == other.maskUUID
            && mask == other.mask
            && maskWidth == other.maskWidth
            && maskHeight == other.maskHeight
            && repairArrows == other.repairArrows
            && linearGradient == other.linearGradient
            && radialGradient == other.radialGradient
            && nativeProceduralParameters == other.nativeProceduralParameters
            && nativeMaskAsset == other.nativeMaskAsset
            && optionalDictionariesEqual(modelProperties, other.modelProperties)
            && modelLayerKey == other.modelLayerKey
            && magicBrushSettings == other.magicBrushSettings
            && magicEraserSettings == other.magicEraserSettings
    }
}

private struct MagicBrushSettingsSnapshot: Equatable {
    let size: Double
    let tolerance: Double
    let refineEdge: Double
    let opacity: Double
    let flow: Double
    let sampleEntirePhoto: Bool
    let sampledColor: [Float]?

    init(settings: MagicBrushSettings) {
        size = settings.size
        tolerance = settings.tolerance
        refineEdge = settings.refineEdge
        opacity = settings.opacity
        flow = settings.flow
        sampleEntirePhoto = settings.sampleEntirePhoto
        sampledColor = settings.sampledColor
    }

    func apply(to settings: MagicBrushSettings) {
        settings.size = size
        settings.tolerance = tolerance
        settings.refineEdge = refineEdge
        settings.opacity = opacity
        settings.flow = flow
        settings.sampleEntirePhoto = sampleEntirePhoto
        settings.sampledColor = sampledColor
    }
}

/// Represents one complete variant state in the history stack.
public struct COHistoryItem: Identifiable {
    public let id = UUID()
    public let timestamp: Date
    public let name: String
    public let snapshot: COVariantHistorySnapshot
    var metadataField: COUndoRedoManager.MetadataField?
    public var properties: [String: Any] { snapshot.properties }

    public init(name: String, variant: VariantBase) {
        self.name = name
        snapshot = COVariantHistorySnapshot(variant: variant)
        timestamp = Date()
    }

    public init(name: String, properties: [String: Any]) {
        self.name = name
        snapshot = COVariantHistorySnapshot(properties: properties)
        timestamp = Date()
    }
}

public final class COHistoryStack {
    private var stack: [COHistoryItem] = []
    private var currentIndex = -1
    private let maxDepth: Int

    public var canUndo: Bool { currentIndex > 0 }
    public var canRedo: Bool { currentIndex >= 0 && currentIndex < stack.count - 1 }
    public var isEmpty: Bool { stack.isEmpty }
    public var currentItem: COHistoryItem? {
        guard stack.indices.contains(currentIndex) else { return nil }
        return stack[currentIndex]
    }

    public init(maxDepth: Int = 100) {
        self.maxDepth = max(2, maxDepth)
    }

    @discardableResult
    public func push(item: COHistoryItem) -> Bool {
        if let currentItem, currentItem.snapshot.isEquivalent(to: item.snapshot) { return false }
        if currentIndex < stack.count - 1 {
            stack.removeSubrange((currentIndex + 1)..<stack.count)
        }
        stack.append(item)
        if stack.count > maxDepth { stack.removeFirst(stack.count - maxDepth) }
        currentIndex = stack.count - 1
        return true
    }

    public func undo() -> COHistoryItem? {
        step(.undo, applying: { _ in })
    }

    public func redo() -> COHistoryItem? {
        step(.redo, applying: { _ in })
    }

    enum Direction {
        case undo
        case redo
    }

    /// Leaves the cursor and both history branches intact if application fails.
    @discardableResult
    func step(_ direction: Direction, applying apply: (COHistoryItem) throws -> Void) rethrows -> COHistoryItem? {
        let targetIndex: Int
        switch direction {
        case .undo:
            guard canUndo else { return nil }
            targetIndex = currentIndex - 1
        case .redo:
            guard canRedo else { return nil }
            targetIndex = currentIndex + 1
        }
        let item = stack[targetIndex]
        try apply(item)
        currentIndex = targetIndex
        return item
    }

    public func clear() {
        stack.removeAll()
        currentIndex = -1
    }
}

private func dictionariesEqual(_ lhs: [String: Any], _ rhs: [String: Any]) -> Bool {
    NSDictionary(dictionary: lhs).isEqual(to: rhs)
}

private func optionalDictionariesEqual(_ lhs: [String: Any]?, _ rhs: [String: Any]?) -> Bool {
    switch (lhs, rhs) {
    case (nil, nil): return true
    case let (lhs?, rhs?): return dictionariesEqual(lhs, rhs)
    default: return false
    }
}

private func encodeHistory<T: Encodable>(_ value: T) -> Data? {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try? encoder.encode(value)
}
