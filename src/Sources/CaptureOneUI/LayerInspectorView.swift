import SwiftUI
import AppCoreShared

/// Reconstructed high-fidelity Layers tool (UI-204).
/// Matches Capture One 16.7.4 specifications for layer management and masking.

public struct LayerInspectorView: View {
    @ObservedObject var variant: VariantBase
    @ObservedObject var controller = AdjustmentToolController.shared
    @State private var isRefineExpanded: Bool = false
    @State private var isCombineMasksPresented: Bool = false
    @State private var isLumaRangePresented: Bool = false
    
    public init(variant: VariantBase) {
        self.variant = variant
    }
    
    public var body: some View {
        COToolSection("Layers", toolID: "LocalAdjustments") {
            VStack(spacing: 8) {
                // Mask Visibility Toolbar (16.7.4 style)
                HStack(spacing: 12) {
                    Picker("", selection: $controller.maskVisibilityMode) {
                        Text("Never").tag(0)
                        Text("Always").tag(1)
                        Text("Only When Brushing").tag(2)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .font(.system(size: 11))
                    
                    Spacer()
                    
                    Picker("", selection: $controller.maskColorIndex) {
                        Image(systemName: "circle.fill").foregroundColor(.red).tag(0)
                        Image(systemName: "circle.fill").foregroundColor(.green).tag(1)
                        Image(systemName: "circle.fill").foregroundColor(.blue).tag(2)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 60)
                    .scaleEffect(0.8)
                    
                    Button(action: {
                        isLumaRangePresented = true
                    }) {
                        Text("Luma Range...")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.1))
                            .cornerRadius(4)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $isLumaRangePresented) {
                        LumaRangeToolView(adjustmentController: controller)
                    }
                }
                .padding(.horizontal, 4)
                
                // Layer Stack
                VStack(spacing: 1) {
                    let reversedIndices = Array(variant.layers.indices.reversed())
                    ForEach(reversedIndices, id: \.self) { index in
                        let layer = variant.layers[index]
                        LayerRow(
                            layer: layer,
                            isSelected: variant.activeLayerIndex == index,
                            onToggleVisibility: { toggleVisibility(layer) }
                        )
                        .onTapGesture {
                            variant.activeLayerIndex = index
                            variant.objectWillChange.send()
                            controller.refreshToolValues()
                            controller.notifyMaskUpdated()
                        }
                        .contextMenu {
                            if layer.type == .heal || layer.type == .clone {
                                Button("Reset Retouching") { controller.resetRetouching() }
                                Divider()
                            }
                            
                            if layer.type != .background {
                                Button("Invert Mask") { invertMask(layer) }
                                Button("Fill Mask") { fillMask(layer) }
                                Button("Clear Mask") { clearMask(layer) }
                                Divider()
                                Button("Refine Mask...") { /* TODO: hook refine mask dialog */ }
                                Button("Feather Mask...") { /* TODO: hook feather mask dialog */ }
                                Divider()
                                Button("Delete Layer", role: .destructive) {
                                    removeLayer(layer)
                                }
                            } else {
                                Button("Clear Mask") { clearMask(layer) }
                            }
                        }
                    }
                }
                .background(Color.black.opacity(0.2))
                .cornerRadius(4)
                
                // Heal & Clone Tool Header Buttons
                if let activeLayer = variant.activeLayer, (activeLayer.type == .heal || activeLayer.type == .clone) {
                    Divider().background(Color.white.opacity(0.1))
                    HStack {
                        Button(action: {
                            print("[RetouchEngine] Auto-Pick Source triggered")
                        }) {
                            Label("Auto-Pick Source", systemImage: "magicmouse")
                                .font(.system(size: 10))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        
                        Spacer()
                    }
                }
                
                Divider().background(Color.white.opacity(0.1))
                
                // Footer: Add / Remove
                HStack(spacing: 8) {
                    Button(action: addLayer) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                    }
                    
                    Button(action: removeActiveLayer) {
                        Image(systemName: "minus")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .disabled(variant.layers.count <= 1 || variant.activeLayerIndex == 0)
                    
                    Button(action: {
                        isCombineMasksPresented = true
                    }) {
                        Image(systemName: "plus.forwardslash.minus")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .help("Combine Masks")
                    .disabled(variant.layers.count < 2)
                    .popover(isPresented: $isCombineMasksPresented) {
                        CombineMasksModal(variant: variant, isPresented: $isCombineMasksPresented)
                    }
                    
                    Spacer()
                    
                    if let activeLayer = variant.activeLayer {
                        HStack(spacing: 4) {
                            Text("\(Int(activeLayer.opacity * 100))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.gray)
                            
                            Slider(value: Binding(
                                get: { Double(activeLayer.opacity) },
                                set: { activeLayer.opacity = Float($0); variant.isModified = true }
                            ), in: 0...1, onEditingChanged: { isEditing in
                                if isEditing {
                                    COUndoRedoManager.shared.beginGrouping(for: variant, actionName: "Change Layer Opacity")
                                } else {
                                    COUndoRedoManager.shared.endGrouping(for: variant)
                                }
                            })
                            .accentColor(CaptureOneTheme.Colors.activeHighlight)
                            .frame(width: 60)
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 4)
            }
            .padding(.vertical, 4)
        }
    }
    
    private func addLayer() {
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Add Layer") {
            _ = COLayerManager.shared.createLayer(
                for: variant,
                name: "New Layer \(variant.layers.count)",
                type: .adjustment
            )
        }
        controller.refreshToolValues()
    }
    
    private func removeActiveLayer() {
        guard let layer = variant.activeLayer else { return }
        removeLayer(layer)
    }

    private func removeLayer(_ layer: LayerBase) {
        guard layer.type != .background,
              let index = variant.layers.firstIndex(where: { $0.id == layer.id }) else { return }
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Delete Layer") {
            variant.layers.remove(at: index)
            variant.activeLayerIndex = variant.layers.isEmpty
                ? 0
                : min(max(0, index - 1), variant.layers.count - 1)
            variant.isModified = true
        }
        controller.refreshToolValues()
        controller.notifyMaskUpdated()
    }
    
    private func clearMask(_ layer: LayerBase) {
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Clear Mask") {
            layer.setMask(nil, preferredSize: nil)
            layer.objectWillChange.send()
            variant.isModified = true
        }
        controller.notifyMaskUpdated()
    }
    
    private func fillMask(_ layer: LayerBase) {
        let count = maskSampleCount(for: layer)
        guard count > 0 else { return }
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Fill Mask") {
            layer.setMask(
                [Float](repeating: 1.0, count: count),
                preferredSize: layer.maskSize ?? variant.image?.size
            )
            layer.objectWillChange.send()
            variant.isModified = true
        }
        controller.notifyMaskUpdated()
    }
    
