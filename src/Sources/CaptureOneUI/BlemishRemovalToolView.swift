import SwiftUI
import AppCoreShared

public struct BlemishRemovalToolView: View {
    @ObservedObject var controller: AdjustmentToolController
    
    public init(controller: AdjustmentToolController) {
        self.controller = controller
    }
    
    public var body: some View {
        COToolSection("Blemish Removal", toolID: "BlemishRemoval") {
            VStack(alignment: .leading, spacing: 12) {
                retouchSlider(label: "Blemishes", value: $controller.blemishAmount, range: 0...100)

                Toggle("Include neck", isOn: $controller.includeNeckInBlemishRemoval)
                    .font(.system(size: 11))
                
                Button(action: {
                    // The measured flow (BlemishProtectionMaskControlView):
                    // "Mark areas to protect" switches to the protection
                    // brush cursor (CursorToolUtil 0x32), which paints the
                    // VARIANT-OWNED protection mask - never a layer.
                    AppCommandCenter.shared.selectedCursorToolID = "BlemishProtectionBrush"
                }) {
                    HStack {
                        Image(systemName: "shield.fill")
                        Text("Mark areas to protect")
                    }
                    .font(.system(size: 11))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.1))
                    .cornerRadius(4)
                }
                .buttonStyle(PlainButtonStyle())
                .help("Brush over areas to keep them protected from blemish removal.")

                // The native's reset (BLEMISH_PROTECTION_RESET_MASK +
                // _isResetBlemishProtectionMaskEnabled): enabled only while
                // a protection mask exists.
                Button(action: { resetProtectionMask() }) {
                    HStack {
                        Image(systemName: "arrow.uturn.backward")
                        Text("Reset Blemish Protection Mask")
                    }
                    .font(.system(size: 11))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.1))
                    .cornerRadius(4)
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(controller.currentVariant?.blemishProtectionMaskUUID == nil)
                .help("Reset Blemish Protection Mask")
            }
            .padding(.vertical, 4)
        }
    }
    
    /// -[MOVariant(State) removeBlemishProtectionMask]: a nil UUID is a
    /// NO-OP; otherwise the UUID property and the mask clear together in
    /// one "Reset Blemish Protection Mask" history group.
    private func resetProtectionMask() {
        guard let variant = controller.currentVariant, variant.blemishProtectionMaskUUID != nil else { return }
        let previous = COVariantHistorySnapshot(variant: variant)
        COUndoRedoManager.shared.beginGrouping(for: variant, actionName: "Reset Blemish Protection Mask")
        variant.removeBlemishProtectionMask()
        variant.isModified = true
        MaskEditPersistence.commit(variant, restoring: previous)
        COUndoRedoManager.shared.endGrouping(for: variant)
        controller.refreshToolValues()
        controller.notifyMaskUpdated()
    }

    private func retouchSlider(label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack {
            Text(label).font(.system(size: 11)).foregroundColor(.gray).frame(width: 65, alignment: .leading)
            Slider(value: value, in: range)
                .accentColor(CaptureOneTheme.Colors.activeHighlight)
            Text("\(Int(value.wrappedValue))").font(.system(size: 10, design: .monospaced)).frame(width: 30, alignment: .trailing)
        }
    }
}
