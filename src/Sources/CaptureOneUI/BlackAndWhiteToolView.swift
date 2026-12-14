import SwiftUI
import AppCoreShared

/// The two tabs in BlackAndWhiteInspectorTool share one enable flag.
public struct BlackAndWhiteToolView: View {
    private enum Tab: Int, CaseIterable {
        case sensitivity, tones
        var title: String { self == .sensitivity ? "Color Sensitivity" : "Split Tones" }
    }

    @ObservedObject private var model: AdjustmentToolController
    @ObservedObject private var workspace = COWorkspaceManager.shared
    @State private var selected = Tab.sensitivity
    private let tabKey = "BlackAndWhiteInspectorToolSelectedTab"

    public init(controller: COBlackAndWhiteToolController) {
        model = controller.adjustmentController
    }

    public var body: some View {
        COToolSection("Black & White", toolID: "BlackAndWhite") {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    ForEach(Tab.allCases, id: \.rawValue) { tab in
                        Button {
                            guard selected != tab else { return }
                            selected = tab
                            workspace.setToolStateValue(String(tab.rawValue), toolID: "BlackAndWhite", key: tabKey)
                        } label: {
                            Text(tab.title)
                                .foregroundColor(selected == tab ? CaptureOneTheme.Colors.activeHighlight : .primary)
                                .frame(maxWidth: .infinity, minHeight: 20)
                                .overlay(alignment: .bottom) {
                                    Rectangle().fill(selected == tab ? CaptureOneTheme.Colors.activeHighlight : .clear)
                                        .frame(height: 1)
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected == tab ? .isSelected : [])
                    }
                }
                Toggle("Enable Black & White", isOn: $model.blackAndWhiteEnabled)
                    .toggleStyle(POCheckboxStyle())
                    .padding(.leading, 62)
                    .frame(height: 22)
                Group {
                    if selected == .sensitivity {
                        sensitivity("Red", $model.bwRed, .red)
                        sensitivity("Yellow", $model.bwYellow, .yellow)
                        sensitivity("Green", $model.bwGreen, .green)
                        sensitivity("Cyan", $model.bwCyan, .cyan)
                        sensitivity("Blue", $model.bwBlue, .blue)
                        sensitivity("Magenta", $model.bwMagenta, Color(nsColor: .magenta))
                    } else {
                        tone("Highlights", hue: $model.bwSplitToneHighlightHue, saturation: $model.bwSplitToneHighlightSaturation)
                        tone("Shadows", hue: $model.bwSplitToneShadowHue, saturation: $model.bwSplitToneShadowSaturation)
                    }
                }
                .disabled(!model.blackAndWhiteEnabled)
                .opacity(model.blackAndWhiteEnabled ? 1 : 0.45)
            }
            .font(.system(size: 11))
            .disabled(model.currentVariant == nil || model.currentVariant?.isReadOnly == true)
            .onAppear {
                let saved = workspace.toolStateValue(toolID: "BlackAndWhite", key: tabKey)
                selected = saved.flatMap(Int.init).flatMap(Tab.init(rawValue:)) ?? .sensitivity
            }
        }
    }

    private func sensitivity(_ label: String, _ binding: Binding<Double>, _ color: Color) -> some View {
        row(label, value: binding, range: -100...100, colors: [.black, color, .white])
    }

    @ViewBuilder private func tone(_ label: String, hue: Binding<Double>, saturation: Binding<Double>) -> some View {
        Text(label).padding(.leading, 62).frame(height: 22)
        row("Hue", value: hue, range: 0...360,
            colors: (0...6).map { Color(hue: Double($0) / 6, saturation: 1, brightness: 1) })
            .accessibilityLabel(label + " Hue")
        let angle = hue.wrappedValue.isFinite ? hue.wrappedValue.clamped(to: 0...360) / 360 : 0
        row("Saturation", value: saturation, range: 0...100,
            colors: [.white, Color(hue: angle, saturation: 1, brightness: 1)])
            .accessibilityLabel(label + " Saturation")
    }

    private func row(
        _ title: String, value: Binding<Double>, range: ClosedRange<Double>, colors: [Color]
    ) -> some View {
        let current = value.wrappedValue.isFinite ? value.wrappedValue.clamped(to: range) : 0
        let bounded = Binding(get: { current }, set: { (newValue: Double) in
            guard newValue.isFinite else { return }
            let next = newValue.rounded().clamped(to: range)
            if value.wrappedValue != next { value.wrappedValue = next }
        })
        return HStack(spacing: 8) {
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .frame(width: 54, alignment: .trailing)
            GeometryReader { geometry in
                let span = range.upperBound - range.lowerBound
                let width = max(1, geometry.size.width - 10)
                ZStack(alignment: .leading) {
                    LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
                        .frame(height: 3)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color(white: 0.62))
                        .overlay(RoundedRectangle(cornerRadius: 1).stroke(.black.opacity(0.55), lineWidth: 0.5))
                        .frame(width: 10, height: 8)
                        .offset(x: width * (current - range.lowerBound) / span)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                    bounded.wrappedValue = range.lowerBound + span * ((gesture.location.x - 5) / width)
                })
            }
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityValue(current.formatted())
            .accessibilityAdjustableAction { direction in
                bounded.wrappedValue = current + (direction == .increment ? 1 : -1)
            }
            TextField(title, value: bounded, format: .number.precision(.fractionLength(0)))
                .labelsHidden()
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .padding(.horizontal, 3)
                .frame(width: 38, height: 16)
                .background(Color.black.opacity(0.22))
        }
        .frame(height: 22)
    }
}
