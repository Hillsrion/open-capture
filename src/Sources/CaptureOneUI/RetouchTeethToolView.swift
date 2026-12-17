import SwiftUI
import AppCoreShared

public struct RetouchTeethToolView: View {
    @ObservedObject var controller: AdjustmentToolController
    
    private let toolID: String

    public init(controller: AdjustmentToolController, toolID: String = "RetouchTeeth") {
        self.toolID = toolID
        self.controller = controller
    }
    
    public var body: some View {
        COToolSection("Retouch Teeth", toolID: toolID) {
            VStack(spacing: 8) {
                retouchSlider(label: "Brightness", value: $controller.retouchTeethBrightness, range: 0...100)
                retouchSlider(label: "Desaturate", value: $controller.retouchTeethDesaturation, range: 0...100)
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
