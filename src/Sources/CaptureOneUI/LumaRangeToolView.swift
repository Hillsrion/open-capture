import AppKit
import AppCoreShared
import ImageCore
import SwiftUI

public struct LumaRangeToolView: View {
    @StateObject private var controller: COLumaRangeViewController
    @Environment(\.dismiss) private var dismiss
    private let onDismiss: () -> Void

    public init(adjustmentController: AdjustmentToolController,
                operation: NativeLumaRangeMask.Attachment = .add(.add), onDismiss: @escaping () -> Void = {}) {
        _controller = StateObject(wrappedValue: COLumaRangeViewController(adjustmentController: adjustmentController, operation: operation))
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Native designable.nib content is392x257. The range control is
            //300x62 at x92; numeric fields align at x100 and x344.
            VStack(spacing: 0) {
                rangeRow("Range", start: $controller.rangeMin, end: $controller.rangeMax).padding(.top, 11)
                ZStack(alignment: .bottom) {
                    LumaRangeBackgroundView(rangeMin: controller.rangeMin, rangeMax: controller.rangeMax,
                        falloffMin: controller.falloffMin, falloffMax: controller.falloffMax, inverted: controller.isInverted)
                        .frame(height: 48).padding(.bottom, 12)
                    LumaRangeSlider(rangeMin: $controller.rangeMin, rangeMax: $controller.rangeMax,
                        falloffMin: $controller.falloffMin, falloffMax: $controller.falloffMax).frame(height: 12)
                }.padding(.horizontal, 8).frame(width: 300, height: 62).padding(.leading, 92).padding(.top, 7)
                    .disabled(controlsDisabled)
                rangeRow("Falloff", start: $controller.falloffMin, end: $controller.falloffMax).padding(.top, 6)
                Toggle("Invert Range", isOn: $controller.isInverted).toggleStyle(.checkbox)
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: 20).padding(.leading, 100).padding(.top, 6)
                    .disabled(controlsDisabled)
                lumaSlider(label: "Radius", value: $controller.radius, range: 0...300, logarithmic: true).padding(.top, 3)
                lumaSlider(label: "Sensitivity", value: $controller.sensitivity, range: 0...100).padding(.top, 1)
                HStack {
                    Toggle(controller.maskDisplayTitle, isOn: $controller.isDisplayingMask).toggleStyle(.checkbox)
                    Spacer()
                    if controller.isBusy { ProgressView().controlSize(.small).frame(width: 16, height: 16) }
                }.frame(height: 20).padding(.leading, 100).padding(.trailing, 8).padding(.top, 4)
                HStack(spacing: 6) {
                    Spacer()
                    Button("Cancel") { controller.cancel() }.keyboardShortcut(.cancelAction).frame(width: 76)
                    Button("Apply") { controller.apply() }.keyboardShortcut(.defaultAction).frame(width: 69).disabled(!controller.canApply)
                }.frame(height: 32).padding(.trailing, 8).padding(.top, 4)
            }.frame(width: 392, height: 257, alignment: .topLeading)
            if let error = controller.processingError {
                Text(error).font(.caption).foregroundColor(.red).fixedSize(horizontal: false, vertical: true)
                    .padding(8)
            }
            if controller.isFinished {
                Button("Open Luma Range") { controller.begin() }
            }
        }
        .font(.system(size: 11)).controlSize(.small)
        .frame(width: 392).background(CaptureOneTheme.Colors.panelBackground)
        .accessibilityLabel("Luma Range")
        .onAppear { controller.begin() }
        .onDisappear { controller.cancel() }
        .onChange(of: controller.isFinished) { finished in
            if finished { onDismiss(); dismiss() }
        }
        // TODO(original visual/keyboard parity): validate the native modal's
        // custom control drawing/focus traversal; this app still hosts a popover.
    }

    private var controlsDisabled: Bool { controller.isFinished || controller.isApplying || controller.processingError != nil }

    private func rangeRow(_ title: String, start: Binding<Double>, end: Binding<Double>) -> some View {
        HStack(spacing: 16) {
            Text(title).foregroundColor(CaptureOneTheme.Colors.textSecondary).frame(width: 76, alignment: .trailing)
            numberField("\(title) Start", value: start)
            Spacer(minLength: 0)
            numberField("\(title) End", value: end)
        }.frame(height: 18).padding(.horizontal, 8).disabled(controlsDisabled)
    }

    private func numberField(_ title: String, value: Binding<Double>, fractionDigits: Int = 0) -> some View {
        TextField(title, value: value, format: .number.precision(.fractionLength(0...fractionDigits)))
            .textFieldStyle(.plain).padding(.horizontal, 3).frame(width: 40, height: 18)
            .background(Color.black.opacity(0.6)).accessibilityLabel(title)
    }

    private func lumaSlider(label: String, value: Binding<Double>, range: ClosedRange<Double>, logarithmic: Bool = false) -> some View {
        let slider = Binding<Double>(get: {
            let raw = value.wrappedValue.isFinite ? value.wrappedValue : range.lowerBound
            let bounded = min(range.upperBound, max(range.lowerBound, raw))
            return logarithmic ? log2(bounded + 1) : bounded
        },
            set: { value.wrappedValue = logarithmic ? exp2($0) - 1 : $0 })
        return HStack(spacing: 16) {
            Text(label).foregroundColor(CaptureOneTheme.Colors.textSecondary).frame(width: 76, alignment: .trailing)
            Slider(value: slider, in: logarithmic ? 0...log2(301) : range)
                .accentColor(CaptureOneTheme.Colors.activeHighlight)
            numberField(label, value: value, fractionDigits: logarithmic ? 1 : 0)
                .onMoveCommand { direction in
                    let step: Double = NSEvent.modifierFlags.contains(.shift) ? 10 : 1
                    if direction == .up || direction == .right { value.wrappedValue = min(range.upperBound, value.wrappedValue + step) }
                    if direction == .down || direction == .left { value.wrappedValue = max(range.lowerBound, value.wrappedValue - step) }
                }
        }.frame(height: 22).padding(.horizontal, 8).disabled(controlsDisabled)
    }
}