    private func invertMask(_ layer: LayerBase) {
        guard let mask = layer.mask else { return }
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Invert Mask") {
            layer.setMask(mask.map { 1.0 - $0 }, preferredSize: layer.maskSize)
            layer.objectWillChange.send()
            variant.isModified = true
        }
        controller.notifyMaskUpdated()
    }

    private func toggleVisibility(_ layer: LayerBase) {
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Toggle Layer Visibility") {
            layer.isVisible.toggle()
            layer.objectWillChange.send()
            variant.isModified = true
        }
    }
    
    private func maskSampleCount(for layer: LayerBase) -> Int {
        if let mask = layer.mask, !mask.isEmpty { return mask.count }
        if let luminance = variant.luminanceData, !luminance.isEmpty { return luminance.count }
        return 0
    }
}

private struct LayerRow: View {
    @ObservedObject var layer: LayerBase
    let isSelected: Bool
    let onToggleVisibility: () -> Void
    
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: layer.isVisible ? "eye.fill" : "eye.slash.fill")
                .font(.system(size: 10))
                .foregroundColor(layer.isVisible ? .white : .gray)
                .onTapGesture(perform: onToggleVisibility)
            
            Image(systemName: iconForType(layer.type))
                .font(.system(size: 10))
                .foregroundColor(isSelected ? CaptureOneTheme.Colors.activeHighlight : .gray)
            
            Text(layer.name)
                .font(.system(size: 11, weight: isSelected ? .bold : .regular))
                .foregroundColor(isSelected ? .white : .gray)
            
            Spacer()
            
            if layer.mask != nil {
                Image(systemName: "circle.dotted")
                    .font(.system(size: 8))
                    .foregroundColor(.gray)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(isSelected ? CaptureOneTheme.Colors.activeHighlight.opacity(0.15) : Color.clear)
    }
    
    private func iconForType(_ type: LayerBase.LayerType) -> String {
        switch type {
        case .background: return "square.fill"
        case .adjustment: return "paintpalette.fill"
        case .clone: return "c.circle.fill"
        case .heal: return "h.circle.fill"
        }
    }
}

