import SwiftUI
import AppCoreShared
import DataCore

// MARK: - Navigator (UI-203)
public struct NavigatorToolView: View {
    @ObservedObject var controller = AdjustmentToolController.shared

    @ObservedObject private var inspection = AdjustmentToolController.shared.viewerInspection
    @State private var dragOrigin: CGPoint?

    public init() {}

    public var body: some View {
        COToolSection("Navigator", toolID: "Navigator") {
            if let frame = inspection.frame, frame.path == controller.currentVariant?.image?.path {
                let viewport = controller.viewportRect
                let pose = ViewerViewportPresentation(zoom: controller.zoomLevel,
                    center: CGPoint(x: viewport.midX, y: viewport.midY))
                let visible = frame.geometry.visibleRect(pose)
                VStack(spacing: 4) {
                    GeometryReader { proxy in
                        let size = proxy.size
                        ZStack(alignment: .topLeading) {
                            InspectionSurface(frame: frame, focus: nil, magnification: 1)
                            Rectangle().strokeBorder(.white, lineWidth: 1)
                                .frame(width: size.width * visible.width, height: size.height * visible.height)
                                .offset(x: size.width * visible.minX, y: size.height * visible.minY)
                        }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                            guard size.width > 0, size.height > 0 else { return }
                            if dragOrigin == nil {
                                let start = CGPoint(x: gesture.startLocation.x / size.width, y: gesture.startLocation.y / size.height)
                                dragOrigin = visible.contains(start) ? CGPoint(x: visible.midX, y: visible.midY) : start
                            }
                            guard let origin = dragOrigin else { return }
                            let requested = CGPoint(x: origin.x + gesture.translation.width / size.width,
                                                    y: origin.y + gesture.translation.height / size.height)
                            let center = frame.geometry.presentation(center: requested, zoom: pose.zoom).center
                            controller.viewportRect = CGRect(x: center.x - viewport.width / 2, y: center.y - viewport.height / 2,
                                                             width: viewport.width, height: viewport.height)
                        }.onEnded { _ in dragOrigin = nil })
                    }
                    .aspectRatio(frame.geometry.image, contentMode: .fit)
                    HStack {
                        Button("Fit") { controller.zoomLevel = 1 }
                            .buttonStyle(.plain)
                        Spacer()
                        Text(String(format: "%.1f%%", pose.zoom / frame.geometry.actual * 100))
                            .font(.system(size: 10, design: .monospaced))
                        Menu {
                            Button("Zoom Viewer 100%") { controller.zoomLevel = frame.geometry.actual }
                            Button("Zoom Viewer 200%") { controller.zoomLevel = frame.geometry.actual * 2 }
                            Button("Zoom Viewer 400%") { controller.zoomLevel = frame.geometry.actual * 4 }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).frame(width: 24)
                    }
                }
            } else {
                Color.black.opacity(0.3).aspectRatio(1.5, contentMode: .fit)
            }
        }
    }
}

// MARK: - Focus (UI-203)
public struct FocusToolView: View {
    @ObservedObject var controller = COFocusToolController.shared
    @ObservedObject var commands = AppCommandCenter.shared
    @ObservedObject var adjustments = AdjustmentToolController.shared
    
    @ObservedObject private var inspection = AdjustmentToolController.shared.viewerInspection
    @Environment(\.displayScale) private var displayScale
    @State private var dragOrigin: CGPoint?

    public init() {}
    
