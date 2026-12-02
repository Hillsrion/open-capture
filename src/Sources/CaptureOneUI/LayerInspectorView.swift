import SwiftUI
import AppCoreShared
import ImageCore

/// Reconstructed high-fidelity Layers tool (UI-204).
/// Matches Capture One 16.7.4 specifications for layer management and masking.

public struct LayerInspectorView: View {
    @ObservedObject var variant: VariantBase
    @ObservedObject var controller = AdjustmentToolController.shared
    @State private var isRefineExpanded: Bool = false
    @State private var isCombineMasksPresented: Bool = false
    @State private var isLumaRangePresented: Bool = false
    @State private var lumaOperation: NativeLumaRangeMask.Attachment = .add(.add)
    @State private var lumaPresentationID = UUID()
    @State private var maskOperation: MaskOperation?
    @State private var opacityEditSnapshot: COVariantHistorySnapshot?
    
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
                    
                    Menu {
                        Button("Add Luma Range...") { showLuma(.add(.add)) }
                        Button("Intersect Luma Range...") { showLuma(.add(.intersect)) }
                        Button("Subtract Luma Range...") { showLuma(.add(.subtract)) }
                        if !lumaComponents.isEmpty {
                            Divider()
                            ForEach(lumaComponents, id: \.id) { component in
                                Button("Edit \(NativeMaskMetadata.submaskName(in: component.nameData) ?? "Luma Range")...") {
                                    showLuma(.edit(component.id))
                                }
                            }
                        }
                    } label: {
                        Text("Luma Range...")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.1))
                            .cornerRadius(4)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $isLumaRangePresented) {
                        LumaRangeToolView(adjustmentController: controller, operation: lumaOperation) {
                            isLumaRangePresented = false
                        }.id(lumaPresentationID)
                    }
                    .disabled(!isLumaRangePresented && !canOpenLuma)
                }
                .padding(.horizontal, 4)
                
                // Layer Stack
                VStack(spacing: 1) {
                    let reversedIndices = Array(variant.layers.indices.reversed())
                    ForEach(reversedIndices, id: \.self) { index in
                        let layer = variant.layers[index]
                        let submaskRows = self.submaskRows(for: layer)
                        VStack(spacing: 1) {
                            LayerRow(
                                layer: layer,
                                isSelected: variant.activeLayerIndex == index,
                                isExpandable: !submaskRows.isEmpty,
                                isExpanded: layer.expandSubmasks,
                                onToggleExpand: { toggleSubmasks(layer) },
                                onToggleVisibility: { toggleVisibility(layer) }
                            )
                            .onTapGesture { selectLayer(at: index) }
                            .contextMenu {
                                // The measured right-click law
                                // (LocalAdjustmentsInspectorTool
                                // outlineView:menuForEvent: 0x10127f668):
                                // the clicked row is selected before the menu
                                // acts - every item's action selects its row
                                // first so the active-layer state matches.
                                if (layer.type == .heal || layer.type == .clone), layer.nativeMaskAsset?.coverMetadata == nil {
                                    Button("Reset Retouching") {
                                        selectLayer(at: index)
                                        controller.resetRetouching()
                                    }
                                    Divider()
                                }
                                
                                if layer.type != .background {
                                    Button("Invert Mask") {
                                        selectLayer(at: index)
                                        editMask(.invert, layer: layer)
                                    }
                                        .disabled(!LayerMaskEditor.supports(.invert, layer: layer, variant: variant))
                                    Button("Fill Mask") {
                                        selectLayer(at: index)
                                        editMask(.fill, layer: layer)
                                    }
                                        .disabled(!LayerMaskEditor.supports(.fill, layer: layer, variant: variant))
                                    Button("Rasterize Mask") {
                                        selectLayer(at: index)
                                        editMask(.rasterize, layer: layer)
                                    }
                                        .disabled(!LayerMaskEditor.supports(.rasterize, layer: layer, variant: variant))
                                    Button("Clear Mask") {
                                        selectLayer(at: index)
                                        editMask(.clear, layer: layer)
                                    }
                                        .disabled(!LayerMaskEditor.supports(.clear, layer: layer, variant: variant))
                                    Divider()
                                    Button("Refine Mask...") {
                                        selectLayer(at: index)
                                        maskOperation = MaskOperation(mode: .refine, layer: layer)
                                    }
                                    .disabled(layer.nativeMaskAsset?.coverMetadata != nil || layer.mask == nil || layer.maskSize == nil)
                                    Button("Feather Mask...") {
                                        selectLayer(at: index)
                                        maskOperation = MaskOperation(mode: .feather, layer: layer)
                                    }
                                    .disabled(layer.nativeMaskAsset?.coverMetadata != nil || layer.mask == nil || layer.maskSize == nil)
                                    Divider()
                                    Button("Delete Layer", role: .destructive) {
                                        selectLayer(at: index)
                                        removeLayer(layer)
                                    }
                                }
                            }
                            
                            // The submask disclosure rows (the native outline's
                            // children of the layer item, shown while
                            // layer.expandSubmasks is on).
                            if layer.expandSubmasks {
                                ForEach(submaskRows) { row in
                                    SubmaskRow(
                                        layer: layer,
                                        row: row,
                                        isSelected: selectedSubmaskIndex(of: layer) == row.index,
                                        onRename: { name in renameSubmask(row, of: layer, to: name) },
                                        onModify: { modifySubmask(row, of: layer) },
                                        onSelect: { selectSubmask(row, of: layer) }
                                    )
                                }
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
                            // The native repair layer re-picks the selected
                            // Cover arrow (the controller's selection, the
                            // original's selectedRepairArrowID surface); the
                            // legacy layer keeps its first-arrow fallback.
                            if !controller.autoPickNativeRepairSource(),
                               let arrow = variant.activeLayer?.repairArrows.first {
                                controller.autoPickSource(for: arrow)
                            }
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
                    // The original's Add menu creates Clone and Heal layers
                    // that own a fresh native Cover, not empty legacy circles.
                    Menu {
                        Button("New Layer", action: addLayer)
                        Button("New Clone Layer") { addRepairLayer(.clone) }
                        Button("New Heal Layer") { addRepairLayer(.heal) }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .fixedSize()
                    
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
                    .disabled(variant.layers.count < 2 || variant.activeLayer?.nativeMaskAsset != nil)
                    .popover(isPresented: $isCombineMasksPresented) {
                        CombineMasksModal(variant: variant, isPresented: $isCombineMasksPresented)
                    }
                    
                    // The measured Add Submask menu (ADD_SUBMASK_ACTION_NAME
                    // "Add Mask"): three operation sections, each with the
                    // nine kinds in the xib's validation order (Main
                    // 0x101050928..0x101050c00), each item dispatching
                    // through the port's SubmaskMenuEditor.
                    Menu {
                        ForEach([SubmaskMenuEditor.Operation.add, .subtract, .intersect],
                                id: \.rawValue) { operation in
                            Section(operation.menuTitle) {
                                ForEach(SubmaskMenuEditor.Kind.menuOrder, id: \.rawValue) { kind in
                                    Button(kind.menuTitle) { addSubmask(kind, operation) }
                                }
                            }
                        }
                    } label: {
                        Text("Add Mask")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.1))
                            .cornerRadius(4)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canAddSubmask)
                    
                    Spacer()
                    
                    if let activeLayer = variant.activeLayer {
                        HStack(spacing: 4) {
                            Text("\(Int(activeLayer.opacity * 100))")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.gray)
                            
                            Slider(value: Binding(
                                get: { Double(activeLayer.opacity) },
                                set: {
                                    activeLayer.opacity = Float($0)
                                    activeLayer.objectWillChange.send()
                                    variant.isModified = true
                                }
                            ), in: 0...1, onEditingChanged: { isEditing in
                                if isEditing {
                                    opacityEditSnapshot = COVariantHistorySnapshot(variant: variant)
                                    COUndoRedoManager.shared.beginGrouping(for: variant, actionName: "Change Layer Opacity")
                                } else {
                                    if let opacityEditSnapshot { synchronizeOrRestore(opacityEditSnapshot) }
                                    COUndoRedoManager.shared.endGrouping(for: variant)
                                    opacityEditSnapshot = nil
                                }
                            })
                            .accentColor(CaptureOneTheme.Colors.activeHighlight)
                            .frame(width: 60)
                            .disabled(activeLayer.type == .background)
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 4)
            }
            .padding(.vertical, 4)
        }
        .onAppear { installLumaRangePresenter() }
        .onChange(of: maskOperation) { operation in
            guard let operation else { return }
            // The measured presentation (Main presentDialog): the dialog
            // runs as a modal 347x100 window, not an anchored popover.
            // Deferred out of the view update so the modal session never
            // starts inside SwiftUI's transaction.
            DispatchQueue.main.async {
                MaskRefinementDialogPresenter.presentModal(
                    variant: variant,
                    layer: operation.layer,
                    mode: operation.mode,
                    toolController: controller,
                    onDismiss: { maskOperation = nil }
                )
            }
        }
    }

    /// The submask actions' target law: the active layer must be the tool's
    /// adjustment layer (the measured createSubmaskWithVariant: validation).
    private var canAddSubmask: Bool {
        controller.currentVariant === variant && variant.activeLayer?.type == .adjustment
    }

    private func addSubmask(_ kind: SubmaskMenuEditor.Kind,
                            _ operation: SubmaskMenuEditor.Operation) {
        do {
            _ = try SubmaskMenuEditor.createSubmask(kind: kind, operation: operation, in: variant)
        } catch {
            print("[LayerInspector] The submask action failed: \(error.localizedDescription)")
        }
    }

    // MARK: - The submask rows (measured)

    /// The layer's submask row models (the native outline's children of a
    /// layer item). Layers with fewer than two components disclose nothing.
    private func submaskRows(for layer: LayerBase) -> [SubmaskMenuEditor.SubmaskRowModel] {
        (try? SubmaskMenuEditor.submaskRowModels(for: layer, variant: variant)) ?? []
    }

    /// The compound's selected-submask metadata (the row selection state).
    private func selectedSubmaskIndex(of layer: LayerBase) -> Int? {
        guard let asset = layer.nativeMaskAsset,
              let rootID = try? asset.archive.masks.first?.id,
              let nameData = try? asset.archive.nameData(for: rootID) else { return nil }
        let index = NativeMaskMetadata.selectedSubmaskIndex(in: nameData)
        return index >= 0 ? index : nil
    }

    /// The disclosure toggle (the measured outlineViewItemDidExpand: /
    /// outlineViewItemWillCollapse:). Collapsing the ACTIVE layer's rows also
    /// resets the compound's submask selection - the native's deferred
    /// changeActiveLocalAdjustmentLayer:newActiveSubmaskIndex:-1 (preceded by
    /// startUpdatingPreviewedStyleBrushOnLayerChange, which the port's
    /// controller does not yet model).
    private func toggleSubmasks(_ layer: LayerBase) {
        let expanding = !layer.expandSubmasks
        layer.expandSubmasks = expanding
        layer.objectWillChange.send()
        if !expanding, variant.activeLayer === layer {
            do {
                _ = try SubmaskMenuEditor.selectSubmask(at: nil, layer: layer, variant: variant)
            } catch {
                print("[LayerInspector] Clearing the submask selection failed: \(error.localizedDescription)")
            }
        }
    }

    /// The submask rename (the measured controlTextDidEndEditing: commit).
    /// The empty-name revert is the caller's concern; the model layer turns
    /// an empty or unchanged name into a no-op.
    private func renameSubmask(_ row: SubmaskMenuEditor.SubmaskRowModel,
                               of layer: LayerBase, to name: String) {
        do {
            _ = try SubmaskMenuEditor.renameSubmask(name, at: row.index,
                                                    layer: layer, variant: variant)
        } catch {
            print("[LayerInspector] Renaming the submask failed: \(error.localizedDescription)")
        }
    }

    /// The Modify button (the measured configurationAction block): select the
    /// submask, then open the Luma Range editor on it.
    private func modifySubmask(_ row: SubmaskMenuEditor.SubmaskRowModel, of layer: LayerBase) {
        do {
            _ = try SubmaskMenuEditor.selectSubmask(at: row.index, layer: layer, variant: variant)
        } catch {
            print("[LayerInspector] Selecting the submask failed: \(error.localizedDescription)")
        }
        if let index = variant.layers.firstIndex(where: { $0 === layer }) {
            variant.activeLayerIndex = index
            variant.objectWillChange.send()
        }
        showLuma(.edit(row.id))
    }

    /// Row selection. The native's outlineViewSelectionDidChange: side
    /// effects (0x10127f2a4) are not yet measured; the selection itself is
    /// the compound's selected-submask metadata.
    private func selectSubmask(_ row: SubmaskMenuEditor.SubmaskRowModel, of layer: LayerBase) {
        do {
            _ = try SubmaskMenuEditor.selectSubmask(at: row.index, layer: layer, variant: variant)
        } catch {
            print("[LayerInspector] Selecting the submask failed: \(error.localizedDescription)")
        }
    }

    /// The Luma Range kind's UI delegate (the measured
    /// presentDialogForAddingNewLumaRangeSubmaskFor: seam): the menu action
    /// routes the kind's blend mode into this tool's existing range dialog.
    private func installLumaRangePresenter() {
        SubmaskMenuEditor.lumaRangeDialogPresenter = { [weak variant] maskVariant, mode in
            guard maskVariant === variant else { return }
            showLuma(.add(mode))
        }
    }

    private var canOpenLuma: Bool {
        guard controller.currentVariant === variant, variant.isAlive, !variant.isReadOnly,
              !MaskRefinementMaskDisplaySession.hasActiveOwner(for: controller),
              let layer = variant.activeLayer, layer.type == .adjustment,
              layer.mask != nil || layer.hasUnboundEmptyMask,
              layer.maskLoadingError == nil, layer.maskPreviewOwner == nil else { return false }
        return layer.hasUnboundEmptyMask || layer.nativeMaskAsset != nil || (variant.hasLoadedPersistedLayers && layer.maskUUID != nil)
    }

    private var lumaComponents: [NativeMaskArchive.CompositeMask.Component] {
        guard let asset = variant.activeLayer?.nativeMaskAsset,
              let graph = try? asset.archive.compositeMask(for: asset.id) else { return [] }
        return graph.components.filter { (try? $0.archive.cachedLumaMask(for: $0.id)) != nil }
    }

    private func showLuma(_ operation: NativeLumaRangeMask.Attachment) {
        lumaOperation = operation; lumaPresentationID = UUID(); isLumaRangePresented = true
        // Component menu entries are explicit targets. TODO(original submask
        // tree): reproduce native row/index selection and keyboard traversal.
    }
    
    private func addLayer() {
        performPersistedLayerEdit("Add Layer") {
            _ = COLayerManager.shared.createLayer(
                for: variant,
                name: "New Layer \(variant.layers.count)",
                type: .adjustment
            )
        }
    }

    /// New Clone/Heal layers own a fresh zero-arrow native Cover in one
    /// history item; the authoring service performs its own persistence.
    private func addRepairLayer(_ type: LayerBase.LayerType) {
        do {
            _ = try NativeRepairLayerAuthoring.createLayer(of: type, in: variant)
        } catch {
            AppCommandCenter.shared.notice = AppNotice(title: "Layer Save Error", message: error.localizedDescription)
        }
        controller.refreshToolValues()
        controller.notifyMaskUpdated()
    }
    
    private func removeActiveLayer() {
        guard let layer = variant.activeLayer else { return }
        removeLayer(layer)
    }

    private func removeLayer(_ layer: LayerBase) {
        guard layer.type != .background,
              let index = variant.layers.firstIndex(where: { $0.id == layer.id }) else { return }
        performPersistedLayerEdit("Delete Layer") {
            variant.layers.remove(at: index)
            variant.activeLayerIndex = variant.layers.isEmpty
                ? 0
                : min(max(0, index - 1), variant.layers.count - 1)
            variant.isModified = true
        }
    }
    
    private func editMask(_ operation: LayerMaskEditor.Operation, layer: LayerBase) {
        if operation == .clear, layer.nativeMaskAsset?.coverMetadata != nil {
            controller.flushPendingAdjustments()
        }
        do {
            guard try LayerMaskEditor.apply(operation, to: layer, in: variant) else {
                throw NSError(domain: "CaptureOneUI", code: 25,
                              userInfo: [NSLocalizedDescriptionKey: "The mask could not be saved; the edit was restored."])
            }
        } catch {
            AppCommandCenter.shared.notice = AppNotice(title: "Mask Edit Error", message: error.localizedDescription)
        }
        controller.refreshToolValues()
        controller.notifyMaskUpdated()
    }

    private func toggleVisibility(_ layer: LayerBase) {
        performPersistedLayerEdit("Toggle Layer Visibility") {
            layer.isVisible.toggle()
            layer.objectWillChange.send()
            variant.isModified = true
        }
    }

    /// The row selection (the original selects the right-clicked row too -
    /// outlineView:menuForEvent: 0x10127f668 selects by
    /// selectRowIndexes:byExtendingSelection:NO before the menu acts).
    private func selectLayer(at index: Int) {
        controller.flushPendingAdjustments()
        variant.activeLayerIndex = index
        variant.objectWillChange.send()
        controller.refreshToolValues()
        controller.notifyMaskUpdated()
    }

    private func performPersistedLayerEdit(_ actionName: String, _ edit: () -> Void) {
        let previous = COVariantHistorySnapshot(variant: variant)
        COUndoRedoManager.shared.performGrouped(for: variant, actionName: actionName) {
            edit()
            synchronizeOrRestore(previous)
        }
        controller.refreshToolValues()
        controller.notifyMaskUpdated()
    }

    private func synchronizeOrRestore(_ previous: COVariantHistorySnapshot) {
        do {
            guard try LayerStackPersistence.synchronize(variant) else {
                throw NSError(domain: "CaptureOneUI", code: 25,
                              userInfo: [NSLocalizedDescriptionKey: "Import this image before editing its layers."])
            }
        } catch {
            previous.apply(to: variant)
            AppCommandCenter.shared.notice = AppNotice(title: "Layer Save Error", message: error.localizedDescription)
        }
    }
    
}