// MARK: - Combine Masks Modal
struct CombineMasksModal: View {
    @ObservedObject var variant: VariantBase
    @Binding var isPresented: Bool
    
    @State private var selectedLayerIDs: Set<String> = []
    @State private var operationType: Int = 0 // 0: Union (Or), 1: Intersection (And), 2: Subtract
    @State private var createNewLayer: Bool = true
    
    private var nonBackgroundLayers: [LayerBase] {
        variant.layers.filter { $0.type != .background }
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Combine Masks")
                .font(.headline)
            
            // Layer Selection List
            VStack(alignment: .leading, spacing: 4) {
                Text("Select masks to combine:")
                    .font(.caption)
                    .foregroundColor(.gray)
                
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(nonBackgroundLayers) { layer in
                            HStack {
                                let isSelected = selectedLayerIDs.contains(layer.id)
                                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                                    .foregroundColor(isSelected ? CaptureOneTheme.Colors.activeHighlight : .gray)
                                    .onTapGesture {
                                        if isSelected {
                                            selectedLayerIDs.remove(layer.id)
                                        } else {
                                            selectedLayerIDs.insert(layer.id)
                                        }
                                    }
                                Text(layer.name)
                                    .font(.system(size: 11))
                                Spacer()
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 8)
                            .background(Color.white.opacity(0.05))
                            .cornerRadius(4)
                        }
                    }
                }
                .frame(maxHeight: 150)
            }
            
            // Logic Selection
            VStack(alignment: .leading, spacing: 4) {
                Text("Operation:")
                    .font(.caption)
                    .foregroundColor(.gray)
                
                Picker("", selection: $operationType) {
                    Text("Add (Or)").tag(0)
                    Text("Intersect (And)").tag(1)
                    Text("Subtract").tag(2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            
            // Options
            Toggle("Create new layer", isOn: $createNewLayer)
                .font(.system(size: 11))
                .toggleStyle(CheckboxToggleStyle())
            
            Divider().background(Color.white.opacity(0.1))
            
            // Action Buttons
            HStack {
                Button("Cancel") {
                    isPresented = false
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.1))
                .cornerRadius(4)
                
                Spacer()
                
                Button("Combine") {
                    performCombine()
                    isPresented = false
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(CaptureOneTheme.Colors.activeHighlight)
                .foregroundColor(.black)
                .cornerRadius(4)
                .disabled(selectedLayerIDs.isEmpty || (operationType != 0 && selectedLayerIDs.count < 2))
            }
        }
        .padding(16)
        .frame(width: 300)
    }
    
    private func performCombine() {
        print("[Masks] Combining \(selectedLayerIDs.count) masks with operation \(operationType)")
        
        guard let operation = COBooleanMaskOperator(rawValue: operationType) else { return }
        let layersToCombine = variant.layers.filter { selectedLayerIDs.contains($0.id) }
        guard !layersToCombine.isEmpty else { return }
        
        let targetSize = layersToCombine.first?.resolvedMaskSize(imageSize: variant.image?.size)
        var resultingMask = layersToCombine.first?.mask
        for i in 1..<layersToCombine.count {
            let sourceSize = layersToCombine[i].resolvedMaskSize(imageSize: variant.image?.size)
            guard let operand = COMaskCompositionEngine.resample(
                mask: layersToCombine[i].mask,
                from: sourceSize,
                to: targetSize
            ) else { continue }
            resultingMask = COMaskCompositionEngine.combine(
                mask1: resultingMask,
                mask2: operand,
                operation: operation
            )
        }
        
        let targetLayerName = "Combined Mask"
        
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Combine Masks") {
            if createNewLayer {
                let newLayer = COLayerManager.shared.createLayer(for: variant, name: targetLayerName, type: .adjustment)
                newLayer.setMask(resultingMask, preferredSize: targetSize)
                print("[Masks] Created new layer: \(targetLayerName)")
            } else if let firstID = selectedLayerIDs.first,
                      let layer = variant.layers.first(where: { $0.id == firstID }) {
                    layer.setMask(resultingMask, preferredSize: targetSize)
                    layer.objectWillChange.send()
                    variant.isModified = true
                    print("[Masks] Applied combination directly to layer: \(layer.name)")
            }
        }
        AdjustmentToolController.shared.notifyMaskUpdated()
    }
}
