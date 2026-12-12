import SwiftUI
import AppCoreShared

/// Reconstructed high-fidelity Black & White tool (UI-202).
/// Features color-to-luma sensitivity sliders and Split Toning.
public struct BlackAndWhiteToolView: View {
    private let controller: COBlackAndWhiteToolController
    @ObservedObject private var model: AdjustmentToolController
    
    public init(controller: COBlackAndWhiteToolController) {
        self.controller = controller
        self.model = controller.adjustmentController
    }
    
    public var body: some View {
        COToolSection("Black & White", toolID: "BlackAndWhite") {
            VStack(spacing: 10) {
                HStack {
                    Toggle("Enable Black & White", isOn: $model.blackAndWhiteEnabled)
                        .font(.system(size: 11, weight: .semibold))
                    Spacer()
                }
                
                if model.blackAndWhiteEnabled {
                    VStack(spacing: 6) {
                        bwSlider(label: "Red", value: $model.bwRed, color: .red)
                        bwSlider(label: "Yellow", value: $model.bwYellow, color: .yellow)
                        bwSlider(label: "Green", value: $model.bwGreen, color: .green)
                        bwSlider(label: "Cyan", value: $model.bwCyan, color: .cyan)
                        bwSlider(label: "Blue", value: $model.bwBlue, color: .blue)
                        bwSlider(label: "Magenta", value: $model.bwMagenta, color: .purple)
                    }
                    .padding(.top, 4)
                    
                    Divider().background(Color.white.opacity(0.05))
                    
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Split Toning").font(.system(size: 10, weight: .bold)).foregroundColor(.gray)
                        
                        HStack(spacing: 30) {
                            POColorBalanceControl(
                                value: Binding(get: { controller.highlightValue },
                                               set: { controller.highlightValue = $0 }),
                                title: "Highlights",
                                wheelDiameter: 92,
                                lightnessControlDisabled: true
                            )
                            
                            POColorBalanceControl(
                                value: Binding(get: { controller.shadowValue },
                                               set: { controller.shadowValue = $0 }),
                                title: "Shadows",
                                wheelDiameter: 92,
                                lightnessControlDisabled: true
                            )
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }
    
    private func bwSlider(label: String, value: Binding<Double>, color: Color) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                .frame(width: 50, alignment: .leading)
            
            Slider(value: value, in: -100...100)
                .accentColor(color.opacity(0.6))
            
            Text("\(Int(value.wrappedValue))")
                .font(.system(size: 10, design: .monospaced))
                .frame(width: 30, alignment: .trailing)
        }
    }
}
