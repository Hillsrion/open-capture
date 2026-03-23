import SwiftUI
import AppCoreShared

/// Reconstructed high-fidelity Export Naming tool (LOGIC-204).
/// Supports dynamic token-based naming (pill UI).
public struct ExportNamingToolView: View {
    @ObservedObject var recipeManager: OutputRecipeManager
    var selectedVariant: VariantBase?
    @State private var format: String = "[Image Name]"
    @State private var isRestoring = true
    
    // Parsed representation for Token Pills
    private var parsedTokens: [CaptureNamingToken] {
        CaptureNamingFormatter.parse(formatString: format)
    }
    
    public init(recipeManager: OutputRecipeManager, selectedVariant: VariantBase?) {
        self.recipeManager = recipeManager
        self.selectedVariant = selectedVariant
    }
    
    public var body: some View {
        COToolSection("Export Naming", toolID: "ExportNaming") {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Format").font(.system(size: 10)).foregroundColor(.gray)
                    
                    // Token Builder UI (Pill representation)
                    HStack {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 2) {
                                ForEach(parsedTokens, id: \.self) { token in
                                    if token.type == .customText {
                                        Text(token.name)
                                            .font(.system(size: 11))
                                            .foregroundColor(.white)
                                    } else {
                                        // Pill style for tokens
                                        Text(token.name)
                                            .font(.system(size: 11, weight: .medium))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(CaptureOneTheme.Colors.activeHighlight.opacity(0.8))
                                            .foregroundColor(.black)
                                            .cornerRadius(10)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.2))
                        .cornerRadius(4)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(Color.white.opacity(0.1), lineWidth: 0.5)
                        )
                        
                        Button(action: {
                            // Show token library popover
                        }) {
                            Image(systemName: "ellipsis")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                TextField("Format", text: $format)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .font(.system(size: 11, design: .monospaced))
                
                HStack {
                    Text("Sample:").font(.system(size: 10)).foregroundColor(.gray)
                    Text(sampleName)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.vertical, 4)
        }
        .onAppear(perform: restoreState)
        .onChange(of: format) { _ in persistState() }
        .onChange(of: recipeManager.primaryRecipe?.fileNameTokens ?? "") { _ in restoreState() }
    }

    private var sampleName: String {
        let recipe = recipeManager.primaryRecipe
        if let variant = selectedVariant {
            return ExportNaming().evaluate(format: format, for: variant, recipe: recipe)
        }
        return CaptureNamingFormatter.format(tokens: parsedTokens, cameraName: "Camera", counter: 1, recipeName: recipe?.name ?? "Recipe")
    }

    private func restoreState() {
        format = recipeManager.primaryRecipe?.fileNameTokens ?? "[Image Name]"
        isRestoring = false
    }

    private func persistState() {
        guard !isRestoring else { return }
        recipeManager.primaryRecipe?.fileNameTokens = format
    }
}
