import Cocoa
import SwiftUI
import AppCoreShared
import ImageCore
import DataCore

/// Standalone Window Controller for the Culling window (WS-103).
/// Features specialized AI-based grouping and face focus checking.
public class CullingShellController: NSWindowController {
    
    private var session: SessionBase
    
    public init(session: SessionBase) {
        self.session = session
        
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Cull View"
        window.center()
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 1.0)
        
        super.init(window: window)
        
        let contentView = CullViewRootView(session: session)
        window.contentView = NSHostingView(rootView: contentView)
    }
    
    required init?(coder: NSCoder) {
        // Nib/storyboard initialization is unsupported because the culling window requires a SessionBase.
        // TODO: If we ever instantiate from a nib, inject the session dependency here.
        fatalError("init(coder:) has not been implemented")
    }
}

fileprivate struct CullViewRootView: View {
    let session: SessionBase
    @ObservedObject var commands = AppCommandCenter.shared
    @ObservedObject var controller = AdjustmentToolController.shared
    @StateObject var cullController = COCullViewController()
    
    var body: some View {
        VStack(spacing: 0) {
            // Top Toolbar
            cullToolbar
            
            // Top Panel (Face Focus Viewer - AI zoomed face)
            if cullController.showFaceFocus {
                HStack {
                    Spacer()
                    FaceFocusPanel(variant: controller.currentVariant)
                        .frame(width: 200, height: 200)
                    Spacer()
                }
                .padding()
                .background(Color(white: 0.08))
                Divider().background(Color.black)
            }
            
            HStack(spacing: 0) {
                // Center (Main Viewer)
                ZStack {
                    if let variant = controller.currentVariant, let image = variant.image {
                        COViewerView(image: image, adjustmentController: controller)
                    } else {
                        Text("No Image Selected")
                            .foregroundColor(.gray)
                    }
                    
                    // Shortcuts Hint (Bottom Right)
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Text("1-5: Rate  •  0: Clear  •  Arrows: Nav")
                                .font(.system(size: 10))
                                .padding(6)
                                .background(Color.black.opacity(0.6))
                                .cornerRadius(4)
                                .padding(16)
                        }
                    }
                }
                
                Divider().background(Color.black)
                
                // Right Panel (Group Thumbnails)
                groupingSidebar
                    .frame(width: 240)
            }
            
            Divider().background(Color.black)
            
            // Bottom Panel (Image Thumbnails)
            groupFilmstrip
                .frame(height: 120)
        }
        .background(Color(white: 0.05))
        .preferredColorScheme(.dark)
        .onAppear {
            // Sync with AppCommandCenter initially if needed or use standalone
            cullController.isGroupingEnabled = commands.isGroupingEnabled
            cullController.groupingInterval = commands.timeBasedGroupingInterval
            cullController.showFaceFocus = commands.showCullingFaceFocus
            
            cullController.loadVariants(commands.browser.dataSource.flatMap(\.variants))
        }
        .onChange(of: cullController.isGroupingEnabled) { newValue in
            commands.isGroupingEnabled = newValue
        }
        .onChange(of: cullController.groupingInterval) { newValue in
            commands.timeBasedGroupingInterval = newValue
        }
        .onChange(of: cullController.showFaceFocus) { newValue in
            commands.showCullingFaceFocus = newValue
        }
        .onChange(of: commands.isGroupingEnabled) { newValue in
            if cullController.isGroupingEnabled != newValue {
                cullController.isGroupingEnabled = newValue
            }
        }
        .onChange(of: commands.timeBasedGroupingInterval) { newValue in
            if cullController.groupingInterval != newValue {
                cullController.groupingInterval = newValue
            }
        }
        .onChange(of: commands.showCullingFaceFocus) { newValue in
            if cullController.showFaceFocus != newValue {
                cullController.showFaceFocus = newValue
            }
        }
    }
    
    private var cullToolbar: some View {
        HStack(spacing: 16) {
            Text("CULL VIEW")
                .font(.system(size: 11, weight: .black))
                .foregroundColor(.white.opacity(0.8))
                .padding(.leading, 16)
            
            Spacer()
            
            // Toolbar controls
            Toggle("Enable Groups", isOn: $cullController.isGroupingEnabled)
                .font(.system(size: 12))
            
            if cullController.isGroupingEnabled {
                HStack(spacing: 8) {
                    Text("Interval").font(.system(size: 11))
                    Picker("", selection: $cullController.groupingInterval) {
                        ForEach(TimeBasedGroupingInterval.allCases) { interval in
                            Text(interval.displayName).tag(interval)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 120)
                }
            }
            
            Toggle("Face Focus", isOn: $cullController.showFaceFocus)
                .font(.system(size: 12))
            
            Button("Done") {
                NSApp.keyWindow?.close()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(CaptureOneTheme.Colors.activeHighlight)
            .padding(.trailing, 12)
        }
        .frame(height: 40)
        .background(Color(white: 0.12))
    }
    
    private var groupingSidebar: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("GROUP THUMBNAILS")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.gray)
            
            if cullController.isGroupingEnabled {
                ScrollView {
                    VStack(spacing: 2) {
                        if cullController.groups.isEmpty {
                            Text("No Groups").font(.system(size: 12)).foregroundColor(.gray)
                        } else {
                            ForEach(cullController.groups) { group in
                                groupRow(
                                    name: group.name,
                                    count: group.variants.count,
                                    isSelected: cullController.selectedGroup?.id == group.id
                                )
                                .onTapGesture {
                                    cullController.selectedGroup = group
                                }
                            }
                        }
                    }
                }
            } else {
                Text("Grouping is disabled.")
                    .font(.system(size: 12))
                    .foregroundColor(.gray)
            }
            
            Spacer()
        }
        .padding(16)
        .background(Color(white: 0.1))
    }
    
    private var groupFilmstrip: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("IMAGE THUMBNAILS")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.gray)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    let variantsToDisplay = cullController.isGroupingEnabled ? (cullController.selectedGroup?.variants ?? []) : cullController.allVariants
                    
                    if variantsToDisplay.isEmpty {
                        Text("No images")
                            .font(.system(size: 11))
                            .foregroundColor(.gray)
                            .frame(height: 80)
                    } else {
                        ForEach(variantsToDisplay, id: \.variantUUID) { variant in
                            Group {
                                if let preview = variant.image?.previewImage {
                                    Image(nsImage: preview)
                                        .resizable()
                                        .scaledToFill()
                                } else {
                                    Image(systemName: "photo")
                                        .foregroundColor(.gray)
                                }
                            }
                            .frame(width: 80, height: 80)
                            .background(Color.white.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(
                                        controller.currentVariant?.variantUUID == variant.variantUUID
                                            ? CaptureOneTheme.Colors.activeHighlight
                                            : Color.clear,
                                        lineWidth: 2
                                    )
                            )
                            .contentShape(Rectangle())
                            .onTapGesture { controller.bind(to: variant) }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        .background(Color(white: 0.08))
    }
    
    private func groupRow(name: String, count: Int, isSelected: Bool) -> some View {
        HStack {
            Text(name).font(.system(size: 12))
            Spacer()
            Text("\(count)").font(.system(size: 10)).foregroundColor(.gray)
        }
        .padding(8)
        .background(isSelected ? CaptureOneTheme.Colors.activeHighlight.opacity(0.2) : Color.clear)
        .cornerRadius(4)
    }
}

