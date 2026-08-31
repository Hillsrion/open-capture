import AppCoreShared
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Recipe-backed watermark controls matching the original text/image watermark keys.
public struct ExportWatermarkToolView: View {
    @ObservedObject var recipeManager: OutputRecipeManager

    public init(recipeManager: OutputRecipeManager) {
        self.recipeManager = recipeManager
    }

    public var body: some View {
        COToolSection("Watermark", toolID: "Watermark") {
            if let recipe = recipeManager.primaryRecipe {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Kind")
                            .font(.system(size: 11))
                            .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                        Spacer()
                        Picker("", selection: Binding(
                            get: { recipe.watermarkType },
                            set: { recipe.watermarkType = $0 }
                        )) {
                            Text("None").tag(OutputRecipe.WatermarkType.none)
                            Text("Text").tag(OutputRecipe.WatermarkType.text)
                            Text("Image").tag(OutputRecipe.WatermarkType.image)
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(width: 120)
                    }

                    if recipe.watermarkType == .text {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Text").font(.system(size: 10)).foregroundColor(.gray)
                            TextField("", text: Binding(
                                get: { recipe.watermarkText },
                                set: { recipe.watermarkText = $0 }
                            ))
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                            .font(.system(size: 11))

                            HStack {
                                TextField("Font", text: Binding(
                                    get: { recipe.watermarkFontName },
                                    set: { recipe.watermarkFontName = $0 }
                                ))
                                .textFieldStyle(RoundedBorderTextFieldStyle())
                                numericField(value: Binding(
                                    get: { recipe.watermarkFontSize },
                                    set: { recipe.watermarkFontSize = $0 }
                                ))
                                Text("pt").font(.system(size: 10)).foregroundColor(.gray)
                            }
                        }
                    } else if recipe.watermarkType == .image {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Image").font(.system(size: 10)).foregroundColor(.gray)
                            HStack {
                                Text(recipe.watermarkImagePath.isEmpty
                                     ? "No image selected"
                                     : (recipe.watermarkImagePath as NSString).lastPathComponent)
                                    .font(.system(size: 11))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.05))
                                    .cornerRadius(4)

                                Button(action: { chooseImage(for: recipe) }) {
                                    Image(systemName: "folder")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }

                    if recipe.watermarkType != .none {
                        watermarkSlider(
                            label: "Opacity",
                            value: Binding(
                                get: { recipe.watermarkOpacity },
                                set: { recipe.watermarkOpacity = $0 }
                            ),
                            range: 0...100
                        )
                        watermarkSlider(
                            label: "Scale",
                            value: Binding(
                                get: { recipe.watermarkScale },
                                set: { recipe.watermarkScale = $0 }
                            ),
                            range: 1...100
                        )

                        HStack {
                            Text("Position").font(.system(size: 11)).foregroundColor(.gray)
                            Spacer()
                            Picker("", selection: Binding(
                                get: { recipe.watermarkPlacementH },
                                set: { recipe.watermarkPlacementH = $0 }
                            )) {
                                Text("Left").tag(0)
                                Text("Center").tag(1)
                                Text("Right").tag(2)
                            }
                            .labelsHidden()
                            .frame(width: 90)
                            Picker("", selection: Binding(
                                get: { recipe.watermarkPlacementV },
                                set: { recipe.watermarkPlacementV = $0 }
                            )) {
                                Text("Bottom").tag(0)
                                Text("Center").tag(1)
                                Text("Top").tag(2)
                            }
                            .labelsHidden()
                            .frame(width: 90)
                        }
                    }

                    Divider().background(Color.white.opacity(0.1))
                    Toggle("Include Overlay", isOn: Binding(
                        get: { recipe.includeOverlay },
                        set: { recipe.includeOverlay = $0 }
                    ))
                    .toggleStyle(POCheckboxStyle())
                    .font(.system(size: 11))
                }
                .padding(.vertical, 4)
            } else {
                Text("No recipe selected")
                    .font(.system(size: 10))
                    .foregroundColor(.gray)
            }
        }
    }

    private func watermarkSlider(
        label: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(.gray)
                .frame(width: 50, alignment: .leading)
            Slider(value: value, in: range)
                .accentColor(CaptureOneTheme.Colors.activeHighlight)
            Text("\(Int(value.wrappedValue))")
                .font(.system(size: 10, design: .monospaced))
                .frame(width: 30, alignment: .trailing)
        }
    }

    private func numericField(value: Binding<Double>) -> some View {
        TextField("", text: Binding(
            get: { String(format: "%.0f", value.wrappedValue) },
            set: { if let number = Double($0) { value.wrappedValue = number } }
        ))
        .textFieldStyle(RoundedBorderTextFieldStyle())
        .font(.system(size: 11, design: .monospaced))
        .frame(width: 50)
    }

    private func chooseImage(for recipe: OutputRecipe) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .tiff]
        if panel.runModal() == .OK, let url = panel.url {
            recipe.watermarkImagePath = url.path
        }
    }
}
