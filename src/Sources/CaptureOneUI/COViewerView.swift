import SwiftUI
import AppCoreShared
import ImageCore
import DataCore
import Combine

/// Reconstructed high-fidelity Viewer for Capture One.
/// Based on _TtC10CaptureOne25ViewerDisplayModeSettings and related metadata.
public struct COViewerView: View {
    private static let maskRenderContext = CIContext(options: [.useSoftwareRenderer: true])
    
    let image: ImageBase?
    @ObservedObject var adjustmentController: AdjustmentToolController
    
    public init(image: ImageBase?, adjustmentController: AdjustmentToolController? = nil) {
        self.image = image
        self.adjustmentController = adjustmentController ?? AdjustmentToolController.shared
    }
    
    @ObservedObject var liveView = LiveViewEngine.shared
    @ObservedObject var commands = AppCommandCenter.shared
    @ObservedObject var beforeAfter = COBeforeAfterToolController.shared
    @StateObject private var renderCoalescer = RenderCoalescer()
    @StateObject private var nativeRepairPreview = NativeRepairPreviewPresenter()
    @StateObject private var legacyRetouch = CORetouchBrushController()
    
    @State private var renderedImage: NSImage?
    @State private var sourceImage: NSImage?
    @State private var maskImage: NSImage?
    @State private var lastLoadedURL: URL? = nil
    @State private var renderPublication = ViewerRenderPublication()
    private var renderGeneration: UInt64 { renderPublication.generation }
    @State private var publishedNativeFrame: PublishedNativeFrame?
    @State private var nativeRepairDrag: NativeRepairSourceDrag?
    @State private var nativeRepairDestinationDrag: NativeRepairDestinationDrag?
    @State private var nativeRepairNudge: NativeRepairSourceNudge?
    @State private var nativeRepairSourcePick: NativeRepairSourcePickGesture?
    @State private var nativeRepairManualSource: NativeRepairManualSource?
    @State private var nativeRepairBrushGesture: NativeRepairBrushGesture?
    /// The airbrush hold feed's runloop timer (nil without an active
    /// airbrush stroke).
    @State private var nativeRepairHoldFeed: Timer?
    private enum PointerOwner { case nativeRepair, legacyRetouch, other }
    @State private var pointerOwner: PointerOwner?
    @GestureState private var viewerDragActive = false
    
    @State private var dragStartOrigin: CGPoint? = nil
    @State private var activeCropZone: CropRectHitboxCalculator.InteractionZone = .none
    private enum GradientEdit {
        case linear(LinearGradientMask?, GradientMaskViewerGeometry.LinearHandle?)
        case radial(RadialGradientMask?, GradientMaskViewerGeometry.RadialHandle?)
    }
    private struct GradientDrag {
        let geometry: GradientMaskViewerGeometry
        let anchor: CGPoint
        let target: GradientMaskInteractionTarget
        let viewport: GradientMaskViewportState
        let tool: String
        let edit: GradientEdit
    }
    @State private var gradientDrag: GradientDrag?
    @State private var gradientDragRejected = false
    @State private var cropStartRect: CGRect = .zero
    
    // Track focus to avoid color shifts
    @FocusState private var isFocused: Bool
    
    // Shared context with explicit color management to prevent "click outside" shift
    private static let sharedContext: CIContext = {
        let options: [CIContextOption: Any] = [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false
        ]
        return CIContext(options: options)
    }()
    
    private var maskOverlayColor: Color {
        switch adjustmentController.maskColorIndex {
        case 1: return .green
        case 2: return .blue
        default: return .red
        }
    }
    
