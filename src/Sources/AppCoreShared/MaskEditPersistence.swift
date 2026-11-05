import Foundation
import DataCore
import ImageCore

/// Completes a mask interaction before its history group closes. Detached preview
/// variants remain in-memory; attached variants must publish their native assets.
public enum MaskEditPersistence {
    @discardableResult
    public static func commit(_ variant: VariantBase, restoring previous: COVariantHistorySnapshot,
                              expectedDatabaseGeneration: UUID? = nil, canonicalizingDrawingLayers: Set<String> = [],
                              rasterizingDrawingLayers: Set<String> = [], cleaningAIMetadataLayers: Set<String> = [],
                              nativePrimitiveReplacements: [String: NativeMaskArchive] = [:],
                              expectedStack: LayerStackPersistenceExpectation? = nil) -> Bool {
        do {
            if variant.hasLoadedPersistedLayers, let expectedDatabaseGeneration,
               expectedDatabaseGeneration != DataCoreManager.shared.databaseGeneration {
                throw failure("The active document changed before the mask edit finished.")
            }
            let saved = try LayerStackPersistence.synchronize(variant, canonicalizingDrawingLayers: canonicalizingDrawingLayers,
                                                              rasterizingDrawingLayers: rasterizingDrawingLayers,
                                                              cleaningAIMetadataLayers: cleaningAIMetadataLayers,
                                                              nativePrimitiveReplacements: nativePrimitiveReplacements,
                                                              expectedStack: expectedStack)
            guard saved || !variant.hasLoadedPersistedLayers else {
                throw failure("The edited variant is no longer in the active document.")
            }
            return true
        } catch {
            previous.apply(to: variant)
            NotificationCenter.default.post(name: .COLayerPersistenceDidFail, object: variant,
                                            userInfo: ["message": error.localizedDescription])
            return false
        }
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NativeMaskPersistence", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