private struct MaskOperation: Identifiable, Equatable {
    typealias Mode = MaskRefinementSession.Mode

    let id = UUID()
    let mode: Mode
    let layer: LayerBase

    static func == (lhs: MaskOperation, rhs: MaskOperation) -> Bool {
        lhs.mode == rhs.mode && lhs.layer === rhs.layer
    }
}

/// The Refine/Feather dialog's content, laid out per the nib (a 347x100
/// COUIContentView; the control frames below are the nib's ibDesignFrame
/// values, flipped to SwiftUI's top-left origin). The window's title bar
/// carries the dialog title; the measured POSliderControl keyboard law is
/// restored by the hosting window.
struct MaskRefinementDialog: View {
    @ObservedObject var variant: VariantBase
    @ObservedObject var layer: LayerBase
    let mode: MaskRefinementSession.Mode
    /// Acquired by the presenter before the window exists - the measured
    /// acquisition refusal fires without any window.
    let session: MaskRefinementSession
    @ObservedObject var controller: AdjustmentToolController
    let dialogWindow: MaskRefinementDialogWindow?
    let onDismiss: () -> Void

    @State private var amount: Double = 0
    @State private var showMask = true
    @State private var maskDisplay: MaskRefinementMaskDisplaySession?
    @State private var originalMaskVisibilityMode = 0
    @State private var isProcessing = false
    @State private var isApplying = false
    @State private var guideSource: MaskRefineGuideRenderer.Source?
    @State private var processingError: String?

