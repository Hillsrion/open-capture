import Foundation
import ImageCore

public enum COBooleanMaskOperator: Int {
    case add = 0
    case intersect = 1
    case subtract = 2
}

public class COMaskCompositionEngine {

    public static func supportsLegacyCombination(_ layers: [LayerBase]) -> Bool {
        // MEASURED (the geometry oracle's compound-combine-dng mode,
        // COMPOSITE_NOTES.md "The AI Select commit"): the native combine
        // back-end (IC_MaskCompositeBuild) REFUSES a type-255 compound
        // operand outright - status 4, "does not currently support nested
        // composite masks" - in every list position, so a graph operand can
        // never be combined, even into a new drawing layer.
        !layers.isEmpty && layers.allSatisfy { $0.nativeMaskAsset == nil }
    }

    /// Layer-aware entry point; the pixel-only helpers cannot validate ownership.
    @discardableResult
    public static func applyLegacyCombination(
        to variant: VariantBase, layerIDs: Set<String>, operation: COBooleanMaskOperator, createNewLayer: Bool
    ) -> Bool {
        let layers = variant.layers.filter { layerIDs.contains($0.id) }
        guard layers.count == layerIDs.count, supportsLegacyCombination(layers) else { return false }
        let targetSize = layers.first?.resolvedMaskSize(imageSize: variant.image?.size)
        var resultingMask = layers.first?.mask
        for layer in layers.dropFirst() {
            guard let operand = resample(mask: layer.mask,
                                         from: layer.resolvedMaskSize(imageSize: variant.image?.size),
                                         to: targetSize) else { continue }
            resultingMask = combine(mask1: resultingMask, mask2: operand, operation: operation)
        }

        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Combine Masks") {
            if createNewLayer {
                let layer = COLayerManager.shared.createLayer(for: variant, name: "Combined Mask", type: .adjustment)
                layer.setMask(resultingMask, preferredSize: targetSize)
            } else if let firstID = layerIDs.first, let layer = layers.first(where: { $0.id == firstID }) {
                layer.setMask(resultingMask, preferredSize: targetSize)
                layer.objectWillChange.send()
                variant.isModified = true
            }
        }
        return true
    }

    /// Resamples a raster mask while preserving soft edges. The original performs
    /// this through `ICMaskHandle`; this CPU path keeps mixed-resolution masks valid.
    public static func resample(
        mask: [Float]?,
        from sourceSize: CGSize?,
        to destinationSize: CGSize?
    ) -> [Float]? {
        guard let mask, let destinationSize else { return mask }
        let destinationWidth = Int(destinationSize.width.rounded())
        let destinationHeight = Int(destinationSize.height.rounded())
        guard destinationWidth > 0, destinationHeight > 0 else { return nil }
        if mask.count == destinationWidth * destinationHeight,
           sourceSize == nil || sourceSize == destinationSize {
            return mask
        }
        guard let sourceSize else { return nil }
        let sourceWidth = Int(sourceSize.width.rounded())
        let sourceHeight = Int(sourceSize.height.rounded())
        guard sourceWidth > 0, sourceHeight > 0,
              sourceWidth * sourceHeight == mask.count else { return nil }

        var result = [Float](repeating: 0, count: destinationWidth * destinationHeight)
        for y in 0..<destinationHeight {
            let sourceY = (Float(y) + 0.5) * Float(sourceHeight) / Float(destinationHeight) - 0.5
            let y0 = max(0, min(sourceHeight - 1, Int(floor(sourceY))))
            let y1 = min(sourceHeight - 1, y0 + 1)
            let fy = max(0, min(1, sourceY - Float(y0)))
            for x in 0..<destinationWidth {
                let sourceX = (Float(x) + 0.5) * Float(sourceWidth) / Float(destinationWidth) - 0.5
                let x0 = max(0, min(sourceWidth - 1, Int(floor(sourceX))))
                let x1 = min(sourceWidth - 1, x0 + 1)
                let fx = max(0, min(1, sourceX - Float(x0)))
                let top = mask[y0 * sourceWidth + x0] * (1 - fx) + mask[y0 * sourceWidth + x1] * fx
                let bottom = mask[y1 * sourceWidth + x0] * (1 - fx) + mask[y1 * sourceWidth + x1] * fx
                result[y * destinationWidth + x] = top * (1 - fy) + bottom * fy
            }
        }
        return result
    }
    
    public static func combine(mask1: [Float]?, mask2: [Float]?, operation: COBooleanMaskOperator) -> [Float]? {
        guard let m1 = mask1 else {
            if operation == .intersect {
                return mask2 != nil ? [Float](repeating: 0.0, count: mask2!.count) : nil
            }
            if operation == .subtract {
                return mask2 != nil ? [Float](repeating: 0.0, count: mask2!.count) : nil
            }
            return mask2
        }
        guard let m2 = mask2 else {
            if operation == .intersect {
                return [Float](repeating: 0.0, count: m1.count)
            }
            return m1
        }
        
        let count = min(m1.count, m2.count)
        guard count > 0 else { return nil }
        var result = [Float](repeating: 0.0, count: count)
        
        for i in 0..<count {
            switch operation {
            case .add:
                result[i] = min(1.0, m1[i] + m2[i])
            case .intersect:
                result[i] = min(m1[i], m2[i]) // using min for intersection of masks (0..1)
            case .subtract:
                result[i] = max(0.0, m1[i] - m2[i])
            }
        }
        return result
    }
}
