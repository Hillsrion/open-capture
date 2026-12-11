import AppCoreShared
import ImageCore
import SwiftUI

struct ExportSharpeningToolView: View {
    @ObservedObject var recipeManager: OutputRecipeManager

    var body: some View {
        COToolSection("Output Sharpening", toolID: "ExportOutputSharpening", showDefaultActions: false) {
            if let recipe = recipeManager.primaryRecipe {
                Controls(recipe: recipe).id(recipe.id)
            }
        }
    }

    private struct Controls: View {
        let recipe: OutputRecipe
        @State private var settings: ExportSharpening

        init(recipe: OutputRecipe) {
            self.recipe = recipe
            _settings = State(initialValue: recipe.outputSharpening)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Picker("Mode", selection: $settings.mode) {
                    Text("No Output Sharpening").tag(ExportSharpening.Mode.none)
                    Text("Screen").tag(ExportSharpening.Mode.screen)
                    Text("Print").tag(ExportSharpening.Mode.print)
                    Text("Disable All Sharpening").tag(ExportSharpening.Mode.disableAll)
                }
                if settings.mode == .screen || settings.mode == .print {
                    field("Amount", value: $settings.amount)
                    if settings.mode == .screen {
                        field("Radius (px)", value: $settings.radius)
                    }
                    field("Threshold", value: $settings.threshold)
                    if settings.mode == .print {
                        field("Viewing Distance", value: $settings.viewingDistance)
                        Picker("Distance Unit", selection: $settings.distanceUnit) {
                            Text("Inches").tag(ExportSharpening.DistanceUnit.inches)
                            Text("Centimeters").tag(ExportSharpening.DistanceUnit.centimeters)
                            Text("% of Image Diagonal").tag(ExportSharpening.DistanceUnit.percentOfDiagonal)
                        }
                    }
                }
            }
            .font(.system(size: 11))
            .onChange(of: settings) { recipe.outputSharpening = $0 }
        }

        private func field(_ label: String, value: Binding<Double>) -> some View {
            HStack {
                Text(label)
                Spacer()
                TextField(label, value: value, format: .number.precision(.fractionLength(0...2)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
            }
        }
    }
}
