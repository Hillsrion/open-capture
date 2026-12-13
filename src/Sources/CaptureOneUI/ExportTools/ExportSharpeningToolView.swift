import AppCoreShared
import ImageCore
import SwiftUI

struct ExportSharpeningToolView: View {
    @ObservedObject var recipeManager: OutputRecipeManager

    var body: some View {
        COToolSection("Adjustments", toolID: "OutputAdjustments", showDefaultActions: false) {
            if let recipe = recipeManager.primaryRecipe {
                Controls(recipe: recipe).id(recipe.id)
            } else {
                Text("Select an export recipe").foregroundStyle(.secondary)
            }
        }
    }

    private struct Controls: View {
        @ObservedObject var recipe: OutputRecipe

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Picker("Crop", selection: $recipe.cropMethod) {
                    Text("Respect Crop").tag(OutputRecipe.CropMethod.respect)
                    Text("Ignore Crop").tag(OutputRecipe.CropMethod.ignore)
                }
                Picker("Sharpening", selection: $recipe.outputSharpening.mode) {
                    Text("No Output Sharpening").tag(ExportSharpening.Mode.none)
                    Text("Screen").tag(ExportSharpening.Mode.screen)
                    Text("Print").tag(ExportSharpening.Mode.print)
                    Text("Disable All Sharpening").tag(ExportSharpening.Mode.disableAll)
                }
                let mode = recipe.outputSharpening.mode
                if mode == .screen || mode == .print {
                    field("Amount", value: $recipe.outputSharpening.amount, range: 0...1000, step: 10)
                    if mode == .screen {
                        field("Radius (px)", value: $recipe.outputSharpening.radius, range: 0.2...2.5)
                    }
                    field("Threshold", value: $recipe.outputSharpening.threshold, range: 0...8)
                    if mode == .print {
                        field("Viewing Distance", value: $recipe.outputSharpening.viewingDistance)
                        Picker("Distance Unit", selection: $recipe.outputSharpening.distanceUnit) {
                            Text("Inches").tag(ExportSharpening.DistanceUnit.inches)
                            Text("Centimeters").tag(ExportSharpening.DistanceUnit.centimeters)
                            Text("% of Image Diagonal").tag(ExportSharpening.DistanceUnit.percentOfDiagonal)
                        }
                    }
                }
            }
            .font(.system(size: 11))
            .controlSize(.small)
        }

        private func field(
            _ label: String, value: Binding<Double>, range: ClosedRange<Double>? = nil, step: Double = 0.1
        ) -> some View {
            let bounded = Binding(get: { value.wrappedValue }, set: { newValue in
                guard newValue.isFinite else { return }
                if let range {
                    value.wrappedValue = min(max(newValue, range.lowerBound), range.upperBound)
                } else if newValue > 0 {
                    value.wrappedValue = newValue
                }
            })
            return HStack {
                Text(label).frame(width: range == nil ? nil : 68, alignment: .leading)
                if let range {
                    track(label, value: bounded, range: range, step: step)
                } else {
                    Spacer()
                }
                TextField(label, value: bounded, format: .number.precision(.fractionLength(0...2)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 52)
            }
        }

        private func track(
            _ label: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double
        ) -> some View {
            let current = value.wrappedValue.clamped(to: range)
            let span = range.upperBound - range.lowerBound
            return GeometryReader { geometry in
                let width = max(1, geometry.size.width - 10)
                let offset = width * (current - range.lowerBound) / span
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16)).frame(height: 2)
                    Capsule().fill(CaptureOneTheme.Colors.activeHighlight)
                        .frame(width: offset + 5, height: 2)
                    Circle().fill(CaptureOneTheme.Colors.textPrimary)
                        .frame(width: 10, height: 10).offset(x: offset)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                    let fraction = ((gesture.location.x - 5) / width).clamped(to: 0...1)
                    value.wrappedValue = range.lowerBound + (fraction * span / step).rounded() * step
                })
            }
            .frame(height: 18)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(current.formatted(.number.precision(.fractionLength(0...1))))
            .accessibilityAdjustableAction { direction in
                value.wrappedValue = current + (direction == .increment ? step : -step)
            }
        }
    }
}