/// Actual range transfer curve, not a random/simulated histogram.
/// TODO(original histogram): recover its binning/source before drawing counts.
struct LumaRangeBackgroundView: View {
    var rangeMin: Double
    var rangeMax: Double
    var falloffMin: Double
    var falloffMax: Double
    var inverted: Bool
    var body: some View {
        GeometryReader { geometry in
            LinearGradient(colors: [.black, .white], startPoint: .leading, endPoint: .trailing).opacity(0.35)
            Path { path in
                guard [rangeMin, rangeMax, falloffMin, falloffMax].allSatisfy({ $0.isFinite && Float($0).isFinite }) else { return }
                let up = rangeMin - falloffMin > 0.1 ? 255 / (rangeMin - falloffMin) : 2550
                let down = falloffMax - rangeMax > 0.1 ? -255 / (falloffMax - rangeMax) : -2550
                for index in 0...255 {
                    let coverage = min(255, max(0, min((Double(index) - rangeMin) * up,
                        (Double(index) - rangeMax) * down) + 255)) / 255
                    let point = CGPoint(x: CGFloat(Double(index) / 255) * geometry.size.width,
                        y: CGFloat(inverted ? coverage : 1 - coverage) * geometry.size.height)
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }.stroke(CaptureOneTheme.Colors.activeHighlight, lineWidth: 1.5)
        }
    }
}

struct LumaRangeSlider: View {
    @Binding var rangeMin: Double
    @Binding var rangeMax: Double
    @Binding var falloffMin: Double
    @Binding var falloffMax: Double
    var body: some View {
        GeometryReader { geometry in
            let start = position(rangeMin, width: geometry.size.width)
            let end = position(rangeMax, width: geometry.size.width)
            ZStack(alignment: .leading) {
                Rectangle().fill(CaptureOneTheme.Colors.activeHighlight.opacity(0.3))
                    .frame(width: max(0, end - start), height: 10)
                    .offset(x: start)
                handle($falloffMin, color: .gray, width: geometry.size.width)
                handle($rangeMin, color: .white, width: geometry.size.width)
                handle($rangeMax, color: .white, width: geometry.size.width)
                handle($falloffMax, color: .gray, width: geometry.size.width)
            }.coordinateSpace(name: "LumaRangeSlider")
        }
    }

    private func handle(_ value: Binding<Double>, color: Color, width: CGFloat) -> some View {
        Circle().fill(color).frame(width: 12, height: 12).overlay(Circle().stroke(Color.black, lineWidth: 1))
            .offset(x: position(value.wrappedValue, width: width) - 6)
            .gesture(DragGesture(coordinateSpace: .named("LumaRangeSlider")).onChanged { drag in
                guard width > 0 else { return }
                value.wrappedValue = max(0, min(255, Double(drag.location.x / width) * 255))
            })
    }

    private func position(_ value: Double, width: CGFloat) -> CGFloat {
        CGFloat(min(255, max(0, value.isFinite ? value : 0)) / 255) * width
    }
}
