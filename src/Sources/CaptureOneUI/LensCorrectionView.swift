import SwiftUI
import AppCoreShared
import ImageCore

/// The profile, correction strength and canvas choice belong to the
/// variant, even while the viewer is editing a local mask.
public struct LensCorrectionToolView: View {
    @ObservedObject var controller: AdjustmentToolController
    @State private var movement = false

    public init(controller: AdjustmentToolController) {
        self.controller = controller
    }

    public var body: some View {
        let variant = controller.currentVariant
        let editable = variant?.isReadOnly == false && variant?.image != nil && controller.lccTaskID == nil
        let ready = editable && controller.lensProfile != nil
        COToolSection("Lens Correction", toolID: "LensCorrection") {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 0) {
                    tab("Lens", selected: !movement) { movement = false }
                    tab("Movement", selected: movement) { movement = true }
                }
                if movement {
                    Text("Movement corrections are not available yet.").foregroundColor(CaptureOneTheme.Colors.textSecondary)
                    COUISlider(label: "Movement X", value: $controller.lensShiftX, range: -100...100).disabled(true)
                    COUISlider(label: "Movement Y", value: $controller.lensShiftY, range: -100...100).disabled(true)
                } else {
                    HStack(spacing: 7) {
                        Text("Profile").foregroundColor(CaptureOneTheme.Colors.textSecondary)
                        Menu {
                            Button("Reset to Image Defaults") { controller.resetLens() }
                            Divider()
                            ForEach(LensDistortionProfile.allCases, id: \.rawValue) { profile in
                                Button { controller.changeLens(profile: profile) } label: {
                                    if profile == controller.lensProfile { Label(profile.name, systemImage: "checkmark") }
                                    else { Text(profile.name) }
                                }
                            }
                        } label: {
                            Text(controller.lensProfile?.name ?? (controller.lensUnavailable ? "Unavailable" : "None"))
                                .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .menuStyle(.borderlessButton)
                        .disabled(!editable)
                        .help(controller.lensProfile?.name ?? "Choose a calibrated profile for a Canon EOS R original.")
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Group {
                            Label("Chromatic Aberration", systemImage: "minus.square")
                            Label("Diffraction Correction", systemImage: "minus.square")
                        }
                        .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                        .help("This correction is not available yet.")
                        Button { controller.changeLens(hide: !controller.clipDistortedEdges) } label: {
                            Label("Hide Distorted Areas", systemImage: controller.clipDistortedEdges ? "checkmark.square.fill" : "square")
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(controller.clipDistortedEdges ? "On" : "Off")
                        .disabled(!ready).opacity(ready ? 1 : 0.45)
                    }
                    .padding(.leading, 50)
                    LensPercentageControl(label: "Distortion", value: controller.lensDistortion, labelWidth: 88) {
                        controller.changeLens(amount: $0)
                    }
                    .id(variant?.variantUUID)
                    .disabled(!ready).opacity(ready ? 1 : 0.45)
                    LensPercentageControl(label: "Sharpness Falloff", value: controller.lensSharpnessFalloff, labelWidth: 88) {
                        controller.lensSharpnessFalloff = $0
                    }
                    .disabled(true).opacity(0.45).help("Profile sharpening is not available yet.")
                    LensPercentageControl(label: "Light Falloff", value: controller.lensLightFalloff, labelWidth: 88) {
                        controller.lensLightFalloff = $0
                    }
                    .disabled(true).opacity(0.45).help("Profile light falloff is not available yet.")
                }
                if let message = controller.lensMessage {
                    Text(message).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                } else if controller.lensUnavailable {
                    Text("Unsupported camera or calibration. Stored settings preserved. Distortion is off.")
                        .foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.system(size: 11))
            .controlSize(.small)
            .foregroundColor(CaptureOneTheme.Colors.textPrimary)
        }
    }

    private func tab(_ name: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).frame(maxWidth: .infinity).padding(.bottom, 4)
                .foregroundColor(selected ? CaptureOneTheme.Colors.textPrimary : CaptureOneTheme.Colors.textSecondary)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(selected ? CaptureOneTheme.Colors.activeHighlight : Color.white.opacity(0.1)).frame(height: 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension AdjustmentToolController {
    package func changeLens(profile: LensDistortionProfile? = nil, amount: Double? = nil, hide: Bool? = nil) {
        guard let variant = currentVariant, !variant.isReadOnly, lccTaskID == nil else { return }
        flushPendingAdjustments()
        let current = LensAdjustment.current(on: variant)
        guard let chosen = profile ?? current?.profile,
              let value = LensAdjustment(profile: chosen, amount: amount ?? current?.amount ?? 100,
                                         hideDistortedAreas: hide ?? current?.hideDistortedAreas ?? true) else { return }
        do {
            try LensAdjustment.apply(value, to: variant)
            lensMessage = nil
            refreshToolValues()
            variant.objectWillChange.send()
            NotificationCenter.default.post(name: .COVariantProcessSettingsDidChange, object: variant)
        } catch { lensMessage = error.localizedDescription }
    }

    package func resetLens() {
        guard let variant = currentVariant, !variant.isReadOnly else { return }
        flushPendingAdjustments()
        COAdjustmentResetService.shared.reset(variant, mode: .tool("LensCorrection"))
    }
}

/// LCCInspectorTool.nib. The source rectangle belongs to the selected
/// variant. Release a drag before rewriting an embedded EIP.
public struct LCCToolView: View {
    @ObservedObject var controller: AdjustmentToolController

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
        LensPercentageControl(label: "Uniform Light", value: controller.lccLightFalloffAmount) {
            controller.changeLCC(amount: $0)
        }
        .id(controller.currentVariant?.variantUUID)
    }
}

/// Show the drag continuously, but publish only once per gesture. An EIP
/// transaction rewrites the archive and must not run on every pointer event.
private struct LensPercentageControl: View {
    let label: String
    let value: Double
    var labelWidth: CGFloat? = nil
    let commit: (Double) -> Void
    @GestureState private var drag: Double?

    var body: some View {
        let amount = drag ?? (value.isFinite ? min(max(value, 0), 100) : 0)
        return HStack(spacing: 7) {
            if let labelWidth {
                Text(label).lineLimit(1).minimumScaleFactor(0.9).frame(width: labelWidth, alignment: .trailing)
            } else {
                // In LCC the unscaled intrinsic width anchors the track.
                // Compressing the caption moves the value under the cursor.
                Text(label)
            }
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
                        commit(min(100, max(0, Double((value.location.x - 5) / width * 100).rounded())))
                    })
            }
            .frame(height: 16)
            InspectorTextField(label: label, value: Binding(get: { Float(amount) }, set: {
                commit(Double(min(100, max(0, $0))))
            }))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityValue(String(Int(amount.rounded())))
        .accessibilityAdjustableAction { direction in
            commit(min(100, max(0, value + (direction == .increment ? 1 : -1))))
        }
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
