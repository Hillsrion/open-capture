import AppCoreShared
import ImageCore
import SwiftUI

/// Mounting an inspector must not open a modal session or change mask display.
struct LumaRangeInspectorLauncher: View {
    @ObservedObject var adjustmentController: AdjustmentToolController
    @State private var presented = false
    @State private var operation: NativeLumaRangeMask.Attachment = .add(.add)
    @State private var presentationID = UUID()

    var body: some View {
        Menu("Luma Range...") {
            Button("Add Luma Range...") { open(.add(.add)) }
            Button("Intersect Luma Range...") { open(.add(.intersect)) }
            Button("Subtract Luma Range...") { open(.add(.subtract)) }
        }
        .disabled(!presented && !canOpen)
        .popover(isPresented: $presented) {
            LumaRangeToolView(adjustmentController: adjustmentController, operation: operation) {
                presented = false
            }.id(presentationID)
        }
    }

    private var canOpen: Bool {
        guard let variant = adjustmentController.currentVariant, variant.isAlive, !variant.isReadOnly,
              let layer = variant.activeLayer, layer.type == .adjustment,
              layer.mask != nil || layer.hasUnboundEmptyMask,
              layer.maskLoadingError == nil, layer.maskPreviewOwner == nil,
              !MaskRefinementMaskDisplaySession.hasActiveOwner(for: adjustmentController) else { return false }
        return layer.hasUnboundEmptyMask || layer.nativeMaskAsset != nil || (variant.hasLoadedPersistedLayers && layer.maskUUID != nil)
    }
    private func open(_ attachment: NativeLumaRangeMask.Attachment) {
        operation = attachment; presentationID = UUID(); presented = true
    }
}
