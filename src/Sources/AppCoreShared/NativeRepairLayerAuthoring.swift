import DataCore
import Foundation
import ImageCore

/// Creates Clone and Heal layers that own a fresh zero-arrow native Cover.
/// The original saves a new repair layer's Cover before any stroke with the
/// measured empty layout (version 2, mask index, type, count 0), and the
/// layer's role reloads from that Cover type. From this state the ordinary
/// native transactions author the first stroke, placement or deletion.
public enum NativeRepairLayerAuthoring {

    /// Creates the layer, its owned empty Cover asset and the persisted stack
    /// row as one history item. Returns the active new layer.
    @discardableResult
    public static func createLayer(of type: LayerBase.LayerType, in variant: VariantBase,
                                   actionName: String? = nil) throws -> LayerBase {
        guard variant.isAlive, !variant.isReadOnly else {
            throw failure("A new repair layer requires an editable variant.")
        }
        let coverType: UInt32
        switch type {
        case .clone: coverType = 1
        case .heal: coverType = 2
        default: throw failure("Only Clone and Heal layers own a native Cover.")
        }
        guard let image = variant.image else {
            throw failure("A new repair layer requires the source image.")
        }
        let previous = COVariantHistorySnapshot(variant: variant)
        var created: LayerBase?
        var caught: Error?
        COUndoRedoManager.shared.performGrouped(
            for: variant, actionName: actionName ?? "Add \(type == .clone ? "Clone" : "Heal") Layer") {
            do {
                let layer = COLayerManager.shared.createLayer(for: variant, name: defaultName(of: type, in: variant), type: type)
                let size = try GradientMaskGeometry.dimensions(layer: layer, image: image)
                guard (1...16384).contains(size.width), (1...16384).contains(size.height),
                      size.width * size.height <= 64 * 1024 * 1024 else {
                    throw failure("An empty Cover requires the full source image grid.")
                }
                let id = UUID()
                let raster = NativeMaskArchive.Raster(width: size.width, height: size.height,
                    pixels: [UInt8](repeating: 0, count: size.width * size.height))
                let archive = try NativeMaskArchive.drawingMasks(
                    [.init(id: id, raster: raster, zeroPadEdges: true)], coverType: coverType)
                let asset = try NativeMaskAsset(archive: archive, id: id)
                layer.setNativeMaskAsset(asset)
                variant.isModified = true
                guard try LayerStackPersistence.synchronize(variant) else {
                    throw failure("Import this image before editing its layers.")
                }
                created = layer
            } catch {
                previous.apply(to: variant)
                caught = error
            }
        }
        if let caught { throw caught }
        guard let created else { throw failure("The repair layer could not be created.") }
        return created
    }

    private static func defaultName(of type: LayerBase.LayerType, in variant: VariantBase) -> String {
        let base = type == .clone ? "Clone" : "Heal"
        return "\(base) \(variant.layers.filter { $0.type == type }.count + 1)"
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NativeRepairLayerAuthoring", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }
}
