import SwiftUI
import AppCoreShared

/// Reconstructed high-fidelity Export Metadata tool (TD-601).
public struct ExportMetadataToolView: View {
    @ObservedObject var recipeManager: OutputRecipeManager
    
    public init(recipeManager: OutputRecipeManager) {
        self.recipeManager = recipeManager
    }
    
    public var body: some View {
        COToolSection("Metadata", toolID: "OutputMetadata") {
            VStack(alignment: .leading, spacing: 8) {
                if let recipe = recipeManager.primaryRecipe ?? recipeManager.recipes.first {
                    Toggle("Include Copyright", isOn: Binding(
                        get: { recipe.includeCopyrightMetadata },
                        set: { recipe.includeCopyrightMetadata = $0 }
                    ))
                    Toggle("Include GPS", isOn: Binding(
                        get: { recipe.includeGPSMetadata },
                        set: { recipe.includeGPSMetadata = $0 }
                    ))
                    Toggle("Include Camera Settings", isOn: Binding(
                        get: { recipe.includeCameraMetadata },
                        set: { recipe.includeCameraMetadata = $0 }
                    ))
                    Toggle("Include Rating and Color Tag", isOn: Binding(
                        get: { recipe.includeRatingMetadata },
                        set: { recipe.includeRatingMetadata = $0 }
                    ))
                    Toggle("Include Keywords", isOn: Binding(
                        get: { recipe.includeKeywordsMetadata },
                        set: { recipe.includeKeywordsMetadata = $0 }
                    ))
                    Toggle("Include Other Metadata", isOn: Binding(
                        get: { recipe.includeOtherMetadata },
                        set: { recipe.includeOtherMetadata = $0 }
                    ))
                    
                    Divider().background(Color.white.opacity(0.05))

                    if recipe.format.isPhotoshopDocument {
                        Toggle("Masks as Alpha Channels", isOn: Binding(
                            get: { recipe.includeMasksAsAlphaChannels },
                            set: { recipe.includeMasksAsAlphaChannels = $0 }
                        ))
                    }

                    Toggle("Include Annotations", isOn: Binding(get: { recipe.includeAnnotations }, set: { recipe.includeAnnotations = $0 }))
                    
                    if recipe.includeAnnotations && recipe.format.isPhotoshopDocument {
                        Toggle("Annotations as a Layer", isOn: Binding(get: { recipe.annotationsAsLayer }, set: { recipe.annotationsAsLayer = $0 }))
                            .padding(.leading, 12)
                    }
                } else {
                    Text("No recipe selected").font(.system(size: 10)).foregroundColor(.gray)
                }
                
                Divider().background(Color.white.opacity(0.05))
                
                Text("Metadata is filtered per recipe before the destination file is finalized.")
                    .font(.system(size: 9))
                    .foregroundColor(CaptureOneTheme.Colors.textSecondary)
            }
            .font(.system(size: 11))
            .toggleStyle(POCheckboxStyle())
            .padding(.vertical, 4)
        }
    }
}