    init(variant: VariantBase, layer: LayerBase, mode: MaskRefinementSession.Mode,
         session: MaskRefinementSession, controller: AdjustmentToolController,
         dialogWindow: MaskRefinementDialogWindow?, onDismiss: @escaping () -> Void) {
        self.variant = variant
        self.layer = layer
        self.mode = mode
        self.session = session
        self.controller = controller
        self.dialogWindow = dialogWindow
        self.onDismiss = onDismiss
        _amount = State(initialValue: MaskRefinementDialogSettings().initialAmount(for: mode))
    }

    private var amountBinding: Binding<Double> {
        Binding(get: { amount }, set: { value in
            guard value.isFinite else { return }
            amount = min(MaskRefinementDialogSettings.sliderMaximum(for: mode), max(0, value))
        })
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            // The slider band: the nib's full-width 347x22 POSliderControl.
            sliderBand
                .frame(width: 347, height: 22)
                .position(x: 347 / 2, y: 9 + 11)
            if let processingError {
                // The nib has no inline error slot - the original reports
                // every measured failure before the window opens. The port's
                // render-time failures take over the checkbox band (the mask
                // display is already restored when they fire).
                Text(processingError)
                    .font(.system(size: 11))
                    .foregroundColor(.red)
                    .frame(width: 331, alignment: .leading)
                    .position(x: 347 / 2, y: 34 + 12)
            } else {
                // The nib's "Display mask" checkbox: {97,42} {219,24},
                // ON in the archive (the controller's viewer mode decides).
                Toggle(originalMaskVisibilityMode == 3 ? "Display Grayscale Mask" : "Display Mask",
                       isOn: $showMask)
                    .font(.system(size: 11))
                    .frame(width: 219, height: 24, alignment: .leading)
                    .position(x: 97 + 219 / 2, y: 34 + 12)
            }
            if isProcessing {
                // The nib's 16x16 indeterminate spinner: {322,46}.
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 16, height: 16)
                    .position(x: 322 + 8, y: 38 + 8)
            }
            // The nib's button pair: Cancel {174,5} {82,32} (Escape) and
            // Apply {264,5} {75,32} (Return).
            Button("Cancel", action: cancel)
                .keyboardShortcut(.cancelAction)
                .frame(width: 82, height: 32)
                .position(x: 174 + 41, y: 63 + 16)
            Button("Apply", action: apply)
                .keyboardShortcut(.defaultAction)
                .disabled(amount <= 0 || session.isFinished || isApplying || processingError != nil)
                .frame(width: 75, height: 32)
                .position(x: 264 + 37.5, y: 63 + 16)
        }
        .frame(width: MaskRefinementDialogSettings.dialogContentSize.width,
               height: MaskRefinementDialogSettings.dialogContentSize.height)
        .onAppear {
            installKeyboardStepping()
            beginPreview()
        }
        .onReceive(NotificationCenter.default.publisher(for: .COAdjustmentUserEditDidBegin, object: controller)) { _ in
            cancel()
        }
        .onChange(of: amount) { _ in updatePreview() }
        .onChange(of: showMask) { _ in updateMaskVisibility() }
        .onDisappear {
            session.cancel()
            maskDisplay?.restore()
            controller.notifyMaskUpdated()
        }
    }

    /// The nib's POSliderControl decomposed as its parts: the localized
    /// 'Radius' title, the track, and the editable value field. The slider
    /// is not keyboard-focusable - the arrows belong to the window's
    /// measured step law.
    private var sliderBand: some View {
        HStack(spacing: 8) {
            Text(MaskRefinementDialogSettings.sliderTitle)
                .font(.system(size: 11))
            Slider(value: amountBinding,
                   in: 0...MaskRefinementDialogSettings.sliderMaximum(for: mode))
                .focusable(false)
                .disabled(isApplying)
            TextField(MaskRefinementDialogSettings.sliderTitle, value: amountBinding,
                      format: .number.precision(.fractionLength(MaskRefinementDialogSettings.fractionDigits(for: mode))))
                .font(.system(size: 11, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .frame(width: 50)
                .disabled(isApplying)
        }
        .padding(.horizontal, 8)
    }

    /// The measured POSliderControl key handling (the nib runtime attributes
    /// stepSize=1, shiftStepSize=10), restored at the window level: arrows
    /// step the amount (Shift: x10) while the value field is not editing.
    private func installKeyboardStepping() {
        dialogWindow?.keyboardStep = { forward, shiftPressed in
            amount = MaskRefinementDialogSettings.steppedAmount(
                from: amount, forward: forward, shiftPressed: shiftPressed, mode: mode)
        }
    }

    private func beginPreview() {
        controller.flushPendingAdjustments()
        guideSource = nil
        processingError = nil
        if mode == .refine {
            // The guide and preview grid is the SESSION's input grid: the
            // selected component's grid for a compound, the layer's own
            // mask grid otherwise.
            let grid = session.inputGrid
            if let url = variant.image?.maskingImageURL,
               let settings = VariantProcessSettingsBuilder.makeMaskRefineSettings(for: variant, layer: layer) {
                guideSource = MaskRefineGuideRenderer.Source(url: url, width: grid.width,
                                                            height: grid.height, settings: settings)
            } else {
                processingError = "The full-resolution source or layer settings are unavailable."
            }
        }
        isProcessing = false
        isApplying = false
        maskDisplay = MaskRefinementMaskDisplaySession(controller: controller)
        guard maskDisplay?.hasOwnership == true else {
            session.cancel()
            processingError = "Another mask dialog already owns the viewer preview."
            return
        }
        originalMaskVisibilityMode = maskDisplay?.originalMode ?? controller.maskVisibilityMode
        showMask = MaskRefinementDialogSettings.initiallyDisplaysMask(originalMode: originalMaskVisibilityMode)
        updateMaskVisibility()
        if amount > 0 { updatePreview() }
    }

    private func updatePreview() {
        guard !isApplying, processingError == nil else { return }
        guard let request = session.request(mode: mode, amount: amount, applying: false,
                                            luminanceGuide: nil, guideSource: guideSource) else {
            reportRequestFailure()
            return
        }
        isProcessing = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try request.processChecked() }
            DispatchQueue.main.async {
                guard session.isCurrent(request) else { return }
                switch result {
                case .success(let processed): session.showPreview(processed, for: request)
                case .failure: reportProcessingFailure(session, request: request)
                }
                isProcessing = false
                controller.notifyMaskUpdated()
            }
        }
    }

    private func updateMaskVisibility() {
        maskDisplay?.update(showMask: showMask)
        controller.notifyMaskUpdated()
    }

    private func apply() {
        guard processingError == nil else { return }
        guard let request = session.request(mode: mode, amount: amount, applying: true,
                                            luminanceGuide: nil, guideSource: guideSource) else {
            reportRequestFailure()
            return
        }
        isProcessing = true
        isApplying = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try request.processChecked() }
            DispatchQueue.main.async {
                guard session.isCurrent(request) else { return }
                guard case .success(let processed) = result else {
                    reportProcessingFailure(session, request: request)
                    isProcessing = false
                    isApplying = false
                    return
                }
                let saved = session.apply(processed, for: request) == true
                MaskRefinementDialogSettings().recordApply(amount: request.amount, mode: request.mode, succeeded: saved)
                isProcessing = false
                isApplying = false
                maskDisplay?.restore()
                controller.notifyMaskUpdated()
                onDismiss()
            }
        }
    }

    private func cancel() {
        session.cancel()
        isProcessing = false
        isApplying = false
        maskDisplay?.restore()
        controller.notifyMaskUpdated()
        onDismiss()
    }

    private func reportProcessingFailure(_ session: MaskRefinementSession, request: MaskRefinementSession.Request) {
        guard session.fail(request) else { return }
        processingError = "Refine could not render the full-resolution RGB guide. The mask was not changed."
        maskDisplay?.restore()
    }

    private func reportRequestFailure() {
        isProcessing = false
        isApplying = false
        processingError = "The mask or source dimensions are no longer valid. Close this dialog and try again."
        maskDisplay?.restore()
        controller.notifyMaskUpdated()
    }

}