    public var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                focusableRenderingArea(size: geo.size)
            }
            COViewerBarView(zoomLevel: Binding(
                get: { adjustmentController.zoomLevel },
                set: { adjustmentController.zoomLevel = $0 }
            ))
        }
        .onAppear {
            isFocused = true
            updateMaskPreview()
            requestCoalescedRender(forceQuality: .render)
            installRasterizeAlertProvider()
        }
        .onChange(of: image?.id) { _ in
            cancelGradientInteraction()
            clearNativeRepairSelection()
            legacyRetouch.cancelInteraction()
            requestCoalescedRender(forceQuality: .render)
        }
        .onChange(of: image?.path) { _ in
            clearNativeRepairSelection()
            legacyRetouch.cancelInteraction()
            requestCoalescedRender(forceQuality: .render)
        }
        .onChange(of: adjustmentController.currentVariant.map(ObjectIdentifier.init)) { _ in
            cancelGradientInteraction()
            clearNativeRepairSelection()
            legacyRetouch.cancelIfTargetChanged(using: adjustmentController)
            requestCoalescedRender(forceQuality: .render)
        }
        .onChange(of: adjustmentController.currentVariant?.activeLayer.map(ObjectIdentifier.init)) { _ in
            cancelGradientInteraction()
            clearNativeRepairSelection()
            legacyRetouch.cancelIfTargetChanged(using: adjustmentController)
            // A frame already serving the active repair layer needs no
            // re-render: the freshly authored layer's synchronous
            // first-stroke frame (the develop renders every visible Cover
            // in layer order, so a pure selection change keeps the pixels).
            if nativeRepairLayer != nil || publishedNativeFrame != nil,
               publishedNativeFrame?.serves(layer: nativeRepairLayer, generation: renderGeneration) != true {
                requestCoalescedRender(forceQuality: .render)
            }
        }
        .onChange(of: commands.selectedCursorToolID) { _ in
            cancelGradientInteraction()
            clearNativeRepairSelection()
            legacyRetouch.cancelInteraction()
            if nativeRepairLayer != nil || publishedNativeFrame != nil { requestCoalescedRender(forceQuality: .render) }
        }
        .onChange(of: gradientViewportState(size: .zero)) { _ in
            cancelGradientInteraction()
            cancelNativeRepairDrag()
            cancelNativeRepairNudge()
        }
        .onChange(of: isFocused) { focused in
            if !focused { cancelNativeRepairDrag(); cancelNativeRepairNudge() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            cancelNativeRepairDrag()
            cancelNativeRepairNudge()
        }
        .onChange(of: beforeAfter.isEnabled) { _ in invalidateNativePresentation() }
        .onChange(of: beforeAfter.isLongPressingBefore) { _ in invalidateNativePresentation() }
        .onChange(of: viewerDragActive) { active in
            if !active {
                cancelNativeRepairDrag()
                if pointerOwner == .legacyRetouch {
                    legacyRetouch.cancelInteraction()
                    dragStartOrigin = nil
                }
                pointerOwner = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .COUndoRedoDidUpdate)) { notification in
            guard let variant = notification.object as? VariantBase,
                  variant === adjustmentController.currentVariant else { return }
            cancelGradientInteraction()
            clearNativeRepairSelection()
        }
        .onDisappear {
            cancelGradientInteraction()
            clearNativeRepairSelection()
            legacyRetouch.cancelInteraction()
            pointerOwner = nil
        }
        .onReceive(adjustmentController.$showMaskOverlay) { _ in updateMaskPreview() }
        .onReceive(adjustmentController.$currentVariant) { _ in updateMaskPreview() }
        .onReceive(adjustmentController.$maskOverlayVersion) { _ in updateMaskPreview() }
        .onReceive(adjustmentController.$cropRect) { _ in updateMaskPreview() }
        .onReceive(adjustmentController.$rotationAngle) { _ in updateMaskPreview() }
        .onReceive(adjustmentController.$flipHorizontal) { _ in updateMaskPreview() }
        .onReceive(adjustmentController.$flipVertical) { _ in updateMaskPreview() }
        .onReceive(adjustmentController.$keystoneTiltX) { _ in updateMaskPreview() }
        .onReceive(adjustmentController.$keystoneTiltY) { _ in updateMaskPreview() }
        .onReceive(adjustmentController.$keystoneAmount) { _ in updateMaskPreview() }
        .onReceive(adjustmentController.$keystoneAspect) { _ in updateMaskPreview() }
        .onReceive(adjustmentController.$keystoneSkew) { _ in updateMaskPreview() }
        .onReceive(NotificationCenter.default.publisher(for: .COVariantProcessSettingsDidChange)) { notification in
            guard let changedVariant = notification.object as? VariantBase,
                  changedVariant.variantUUID == adjustmentController.currentVariant?.variantUUID else { return }
            requestCoalescedRender(forceQuality: nil)
        }
        .onReceive(adjustmentController.objectWillChange) { _ in
            DispatchQueue.main.async {
                requestCoalescedRender(forceQuality: nil)
            }
        }
        .onReceive(beforeAfter.objectWillChange) { _ in
             // Trigger re-render or UI update if needed, though SwiftUI should handle it
        }
    }

    @ViewBuilder
    private func focusableRenderingArea(size: CGSize) -> some View {
        let area = mainRenderingArea(size: size)
            .focusable(nativeRepairLayer != nil)
            .focused($isFocused)
            .onDeleteCommand(perform: canDeleteNativeRepairArrow(size: size)
                ? { deleteNativeRepairArrow(size: size) } : nil)
        if #available(macOS 14.0, *) {
            area.onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: .all) { press in
                handleNativeRepairKey(press, size: size)
            }
        } else {
            // The inspected original requires macOS 14. Keep the existing
            // focus/delete behavior on our macOS 13 compatibility target.
            area
        }
    }
    
    @ViewBuilder
    private func mainRenderingArea(size: CGSize) -> some View {
        let preview = beforeAfter.isEnabled || beforeAfter.isLongPressingBefore ? nil : nativeRepairPreview.image
        let displayCI = preview == nil ? renderedCIImage : preview?.coreImage
        let displayNS = preview == nil ? renderedImage : preview?.bitmap
        ZStack {
            CaptureOneTheme.Colors.applicationBackground.ignoresSafeArea()
            
            if let sourceImage {
                imageContent(sourceNS: sourceImage, renderedNS: displayNS, renderedCI: displayCI, size: size)
                overlays(size: size)
            } else if publishedNativeFrame != nil && !beforeAfter.isLongPressingBefore && !beforeAfter.isEnabled {
                viewerImageView(nsImage: displayNS, ciImage: displayCI, size: size)
                overlays(size: size)
            } else {
                COViewerEmptyStateView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onChange(of: size) { _ in
            cancelGradientInteraction()
            cancelNativeRepairDrag()
            cancelNativeRepairNudge()
        }
        .onExitCommand(perform: hasTransientNativeRepairInteraction ? {
            cancelNativeRepairDrag()
            cancelNativeRepairNudge()
            nativeRepairManualSource = nil
        } : nil)
        .onTapGesture { isFocused = true } // Ensure focus on click
        .simultaneousGesture(longPressGesture)
        .onHover(perform: handleHover)
        .contextMenu { viewerContextMenu }
        .onTapGesture(count: 2) {
            if commands.selectedCursorToolID == "Crop" {
                adjustmentController.cropRect = .zero
            } else {
                toggleZoom()
            }
        }
        .gesture(dragGesture(size: size))
        .overlay(alignment: .topLeading) {
            viewerStatusBadges.padding(12)
        }
        .overlay {
            if commands.showGridOverlay {
                ViewerGridOverlay()
            }
        }
    }
    
    @ViewBuilder
    private func imageContent(sourceNS: NSImage, renderedNS: NSImage?, renderedCI: CIImage?, size: CGSize) -> some View {
        if beforeAfter.isEnabled && !beforeAfter.isLongPressingBefore {
            COViewerComparisonRenderer(
                beforeImage: sourceNS,
                afterImage: renderedNS ?? sourceNS,
                afterCIImage: renderedCI,
                viewerSize: size
            )
        } else {
            if beforeAfter.isLongPressingBefore {
                viewerImageView(nsImage: sourceNS, ciImage: nil, size: size)
            } else {
                viewerImageView(nsImage: renderedNS, ciImage: renderedCI, size: size)
            }
        }
    }
    
    @ViewBuilder
    private func overlays(size: CGSize) -> some View {
        Group {
            if beforeAfter.isEnabled && !beforeAfter.isLongPressingBefore {
                ViewerModeBadge(text: beforeAfter.mode == .splitScreen ? "Split Screen" : "Before / After")
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            
            if commands.showExposureWarning {
                ExposureWarningOverlay(image: renderedImage ?? sourceImage ?? NSImage())
            }
            
            if commands.showFocusMask {
                FocusMaskOverlay(
                    image: renderedImage ?? sourceImage ?? NSImage(),
                    ciImage: renderedCIImage,
                    zoomLevel: adjustmentController.zoomLevel,
                    viewportRect: adjustmentController.viewportRect
                )
                    .blendMode(.screen)
                    .allowsHitTesting(false)
            }
            
            if adjustmentController.showMaskOverlay {
                COMaskOverlayRenderer(
                    maskImage: maskImage,
                    zoomLevel: adjustmentController.zoomLevel,
                    viewportRect: adjustmentController.viewportRect,
                    color: maskOverlayColor
                )
            }
            
            if let context = nativeRepairContext(size: size) {
                nativeRepairOverlay(context: context)
            } else if let active = adjustmentController.currentVariant?.activeLayer,
               active.nativeMaskAsset?.coverMetadata == nil,
               let image,
               let mapping = geometryMapping(for: image) {
                ForEach(active.repairArrows) { arrow in
                    RepairArrowView(
                        arrow: arrow,
                        viewerSize: size,
                        mapping: mapping,
                        zoomLevel: adjustmentController.zoomLevel,
                        viewportRect: adjustmentController.viewportRect,
                        onBeginEditing: { adjustmentController.beginRepairArrowEditing() },
                        onChange: { adjustmentController.repairArrowDidChange() },
                        onEndEditing: { adjustmentController.endRepairArrowEditing() }
                    )
                }
            }
            
            if let annotations = adjustmentController.currentVariant?.annotations {
                // Annotations share the repair arrows' source/output geometry
                // contract: strokes are stored in source space and mapped
                // through the image's crop/rotation/keystone mapping.
                let tool = commands.selectedCursorToolID
                if tool == "Annotate" || tool == "EraseAnnotation" || tool == "Select" {
                    AnnotationsOverlayView(annotations: annotations,
                                            mapping: image.flatMap { geometryMapping(for: $0) })
                        .allowsHitTesting(tool == "Annotate" || tool == "EraseAnnotation")
                }
            }
            
            if let image, let mapping = geometryMapping(for: image) {
                let tool = commands.selectedCursorToolID
                if tool == "DrawLinearGradient" || tool == "Select",
                   let gradient = adjustmentController.currentLinearGradient ?? adjustmentController.currentVariant?.activeLayer?.linearGradient {
                    LinearGradientMaskOverlay(gradient: gradient, viewerSize: size, mapping: mapping,
                                              zoomLevel: adjustmentController.zoomLevel,
                                              viewportRect: adjustmentController.viewportRect)
                }
                if tool == "DrawRadialGradient" || tool == "Select",
                   let gradient = adjustmentController.currentRadialGradient ?? adjustmentController.currentVariant?.activeLayer?.radialGradient {
                    RadialGradientMaskOverlay(gradient: gradient, viewerSize: size, mapping: mapping,
                                              zoomLevel: adjustmentController.zoomLevel,
                                              viewportRect: adjustmentController.viewportRect)
                }
            }

            if commands.selectedCursorToolID.contains("Keystone") || COKeystoneController.shared.isVisible {
                KeystoneOverlayView()
            }
            
            COOverlayRenderer()
            
            if commands.selectedCursorToolID == "Crop" {
                CropOverlayView(controller: adjustmentController, viewerSize: size)
            }
            
            MagicBrushSelectionOverlay(controller: COMagicBrushController.shared, viewerSize: size)
            
            // MARK: - Speed Edit HUD
            COSpeedEditHUDView()
                .padding(.bottom, 60)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
    
    // MARK: - Gestures & Interactions
    
    private var longPressGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.1)
            .onChanged { value in
                if nativeRepairLayer == nil && pointerOwner != .nativeRepair {
                    beforeAfter.isLongPressingBefore = value
                }
            }
            .onEnded { _ in beforeAfter.isLongPressingBefore = false }
    }
    
    private func handleHover(inside: Bool) {
        if inside {
            let tool = commands.selectedCursorToolID
            if tool == "Pan" { NSCursor.openHand.push() }
            else if tool == "MoveOverlay" { NSCursor.resizeUpDown.push() }
            else if ["DrawLinearGradient", "DrawRadialGradient", "Annotate", "Crop", "Rotate", "DrawMask", "EraseMask", "BlemishProtectionBrush", "BlemishProtectionEraser"].contains(where: { tool.contains($0) }) || tool.contains("Picker") {
                NSCursor.crosshair.push()
            }
        } else {
            NSCursor.pop()
        }
    }
    
    @ViewBuilder
    private var viewerContextMenu: some View {
        if commands.selectedCursorToolID == "Heal" || commands.selectedCursorToolID == "Clone" {
            Button("Auto-Pick Source") {
                // The native repair layer re-picks the selected Cover arrow
                // (the controller's nativeRepairArrowSelection, the
                // original's selectedRepairArrowID surface); the legacy
                // layer keeps its own first-arrow fallback.
                if !adjustmentController.autoPickNativeRepairSource(),
                   let arrow = adjustmentController.currentVariant?.activeLayer?.repairArrows.first {
                    adjustmentController.autoPickSource(for: arrow)
                }
            }
            Button("Reset Retouching") { adjustmentController.resetRetouching() }
            Divider()
            Button("Brush Settings...") { print("[UI] Show Brush Settings") }
        }
    }
    
    private func toggleZoom() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            adjustmentController.zoomLevel = adjustmentController.zoomLevel > 0.1 ? 0.0 : 1.0
        }
    }
    
    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($viewerDragActive) { _, active, _ in active = true }
            .onChanged { gesture in
                if handleNativeRepairGesture(gesture, size: size, ending: false) { return }
                if pointerOwner == .legacyRetouch {
                    if dragStartOrigin == nil, let mode = legacyRetouchMode {
                        dragStartOrigin = gesture.startLocation
                        legacyRetouch.handleMouseDown(at: gesture.startLocation, canvasSize: size, mode: mode,
                                                      using: adjustmentController)
                    }
                    return
                }
                let tool = commands.selectedCursorToolID
                let isAltPressed = NSEvent.modifierFlags.contains(.option)
                
                if adjustmentController.directColorEditorEnabled {
                    CODirectColorEditorController.shared.handleDrag(delta: gesture.translation, isAltPressed: isAltPressed)
                } else if tool == "DrawMagicBrush" || tool == "EraseMagicBrush" {
                    if let img = image {
                        if dragStartOrigin == nil {
                            dragStartOrigin = gesture.startLocation
                            COMagicBrushController.shared.handleMouseDown(at: gesture.startLocation, in: img)
                        } else {
                            COMagicBrushController.shared.handleMouseDrag(at: gesture.location, in: img)
                        }
                    }
                } else if tool == "DrawMask" || tool == "EraseMask" {
                    if let img = image {
                        let eventPressure = Float(NSApp.currentEvent?.pressure ?? 0)
                        let pressure = eventPressure > 0 ? eventPressure : 1
                        if dragStartOrigin == nil {
                            dragStartOrigin = gesture.startLocation
                            COStandardBrushController.shared.handleMouseDown(at: gesture.startLocation, in: img, canvasSize: size, mode: tool == "DrawMask" ? .draw : .erase, pressure: pressure)
                        } else {
                            COStandardBrushController.shared.handleMouseDrag(at: gesture.location, in: img, canvasSize: size, mode: tool == "DrawMask" ? .draw : .erase, pressure: pressure)
                        }
                    }
                } else if tool == "BlemishProtectionBrush" || tool == "BlemishProtectionEraser" {
                    // THE MEASURED PROTECTION ROUTING: the protection cursor
                    // tools (0x32/0x33) paint the variant-owned protection
                    // mask - no layer is resolved or created.
                    if let img = image {
                        let eventPressure = Float(NSApp.currentEvent?.pressure ?? 0)
                        let pressure = eventPressure > 0 ? eventPressure : 1
                        let mode: COStandardBrushController.BrushMode = tool == "BlemishProtectionBrush" ? .draw : .erase
                        if dragStartOrigin == nil {
                            dragStartOrigin = gesture.startLocation
                            COStandardBrushController.shared.handleProtectionMouseDown(at: gesture.startLocation, in: img, canvasSize: size, mode: mode, pressure: pressure)
                        } else {
                            COStandardBrushController.shared.handleProtectionMouseDrag(at: gesture.location, in: img, canvasSize: size, mode: mode, pressure: pressure)
                        }
                    }
                } else if tool == "Pan" {
                    handlePanDrag(gesture: gesture, size: size)
                } else if tool == "MoveOverlay" {
                    handleMoveOverlayDrag(gesture: gesture)
                } else if tool == "Crop" {
                    handleCropDrag(gesture: gesture, size: size)
                } else if tool == "FocusPicker" {
                    adjustmentController.focusPoint = CGPoint(x: max(0, min(1, gesture.location.x / size.width)), y: max(0, min(1, gesture.location.y / size.height)))
                } else if tool == "DehazePicker" {
                    adjustmentController.dehazeColor = .cyan
                } else if tool == "DrawLinearGradient" || tool == "DrawRadialGradient" || tool == "Select" {
                    handleGradientDrag(gesture: gesture, size: size)
                } else if tool == "Rotate" {
                    performRotation(gesture: gesture, in: size)
                }
            }
            .onEnded { gesture in
                defer { pointerOwner = nil }
                if handleNativeRepairGesture(gesture, size: size, ending: true) { return }
                if pointerOwner == .legacyRetouch {
                    if let mode = legacyRetouchMode, !adjustmentController.directColorEditorEnabled {
                        legacyRetouch.handleMouseUp(at: gesture.location, canvasSize: size, mode: mode,
                                                    using: adjustmentController)
                    } else { legacyRetouch.cancelInteraction() }
                    dragStartOrigin = nil
                    return
                }
                if gradientDrag != nil {
                    if !adjustmentController.directColorEditorEnabled {
                        handleGradientDrag(gesture: gesture, size: size)
                        finishGradientInteraction()
                    } else {
                        cancelGradientInteraction(rejectRemainder: false)
                    }
                }
                gradientDragRejected = false
                if adjustmentController.directColorEditorEnabled {
                    // Finalize Direct Color Edit
                } else {
                    let tool = commands.selectedCursorToolID
                    if tool == "DrawMagicBrush" || tool == "EraseMagicBrush" {
                        if let variant = adjustmentController.currentVariant {
                            COMagicBrushController.shared.handleMouseUp(
                                to: variant,
                                isErasing: tool == "EraseMagicBrush"
                            )
                        }
                        dragStartOrigin = nil
                    }
                    if tool == "DrawMask" || tool == "EraseMask"
                        || tool == "BlemishProtectionBrush" || tool == "BlemishProtectionEraser" {
                        if let variant = adjustmentController.currentVariant {
                            COStandardBrushController.shared.handleMouseUp(to: variant)
                        }
                        dragStartOrigin = nil
                    }
                    if tool == "Pan" || tool == "MoveOverlay" {
                        dragStartOrigin = nil
                        if tool == "Pan" { NSCursor.pop() }
                    }
                    if tool == "Crop" { activeCropZone = .none; cropStartRect = .zero }
                    if ["FocusPicker", "DehazePicker"].contains(tool) { commands.selectedCursorToolID = "Select" }
                }
            }
    }
    
    private func handlePanDrag(gesture: DragGesture.Value, size: CGSize) {
        if dragStartOrigin == nil {
            dragStartOrigin = adjustmentController.viewportRect.origin
            NSCursor.closedHand.push()
        }
        guard let start = dragStartOrigin else { return }
        let zoom = adjustmentController.zoomLevel
        let deltaX = gesture.translation.width / size.width / zoom
        let deltaY = gesture.translation.height / size.height / zoom
        if zoom > 1.0 {
            let current = adjustmentController.viewportRect
            let newX = max(0, min(1.0 - current.width, start.x - deltaX))
            let newY = max(0, min(1.0 - current.height, start.y - deltaY))
            if adjustmentController.multiViewPanning == true {
                AdjustmentToolController.shared.viewportRect.origin = CGPoint(x: newX, y: newY)
            } else {
                adjustmentController.viewportRect.origin = CGPoint(x: newX, y: newY)
            }
        }
    }
    
    private func handleMoveOverlayDrag(gesture: DragGesture.Value) {
        if dragStartOrigin == nil { dragStartOrigin = COOverlayModel.shared.offset }
        guard let start = dragStartOrigin else { return }
        COOverlayViewController.shared.handleMoveOverlayDrag(delta: gesture.translation, startOffset: start)
    }
    
    private func handleCropDrag(gesture: DragGesture.Value, size: CGSize) {
        COCropController.shared.handleDrag(gesture, size: size, controller: adjustmentController, activeZone: &activeCropZone, startRect: &cropStartRect)
        if activeCropZone.isRotation { performRotation(gesture: gesture, in: size) }
    }
    
    private var canEditGradient: Bool {
        guard sourceImage != nil, let image,
              let variant = adjustmentController.currentVariant,
              variant.image === image, variant.isAlive, !variant.isReadOnly,
              variant.activeLayer?.type == .adjustment else { return false }
        return true
    }

    private func gradientViewportState(size: CGSize) -> GradientMaskViewportState {
        GradientMaskViewportState(settings: adjustmentController.toProcessSettings(), sourceSize: image?.size ?? .zero,
            viewerSize: size, zoom: adjustmentController.zoomLevel, viewport: adjustmentController.viewportRect)
    }

    private func gradientTargetMatches(_ drag: GradientDrag, size: CGSize) -> Bool {
        canEditGradient && drag.target.matches(adjustmentController.currentVariant)
            && drag.viewport == gradientViewportState(size: size) && drag.tool == commands.selectedCursorToolID
    }

    private func handleGradientDrag(gesture: DragGesture.Value, size: CGSize) {
        guard !gradientDragRejected else { return }
        guard canEditGradient else { cancelGradientInteraction(); gradientDragRejected = true; return }
        if gradientDrag == nil {
            guard let image, let mapping = geometryMapping(for: image),
                  let geometry = GradientMaskViewerGeometry(mapping: mapping, viewerSize: size,
                      zoomLevel: adjustmentController.zoomLevel, viewportRect: adjustmentController.viewportRect),
                  let variant = adjustmentController.currentVariant, let layer = variant.activeLayer else {
                gradientDragRejected = true
                return
            }
            let tool = commands.selectedCursorToolID
            let linear = adjustmentController.currentLinearGradient ?? layer.linearGradient
            let radial = adjustmentController.currentRadialGradient ?? layer.radialGradient
            var edit: GradientEdit?
            var isHandle = false
            if tool != "DrawRadialGradient", let linear,
               let handle = geometry.linearHandle(at: gesture.startLocation, gradient: linear) {
                edit = .linear(linear, handle)
                isHandle = true
            } else if tool != "DrawLinearGradient", let radial,
                      let handle = geometry.radialHandle(at: gesture.startLocation, gradient: radial) {
                edit = .radial(radial, handle)
                isHandle = true
            } else if tool == "DrawLinearGradient" {
                edit = .linear(nil, nil)
            } else if tool == "DrawRadialGradient" {
                edit = .radial(nil, nil)
            }
            guard let edit,
                  let anchor = geometry.sourcePoint(gesture.startLocation, requireImageHit: !isHandle) else {
                gradientDragRejected = true
                return
            }
            gradientDrag = GradientDrag(geometry: geometry, anchor: anchor,
                target: GradientMaskInteractionTarget(variant: variant, layer: layer),
                viewport: gradientViewportState(size: size), tool: tool, edit: edit)
        }
        guard let drag = gradientDrag, gradientTargetMatches(drag, size: size) else {
            cancelGradientInteraction()
            gradientDragRejected = true
            return
        }
        // THE MEASURED CREATE MINIMUMS (feedCreateLinearOperation
        // 0x1013b8178 / feedCreateRadialOperation 0x1012f2b88): a create
        // drag whose view-space length is 10 points or less never runs its
        // op - nothing is created or previewed until the drag exceeds it,
        // and the last created state persists if it shrinks back under it.
        let isCreateDrag: Bool
        if case .linear(nil, nil) = drag.edit { isCreateDrag = true }
        else if case .radial(nil, nil) = drag.edit { isCreateDrag = true }
        else { isCreateDrag = false }
        if isCreateDrag, !drag.geometry.createDragMeetsMinimum(from: gesture.startLocation,
                                                               to: gesture.location) {
            return
        }
        guard let point = drag.geometry.sourcePoint(gesture.location) else { return }
        let flags = NSEvent.modifierFlags
        switch drag.edit {
        case let .linear(initial, handle):
            let gradient: LinearGradientMask
            if let initial, let handle {
                gradient = drag.geometry.editLinear(initial, handle: handle, from: drag.anchor, to: point,
                                                     alternate: flags.contains(.option), snap: flags.contains(.shift))
            } else {
                gradient = drag.geometry.newLinear(from: drag.anchor, to: point,
                                                    centered: flags.contains(.option), snap: flags.contains(.shift))
            }
            adjustmentController.currentRadialGradient = nil
            adjustmentController.currentLinearGradient = gradient
            adjustmentController.previewLinearGradient(gradient)
        case let .radial(initial, handle):
            let gradient: RadialGradientMask
            if let initial, let handle {
                gradient = drag.geometry.editRadial(initial, handle: handle, from: drag.anchor, to: point,
                                                     alternate: flags.contains(.option), snap: flags.contains(.shift))
            } else {
                gradient = drag.geometry.newRadial(from: drag.anchor, to: point,
                                                    centered: flags.contains(.option), circle: flags.contains(.shift))
            }
            adjustmentController.currentLinearGradient = nil
            adjustmentController.currentRadialGradient = gradient
            adjustmentController.previewRadialGradient(gradient)
        }
    }

    private func finishGradientInteraction() {
        defer { cancelGradientInteraction(rejectRemainder: false) }
        guard let drag = gradientDrag, gradientTargetMatches(drag, size: drag.geometry.viewerSize) else { return }
        switch drag.edit {
        case .linear:
            guard let gradient = adjustmentController.currentLinearGradient,
                  hypot((gradient.end.x - gradient.start.x) * drag.geometry.mapping.sourceSize.width,
                        (gradient.end.y - gradient.start.y) * drag.geometry.mapping.sourceSize.height) > 0.001 else { return }
            if case let .linear(initial, _) = drag.edit, initial == gradient { return }
            adjustmentController.commitLinearGradient(gradient)
        case .radial:
            guard let gradient = adjustmentController.currentRadialGradient,
                  gradient.radius.width > 0, gradient.radius.height > 0 else { return }
            if case let .radial(initial, _) = drag.edit, initial == gradient { return }
            adjustmentController.commitRadialGradient(gradient)
        }
    }

    private func cancelGradientInteraction(rejectRemainder: Bool = true) {
        if rejectRemainder && gradientDrag != nil { gradientDragRejected = true }
        gradientDrag = nil
        adjustmentController.currentLinearGradient = nil
        adjustmentController.currentRadialGradient = nil
        adjustmentController.cancelGradientPreview()
    }

    private func updateMaskPreview() {
        guard adjustmentController.showMaskOverlay else {
            maskImage = nil
            return
        }
        guard let mask = adjustmentController.currentVariant?.activeLayer?.renderingMask else {
            maskImage = nil
            return
        }
        guard let rawMask = maskImageFromMask(
            mask,
            size: adjustmentController.currentVariant?.activeLayer?.resolvedRenderingMaskSize(
                imageSize: adjustmentController.currentVariant?.image?.size
            )
        ) else {
            maskImage = nil
            return
        }
        maskImage = transformedMaskImage(rawMask)
    }
    
    private func maskImageFromMask(_ mask: [Float], size: CGSize?) -> NSImage? {
        let count = mask.count
        guard count > 0 else { return nil }
        guard let size else { return nil }
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        guard width > 0, height > 0, width * height == count else { return nil }
        
        var pixels = [UInt8](repeating: 0, count: count * 4)
        for i in 0..<count {
            let alpha = UInt8(max(0.0, min(1.0, mask[i])) * 255.0)
            let base = i * 4
            pixels[base] = 255
            pixels[base + 1] = 255
            pixels[base + 2] = 255
            pixels[base + 3] = alpha
        }
        
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let cgImage = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
    }

    private func transformedMaskImage(_ image: NSImage) -> NSImage? {
        guard let variant = adjustmentController.currentVariant else { return image }
        var proposedRect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            return image
        }
        var settings = VariantProcessSettingsBuilder.makeSettings(for: variant, includeMaskPreviews: true)
        if commands.selectedCursorToolID == "Crop" {
            settings.geometry.cropRect = .zero
        }
        let mapping = ICGeometryMapping(sourceSize: CGSize(width: cgImage.width, height: cgImage.height), settings: settings)
        let transformed = mapping.apply(to: CIImage(cgImage: cgImage))
        guard let output = Self.maskRenderContext.createCGImage(transformed, from: transformed.extent) else {
            return image
        }
        return NSImage(cgImage: output, size: mapping.outputSize)
    }

    private func geometryMapping(for image: ImageBase) -> ICGeometryMapping? {
        let sourceSize = image.size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }
        var settings = adjustmentController.toProcessSettings()
        if commands.selectedCursorToolID == "Crop" {
            settings.geometry.cropRect = .zero
        }
        return ICGeometryMapping(sourceSize: sourceSize, settings: settings)
    }
    
    @State private var renderedCIImage: CIImage? = nil

    private var legacyRetouchMode: CORetouchBrushController.RetouchMode? {
        switch commands.selectedCursorToolID {
        case "Heal": return .heal
        case "Clone": return .clone
        default: return nil
        }
    }

    /// The original authors a new native repair layer when the Clone/Heal
    /// tool starts on a layer that owns no matching Cover, instead of the
    /// legacy circle path. Returns true when such a layer now exists.
    private func autoCreateNativeRepairLayer() -> Bool {
        guard let mode = legacyRetouchMode,
              let variant = adjustmentController.currentVariant,
              variant.isAlive, !variant.isReadOnly, variant.image != nil else { return false }
        let type: LayerBase.LayerType = mode == .heal ? .heal : .clone
        do {
            _ = try NativeRepairLayerAuthoring.createLayer(of: type, in: variant)
            return true
        } catch {
            AppCommandCenter.shared.notice = AppNotice(title: "Layer Save Error", message: error.localizedDescription)
            return false
        }
    }

    /// THE SYNCHRONOUS FIRST-STROKE FRAME: the freshly authored repair
    /// layer's empty Cover leaves the displayed pixels untouched (the
    /// develop renders every visible Cover in layer order), so the current
    /// frame is adopted for the new layer; when no current frame exists one
    /// frame is developed synchronously - the one-time cost the original
    /// pays to paint the first stroke within the same press.
    private func publishFirstStrokeNativeFrame() -> Bool {
        guard let image, let variant = adjustmentController.currentVariant,
              let layer = nativeRepairLayer, let asset = layer.nativeMaskAsset else { return false }
        let settings = adjustmentController.toProcessSettings()
        let documentGeneration = DataCoreManager.shared.databaseGeneration
        let pose = nativeRenderPose(settings: settings, sourceSize: image.size)
        if let display = publishedNativeFrame,
           display.frame.sourceURL.path == image.path, display.frame.isCurrentSource(),
           display.isCurrent(generation: renderGeneration,
                            image: ObjectIdentifier(image),
                            variant: ObjectIdentifier(variant),
                            documentGeneration: documentGeneration,
                            pose: pose) {
            publishedNativeFrame = display.reboundForFirstStroke(layer: layer, asset: asset, settings: settings)
            return true
        }
        guard let frame = RawImageEngine.shared.developNativeViewerFrame(
            at: URL(fileURLWithPath: image.path), expectedRawSize: image.size, with: settings),
            frame.sourceURL.path == image.path, frame.isCurrentSource(),
            pose == nativeRenderPose(settings: settings, sourceSize: frame.rawCanvas.rawSize) else { return false }
        publishedNativeFrame = PublishedNativeFrame(frame: frame, generation: renderGeneration,
            image: ObjectIdentifier(image), variant: ObjectIdentifier(variant),
            layer: ObjectIdentifier(layer), documentGeneration: documentGeneration,
            pose: pose, asset: asset, settings: settings)
        return true
    }

    private var nativeRepairLayer: LayerBase? {
        guard let image, let variant = adjustmentController.currentVariant,
              variant.image === image, variant.isAlive,
              let layer = variant.activeLayer,
              let cover = layer.nativeMaskAsset?.coverMetadata else { return nil }
        if NativeRepairBrushToolRouting.ownsCover(toolID: commands.selectedCursorToolID,
                                                  layerType: layer.type, coverType: cover.type) {
            return layer
        }
        return nil
    }

    private struct NativeRepairContext {
        let frame: PublishedNativeFrame
        let variant: VariantBase
        let layer: LayerBase
        let asset: NativeMaskAsset
        let projection: NativeRepairViewportProjection
        let viewport: GradientMaskViewportState
    }

    private func nativeRepairContext(size: CGSize) -> NativeRepairContext? {
        guard !beforeAfter.isEnabled, !beforeAfter.isLongPressingBefore,
              !adjustmentController.directColorEditorEnabled,
              let image, let variant = adjustmentController.currentVariant,
              let layer = nativeRepairLayer, layer.isVisible,
              let asset = layer.nativeMaskAsset,
              let display = publishedNativeFrame, display.generation == renderGeneration,
              display.image == ObjectIdentifier(image), display.variant == ObjectIdentifier(variant),
              display.layer == ObjectIdentifier(layer),
              display.asset == asset,
              display.documentGeneration == DataCoreManager.shared.databaseGeneration,
              renderedCIImage == nil || renderPublication.isPresented,
              display.frame.sourceURL.path == image.path, display.frame.isCurrentSource() else { return nil }
        let settings = adjustmentController.toProcessSettings()
        let sourceSize = image.size
        guard display.pose == nativeRenderPose(settings: settings, sourceSize: sourceSize),
              let projection = NativeRepairViewportProjection(geometry: display.frame.rawCanvas,
                    cropPixelRect: display.frame.cropPixelRect, viewerSize: size,
                    zoomLevel: adjustmentController.zoomLevel, viewportRect: adjustmentController.viewportRect) else { return nil }
        return NativeRepairContext(frame: display, variant: variant, layer: layer, asset: asset, projection: projection,
            viewport: GradientMaskViewportState(settings: settings, sourceSize: sourceSize, viewerSize: size,
                zoom: adjustmentController.zoomLevel, viewport: adjustmentController.viewportRect))
    }

    private func handleNativeRepairGesture(_ gesture: DragGesture.Value, size: CGSize, ending: Bool) -> Bool {
        let event = NSApp.currentEvent
        let modifiers = event?.modifierFlags ?? NSEvent.modifierFlags
        let eraseTool = NativeRepairBrushToolRouting.eraseTarget(toolID: commands.selectedCursorToolID) != nil
        // The source pick is the Heal/Clone surface; an erasing press always
        // reaches the layer's brush entry, whatever it covers.
        let pickingSource = !eraseTool && NativeRepairSourcePickGesture.isSourceModifier(modifiers)
        let tabletPressure: Float? = event.flatMap {
            ($0.type == .leftMouseDown || $0.type == .leftMouseDragged) && $0.subtype == .tabletPoint
                ? $0.pressure : nil
        }
        let time = gesture.time.timeIntervalSinceReferenceDate
        // Even a miss on an owned native root must not start the legacy brush.
        if pointerOwner == nil {
            cancelNativeRepairNudge()
            guard !adjustmentController.directColorEditorEnabled else { pointerOwner = .other; return false }
            var authoredFreshLayer = false
            if nativeRepairLayer == nil {
                guard autoCreateNativeRepairLayer() else {
                    pointerOwner = legacyRetouchMode == nil ? .other : .legacyRetouch
                    return false
                }
                authoredFreshLayer = true
            }
            pointerOwner = .nativeRepair
            if authoredFreshLayer {
                // THE SYNCHRONOUS FIRST-STROKE FRAME: the auto-created layer
                // owns a fresh empty Cover and the develop renders every
                // visible Cover in layer order, so the displayed pixels
                // already depict the new layer exactly. The original paints
                // the first stroke within the same press; without a frame
                // the press is owned but swallowed (the async re-render
                // would only serve the second press).
                guard publishFirstStrokeNativeFrame() else { return true }
            }
            // An erasing click is still a stroke: BeginPath at the press plus
            // EndPath at the release paints one erase dab.
            guard !ending || eraseTool || pickingSource || nativeRepairManualSource != nil
                    || adjustmentController.nativeRepairArrowSelection != nil else {
                return true
            }
            adjustmentController.flushPendingAdjustments()
            guard let context = nativeRepairContext(size: size), !context.variant.isReadOnly else { return true }
            if pickingSource {
                guard context.projection.containsImagePoint(gesture.startLocation) else { return true }
                nativeRepairSourcePick = NativeRepairSourcePickGesture(generation: context.frame.generation,
                    viewport: context.viewport, asset: context.asset, start: gesture.startLocation)
                isFocused = true
            } else if !eraseTool, let arrows = context.asset.coverMetadata?.arrows,
                  let index = context.projection.firstSourceHit(at: gesture.startLocation, arrows: arrows),
                  let session = try? NativeCoverArrowSourceSession(variant: context.variant, layer: context.layer,
                                                                  index: index) {
                nativeRepairManualSource = nil
                selectNativeRepairArrow(index, variant: context.variant, layer: context.layer, asset: context.asset)
                isFocused = true
                nativeRepairDrag = NativeRepairSourceDrag(session: session, projection: context.projection,
                    generation: context.frame.generation, viewport: context.viewport, start: gesture.startLocation)
            } else if !eraseTool, let arrows = context.asset.coverMetadata?.arrows,
                  let index = context.projection.firstDestinationHit(at: gesture.startLocation, arrows: arrows),
                  let session = try? NativeCoverArrowDestinationSession(variant: context.variant,
                                                                        layer: context.layer, index: index) {
                // The measured destination drag moves the spot without
                // following the source and leaves the drawing untouched.
                nativeRepairManualSource = nil
                selectNativeRepairArrow(index, variant: context.variant, layer: context.layer, asset: context.asset)
                isFocused = true
                nativeRepairDestinationDrag = NativeRepairDestinationDrag(session: session,
                    projection: context.projection, generation: context.frame.generation,
                    viewport: context.viewport, start: gesture.startLocation)
            } else {
                guard context.projection.containsImagePoint(gesture.startLocation) else { return true }
                guard let target = nativeRepairBrushTarget(context: context, start: gesture.startLocation),
                      let settings = nativeRepairBrushSettings,
                      let transaction = try? NativeCoverArrowTransaction(variant: context.variant, layer: context.layer),
                      transaction.source == context.asset else { return true }
                // Original BeginPath captures the process-wide drawing
                // revision (advanced by every committed stroke's EndPath -
                // RetouchEngine's shared counter) as the dither seed.
                let strokeSeed = RetouchEngine.shared.drawingRevision()
                nativeRepairBrushGesture = NativeRepairBrushGesture(transaction: transaction, projection: context.projection,
                    generation: context.frame.generation, viewport: context.viewport, seed: strokeSeed,
                    target: target, start: gesture.startLocation, time: time,
                    settings: settings, tabletPressure: tabletPressure)
                isFocused = true
                startNativeRepairHoldFeed(rate: settings.nativeAirbrushRate)
                if !ending && gesture.location == gesture.startLocation { return true }
            }
        }
        guard pointerOwner == .nativeRepair else { return false }
        if var pick = nativeRepairSourcePick {
            guard let context = nativeRepairContext(size: size), !context.variant.isReadOnly,
                  pick.generation == context.frame.generation, pick.viewport == context.viewport,
                  pick.asset == context.asset, pick.advance(to: gesture.location) else {
                nativeRepairSourcePick = nil
                return true
            }
            if ending {
                nativeRepairSourcePick = nil
                if pickingSource, let raw = context.projection.rawManualSource(at: gesture.location),
                   let source = NativeRepairManualSource(variant: context.variant, layer: context.layer,
                       asset: context.asset, frame: context.frame.frame, point: raw) {
                    adjustmentController.nativeRepairArrowSelection = nil
                    nativeRepairManualSource = source
                }
            } else {
                nativeRepairSourcePick = pick
            }
            return true
        }
        if let brush = nativeRepairBrushGesture {
            guard let context = nativeRepairContext(size: size), !context.variant.isReadOnly,
                  brush.retainContext(generation: context.frame.generation, viewport: context.viewport, asset: context.asset),
                  let settings = nativeRepairBrushSettings else {
                cancelNativeRepairDrag()
                return true
            }
            if ending {
                stopNativeRepairHoldFeed()
                nativeRepairBrushGesture = nil
                if (try? brush.finish()) == true, let installed = context.layer.nativeMaskAsset,
                   let index = brush.selection(in: installed) {
                    selectNativeRepairArrow(index, variant: context.variant, layer: context.layer, asset: installed)
                }
            } else if !brush.append(at: gesture.location, time: time, settings: settings,
                                    tabletPressure: tabletPressure,
                                    lockAxis: modifiers.contains(.shift) && !modifiers.contains(.option)) {
                stopNativeRepairHoldFeed()
                nativeRepairBrushGesture = nil
            }
            return true
        }
        guard var destinationDrag = nativeRepairDestinationDrag else {
            return handleNativeSourceDrag(gesture, ending: ending, size: size)
        }
        guard let context = nativeRepairContext(size: size), !context.variant.isReadOnly,
              destinationDrag.retainContext(generation: context.frame.generation, viewport: context.viewport,
                                           asset: context.asset) else {
            cancelNativeRepairDrag()
            return true
        }
        do {
            if ending {
                nativeRepairPreview.cancel()
                nativeRepairDestinationDrag = nil
                if try destinationDrag.finish(at: gesture.location), let asset = context.layer.nativeMaskAsset {
                    selectNativeRepairArrow(destinationDrag.session.index, variant: context.variant,
                                           layer: context.layer, asset: asset)
                }
            } else {
                let before = destinationDrag.session.previewArrows
                try destinationDrag.advance(to: gesture.location)
                nativeRepairDestinationDrag = destinationDrag.session.state == .active ? destinationDrag : nil
                if nativeRepairDestinationDrag == nil { nativeRepairPreview.cancel() }
                else if destinationDrag.session.previewArrows != before {
                    requestNativeRepairPreview(destinationDrag.session, context: context, size: size)
                }
            }
        } catch {
            nativeRepairPreview.cancel()
            destinationDrag.session.cancel()
            nativeRepairDestinationDrag = nil
        }
        return true
    }

    private func handleNativeSourceDrag(_ gesture: DragGesture.Value, ending: Bool, size: CGSize) -> Bool {
        guard var drag = nativeRepairDrag else { return true }
        guard let context = nativeRepairContext(size: size), !context.variant.isReadOnly,
              drag.retainContext(generation: context.frame.generation, viewport: context.viewport, asset: context.asset) else {
            cancelNativeRepairDrag()
            return true
        }
        do {
            if ending {
                nativeRepairPreview.cancel()
                nativeRepairDrag = nil
                if try drag.finish(at: gesture.location), let asset = context.layer.nativeMaskAsset {
                    selectNativeRepairArrow(drag.session.index, variant: context.variant, layer: context.layer, asset: asset)
                }
            } else {
                let before = drag.session.previewArrows
                try drag.advance(to: gesture.location)
                nativeRepairDrag = drag.session.state == .active ? drag : nil
                if nativeRepairDrag == nil { nativeRepairPreview.cancel() }
                else if drag.session.previewArrows != before {
                    requestNativeRepairPreview(drag.session, context: context, size: size)
                }
            }
        } catch {
            nativeRepairPreview.cancel()
            drag.session.cancel()
            nativeRepairDrag = nil
        }
        return true
    }

    private var nativeRepairBrushSettings: BrushSettings? {
        guard let tool = BrushSettingsManager.cursorToolType(for: commands.selectedCursorToolID) else { return nil }
        return BrushSettingsManager.shared.brushSettingsForCursorTool(tool)
    }

    private func nativeRepairBrushTarget(context: NativeRepairContext, start: CGPoint) -> NativeRepairBrushGesture.Target? {
        // The Draw/Erase cursor-tool surface is decoded (see
        // NativeRepairBrushToolRouting): the erase tool selects the odd
        // (erasing) brush mode on a repair layer, so its presses route to
        // .erasing before the arrow targets and never consume a pending
        // manual source.
        if let erase = NativeRepairBrushToolRouting.eraseTarget(toolID: commands.selectedCursorToolID) {
            return erase
        }
        if let manual = nativeRepairManualSource {
            // The Add attempt consumes the manual pick, even if the path fails.
            nativeRepairManualSource = nil
            adjustmentController.nativeRepairArrowSelection = nil
            guard manual.matches(variant: context.variant, layer: context.layer),
                  let rawType = context.asset.coverMetadata?.type else { return nil }
            // Heal 102 / Clone 103 add Vec 2 / 1 respectively (0x100f6ae70..80).
            return .manual(source: manual.point, rawType: rawType)
        }
        if let selection = adjustmentController.nativeRepairArrowSelection, selection.matches(variant: context.variant, layer: context.layer) {
            return .selected(index: selection.index)
        }
        adjustmentController.nativeRepairArrowSelection = nil
        // Mode 101, the Heal default (brushModeForCursorTool: tool 45 ->
        // 101 without a source or selection, 0x101284038): the press starts
        // the deferred stroke and the RELEASE resolves it - the native's
        // EndPath flow (`heal-auto-multi-dab-dng`: the search sees the
        // FULL path, and the auto Vec's destination is the stroke box's
        // center). The press captures the analysis context; the gesture's
        // finish runs the decoded search on the committed samples. The
        // Clone tool keeps requiring an explicit source - mode 103 is
        // never deferred.
        guard context.asset.coverMetadata?.type == 2,
              let settings = nativeRepairBrushSettings,
              let destination = context.projection.rawPoint(fromViewerPoint: start),
              let image else { return nil }
        let rawSize = context.projection.rawPixelSize
        let longestEdge = max(rawSize.width, rawSize.height)
        guard longestEdge > 0 else { return nil }
        let projection = context.projection
        let asset = context.asset
        let existing = (asset.coverMetadata?.arrows ?? []).compactMap {
            arrow -> (source: CGPoint, destination: CGPoint)? in
            guard let source = projection.normalizedImagePoint(
                      fromRawPixel: NativeCoverArrow.Point(x: arrow.sourceX, y: arrow.sourceY)),
                  let arrowDestination = projection.normalizedImagePoint(
                      fromRawPixel: NativeCoverArrow.Point(x: arrow.destinationX, y: arrow.destinationY))
            else { return nil }
            return (source, arrowDestination)
        }
        let zoneBoxes = asset.storedRepairZoneBoxes()
        let revision = RetouchEngine.shared.drawingRevision()
        return .auto(resolver: { samples, rate in
            guard let picked = RetouchEngine.shared.autoPickNativeSource(
                forStroke: samples, rate: rate,
                existingArrows: existing,
                rawZoneBoxes: zoneBoxes,
                rawSize: rawSize,
                drawing: asset.raster,
                drawingRevision: revision,
                in: image) else { return nil }
            guard let sourceRaw = projection.rawPixel(fromNormalizedImagePoint: picked.source),
                  projection.containsRawPixel(sourceRaw),
                  let destinationRaw = projection.rawPixel(fromNormalizedImagePoint: picked.destination),
                  projection.containsRawPixel(destinationRaw) else { return nil }
            return (sourceRaw, destinationRaw)
        })
    }

    private func selectNativeRepairArrow(_ index: Int, variant: VariantBase, layer: LayerBase, asset: NativeMaskAsset) {
        adjustmentController.nativeRepairArrowSelection = NativeRepairArrowSelection(variant: variant, layer: layer, asset: asset, index: index)
    }

    private func canDeleteNativeRepairArrow(size: CGSize) -> Bool {
        guard pointerOwner == nil, nativeRepairNudge == nil, let selection = adjustmentController.nativeRepairArrowSelection,
              let context = nativeRepairContext(size: size), !context.variant.isReadOnly else { return false }
        return selection.matches(variant: context.variant, layer: context.layer)
    }

    private func deleteNativeRepairArrow(size: CGSize) {
        guard pointerOwner == nil, nativeRepairNudge == nil, let selection = adjustmentController.nativeRepairArrowSelection else { return }
        adjustmentController.flushPendingAdjustments()
        guard let context = nativeRepairContext(size: size),
              (try? selection.delete(from: context.variant, layer: context.layer)) == true else { return }
        adjustmentController.nativeRepairArrowSelection = nil
    }

    private func cancelNativeRepairDrag() {
        stopNativeRepairHoldFeed()
        if nativeRepairSourcePick != nil { nativeRepairSourcePick = nil }
        if let brush = nativeRepairBrushGesture {
            nativeRepairBrushGesture = nil
            brush.cancel()
        }
        if let drag = nativeRepairDestinationDrag {
            nativeRepairPreview.cancel()
            nativeRepairDestinationDrag = nil
            drag.session.cancel()
        }
        if let drag = nativeRepairDrag {
            nativeRepairPreview.cancel()
            nativeRepairDrag = nil
            drag.session.cancel()
        }
    }

    /// The airbrush hold feed, the port of the original's synthetic drag
    /// events: -[VariantBrushLayer COMouseEventGeneratorWithCursorTool:
    /// event:] (0x10128436c) returns a COMouseEventGenerator (maxWaitingTime
    /// 0.033 s) only with the airbrush on, and the generator posts a drag
    /// event whenever none arrives within the window - so a stationary hold
    /// keeps the stroke sampling for the dab clock. The Viewer polls the
    /// same law on a timer; during a drag the main runloop runs in
    /// event-tracking mode, so the timer joins .common to keep firing.
    private func startNativeRepairHoldFeed(rate: Int32) {
        stopNativeRepairHoldFeed()
        guard rate > 0 else { return }
        let timer = Timer(timeInterval: NativeRepairBrushGesture.airbrushHoldMaxWaitingTime, repeats: true) {
            timer in
            guard let brush = nativeRepairBrushGesture, let settings = nativeRepairBrushSettings else {
                timer.invalidate()
                return
            }
            let now = Date().timeIntervalSinceReferenceDate
            guard brush.holdSampleIsDue(now: now) else { return }
            if !brush.appendHoldSample(now: now, settings: settings) { timer.invalidate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        nativeRepairHoldFeed = timer
    }

    private func stopNativeRepairHoldFeed() {
        nativeRepairHoldFeed?.invalidate()
        nativeRepairHoldFeed = nil
    }

    @available(macOS 14.0, *)
    private func handleNativeRepairKey(_ press: KeyPress, size: CGSize) -> KeyPress.Result {
        let direction: NativeRepairSourceNudge.Direction
        switch press.key {
        case .upArrow: direction = .up
        case .downArrow: direction = .down
        case .leftArrow: direction = .left
        case .rightArrow: direction = .right
        default: return .ignored
        }
        guard isFocused, pointerOwner == nil, let selection = adjustmentController.nativeRepairArrowSelection else {
            cancelNativeRepairNudge()
            return .ignored
        }
        // A repeat or release without an owning key-down cannot recreate an
        // interaction cancelled by focus, document, frame or tool changes.
        let existing = nativeRepairNudge
        if existing == nil {
            guard press.phase == .down else { return .ignored }
            adjustmentController.flushPendingAdjustments()
        }
        guard let context = nativeRepairContext(size: size), !context.variant.isReadOnly,
              selection.matches(variant: context.variant, layer: context.layer) else {
            cancelNativeRepairNudge()
            return existing == nil ? .ignored : .handled
        }
        var nudge: NativeRepairSourceNudge
        if let existing {
            guard existing.session.index == selection.index,
                  existing.retainContext(generation: context.frame.generation, viewport: context.viewport, asset: context.asset)
            else { cancelNativeRepairNudge(); return .handled }
            nudge = existing
        } else {
            guard let session = try? NativeCoverArrowSourceSession(variant: context.variant, layer: context.layer,
                                                                   index: selection.index) else { return .ignored }
            nudge = NativeRepairSourceNudge(session: session, projection: context.projection,
                                           generation: context.frame.generation, viewport: context.viewport)
        }
        do {
            if press.phase == .up {
                nativeRepairPreview.cancel()
                nativeRepairNudge = nil
                if try nudge.finish(), let asset = context.layer.nativeMaskAsset {
                    selectNativeRepairArrow(nudge.session.index, variant: context.variant, layer: context.layer, asset: asset)
                }
            } else {
                let before = nudge.previewArrows
                nativeRepairNudge = try nudge.advance(direction, shift: press.modifiers.contains(.shift)) ? nudge : nil
                if nativeRepairNudge == nil { nativeRepairPreview.cancel() }
                else if nudge.previewArrows != before {
                    requestNativeRepairPreview(nudge.session, context: context, size: size)
                }
            }
        } catch {
            nativeRepairPreview.cancel()
            nudge.session.cancel()
            nativeRepairNudge = nil
        }
        return .handled
    }

    private func cancelNativeRepairNudge() {
        guard let nudge = nativeRepairNudge else { return }
        nativeRepairPreview.cancel()
        nativeRepairNudge = nil
        nudge.session.cancel()
    }

    private func clearNativeRepairSelection() {
        cancelNativeRepairDrag()
        cancelNativeRepairNudge()
        if adjustmentController.nativeRepairArrowSelection != nil { adjustmentController.nativeRepairArrowSelection = nil }
        if nativeRepairManualSource != nil { nativeRepairManualSource = nil }
    }

    private var hasTransientNativeRepairInteraction: Bool {
        nativeRepairDrag != nil || nativeRepairDestinationDrag != nil || nativeRepairNudge != nil
            || nativeRepairSourcePick != nil || nativeRepairManualSource != nil || nativeRepairBrushGesture != nil
    }

    private func invalidateNativePresentation() {
        cancelNativeRepairDrag()
        cancelNativeRepairNudge()
        renderPublication.invalidatePresentation()
    }

    private func requestNativeRepairPreview(_ session: NativeRepairPreviewingSession,
                                            context: NativeRepairContext, size: CGSize) {
        guard let preview = session.renderPreview else { nativeRepairPreview.cancel(); return }
        let base = context.frame.frame, generation = context.frame.generation
        let settings = context.frame.settings, viewport = context.viewport
        let useMetal = COMTRView.supportsMetal
        nativeRepairPreview.submit(render: {
            let engine = RawImageEngine.shared
            guard let result = engine.developNativeRepairPreview(preview, from: base, with: settings) else { return nil }
            if useMetal { return .coreImage(result.image) }
            guard let bitmap = engine.makeCGImage(from: result.image) else { return nil }
            return .bitmap(NSImage(cgImage: bitmap, size: result.image.extent.size))
        }, isCurrent: { [weak session, self] in
            guard let session, session.canPresentPreview(),
                  nativeRepairDrag?.session === session || nativeRepairNudge?.session === session
                  || nativeRepairDestinationDrag?.session === session,
                  let current = nativeRepairContext(size: size), !current.variant.isReadOnly else { return false }
            return current.frame.generation == generation && current.frame.frame.image === base.image
                && current.viewport == viewport && current.asset == session.source
        })
    }

    private func nativeRepairOverlay(context: NativeRepairContext) -> some View {
        let drag = nativeRepairDrag
        var arrows: [NativeCoverArrow]
        if let drag, drag.session.source == context.asset {
            arrows = drag.session.previewArrows
        } else if let destination = nativeRepairDestinationDrag, destination.session.source == context.asset {
            arrows = destination.session.previewArrows
        } else if let nudge = nativeRepairNudge, nudge.session.source == context.asset {
            arrows = nudge.previewArrows
        } else {
            arrows = context.asset.coverMetadata?.arrows ?? []
        }
        if let brush = nativeRepairBrushGesture, brush.asset == context.asset, let source = brush.manualSource {
            // Temporary marker only; do not style the pending path as a saved
            // edit or use it as the actual Clone/Heal image preview.
            arrows.append(NativeCoverArrow(rawType: 0, sourceXBits: source.xBits, sourceYBits: source.yBits,
                destinationXBits: brush.destination.xBits, destinationYBits: brush.destination.yBits))
        }
        let selection = adjustmentController.nativeRepairArrowSelection?.matches(variant: context.variant, layer: context.layer) == true
            ? adjustmentController.nativeRepairArrowSelection?.index : nil
        let manual = nativeRepairManualSource?.matches(variant: context.variant, layer: context.layer) == true
            ? nativeRepairManualSource?.point : nil
        return Canvas { graphics, _ in
            // TODO(original appearance): verify icon shape, color and line
            // styling. This overlay projects metadata, not Clone/Heal pixels.
            for (index, arrow) in arrows.enumerated() {
                guard let source = context.projection.viewerPoint(fromRawPoint: CGPoint(x: Double(arrow.sourceX), y: Double(arrow.sourceY))) else { continue }
                let selected = index == selection
                let color: Color = selected ? .white : .white.opacity(0.7)
                if let destination = context.projection.viewerPoint(fromRawPoint: CGPoint(x: Double(arrow.destinationX), y: Double(arrow.destinationY))) {
                    var line = Path()
                    line.move(to: source); line.addLine(to: destination)
                    graphics.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    graphics.stroke(Path(ellipseIn: CGRect(x: destination.x - 5, y: destination.y - 5, width: 10, height: 10)),
                                    with: .color(color), lineWidth: 1)
                }
                graphics.stroke(Path(ellipseIn: CGRect(x: source.x - 5, y: source.y - 5, width: 10, height: 10)),
                                with: .color(color), lineWidth: selected ? 2 : 1)
            }
            if let manual, let source = context.projection.viewerPoint(fromRawPoint: CGPoint(x: Double(manual.x),
                                                                                             y: Double(manual.y))) {
                graphics.stroke(Path(ellipseIn: CGRect(x: source.x - 6, y: source.y - 6, width: 12, height: 12)),
                                with: .color(.white), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }
        }.allowsHitTesting(false)
    }

    private func requestCoalescedRender(forceQuality: IC_ProcessQuality?) {
        cancelNativeRepairDrag()
        cancelNativeRepairNudge()
        let generation = renderPublication.beginRequest()
        guard let image = image else {
            publishedNativeFrame = nil
            renderedImage = nil; renderedCIImage = nil; sourceImage = nil; lastLoadedURL = nil; return
        }
        let documentGeneration = DataCoreManager.shared.databaseGeneration
        let url = URL(fileURLWithPath: image.path)
        let viewport = adjustmentController.viewportRect
        let variant = adjustmentController.currentVariant
        let nativeLayer = nativeRepairLayer
        let nativeAsset = nativeLayer?.nativeMaskAsset
        let nativeSize = nativeLayer == nil ? nil : image.size
        var settings = adjustmentController.toProcessSettings()
        if commands.selectedCursorToolID == "Crop" {
            // Capture One keeps the rotated source visible behind the crop mask while
            // editing, then applies the crop when the tool is left.
            settings.geometry.cropRect = .zero
        }
        let isInteracting = dragStartOrigin != nil
            || activeCropZone != .none
            || gradientDrag != nil
            || (adjustmentController.isInteracting == true)
        
        let renderBlock: (IC_ProcessSettings, IC_ProcessQuality) -> Void = { settings, quality in
            self.performRender(url: url,
                               image: image,
                               variant: variant,
                               nativeLayer: nativeLayer.map(ObjectIdentifier.init),
                               nativeAsset: nativeAsset,
                               nativeSize: nativeSize,
                               settings: settings,
                               quality: quality,
                               viewport: viewport,
                               documentGeneration: documentGeneration,
                               generation: generation)
        }
        
        if let forced = forceQuality {
            renderBlock(settings, forced)
        } else {
            renderCoalescer.submit(settings: settings,
                                   viewport: viewport,
                                   isInteracting: isInteracting,
                                   render: renderBlock)
        }
    }
    
    private func performRender(url: URL,
                               image: ImageBase,
                               variant: VariantBase?,
                               nativeLayer: ObjectIdentifier?,
                               nativeAsset: NativeMaskAsset?,
                               nativeSize: CGSize?,
                               settings: IC_ProcessSettings,
                               quality: IC_ProcessQuality,
                               viewport: CGRect,
                               documentGeneration: UUID,
                               generation: UInt64) {
        func isCurrent() -> Bool {
            renderPublication.canPublish(generation, final: quality != .display)
                && variant === adjustmentController.currentVariant
                && url.path == image.path && documentGeneration == DataCoreManager.shared.databaseGeneration
        }
        func publish(using thumb: NSImage?) {
            guard isCurrent(), renderPublication.publish(generation, final: quality != .display) else { return }
            publishedNativeFrame = nil
            sourceImage = thumb
            lastLoadedURL = thumb == nil ? nil : url
            let engine = RawImageEngine.shared
            let native = (quality == .render && variant?.image === image)
                ? nativeSize.flatMap { engine.developNativeViewerFrame(at: url, expectedRawSize: $0, with: settings) } : nil
            guard thumb != nil || native != nil else {
                renderedCIImage = nil; renderedImage = nil
                return
            }
            let developed = native?.image ?? engine.developImage(at: url, with: settings,
                                                                 isLiveDrag: quality == .display, viewport: viewport)
            guard isCurrent() else { return }
            let published: Bool
            if let developed, COMTRView.supportsMetal {
                renderedCIImage = developed
                renderedImage = nil
                published = true
            } else {
                let nsImage = developed.flatMap { result in
                    Self.sharedContext.createCGImage(result, from: result.extent)
                        .map { NSImage(cgImage: $0, size: result.extent.size) }
                }
                renderedImage = nsImage ?? thumb
                renderedCIImage = nil
                published = nsImage != nil
            }
            if published, let native, let variant, let nativeLayer, let nativeAsset {
                publishedNativeFrame = PublishedNativeFrame(frame: native, generation: generation,
                    image: ObjectIdentifier(image), variant: ObjectIdentifier(variant), layer: nativeLayer,
                    documentGeneration: documentGeneration,
                    pose: nativeRenderPose(settings: settings, sourceSize: native.rawCanvas.rawSize),
                    asset: nativeAsset, settings: settings)
            }
        }
        guard isCurrent() else { return }
        if sourceImage == nil || lastLoadedURL != url {
            ThumbnailManager.shared.requestThumbnail(for: image.path, size: CGSize(width: 2000, height: 2000),
                                                     completion: publish(using:))
        } else {
            DispatchQueue.main.async { publish(using: sourceImage) }
        }
    }

    private func nativeRenderPose(settings: IC_ProcessSettings, sourceSize: CGSize) -> GradientMaskViewportState {
        GradientMaskViewportState(settings: settings, sourceSize: sourceSize, viewerSize: .zero,
                                  zoom: 1, viewport: .zero)
    }

    /// The measured production runner (Main's
    /// CaptureOne.LocalAdjustmentsAlertUserProvider.runRasterizeMaskAlert,
    /// 0x100246a14..0x100246e34): while the
    /// WarnWhenRasterizingParametricMask default is on, a modal alert asks
    /// the question with a suppression button; the suppression (or the
    /// Warnings preferences pane) turns the warning off, and a disabled
    /// warning proceeds silently with alertDisplayed false.
    static func makeRasterizeAlertRunner() -> () -> LocalAdjustmentsAlertResult {
        {
            let key = LocalAdjustmentsAlertUserProvider.warnWhenRasterizingParametricMaskUserDefaultsKey
            // The measured silent branch (the tbz on boolForKey): a
            // disabled warning proceeds without any alert.
            guard UserDefaults.standard.bool(forKey: key) else {
                return LocalAdjustmentsAlertResult(proceed: true, alertDisplayed: false)
            }
            let alert = NSAlert()
            alert.messageText = "Do you want to rasterize the mask?"
            alert.informativeText =
                "This operation requires the mask to be rasterized. This means that "
                + "you will not be able to edit the parametric mask any longer."
            alert.addButton(withTitle: "Rasterize")
            alert.addButton(withTitle: "Cancel")
            alert.showsSuppressionButton = true
            // NSAlertFirstButtonReturn is 1000 in the original's compare.
            let proceed = alert.runModal() == .alertFirstButtonReturn
            // The measured write-back: a checked suppression button on the
            // Rasterize answer turns the warning off (state == 1).
            if proceed, let suppression = alert.suppressionButton, suppression.state == .on {
                UserDefaults.standard.set(false, forKey: key)
            }
            return LocalAdjustmentsAlertResult(proceed: proceed, alertDisplayed: true)
        }
    }

    /// The production surface for the measured rasterize-alert provider:
    /// the factory registration (the warning on out of the box) plus the
    /// runner, installed once - the deposit gesture blocks on the answer.
    private func installRasterizeAlertProvider() {
        LocalAdjustmentsAlertUserProvider.registerFactoryDefaults()
        guard LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner == nil else { return }
        LocalAdjustmentsAlertUserProvider.rasterizeAlertRunner = Self.makeRasterizeAlertRunner()
    }

    private func performRotation(gesture: DragGesture.Value, in size: CGSize) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let startPoint = gesture.startLocation
        let currentPoint = gesture.location
        let angleStart = atan2(startPoint.y - center.y, startPoint.x - center.x)
        let angleCurrent = atan2(currentPoint.y - center.y, currentPoint.x - center.x)
        let deltaAngle = (angleCurrent - angleStart) * 180.0 / .pi
        adjustmentController.rotationAngle += Double(deltaAngle) * 0.1
    }

    @ViewBuilder
    private func viewerImageView(nsImage: NSImage?, ciImage: CIImage?, size: CGSize) -> some View {
        let zoom = adjustmentController.zoomLevel
        let viewport = adjustmentController.viewportRect
        let offsetX = (0.5 - (viewport.origin.x + viewport.width / 2)) * size.width * zoom
        let offsetY = (0.5 - (viewport.origin.y + viewport.height / 2)) * size.height * zoom
        
        Group {
            if let ciImage = ciImage, COMTRView.supportsMetal {
                COMTRView(image: ciImage, didPresent: publishedNativeFrame != nil && ciImage === renderedCIImage
                    ? noteMetalPresentation : nil)
            } else if let nsImage = nsImage {
                Image(nsImage: nsImage).resizable().aspectRatio(contentMode: .fit)
            } else if let ciImage = ciImage, let fallback = ciImage.toNSImage() {
                Image(nsImage: fallback).resizable().aspectRatio(contentMode: .fit)
            } else {
                Color.clear
            }
        }
        .scaleEffect(zoom).offset(x: offsetX, y: offsetY)
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private func noteMetalPresentation(_ image: CIImage) {
        guard let display = publishedNativeFrame, display.generation == renderGeneration,
              display.frame.image === image, renderedCIImage === image,
              !renderPublication.isPresented else { return }
        renderPublication.didPresentFinal(display.generation)
    }

    @ViewBuilder
    private var viewerStatusBadges: some View {
        VStack(alignment: .leading, spacing: 6) {
            if commands.showExposureWarning { ViewerModeBadge(text: "Exposure Warning") }
            if commands.showFocusMask { ViewerModeBadge(text: "Focus Mask") }
            if adjustmentController.isSoftProofingEnabled {
                ViewerModeBadge(text: "Proofing: \(adjustmentController.proofingProfileID)")
            }
        }
    }
}

/// Reconstructed Bottom Bar for the Viewer.
struct COViewerBarView: View {
    @Binding var zoomLevel: Double
    @ObservedObject private var adjustmentController = AdjustmentToolController.shared

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundColor(.gray)
                Slider(value: $zoomLevel, in: 0.1...4.0).frame(width: 100)
                Text("\(Int(zoomLevel * 100))%").font(.system(size: 10, design: .monospaced)).foregroundColor(.white).frame(width: 36, alignment: .trailing)
            }
            .padding(.horizontal, 8)
            Divider().frame(height: 16)
            HStack(spacing: 12) {
                if let variant = adjustmentController.currentVariant {
                    Text(variant.image?.path.split(separator: "/").last.map(String.init) ?? "—").font(.system(size: 10)).foregroundColor(.white).lineLimit(1)
                    Text("\(variant.image?.pixelWidth ?? 0) × \(variant.image?.pixelHeight ?? 0)").font(.system(size: 10, design: .monospaced)).foregroundColor(.gray)
                } else { Text("No selection").font(.system(size: 10)).foregroundColor(.gray) }
            }
            .padding(.horizontal, 8)
            Spacer()
        }
        .padding(.horizontal, 8).frame(height: 30).background(CaptureOneTheme.Colors.mainWindowTitleAndToolbar).foregroundColor(.white)
    }
}

