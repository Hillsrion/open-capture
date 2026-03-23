import SwiftUI
import AppKit
import AppCoreShared

/// Reconstructed high-fidelity Export Location tool (TD-601).
public struct ExportLocationToolView: View {
    @ObservedObject var recipeManager: OutputRecipeManager
    @State private var subFolder: String = ""
    @State private var isRestoring = true
    
    public init(recipeManager: OutputRecipeManager) {
        self.recipeManager = recipeManager
    }
    
    public var body: some View {
        COToolSection("Export Location", toolID: "ExportLocation") {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Destination").font(.system(size: 10)).foregroundColor(.gray)
                    HStack {
                        Text(primaryFolderLabel)
                            .font(.system(size: 11, weight: .bold))
                        Spacer()
                        Button("Choose...") { chooseFolder() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                
                VStack(alignment: .leading, spacing: 4) {
                    Text("Sub Folder").font(.system(size: 10)).foregroundColor(.gray)
                    HStack {
                        TextField("Enter subfolder...", text: $subFolder)
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                            .font(.system(size: 11, design: .monospaced))
                        
                        Button(action: {}) {
                            Image(systemName: "ellipsis")
                        }
                        .buttonStyle(.bordered)
                    }
                }
                
                Text("Sample: \(samplePath)")
                    .font(.system(size: 9))
                    .foregroundColor(.gray)
            }
            .padding(.vertical, 4)
            .onAppear(perform: restoreState)
            .onChange(of: subFolder) { _ in persistState() }
            .onChange(of: recipeManager.primaryRecipe?.outputFolder ?? "") { _ in restoreState() }
        }
    }
    
    private var samplePath: String {
        let base = recipeManager.primaryRecipe?.outputFolder ?? "/Users/Shared/Capture One/Output"
        if subFolder.isEmpty {
            return base
        } else {
            return "\(base)/\(subFolder)"
        }
    }

    private var primaryFolderLabel: String {
        let path = recipeManager.primaryRecipe?.outputFolder ?? "/Users/Shared/Capture One/Output"
        return (path as NSString).lastPathComponent
    }

    private func restoreState() {
        subFolder = recipeManager.primaryRecipe?.outputSubfolder ?? ""
        isRestoring = false
    }

    private func persistState() {
        guard !isRestoring else { return }
        recipeManager.primaryRecipe?.outputSubfolder = subFolder
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            recipeManager.primaryRecipe?.outputFolder = url.path
        }
    }
}