private struct LayerRow: View {
    @ObservedObject var layer: LayerBase
    let isSelected: Bool
    let isExpandable: Bool
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onToggleVisibility: () -> Void
    
    var body: some View {
        HStack(spacing: 8) {
            // The submask disclosure (the native outline's arrow; expandable
            // only while the compound has submask rows).
            Group {
                if isExpandable {
                    Button(action: onToggleExpand) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(.gray)
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.clear.frame(width: 12)
                }
            }
            .frame(width: 12)
            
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

            if let error = layer.maskLoadingError {
                // Diagnostic, not a claim of native rendering parity for this mask type.
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 10))
                    .foregroundColor(.orange)
                    .help("Mask could not be loaded. Masked adjustments on this layer are not rendered.\n\(error)")
                    .accessibilityLabel("Mask unavailable")
            }
            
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

/// One submask row of the Layers tool's disclosure list (the native
/// SubmaskTableCellView, 280x26: the composition icon, the editable name,
/// and the Luma-only "Modify" button).
private struct SubmaskRow: View {
    @ObservedObject var layer: LayerBase
    let row: SubmaskMenuEditor.SubmaskRowModel
    let isSelected: Bool
    let onRename: (String) -> Void
    let onModify: () -> Void
    let onSelect: () -> Void
    
