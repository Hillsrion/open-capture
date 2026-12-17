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
                retouchSlider(label: "Blemishes", value: $controller.blemishAmount, range: 0...100)
                Toggle("Include neck", isOn: $controller.includeNeckInBlemishRemoval)
                    .font(.system(size: 11))
                Divider()
                retouchSlider(label: "Even skin", value: $controller.evenSkinAmount, range: 0...100)
                retouchSlider(label: "Texture", value: $controller.evenSkinTexture, range: 0...100)
                Toggle("Include neck", isOn: $controller.includeNeckInSkinEvening)
                    .font(.system(size: 11))
                Divider()
                VStack(spacing: 8) {
                    retouchSlider(label: "Dark circles", value: $controller.darkCirclesAmount, range: 0...100)
                    retouchSlider(label: "Impact", value: $controller.retouchingOpacity, range: 0...100)
                    retouchSlider(label: "Contouring", value: $controller.faceSculptingContouring, range: -100...100)
                }
            }
            .disabled(controller.currentVariant?.isReadOnly != false || controller.retouchTargets.isEmpty)
            .padding(.vertical, 4)
        }
        .task(id: controller.currentVariant.map(ObjectIdentifier.init)) {
            controller.prepareRetouchSelector()
        }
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
