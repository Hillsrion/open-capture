import AppCoreShared
import DataCore
import Foundation
import ImageCore

/// An ordinal is only meaningful inside the exact owned Vec selected in the
/// current viewer. Undo, document replacement and asset changes invalidate it.
struct NativeRepairArrowSelection {
    private weak var variant: VariantBase?
    private weak var layer: LayerBase?
    private weak var image: ImageBase?
    private let imagePath: String?
    private let documentGeneration: UUID
    let asset: NativeMaskAsset
    let index: Int

    init?(variant: VariantBase, layer: LayerBase, asset: NativeMaskAsset, index: Int) {
        guard variant.activeLayer === layer, layer.nativeMaskAsset == asset,
              asset.coverMetadata?.arrows.indices.contains(index) == true else { return nil }
        self.variant = variant; self.layer = layer
        image = variant.image; imagePath = variant.image?.path
        documentGeneration = DataCoreManager.shared.databaseGeneration
        self.asset = asset; self.index = index
    }

    func matches(variant: VariantBase, layer: LayerBase) -> Bool {
        self.variant === variant && self.layer === layer && variant.activeLayer === layer
            && variant.image === image && variant.image?.path == imagePath
            && layer.nativeMaskAsset == asset && variant.isAlive
            && documentGeneration == DataCoreManager.shared.databaseGeneration
    }

    @discardableResult
    func delete(from variant: VariantBase, layer: LayerBase) throws -> Bool {
        guard matches(variant: variant, layer: layer), !variant.isReadOnly else { return false }
        let transaction = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        guard transaction.source == asset else { return false }
        return try transaction.apply(.delete(index: index))
    }
}