struct FaceFocusPanel: View {
    let variant: VariantBase?
    @State private var faceImage: NSImage?
    @State private var faceRequestID = UUID()

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if let faceImage {
                    Image(nsImage: faceImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "person.crop.square")
                        .font(.system(size: 64))
                        .foregroundColor(.gray.opacity(0.45))
                }
                
                VStack {
                    Spacer()
                    HStack {
                        Text("100% FACE FOCUS").font(.system(size: 9, weight: .bold))
                        Spacer()
                    }
                    .padding(4)
                    .background(Color.black.opacity(0.6))
                }
            }
            .aspectRatio(1.0, contentMode: .fit)
            .cornerRadius(4)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.2), lineWidth: 1))
            
            HStack {
                Text("EYE").font(.system(size: 9, weight: .bold))
                Spacer()
                Image(systemName: "checkmark.circle.fill").font(.system(size: 10))
            }
            .padding(6)
            .background(Color.black.opacity(0.4))
        }
        .onAppear(perform: updateFaceImage)
        .onChange(of: variant?.variantUUID) { _ in updateFaceImage() }
    }

    private func updateFaceImage() {
        let requestID = UUID()
        faceRequestID = requestID
        guard let source = variant?.image?.fullImage,
              let cgImage = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            faceImage = nil
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let normalizedFace = COFaceDetectionService.shared.detectFace(in: cgImage) else {
                DispatchQueue.main.async {
                    guard faceRequestID == requestID else { return }
                    faceImage = nil
                }
                return
            }
            let imageBounds = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
            var crop = CGRect(
                x: normalizedFace.minX * CGFloat(cgImage.width),
                y: normalizedFace.minY * CGFloat(cgImage.height),
                width: normalizedFace.width * CGFloat(cgImage.width),
                height: normalizedFace.height * CGFloat(cgImage.height)
            )
            crop = crop.insetBy(dx: -crop.width * 0.18, dy: -crop.height * 0.18)
                .intersection(imageBounds)
                .integral
            let cropped = cgImage.cropping(to: crop).map {
                NSImage(cgImage: $0, size: CGSize(width: $0.width, height: $0.height))
            }
            DispatchQueue.main.async {
                guard faceRequestID == requestID else { return }
                faceImage = cropped
            }
        }
    }
}
