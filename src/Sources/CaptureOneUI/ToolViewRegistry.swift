import AppCoreShared

/// Compatibility adapter for registry entries that are still instantiated without
/// an explicit `ToolRegistryContext`. The command center owns the active export
/// dependencies and selection, matching the context used by exporter windows.
extension ExportNamingToolView {
    init() {
        let commands = AppCommandCenter.shared
        self.init(
            recipeManager: commands.recipeManager,
            selectedVariant: commands.selectedVariantsForExport.first
                ?? AdjustmentToolController.shared.currentVariant
        )
    }
}