    @State private var name: String
    @State private var syncedName: String
    
    init(layer: LayerBase, row: SubmaskMenuEditor.SubmaskRowModel,
         isSelected: Bool, onRename: @escaping (String) -> Void,
         onModify: @escaping () -> Void, onSelect: @escaping () -> Void) {
        self.layer = layer
        self.row = row
        self.isSelected = isSelected
        self.onRename = onRename
        self.onModify = onModify
        self.onSelect = onSelect
        _name = State(initialValue: row.name)
        _syncedName = State(initialValue: row.name)
    }
    
    var body: some View {
        HStack(spacing: 6) {
            // The combination icon (the native maskCombinationImageView):
            // hidden for the first submask, otherwise the composition mode's
            // icon (native add/subtract/intersect icons).
            Group {
                if let combination = row.combination {
                    Image(systemName: Self.combinationIcon(combination))
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(isSelected ? CaptureOneTheme.Colors.activeHighlight : .gray)
                } else {
                    Color.clear.frame(width: 10)
                }
            }
            .frame(width: 10)
            
            // The type icon (the native maskTypeImageView; the original's
            // range_luma/subject_mask/background_mask/people_mask/
            // cursor_tool_brush_group_* TIFFs).
            Image(systemName: Self.typeIcon(row.kind))
                .font(.system(size: 9))
                .foregroundColor(isSelected ? .white : .gray)
            
            // The editable name (the native POTableViewTextFieldCell,
            // placeholder "Mask name"; empty edits revert to the model name).
            TextField("Mask name", text: $name, onCommit: {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    name = row.name
                } else {
                    onRename(trimmed)
                }
            })
            .font(.system(size: 10))
            .foregroundColor(isSelected ? .white : .gray)
            .textFieldStyle(.plain)
            
            Spacer()
            
            // The "Modify" button (COMBINE_MASKS_MODIFY_LABEL), visible only
            // on Luma Range rows; the native hides it for every other kind.
            if row.kind == .lumaRange {
                Button("Modify", action: onModify)
                    .font(.system(size: 9))
                    .buttonStyle(.borderless)
            }
        }
        .padding(.leading, 28)
        .padding(.trailing, 8)
        .frame(height: 22)
        .background(isSelected ? CaptureOneTheme.Colors.activeHighlight.opacity(0.15) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onChange(of: row.name) { newValue in
            // An external rename (undo, another editor) refreshes the field
            // unless it holds uncommitted user edits.
            if name == syncedName { name = newValue }
            syncedName = newValue
        }
    }
    