public struct COViewerEmptyStateView: View {
    public init() {}
    public var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 64)).foregroundColor(CaptureOneTheme.Colors.textSecondary)
            Text("No image selected").font(.system(size: 20, weight: .semibold)).foregroundColor(.white)
            Text("Pick a variant from the browser or import new images.").font(.system(size: 13)).foregroundColor(CaptureOneTheme.Colors.textSecondary)
        }.padding(24)
    }
}

private struct ViewerGridOverlay: View {
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                let w = proxy.size.width; let h = proxy.size.height
                path.move(to: CGPoint(x: w/3, y: 0)); path.addLine(to: CGPoint(x: w/3, y: h))
                path.move(to: CGPoint(x: w*2/3, y: 0)); path.addLine(to: CGPoint(x: w*2/3, y: h))
                path.move(to: CGPoint(x: 0, y: h/3)); path.addLine(to: CGPoint(x: w, y: h/3))
                path.move(to: CGPoint(x: 0, y: h*2/3)); path.addLine(to: CGPoint(x: w, y: h*2/3))
            }.stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
    }
}

private struct ViewerModeBadge: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10, weight: .bold)).padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.black.opacity(0.55)).foregroundColor(.white).clipShape(Capsule())
    }
}

/// Reconstructed Interactive Keystone UI (UI-006).
struct KeystoneOverlayView: View {
    @ObservedObject var controller = COKeystoneController.shared
    
    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Connecting lines
                Path { path in
                    // Vertical left line (p0 to p2)
                    path.move(to: denormalize(controller.points.p0, in: geo.size))
                    path.addLine(to: denormalize(controller.points.p2, in: geo.size))
                    
                    // Vertical right line (p1 to p3)
                    path.move(to: denormalize(controller.points.p1, in: geo.size))
                    path.addLine(to: denormalize(controller.points.p3, in: geo.size))
                    
                    // Horizontal top line (p0 to p1)
                    path.move(to: denormalize(controller.points.p0, in: geo.size))
                    path.addLine(to: denormalize(controller.points.p1, in: geo.size))
                    
                    // Horizontal bottom line (p2 to p3)
                    path.move(to: denormalize(controller.points.p2, in: geo.size))
                    path.addLine(to: denormalize(controller.points.p3, in: geo.size))
                }
                .stroke(CaptureOneTheme.Colors.activeHighlight.opacity(0.8), lineWidth: 1.5)
                .allowsHitTesting(false)
                
