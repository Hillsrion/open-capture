import SwiftUI
import AppCoreShared

/// Reconstructed high-fidelity Export Format & Size tool (TD-601).
public struct ExportFormatToolView: View {
    @ObservedObject var recipeManager: OutputRecipeManager
    
    public init(recipeManager: OutputRecipeManager) {
        self.recipeManager = recipeManager
    }
    
    public var body: some View {
        COToolSection("Format & Size", toolID: "FormatAndSize") {
            VStack(alignment: .leading, spacing: 10) {
                if let activeRecipe = recipeManager.primaryRecipe {
                    Group {
                        HStack {
                            Text("Format").font(.system(size: 11)).foregroundColor(.gray)
                            Spacer()
                            Picker("", selection: Binding(
                                get: { activeRecipe.format },
                                set: { activeRecipe.format = $0 }
                            )) {
                                ForEach(OutputRecipe.FileFormat.allCases, id: \.self) { format in
                                    Text(format.rawValue.uppercased()).tag(format)
                                }
                            }
                            .pickerStyle(.menu)
                        }
                        
                        if activeRecipe.format == .jpeg {
                            HStack {
                                Text("Quality").font(.system(size: 11)).foregroundColor(.gray)
                                Spacer()
                                Slider(value: Binding(
                                    get: { Double(activeRecipe.jpegQuality) },
                                    set: { activeRecipe.jpegQuality = Int($0) }
                                ), in: 0...100)
                                    .accentColor(CaptureOneTheme.Colors.activeHighlight)
                                    .frame(width: 80)
                                Text("\(activeRecipe.jpegQuality)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(width: 25, alignment: .trailing)
                            }
                        }
                        
                        HStack {
                            Text("ICC Profile").font(.system(size: 11)).foregroundColor(.gray)
                            Spacer()
                            TextField("", text: Binding(
                                get: { activeRecipe.iccProfile },
                                set: { activeRecipe.iccProfile = $0 }
                            ))
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                            .frame(width: 180)
                            .font(.system(size: 11))
                        }
                        
                        Divider().background(Color.white.opacity(0.05))
                        
                        HStack {
                            Text("Resolution").font(.system(size: 11)).foregroundColor(.gray)
                            Spacer()
                            TextField("300", text: .constant("300"))
                                .textFieldStyle(RoundedBorderTextFieldStyle())
                                .frame(width: 40)
                                .font(.system(size: 11, design: .monospaced))
                            Text("px/in").font(.system(size: 10)).foregroundColor(.gray)
                        }
                    }
                } else {
                    Text("Select a recipe to edit format settings.")
                        .font(.system(size: 11))
                        .foregroundColor(.gray)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 12)
                }
            }
            .padding(.vertical, 4)
        }
    }
}
