import SwiftUI
import AppCoreShared

public struct RetouchEyesToolView: View {
    @ObservedObject var controller: AdjustmentToolController
    @State private var selectedEye: Int = 0 // 0: Both, 1: Left, 2: Right
    
    private let toolID: String

    public init(controller: AdjustmentToolController, toolID: String = "RetouchEyes") {
        self.toolID = toolID
        self.controller = controller
    }
    
    public var body: some View {
        COToolSection("Retouch Eyes", toolID: toolID) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("", selection: $selectedEye) {
                    Text("Both").tag(0)
                    Text("Left").tag(1)
                    Text("Right").tag(2)
                }
                .pickerStyle(SegmentedPickerStyle())
                .labelsHidden()
                
                if selectedEye == 0 {
                    retouchSlider(label: "Iris", value: $controller.retouchEyesBothIris, range: 0...100)
                    retouchSlider(label: "Sclera", value: $controller.retouchEyesBothSclera, range: 0...100)
                } else if selectedEye == 1 {
                    retouchSlider(label: "Iris", value: $controller.retouchEyesLeftIris, range: 0...100)
                    retouchSlider(label: "Sclera", value: $controller.retouchEyesLeftSclera, range: 0...100)
                } else {
                    retouchSlider(label: "Iris", value: $controller.retouchEyesRightIris, range: 0...100)
                    retouchSlider(label: "Sclera", value: $controller.retouchEyesRightSclera, range: 0...100)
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
