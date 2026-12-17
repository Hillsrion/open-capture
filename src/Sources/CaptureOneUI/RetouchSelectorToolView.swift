import AppCoreShared
import SwiftUI

/// The fixed Retouch palette shows a group option and one numbered
/// thumbnail per face. The active border and caption share the same fill.
public struct RetouchSelectorToolView: View {
    @ObservedObject private var controller: AdjustmentToolController

    public init(controller: AdjustmentToolController) {
        self.controller = controller
    }

    public var body: some View {
        COToolSection("Retouch Face Selector", toolID: "RetouchSelector", showDefaultActions: false) {
            let visible = controller.retouchVisible
            Button(action: controller.toggleRetouchVisibility) {
                Image(systemName: visible == false ? "eye.slash" : "eye")
                    .font(.system(size: 10))
                    .frame(width: 22, height: 22)
            }
            .help(visible == false ? "Show retouching" : "Hide retouching")
            .accessibilityLabel(visible == false ? "Show retouching" : "Hide retouching")
            .buttonStyle(.plain)
            .disabled(visible == nil || controller.currentVariant?.isReadOnly != false)
            Button(action: controller.resetIndividualRetouch) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 10))
                    .frame(width: 22, height: 22)
            }
            .help("Reset individual adjustments")
            .buttonStyle(.plain)
            .disabled(controller.selectedRetouchFaceIndex == nil || controller.currentVariant?.isReadOnly != false)
        } content: {
            if let error = controller.currentVariant?.portraitLoadingError {
                Text(error).font(.system(size: 11)).foregroundColor(.orange)
            } else if controller.retouchTargets.isEmpty {
                HStack(spacing: 6) {
                    if controller.isDetectingRetouchFaces {
                        ProgressView().controlSize(.small)
                        Text("Detecting faces…")
                    } else if controller.retouchPreviewFailed {
                        Text("Preview unavailable")
                        Button("Retry", action: controller.prepareRetouchSelector).buttonStyle(.plain)
                    } else {
                        Text(controller.currentVariant == nil ? "No image selected" : "No face detected")
                    }
                    Spacer(minLength: 0)
                }
                .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                .font(.system(size: 11))
                .frame(minHeight: 24)
            } else {
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: 6) {
                        faceButton(index: nil, target: nil)
                        ForEach(Array(controller.retouchTargets.enumerated()), id: \.element.id) { index, target in
                            faceButton(index: index, target: target)
                        }
                    }
                    .padding(.bottom, 2)
                }
                .frame(height: 58)
            }
        }
        .task(id: controller.currentVariant.map(ObjectIdentifier.init)) {
            controller.prepareRetouchSelector()
        }
    }

    private func faceButton(index: Int?, target: AdjustmentToolController.RetouchTarget?) -> some View {
        let active = index == controller.selectedRetouchFaceIndex
        let title = index.map { String($0 + 1) } ?? "All"
        return Button {
            controller.selectRetouchFace(index)
        } label: {
            VStack(spacing: 0) {
                Group {
                    if let target, let image = controller.retouchThumbnail(for: target) {
                        Image(decorative: image, scale: 2)
                            .resizable().scaledToFill()
                    } else {
                        Image(systemName: target == nil ? "person.2.fill" : "person.crop.square")
                            .font(.system(size: 18))
                            .foregroundColor(.gray)
                    }
                }
                .frame(width: 37, height: 39)
                .background(Color(white: 0.18))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                Text(title)
                    .font(.system(size: 11))
                    .foregroundColor(active ? .white : Color(white: 0.74))
                    .frame(height: 12)
            }
            .padding(.horizontal, 2)
            .padding(.top, 2)
            .padding(.bottom, 1)
            .background(active ? CaptureOneTheme.Colors.activeHighlight : Color(white: 0.26))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(index == nil ? "All faces" : "Face " + title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
