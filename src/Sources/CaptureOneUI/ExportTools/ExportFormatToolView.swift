import SwiftUI
import AppCoreShared
import ImageCore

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

                        if activeRecipe.format == .tiff || activeRecipe.format.isPhotoshopDocument {
                            HStack {
                                Text("Bit Depth").font(.system(size: 11)).foregroundColor(.gray)
                                Spacer()
                                Picker("", selection: Binding(
                                    get: { activeRecipe.bitsPerChannel },
                                    set: { activeRecipe.bitsPerChannel = $0 }
                                )) {
                                    Text("8-bit").tag(8)
                                    Text("16-bit").tag(16)
                                }
                                .labelsHidden()
                                .frame(width: 100)
                            }
                        }

                        if activeRecipe.format == .tiff {
                            HStack {
                                Text("Compression").font(.system(size: 11)).foregroundColor(.gray)
                                Spacer()
                                Picker("", selection: Binding(
                                    get: { activeRecipe.tiffCompression },
                                    set: { activeRecipe.tiffCompression = $0 }
                                )) {
                                    ForEach(OutputRecipe.TIFFCompression.allCases, id: \.self) { compression in
                                        Text(compression.title).tag(compression)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 100)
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
                            Text("Scale").font(.system(size: 11)).foregroundColor(.gray)
                            Spacer()
                            Picker("", selection: Binding(
                                get: { activeRecipe.scaleType },
                                set: {
                                    recipeManager.objectWillChange.send()
                                    activeRecipe.scaleType = $0
                                }
                            )) {
                                Text("Fixed").tag(OutputRecipe.ScaleType.fixed)
                                Text("Width").tag(OutputRecipe.ScaleType.width)
                                Text("Height").tag(OutputRecipe.ScaleType.height)
                                Text("Long Edge").tag(OutputRecipe.ScaleType.longEdge)
                                Text("Short Edge").tag(OutputRecipe.ScaleType.shortEdge)
                                Text("Fit to Box").tag(OutputRecipe.ScaleType.boundingBox)
                                Text("Width x Height").tag(OutputRecipe.ScaleType.widthAndHeight)
                                Text("Percent").tag(OutputRecipe.ScaleType.percentage)
                            }
                            .labelsHidden()
                            .frame(width: 130)
                        }

                        if activeRecipe.scaleType != .fixed {
                            HStack {
                                Text(scaleValueLabel(for: activeRecipe.scaleType))
                                    .font(.system(size: 11))
                                    .foregroundColor(.gray)
                                Spacer()
                                numericField(value: Binding(
                                    get: { activeRecipe.scaleValue },
                                    set: { activeRecipe.scaleValue = $0 }
                                ))
                                if activeRecipe.scaleType.usesTwoDimensions {
                                    Text("x").font(.system(size: 10)).foregroundColor(.gray)
                                    numericField(value: Binding(
                                        get: { activeRecipe.scaleHeight },
                                        set: { activeRecipe.scaleHeight = $0 }
                                    ))
                                }
                                if activeRecipe.scaleType == .percentage {
                                    Text("%")
                                        .font(.system(size: 10))
                                        .foregroundColor(.gray)
                                } else {
                                    Picker("Unit", selection: Binding(
                                        get: { activeRecipe.scaleUnit },
                                        set: {
                                            recipeManager.objectWillChange.send()
                                            activeRecipe.scaleUnit = $0
                                        }
                                    )) {
                                        Text("px").tag(ExportScaleUnit.pixels)
                                        Text("in").tag(ExportScaleUnit.inches)
                                        Text("cm").tag(ExportScaleUnit.centimeters)
                                        Text("mm").tag(ExportScaleUnit.millimeters)
                                        Text("pt").tag(ExportScaleUnit.points)
                                    }
                                    .labelsHidden()
                                    .frame(width: 56)
                                }
                            }

                            Toggle("Never Upscale", isOn: Binding(
                                get: { activeRecipe.neverUpscale },
                                set: { activeRecipe.neverUpscale = $0 }
                            ))
                            .toggleStyle(POCheckboxStyle())
                            .font(.system(size: 11))
                        }

                        HStack {
                            Text("Resolution").font(.system(size: 11)).foregroundColor(.gray)
                            Spacer()
                            numericField(value: Binding(
                                get: { activeRecipe.resolution },
                                set: { activeRecipe.resolution = $0 }
                            ))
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

    private func numericField(value: Binding<Double>) -> some View {
        TextField("", value: value, format: .number.precision(.fractionLength(0...3)))
            .textFieldStyle(RoundedBorderTextFieldStyle())
            .frame(width: 58)
            .font(.system(size: 11, design: .monospaced))
    }

    private func scaleValueLabel(for type: OutputRecipe.ScaleType) -> String {
        switch type {
        case .width: return "Width"
        case .height: return "Height"
        case .longEdge: return "Long Edge"
        case .shortEdge: return "Short Edge"
        case .widthAndHeight, .boundingBox: return "Dimensions"
        case .percentage: return "Scale"
        case .fixed: return ""
        }
    }
}
