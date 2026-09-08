import SwiftUI
import AppCoreShared

/// Reconstructed Match Look tool (AI-204).
/// Transfers stylistic "DNA" from reference images using AI.
public struct MatchLookToolView: View {
    @ObservedObject var controller: COMatchLookController = .shared
    @ObservedObject var appCommands = AppCommandCenter.shared
    @ObservedObject private var adjustmentController: AdjustmentToolController
    @State private var showsAdjustments = false
    
    public init(controller: AdjustmentToolController) {
        adjustmentController = controller
    }
    
    public var body: some View {
        COToolSection("Match Look", toolID: "MatchLook") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Transfer the look of a reference image to your selection.")
                    .font(.system(size: 10))
                    .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                
                // Reference Zone
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.white.opacity(0.1), style: StrokeStyle(lineWidth: 1, dash: [4]))
                        .background(Color.black.opacity(0.2))
                    
                    if let ref = controller.referenceVariant {
                        VStack(spacing: 4) {
                            Image(systemName: "photo.fill")
                                .font(.system(size: 20))
                                .foregroundColor(CaptureOneTheme.Colors.activeHighlight)
                            Text(ref.name)
                                .font(.system(size: 10, weight: .bold))
                        }
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "plus.viewfinder")
                                .font(.system(size: 24))
                                .foregroundColor(.gray)
                            
                            Button("Use Selected Variant") {
                                controller.setSelectionAsReference()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .frame(height: 100)
                
                if controller.referenceVariant != nil {
                    VStack(spacing: 10) {
                        HStack {
                            Text("Impact")
                                .font(.system(size: 11))
                            Slider(value: $controller.impact, in: 0...100)
                                .accentColor(CaptureOneTheme.Colors.activeHighlight)
                            Text("\(Int(controller.impact))%")
                                .font(.system(size: 10, design: .monospaced))
                                .frame(width: 35, alignment: .trailing)
                        }

                        DisclosureGroup("Adjustments", isExpanded: $showsAdjustments) {
                            VStack(alignment: .leading, spacing: 5) {
                                matchToggle("Exposure", isOn: $controller.matchExposure)
                                matchToggle("White Balance", isOn: $controller.matchWhiteBalance)
                                matchToggle("Contrast", isOn: $controller.matchContrast)
                                matchToggle("Brightness", isOn: $controller.matchBrightness)
                                matchToggle("Saturation", isOn: $controller.matchSaturation)
                                matchToggle("HDR Highlights / Shadows", isOn: $controller.matchHDRHighlightsShadows)
                                matchToggle("HDR Whites / Blacks", isOn: $controller.matchHDRWhitesBlacks)
                                matchToggle("Color Balance", isOn: $controller.matchColorBalanceHMS)
                                matchToggle("Color Balance Master", isOn: $controller.matchColorBalanceMaster)
                                matchToggle("Basic Color Editor", isOn: $controller.matchColorEditor)
                                matchToggle("Target Levels", isOn: $controller.matchLevels)
                                matchToggle("Luma Curve", isOn: $controller.matchLumaCurve)
                                matchToggle("Color Channel Curves", isOn: $controller.matchColorChannelCurves)
                                matchToggle("Black & White", isOn: $controller.matchBlackAndWhite)
                            }
                            .padding(.top, 6)
                        }
                        .font(.system(size: 11))

                        if let error = controller.lastError {
                            Text(error)
                                .font(.system(size: 10))
                                .foregroundColor(.red.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        
                        HStack(spacing: 8) {
                            Button(action: {
                                let selected = appCommands.selectedVariantsForExport
                                let targets = selected.isEmpty
                                    ? adjustmentController.currentVariant.map { [$0] } ?? []
                                    : selected
                                controller.applyToSelection(targets: targets)
                            }) {
                                if controller.isProcessing {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("Apply")
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(CaptureOneTheme.Colors.activeHighlight)
                            .foregroundColor(.black)
                            .cornerRadius(4)
                            .buttonStyle(.plain)
                            .disabled(controller.isProcessing)
                            
                            Button(action: { 
                                controller.clearReference()
                            }) {
                                Image(systemName: "trash")
                                    .padding(4)
                                    .background(Color.white.opacity(0.1))
                                    .cornerRadius(4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func matchToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .font(.system(size: 10))
            .toggleStyle(CheckboxToggleStyle())
    }
}
