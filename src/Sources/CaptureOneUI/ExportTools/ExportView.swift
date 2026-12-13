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
    @ObservedObject private var controller = AdjustmentToolController.shared
    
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
                
                ExportProcessToolView(
                    recipeManager: recipeManager,
                    batchQueue: batchQueue,
                    controller: controller,
                    fallback: selectedVariant
                )
            }
        }
        .background(CaptureOneTheme.Colors.panelBackground)
    }

    private var sampleVariant: VariantBase? {
        commands.exportSelection(for: batchQueue, controller: controller, fallback: selectedVariant).first
    }
}