                // Interactive handles
                COKeystoneHandleView(index: 0, point: $controller.points.p0, containerSize: geo.size)
                COKeystoneHandleView(index: 1, point: $controller.points.p1, containerSize: geo.size)
                COKeystoneHandleView(index: 2, point: $controller.points.p2, containerSize: geo.size)
                COKeystoneHandleView(index: 3, point: $controller.points.p3, containerSize: geo.size)
            }
        }
    }
    
    private func denormalize(_ point: CGPoint, in size: CGSize) -> CGPoint {
        return CGPoint(x: point.x * size.width, y: point.y * size.height)
    }
}

extension CropRectHitboxCalculator.InteractionZone {
    var isRotation: Bool {
        return self == .rotateTopLeft || self == .rotateTopRight || self == .rotateBottomLeft || self == .rotateBottomRight
    }
}

private extension CIImage {
    func toNSImage() -> NSImage? {
        let context = CIContext()
        guard let cgImage = context.createCGImage(self, from: self.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: self.extent.width, height: self.extent.height))
    }
}

/// Overlay for Magic Brush real-time selection preview.
struct MagicBrushSelectionOverlay: View {
    @ObservedObject var controller: COMagicBrushController
    let viewerSize: CGSize
    
    var body: some View {
        if controller.currentSelectionPreview != nil {
            // Render the [Float] mask as a red overlay
            ZStack {
                Color.red.opacity(0.3)
                    .mask(Rectangle())
            }
            .allowsHitTesting(false)
        }
    }
}
