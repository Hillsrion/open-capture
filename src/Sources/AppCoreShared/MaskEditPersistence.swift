import Foundation

/// Completes a mask interaction before its history group closes. Detached preview
/// variants remain in-memory; attached variants must publish their native assets.
public enum MaskEditPersistence {
    @discardableResult
    public static func commit(_ variant: VariantBase, restoring previous: COVariantHistorySnapshot) -> Bool {
        do {
            _ = try LayerStackPersistence.synchronize(variant)
            return true
        } catch {
            previous.apply(to: variant)
            NotificationCenter.default.post(name: .COLayerPersistenceDidFail, object: variant,
                                            userInfo: ["message": error.localizedDescription])
            return false
        }
    }
}
