import AppCoreShared
import SwiftUI

/// Live process summary backed by the selected variants, enabled recipes and queue state.
public struct ProcessSummaryToolView: View {
    @ObservedObject var recipeManager: OutputRecipeManager
    @ObservedObject var batchQueue: BatchQueue
    let variants: [VariantBase]

    public init(
        recipeManager: OutputRecipeManager,
        batchQueue: BatchQueue,
        variants: [VariantBase]
    ) {
        self.recipeManager = recipeManager
        self.batchQueue = batchQueue
        self.variants = variants
    }

    public var body: some View {
        COToolSection("Process Summary", toolID: "ProcessSummary") {
            VStack(alignment: .leading, spacing: 8) {
                summaryRow("Selected Variants", value: "\(variants.count)")
                summaryRow("Output Recipes", value: "\(recipeManager.activeRecipes.count)")
                summaryRow("Total Outputs", value: "\(totalOutputs)")

                Divider().background(Color.white.opacity(0.1))

                summaryRow("Queued", value: "\(batchQueue.pendingJobs.count + (batchQueue.activeJob == nil ? 0 : 1))")
                summaryRow("Completed", value: "\(completedCount)")
                summaryRow("Failed", value: "\(failedCount)", emphasized: failedCount > 0)

                if totalOutputs > 0 {
                    HStack {
                        Text("Estimated Output Size")
                            .font(.system(size: 11))
                            .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: estimatedBytes, countStyle: .file))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(CaptureOneTheme.Colors.activeHighlight)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var totalOutputs: Int {
        variants.count * recipeManager.activeRecipes.count
    }

    private var completedCount: Int {
        batchQueue.completedJobs.filter { $0.status == .completed }.count
    }

    private var failedCount: Int {
        batchQueue.completedJobs.filter { $0.status == .failed }.count
    }

    private var estimatedBytes: Int64 {
        variants.reduce(into: Int64(0)) { total, variant in
            let sourceBytes = sourceFileSize(for: variant)
            for recipe in recipeManager.activeRecipes {
                let formatFactor: Double
                switch recipe.format {
                case .jpeg: formatFactor = max(0.08, Double(recipe.jpegQuality) / 250.0)
                case .png: formatFactor = 0.8
                case .tiff: formatFactor = recipe.bitsPerChannel > 8 ? 2.0 : 1.2
                case .psd, .psb: formatFactor = 2.2
                case .dng: formatFactor = 1.1
                }
                let scaleFactor = recipe.scaleType == .percentage
                    ? pow(max(recipe.scaleValue, 1) / 100, 2)
                    : 1
                total += Int64(Double(sourceBytes) * formatFactor * scaleFactor)
            }
        }
    }

    private func sourceFileSize(for variant: VariantBase) -> Int64 {
        guard let path = variant.image?.path,
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attributes[.size] as? NSNumber else {
            return 0
        }
        return size.int64Value
    }

    private func summaryRow(_ label: String, value: String, emphasized: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(CaptureOneTheme.Colors.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(emphasized ? .red.opacity(0.9) : .primary)
        }
    }
}