    public var body: some View {
        COToolSection("Focus", toolID: "Focus") {
            VStack(spacing: 8) {
                HStack {
                    // Focus Mask Toggle
                    Button(action: { commands.showFocusMask.toggle() }) {
                        Image(systemName: "scope")
                            .font(.system(size: 14))
                            .foregroundColor(commands.showFocusMask ? CaptureOneTheme.Colors.activeHighlight : .white)
                    }
                    .buttonStyle(.plain)
                    .help("Toggle Focus Mask")
                    
                    Spacer()
                    
                    // Action Menu
                    Menu {
                        Button("Center to eye") {
                            controller.centerToEye()
                        }
                        Button("Sync Focus Point") {
                            controller.syncFocusPoint()
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 14))
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 20)
                }

                if let frame = inspection.frame, frame.path == adjustments.currentVariant?.image?.path {
                    let magnification = Double(1 << controller.zoomIndex)
                    GeometryReader { proxy in
                        let drawable = CGSize(width: proxy.size.width * displayScale, height: proxy.size.height * displayScale)
                        InspectionSurface(frame: frame, focus: controller.focusPoint, magnification: magnification)
                            .overlay { if controller.isDetecting { ProgressView().controlSize(.small) } }
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                                guard let geometry = ViewerInspectionGeometry(image: frame.geometry.image, drawable: drawable) else { return }
                                let zoom = geometry.actual * magnification
                                let pose = geometry.presentation(center: controller.focusPoint, zoom: zoom)
                                let rect = geometry.visibleRect(pose)
                                if dragOrigin == nil { dragOrigin = CGPoint(x: rect.midX, y: rect.midY) }
                                guard let origin = dragOrigin else { return }
                                let delta = displayScale / magnification
                                let point = CGPoint(x: origin.x - value.translation.width * delta / geometry.image.width,
                                                    y: origin.y - value.translation.height * delta / geometry.image.height)
                                let next = geometry.visibleRect(geometry.presentation(center: point, zoom: zoom))
                                controller.focusPoint = CGPoint(x: next.midX, y: next.midY)
                            }.onEnded { _ in dragOrigin = nil })
                    }
                    .aspectRatio(1, contentMode: .fit).clipped()
                } else {
                    Image(systemName: "viewfinder").frame(maxWidth: .infinity, minHeight: 100)
                }

                HStack {
                    Picker("", selection: $controller.aiMode) {
                        Text("Manual").tag(0)
                        Text("Center to Eye").tag(1)
                        Text("Center to Face").tag(2)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .font(.system(size: 11))
                    .onChange(of: controller.aiMode) { controller.detect(mode: $0) }
                    .onChange(of: inspection.frame?.path) { _ in controller.detect(mode: controller.aiMode) }
                    .onAppear { controller.detect(mode: controller.aiMode) }
                    
                    Spacer()
                    
                    // Pick Focus Point (Eyedropper)
                    Button(action: {
                        commands.selectedCursorToolID = commands.selectedCursorToolID == "FocusPicker" ? "Select" : "FocusPicker"
                    }) {
                        Image(systemName: "eyedropper.halffull")
                            .font(.system(size: 14))
                            .foregroundColor(commands.selectedCursorToolID == "FocusPicker" ? CaptureOneTheme.Colors.activeHighlight : .white)
                    }
                    .buttonStyle(.plain)
                    .help("Pick Focus Point")
                }
                
                HStack {
                    Text("Zoom")
                        .font(.system(size: 11))
                        .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                    
                    Spacer()
                    
                    Picker("", selection: $controller.zoomIndex) {
                        Text("100%").tag(0)
                        Text("200%").tag(1)
                        Text("400%").tag(2)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 80)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

// MARK: - Spot Removal (UI-204)
public struct SpotRemovalToolView: View {
    @ObservedObject var controller = AdjustmentToolController.shared

    public init() {}

    public var body: some View {
        COToolSection("Spot Removal", toolID: "SpotRemoval") {
            VStack(alignment: .leading, spacing: 8) {
                // Global Controls
                HStack(spacing: 8) {
                    Button(action: {
                        // AI Auto Dust Removal logic
                    }) {
                        VStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 14))
                            Text("Auto Dust")
                                .font(.system(size: 9))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(CaptureOneTheme.Colors.activeHighlight)
                        .foregroundColor(.black)
                        .cornerRadius(4)
                    }
                    .buttonStyle(.plain)

                    Button(action: {
                        controller.spots.removeAll()
                    }) {
                        VStack(spacing: 4) {
                            Image(systemName: "trash")
                                .font(.system(size: 14))
                            Text("Clear All")
                                .font(.system(size: 9))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(Color.white.opacity(0.05))
                        .cornerRadius(4)
                    }
                    .buttonStyle(.plain)
                }

                Divider().background(Color.white.opacity(0.1))

                if let selectedID = controller.selectedSpotID,
                   let index = controller.spots.firstIndex(where: { $0.id == selectedID }) {

                    VStack(spacing: 8) {
                        HStack {
                            Text("Type")
                                .font(.system(size: 11))
                                .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                            Spacer()
                            Picker("", selection: Binding(
                                get: { controller.spots[index].type },
                                set: { controller.spots[index].type = $0 }
                            )) {
                                Text("Dust").tag(0)
                                Text("Spot").tag(1)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 100)
                        }

                        HStack {
                            Text("Radius")
                                .font(.system(size: 11))
                                .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                                .frame(width: 40, alignment: .leading)
                            Slider(value: Binding(
                                get: { controller.spots[index].radius },
                                set: { controller.spots[index].radius = $0 }
                            ), in: 1...100)
                            .accentColor(CaptureOneTheme.Colors.activeHighlight)
                            Text("\(Int(controller.spots[index].radius))")
                                .font(.system(size: 10, design: .monospaced))
                                .frame(width: 30, alignment: .trailing)
                        }
                    }
                    .padding(6)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(4)
                }

                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 1) {
                            if controller.spots.isEmpty {                                Text("No spots added")
                                    .font(.system(size: 11))
                                    .foregroundColor(.gray)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 8)
                            } else {
                                ForEach(controller.spots) { spot in
                                    HStack {
                                        Text(spot.type == 0 ? "Dust" : "Spot")
                                            .font(.system(size: 11))
                                        Spacer()
                                        Text("\(Int(spot.radius))px")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundColor(.gray)
                                    }
                                    .padding(.horizontal, 8)
                                    .frame(height: 24)
                                    .background(controller.selectedSpotID == spot.id ? CaptureOneTheme.Colors.activeHighlight.opacity(0.3) : Color.clear)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        controller.selectedSpotID = spot.id
                                    }
                                }
                            }
                        }
                    }
                    .frame(height: 80)
                    .background(Color.black.opacity(0.2))
                    .cornerRadius(4)
                    
                    HStack(spacing: 0) {
                        Button(action: {
                            let newSpot = SpotItem()
                            controller.spots.append(newSpot)
                            controller.selectedSpotID = newSpot.id
                        }) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                                .frame(width: 24, height: 20)
                        }
                        .buttonStyle(.plain)
                        .background(Color.white.opacity(0.05))
                        
                        Divider().frame(height: 20)
                        
                        Button(action: {
                            if let selectedID = controller.selectedSpotID {
                                controller.spots.removeAll(where: { $0.id == selectedID })
                                controller.selectedSpotID = controller.spots.last?.id
                            }
                        }) {
                            Image(systemName: "minus")
                                .font(.system(size: 10, weight: .bold))
                                .frame(width: 24, height: 20)
                        }
                        .buttonStyle(.plain)
                        .background(Color.white.opacity(0.05))
                        .disabled(controller.selectedSpotID == nil)
                        
                        Spacer()
                    }
                    .background(Color.white.opacity(0.02))
                }
            }
            .padding(.vertical, 4)
        }
    }
}