    /// The native icons: add / subtract / intersect (and their _selected
    /// variants); the port uses SF-symbol stand-ins. Only those three modes
    /// reach the row (the classifier hides every other composition mode).
    private static func combinationIcon(_ mode: NativeMaskCompositionParameters.Mode) -> String {
        switch mode {
        case .add: return "plus"
        case .subtract: return "minus"
        default: return "xmark"
        }
    }
    
    /// The native row type icons (range_luma, subject_mask, background_mask,
    /// people_mask, brush_mask, linear/radial_gradient_mask); the port uses
    /// SF-symbol stand-ins.
    private static func typeIcon(_ kind: SubmaskMenuEditor.Kind) -> String {
        switch kind {
        case .lumaRange: return "circle.lefthalf.filled"
        case .subject: return "person.fill.viewfinder"
        case .background: return "square.on.square"
        case .people: return "person.2.fill"
        case .aiSelect: return "wand.and.stars"
        case .radialGradient: return "circle.circle"
        case .linearGradient: return "rectangle.split.2x1"
        case .brush: return "paintbrush.fill"
        case .magicBrush: return "paintbrush.pointed.fill"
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
                                        guard layer.nativeMaskAsset == nil else { return }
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
                            .disabled(layer.nativeMaskAsset != nil)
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
                .disabled(!COMaskCompositionEngine.supportsLegacyCombination(
                    variant.layers.filter { selectedLayerIDs.contains($0.id) }
                ) || (operationType != 0 && selectedLayerIDs.count < 2))
            }
        }
        .padding(16)
        .frame(width: 300)
    }
    
    private func performCombine() {
        guard let operation = COBooleanMaskOperator(rawValue: operationType) else { return }
        guard COMaskCompositionEngine.applyLegacyCombination(to: variant, layerIDs: selectedLayerIDs,
                                                              operation: operation, createNewLayer: createNewLayer) else { return }
        AdjustmentToolController.shared.notifyMaskUpdated()
    }
}
