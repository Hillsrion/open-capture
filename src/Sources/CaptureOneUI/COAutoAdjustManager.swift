import SwiftUI
import AppCoreShared
import DataCore

/// Coordinates global auto-adjustments across multiple tools. (TOOL-204)
@MainActor
public final class COAutoAdjustManager: ObservableObject {
    public static let shared = COAutoAdjustManager()
    
    // MARK: - Tool Selection State
    @Published public var includeExposure: Bool = true
    @Published public var includeHDR: Bool = true
    @Published public var includeLevels: Bool = true
    @Published public var includeWhiteBalance: Bool = true
    @Published public var includeRotation: Bool = true
    @Published public var includeKeystone: Bool = true
    
    private init() {
        // In a real implementation, these would be persisted in UserDefaults
    }
    
    /// Performs the global auto-adjustment on the current selection.
    public func performAutoAdjust(controller: AdjustmentToolController) {
        guard let variant = controller.currentVariant, !variant.isReadOnly else { return }
        let exposure = includeExposure, hdr = includeHDR, levels = includeLevels
        let rotation = includeRotation, keystone = includeKeystone
        let hasOtherAdjustments = exposure || hdr || levels || rotation || keystone
        let apply: (String?) -> Void = { [weak self, weak controller, weak variant] gains in
            guard let self, let controller, let variant, gains != nil || hasOtherAdjustments else { return }
            COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Auto Adjust") {
                if let gains { controller.applyWhiteBalanceGains(gains, to: variant) }
                if exposure { self.autoAdjustExposure(controller: controller) }
                if hdr { self.autoAdjustHDR(controller: controller) }
                if levels { controller.autoLevels() }
                if rotation { self.autoAdjustRotation(controller: controller) }
                if keystone { controller.autoKeystone() }
                if hasOtherAdjustments { controller.commitChanges(to: variant) }
            }
        }
        if includeWhiteBalance {
            controller.estimateAutomaticWhiteBalance(for: variant, completion: apply)
        } else {
            apply(nil)
        }
    }
    
    // MARK: - Individual Tool Logic (Coordinated)
    
    func autoAdjustWhiteBalance(controller: AdjustmentToolController) {
        guard let variant = controller.currentVariant else { return }
        controller.estimateAutomaticWhiteBalance(for: variant) { [weak controller, weak variant] gains in
            guard let controller, let variant else { return }
            if let gains {
                controller.applyWhiteBalanceGains(gains, to: variant, actionName: "Auto White Balance")
            } else {
                AppCommandCenter.shared.notice = AppNotice(title: "White Balance",
                    message: "Unable to estimate white balance from this RAW image.")
            }
        }
    }
    
    func autoAdjustExposure(controller: AdjustmentToolController) {
        // Realistic nudge for Exposure
        controller.exposure = 0.2
        controller.contrast = 10.0
    }
    
    func autoAdjustHDR(controller: AdjustmentToolController) {
        controller.highlights = 15
        controller.shadows = 10
    }
    
    func autoAdjustRotation(controller: AdjustmentToolController) {
        // Straighten logic
        controller.rotationAngle = 0.5 // Simulated correction
    }
}