// MARK: - Lens Color Corrections (UI-203)
public struct LensColorCorrectionsToolView: View {
    public init() {}
    
    public var body: some View {
        COToolSection("Lens Correction", toolID: "LensColorCorrections") {
            VStack(spacing: 8) {
                HStack {
                    Text("Purple Fringing")
                        .font(.system(size: 11))
                        .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                        .frame(width: 100, alignment: .leading)
                    Slider(value: .constant(0), in: 0...100)
                    Text("0")
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 24, alignment: .trailing)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

// MARK: - Moire (UI-203)
public struct MoireToolView: View {
    @ObservedObject var controller: AdjustmentToolController
    
    public init(controller: AdjustmentToolController) {
        self.controller = controller
    }
    
    public var body: some View {
        COToolSection("Moiré", toolID: "Moire") {
            VStack(spacing: 8) {
                HStack {
                    Text("Amount")
                        .font(.system(size: 11))
                        .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                        .frame(width: 60, alignment: .leading)
                    Slider(value: Binding(
                        get: { controller.moireAmount },
                        set: { controller.moireAmount = $0 }
                    ), in: 0...100)
                    Text("\(Int(controller.moireAmount))")
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 30, alignment: .trailing)
                }
                
                HStack {
                    Text("Pattern")
                        .font(.system(size: 11))
                        .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                        .frame(width: 60, alignment: .leading)
                    Slider(value: Binding(
                        get: { controller.moirePattern },
                        set: { controller.moirePattern = $0 }
                    ), in: 0...100)
                    Text("\(Int(controller.moirePattern))")
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 30, alignment: .trailing)
                }
            }
            .padding(.vertical, 4)
        }
    }
}
