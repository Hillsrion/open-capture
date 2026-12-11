import SwiftUI
import AppCoreShared
import UniformTypeIdentifiers

/// Reconstructed high-fidelity Export Recipes tool (TD-601).
public struct ExportRecipesToolView: View {
    @ObservedObject var recipeManager: OutputRecipeManager
    @State private var importError = ""
    @State private var showingImportError = false
    
    public init(recipeManager: OutputRecipeManager) {
        self.recipeManager = recipeManager
    }
    
    public var body: some View {
        COToolSection("Export Recipes", toolID: "ExportDialogRecipeList") {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 1) {
                        if recipeManager.recipes.isEmpty {
                            Text("No recipes defined").font(.system(size: 10)).foregroundColor(.gray).padding(12)
                        } else {
                            ForEach(recipeManager.recipes) { recipe in
                                recipeRow(recipe)
                            }
                        }
                    }
                }
                .frame(maxHeight: 160)
                .background(Color.black.opacity(0.2))
                .cornerRadius(4)
                
                HStack(spacing: 0) {
                    Button(action: { 
                        let ctx = recipeManager.primaryRecipe?.managedObjectContext ?? ObjectContext()
                        let newRecipe = OutputRecipe(name: "New Recipe", recipe: MCRecipe(dictionary: [:]), context: ctx)
                        newRecipe.format = .jpeg
                        recipeManager.addRecipe(newRecipe)
                    }) { Image(systemName: "plus").font(.system(size: 10, weight: .bold)).frame(width: 24, height: 20) }
                    Divider().frame(height: 20)
                    Button(action: {
                        if let primary = recipeManager.primaryRecipe {
                            recipeManager.removeRecipe(primary)
                        }
                    }) { Image(systemName: "minus").font(.system(size: 10, weight: .bold)).frame(width: 24, height: 20) }
                    Spacer()
                    Button("Import XML…", action: importRecipe)
                        .font(.system(size: 11))
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.plain)
                .background(Color.white.opacity(0.02))
                if let recipe = recipeManager.primaryRecipe, !recipe.importNotes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(recipe.importNotes, id: \.self) { note in
                            Text(note).font(.system(size: 10))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.secondary)
                    .padding(8)
                }
            }
        }
        .alert("Recipe Import Failed", isPresented: $showingImportError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError)
        }
    }

    private func importRecipe() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.xml]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            recipeManager.primaryRecipe = try recipeManager.importRecipe(from: url)
        } catch {
            importError = error.localizedDescription
            showingImportError = true
        }
    }
    
    private func recipeRow(_ recipe: OutputRecipe) -> some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { recipe.isEnabled }, set: { recipe.isEnabled = $0 }))
                .toggleStyle(POCheckboxStyle())
            
            Text(recipe.name)
                .font(.system(size: 11))
                .foregroundColor(recipe.isEnabled ? .white : .gray)
            
            Spacer()
            
            Text(recipe.format.rawValue.uppercased())
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.gray)
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(recipeManager.primaryRecipe === recipe ? CaptureOneTheme.Colors.activeHighlight : Color.white.opacity(0.02))
        .onTapGesture {
            recipeManager.primaryRecipe = recipe
            // When selecting as primary, we often want to ensure it's checked too if we're focused on it
            // but the checkboxes are independent for batch selection.
        }
    }
}
