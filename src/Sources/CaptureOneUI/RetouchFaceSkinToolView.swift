import SwiftUI
import AppCoreShared

/// Face detection and 16.7 facial controls recovered from AppCoreShared symbols.
public struct RetouchFaceSkinToolView: View {
    @ObservedObject var controller: AdjustmentToolController
    
    public init(controller: AdjustmentToolController) {
        self.controller = controller
    }
    
    public var body: some View {
        COToolSection("Retouch Face Skin", toolID: "RetouchFaceSkin") {
            VStack(alignment: .leading, spacing: 12) {
                Button(action: controller.detectAndApplyPortraitRetouch) {
                    HStack {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.system(size: 14))
                        Text(faceDetectionTitle)
                            .font(.system(size: 11))
                        Spacer()
                        if controller.isDetectingRetouchFaces {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .buttonStyle(.plain)
                .foregroundColor(CaptureOneTheme.Colors.activeHighlight)
                .disabled(controller.isDetectingRetouchFaces)
                .padding(.vertical, 4)
                
                Divider().background(Color.white.opacity(0.1))
                
                VStack(spacing: 8) {
                    retouchSlider(label: "Dark circles", value: $controller.darkCirclesAmount, range: 0...100)
                    retouchSlider(label: "Contouring", value: $controller.faceSculptingContouring, range: -100...100)
                }
                
                HStack {
                    Image(systemName: "face.smiling.fill")
                        .font(.system(size: 10))
                        .foregroundColor(CaptureOneTheme.Colors.activeHighlight)
                    Text("Vision face landmarks and pixel masks")
                        .font(.system(size: 9))
                        .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                }
                .padding(.top, 4)
            }
            .padding(.vertical, 4)
        }
    }

    private var faceDetectionTitle: String {
        if controller.isDetectingRetouchFaces { return "Detecting faces..." }
        if controller.detectedRetouchFaceCount > 0 {
            return "\(controller.detectedRetouchFaceCount) face(s) detected"
        }
        return "Detect and retouch faces"
    }
    
    private func retouchSlider(label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack {
            Text(label).font(.system(size: 11)).foregroundColor(.gray).frame(width: 65, alignment: .leading)
            Slider(value: value, in: range)
                .accentColor(CaptureOneTheme.Colors.activeHighlight)
            Text("\(Int(value.wrappedValue))").font(.system(size: 10, design: .monospaced)).frame(width: 30, alignment: .trailing)
        }
    }
}
