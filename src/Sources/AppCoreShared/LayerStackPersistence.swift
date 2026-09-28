import DataCore
import Foundation

/// Synchronizes the editable local-layer stack with ZVARIANTLAYER.
public enum LayerStackPersistence {
    /// Returns false for detached variants that do not belong to the active document.
    @discardableResult
    public static func synchronize(_ variant: VariantBase) throws -> Bool {
        guard variant.hasLoadedPersistedLayers,
              DataCoreManager.shared.db != nil,
              try DataCoreManager.shared.reader().containsVariant(uuid: variant.variantUUID) else {
            return false
        }
        let locals = variant.layers.filter { $0.type != .background }
        let records = locals.enumerated().map { index, layer in
            LocalLayerRecord(
                rowID: layer.databaseRowID,
                index: index,
                name: layer.name,
                opacity: Double(layer.opacity),
                isVisible: layer.isVisible,
                maskUUID: layer.maskUUID
            )
        }
        let rowIDs = try DataCoreManager.shared.writer().synchronizeLocalLayers(
            variantUUID: variant.variantUUID,
            layers: records,
            isModified: variant.isModified
        )
        for (layer, rowID) in zip(locals, rowIDs) {
            layer.databaseRowID = rowID
            if layer.mcLayer == nil { layer.mcLayer = MCAdjLayer(dictionary: [:]) }
            layer.mcLayer?.layerKey = String(rowID)
            layer.mcLayer?.setObject(layer.name, forKey: "ZNAME")
            layer.mcLayer?.setObject(Double(layer.opacity * 100), forKey: "ZOPACITY")
            layer.mcLayer?.setObject(layer.isVisible ? 1 : 0, forKey: "ZENABLED")
            layer.mcLayer?.setObject(layer.maskUUID, forKey: "ZMASKUUID")
        }
        if let background = variant.layers.first(where: { $0.type == .background }), background.mcLayer == nil {
            background.mcLayer = MCAdjLayer(dictionary: variant.mcVariant?.properties ?? [:])
        }
        variant.mcVariant?.layers = variant.layers.compactMap(\.mcLayer)
        // TODO(original parity): persist raster mask assets and local repair-arrow
        // payloads before treating every layer operation as durable.
        return true
    }
}
