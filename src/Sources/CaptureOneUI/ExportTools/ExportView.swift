import SwiftUI
import Cocoa
import AppCoreShared

/// Reconstructed composite view for the Export Window (TD-601).
/// Wraps the discrete export tools into a scrollable stack.
public struct ExportView: View {
    @ObservedObject var recipeManager: OutputRecipeManager
    @ObservedObject var batchQueue: BatchQueue
    var selectedVariant: VariantBase?
    @ObservedObject private var commands = AppCommandCenter.shared
    
    public init(recipeManager: OutputRecipeManager, batchQueue: BatchQueue, selectedVariant: VariantBase?) {
        self.recipeManager = recipeManager
        self.batchQueue = batchQueue
        self.selectedVariant = selectedVariant
    }
    
    public var body: some View {
        ScrollView {
            VStack(spacing: 1) {
                ExportRecipesToolView(recipeManager: recipeManager)
                ExportLocationToolView(recipeManager: recipeManager)
                ExportNamingToolView(recipeManager: recipeManager, selectedVariant: sampleVariant)
                ExportFormatToolView(recipeManager: recipeManager)
                ExportSharpeningToolView(recipeManager: recipeManager)
                ExportMetadataToolView(recipeManager: recipeManager)
                ExportWatermarkToolView(recipeManager: recipeManager)
                ExportContentCredentialsToolView()
                ExportQueueToolView(batchQueue: batchQueue)
                ProcessHistoryToolView(batchQueue: batchQueue)
                
                Spacer(minLength: 20)
                
                ProcessSummaryToolView(
                    recipeManager: recipeManager,
                    batchQueue: batchQueue,
                    variants: exportVariants
                )
                
                HStack(spacing: 8) {
                    Button(action: {
                        let path = recipeManager.primaryRecipe?.outputFolder ?? "/Users/Shared/Capture One/Output"
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
                    }) {
                        Image(systemName: "folder")
                            .font(.system(size: 16))
                            .frame(height: 32)
                    }
                    .buttonStyle(.bordered)
                    .help("Instant Preview")

                    Button(action: {
                        AdjustmentToolController.shared.flushPendingAdjustments()
                        let variants = exportVariants
                        guard !variants.isEmpty else { return }
                        for variant in variants {
                            for recipe in recipeManager.activeRecipes {
                                let folder = URL(fileURLWithPath: recipe.outputFolder ?? "/Users/Shared/Capture One/Output")
                                batchQueue.addJob(variant: variant, recipe: recipe, outputFolder: folder)
                            }
                        }
                    }) {
                        Text("Export \(exportVariants.count) Variants")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CaptureOneTheme.Colors.activeHighlight)
                    .disabled(recipeManager.activeRecipes.isEmpty || exportVariants.isEmpty)
                }
                .padding(16)
            }
        }
        .background(CaptureOneTheme.Colors.panelBackground)
    }

    private var exportVariants: [VariantBase] {
        if !commands.selectedVariantsForExport.isEmpty {
            return commands.selectedVariantsForExport
        }
        if let selectedVariant {
            return [selectedVariant]
        }
        return []
    }

    private var sampleVariant: VariantBase? {
        exportVariants.first ?? selectedVariant
    }
}
