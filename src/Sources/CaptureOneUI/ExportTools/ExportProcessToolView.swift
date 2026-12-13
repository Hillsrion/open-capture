import AppCoreShared
import SwiftUI

extension AppCommandCenter {
    func exportSelection(
        for queue: BatchQueue, controller: AdjustmentToolController, fallback: VariantBase?
    ) -> [VariantBase] {
        // Only the active document owns the browser selection.
        if queue === batchQueue {
            if !selectedVariantsForExport.isEmpty { return selectedVariantsForExport }
            return controller.currentVariant.map { [$0] } ?? []
        }
        if controller === AdjustmentToolController.shared {
            guard session == nil else { return [] }
            return fallback.map { [$0] } ?? []
        }
        return controller.currentVariant.map { [$0] } ?? []
    }
}

struct ExportProcessToolView: View {
    @ObservedObject var recipeManager: OutputRecipeManager
    @ObservedObject var batchQueue: BatchQueue
    @ObservedObject var controller: AdjustmentToolController
    var fallback: VariantBase? = nil
    @ObservedObject private var commands = AppCommandCenter.shared

    var variants: [VariantBase] {
        commands.exportSelection(for: batchQueue, controller: controller, fallback: fallback)
    }

    var body: some View {
        let selection = variants
        COToolSection("Process Summary", toolID: "ExportProcess", showDefaultActions: false) {
            VStack(spacing: 8) {
                ProcessSummaryToolView(
                    recipeManager: recipeManager, batchQueue: batchQueue,
                    variants: selection
                ).summary
                HStack(spacing: 8) {
                    Button {
                        if let recipe = recipeManager.primaryRecipe {
                            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder(for: recipe).path)
                        }
                    } label: {
                        Image(systemName: "folder").frame(height: 26)
                    }
                    .disabled(recipeManager.primaryRecipe == nil)
                    .help("Show Output Folder")

                    Button(action: enqueue) {
                        Text("Export \(selection.count) \(selection.count == 1 ? "Variant" : "Variants")")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CaptureOneTheme.Colors.activeHighlight)
                    .disabled(recipeManager.activeRecipes.isEmpty || selection.isEmpty)
                }
            }
        }
    }

    func enqueue() {
        let selection = variants
        let recipes = recipeManager.activeRecipes
        guard !selection.isEmpty, !recipes.isEmpty else { return }
        controller.flushPendingAdjustments()
        for variant in selection {
            for recipe in recipes {
                batchQueue.addJob(variant: variant, recipe: recipe, outputFolder: folder(for: recipe))
            }
        }
    }

    private func folder(for recipe: OutputRecipe) -> URL {
        URL(fileURLWithPath: recipe.outputFolder ?? "/Users/Shared/Capture One/Output", isDirectory: true)
    }
}
