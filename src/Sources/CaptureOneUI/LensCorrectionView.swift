import SwiftUI
import AppCoreShared

/// Reconstructed high-fidelity Lens Correction tool.
/// Based on disassembly of LensCorrectionView (ENG-006).
public struct LensCorrectionToolView: View {
    @Binding var distortion: Double
    @Binding var sharpnessFalloff: Double
    @Binding var lightFalloff: Double
    @Binding var shiftX: Float
    @Binding var shiftY: Float
    @State private var profile: String = "Generic"
    
    public init(distortion: Binding<Double>, sharpnessFalloff: Binding<Double>, lightFalloff: Binding<Double>, shiftX: Binding<Float>, shiftY: Binding<Float>) {
        self._distortion = distortion
        self._sharpnessFalloff = sharpnessFalloff
        self._lightFalloff = lightFalloff
        self._shiftX = shiftX
        self._shiftY = shiftY
    }
    
    public var body: some View {
        COToolSection("Lens Correction", toolID: "LensCorrection") {
            VStack(spacing: 8) {
                // Profile Selector
                HStack {
                    Text("Profile").font(.system(size: 11))
                    Spacer()
                    
                    Menu {
                        Button("Generic") { profile = "Generic" }
                        Button("Manufacturer") { profile = "Manufacturer" }
                        Button("Phase One IQ4") { profile = "Phase One IQ4" }
                    } label: {
                        HStack {
                            Text(profile).font(.system(size: 11)).foregroundColor(.white)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8))
                        }
                    }
                    .frame(width: 120)
                }
                
                COUISlider(label: "Distortion", value: Binding(get: { Float(distortion) }, set: { distortion = Double($0) }), range: 0...100)
                COUISlider(label: "Sharpness Falloff", value: Binding(get: { Float(sharpnessFalloff) }, set: { sharpnessFalloff = Double($0) }), range: 0...100)
                COUISlider(label: "Light Falloff", value: Binding(get: { Float(lightFalloff) }, set: { lightFalloff = Double($0) }), range: 0...100)
                
                COUISlider(label: "Movement X", value: $shiftX, range: -100...100)
                COUISlider(label: "Movement Y", value: $shiftY, range: -100...100)
                
                HStack {
                    Toggle("Chromatic Aberration", isOn: .constant(true))
                        .font(.system(size: 11))
                    Spacer()
                    Toggle("Diffraction", isOn: .constant(false))
                        .font(.system(size: 11))
                }
                .toggleStyle(POCheckboxStyle())
            }
        }
    }
}

/// LCCInspectorTool.nib. The source rectangle belongs to the selected
/// variant. Release a drag before rewriting an embedded EIP.
public struct LCCToolView: View {
    @ObservedObject var controller: AdjustmentToolController
    @GestureState private var drag: Double?

    public init(controller: AdjustmentToolController) {
        self.controller = controller
    }

    public var body: some View {
        let variant = controller.currentVariant
        let editable = variant?.isReadOnly == false && variant?.image != nil
        let busy = controller.lccTaskID != nil
        let ready = editable && !busy && controller.lccName != nil
        COToolSection("LCC", toolID: "LCC") {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text("Profile").foregroundColor(CaptureOneTheme.Colors.textSecondary)
                    Text(controller.lccName ?? "None").lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if busy {
                        ProgressView().controlSize(.small)
                        Button("Cancel") { controller.cancelLCCAnalysis() }
                    } else {
                        Button("Create LCC") {
                            controller.createLCCProfile(showOptions: NSEvent.modifierFlags.contains(.option))
                        }
                        .disabled(!editable)
                        .help("Use an evenly lit reference. Option-click to show creation options.")
                    }
                }
                Toggle("Color Cast", isOn: Binding(get: { controller.isLCCActive },
                                                    set: { controller.changeLCC(color: $0) }))
                    .disabled(!ready)
                Toggle("Dust Removal", isOn: Binding(get: { controller.lccDustRemovalEnabled },
                                                     set: { controller.changeLCC(dust: $0) }))
                    .disabled(!ready || !controller.lccHasDust)
                    .help(controller.lccHasDust ? "Apply the profile’s dust map." : "This profile has no dust map.")
                Toggle("Enable Uniform Light", isOn: Binding(get: { controller.lccLightFalloffEnabled },
                                                              set: { controller.changeLCC(uniform: $0) }))
                    .disabled(!ready)
                uniformLight.disabled(!ready || !controller.lccLightFalloffEnabled)
                    .opacity(ready && controller.lccLightFalloffEnabled ? 1 : 0.45)
                if let message = controller.lccMessage ?? (variant?.mcVariant?.objectForKey("ZLCC_ERROR") as? String) {
                    Text(message).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.system(size: 11))
            .controlSize(.small)
            .toggleStyle(.checkbox)
            .foregroundColor(CaptureOneTheme.Colors.textPrimary)
        }
    }

    private var uniformLight: some View {
        let amount = drag ?? controller.lccLightFalloffAmount
        return HStack(spacing: 7) {
            Text("Uniform Light")
            GeometryReader { geo in
                let width = max(1, geo.size.width - 10)
                let offset = CGFloat(amount / 100) * width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18)).frame(height: 2)
                    Capsule().fill(CaptureOneTheme.Colors.activeHighlight).frame(width: offset + 5, height: 2)
                    Circle().fill(Color(white: 0.9)).frame(width: 10, height: 10).offset(x: offset)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($drag) { value, state, _ in
                        state = min(100, max(0, Double((value.location.x - 5) / width * 100).rounded()))
                    }
                    .onEnded { value in
                        controller.changeLCC(amount: min(100, max(0, Double((value.location.x - 5) / width * 100).rounded())))
                    })
            }
            .frame(height: 16)
            InspectorTextField(label: "Uniform Light", value: Binding(get: { Float(amount) }, set: {
                controller.changeLCC(amount: Double(min(100, max(0, $0))))
            }))
        }
        .id(controller.currentVariant?.variantUUID)
    }
}

/// Simplified POCheckboxStyle for internal UI verification.
public struct POCheckboxStyle: ToggleStyle {
    public func makeBody(configuration: Configuration) -> some View {
        HStack {
            Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                .font(.system(size: 11))
                .foregroundColor(configuration.isOn ? CaptureOneTheme.Colors.activeHighlight : .gray)
                .onTapGesture {
                    configuration.isOn.toggle()
                }
            configuration.label
        }
    }
}
