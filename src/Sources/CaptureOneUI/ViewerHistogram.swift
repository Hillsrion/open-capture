import AppCoreShared
import Combine
import CoreImage
import DataCore
import ImageCore
import SwiftUI

/// HistogramInspectorTool uses type 4. LevelsInspectorTool chooses 0 or 2
/// from levelsChannelMode (Main 0x1010f1ff4). The separate controls precede
/// the common RGB control in the sampler, so each needs its own input.
enum HistogramSource {
    case developed, commonLevels, separateLevels

    func settings(from original: IC_ProcessSettings) -> IC_ProcessSettings {
        guard self != .developed else { return original }
        var input = original
        if self == .separateLevels {
            input.levels = IC_LevelsSettings()
        } else {
            input.levels.levelsRGB = IC_Levels()
        }
        input.gradationCurves = ICGradationCurves()
        input.colorCorrectionList = IC_ColorCorrectionList()
        input.isSoftProofingEnabled = false
        input.showGamutWarning = false
        input.outputProfileID = nil
        return input
    }
}

/// Owned by one adjustment controller. Publishing display data on the controller
/// itself would trigger the Viewer's objectWillChange render subscription.
/// Requests arrive on the main queue. Retain at most one running job and one
/// replacement so dragging a slider cannot queue a history of large graphs.
final class ViewerHistogram: ObservableObject {
    @Published private(set) var value = POHistogram.empty()
    private var generation: UInt64 = 0
    private var running = false
    private var pending: (preview: () -> CIImage?, isCurrent: () -> Bool)?
    private var scheduledSource: HistogramSource?

    func clear() {
        generation &+= 1
        pending = nil
        value = .empty()
    }

    func submit(isCurrent: @escaping () -> Bool = { true }, _ preview: @escaping () -> CIImage?) {
        scheduledSource = nil
        generation &+= 1
        pending = (preview, isCurrent)
        startIfNeeded()
    }

    // objectWillChange runs before the new value is stored. Read one snapshot
    // after the current turn, including when restoring a whole variant.
    func scheduleRefresh(controller: AdjustmentToolController, source: HistogramSource) {
        let alreadyScheduled = scheduledSource != nil
        scheduledSource = source
        guard !alreadyScheduled else { return }
        DispatchQueue.main.async { [weak self, weak controller] in
            guard let self, let source = self.scheduledSource else { return }
            self.scheduledSource = nil
            guard let controller else { return }
            self.refresh(controller: controller, source: source)
        }
    }

    func refresh(controller: AdjustmentToolController, source: HistogramSource) {
        guard let variant = controller.currentVariant, let image = variant.image,
              variant.isAlive, !image.path.isEmpty else { clear(); return }
        let url = URL(fileURLWithPath: image.path)
        let rawSize = image.size
        let document = DataCoreManager.shared.databaseGeneration
        let online = FileManager.default.fileExists(atPath: url.path)
        let proxy = online ? nil : VariantWhiteBalance.cachedProxy(for: variant)
        guard online || proxy != nil else { clear(); return }
        let settings = source.settings(from: controller.toProcessSettings())
        submit(isCurrent: { [weak controller, weak variant, weak image] in
            guard let variant, let image else { return false }
            return variant === controller?.currentVariant && variant.isAlive && variant.image === image
                && image.path == url.path && document == DataCoreManager.shared.databaseGeneration
        }) {
            if let proxy {
                return RawImageEngine.shared.developOfflinePreview(at: proxy, rawSize: rawSize, with: settings,
                                                                   quality: .render, viewport: nil)
            }
            return RawImageEngine.shared.developImage(at: url, with: settings)
        }
    }

    private func startIfNeeded() {
        guard !running, let job = pending else { return }
        pending = nil
        guard job.isCurrent() else { return }
        running = true
        let request = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = autoreleasepool {
                job.preview().map(HistogramKernels.generatePOHistogram(fromImage:)) ?? .empty()
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if request == self.generation && job.isCurrent() { self.value = result }
                self.running = false
                self.startIfNeeded()
            }
        }
    }
}

/// While the Viewer is on screen it supplies the final histogram with its
/// existing graph. Only the hidden Viewer and Levels need independent jobs.
struct HistogramSampler: ViewModifier {
    let controller: AdjustmentToolController
    let histogram: ViewerHistogram
    let source: HistogramSource

    func body(content: Content) -> some View {
        content
            .onAppear { histogram.scheduleRefresh(controller: controller, source: source) }
            .onChange(of: source) { newValue in
                histogram.clear()
                histogram.scheduleRefresh(controller: controller, source: newValue)
            }
            .onReceive(controller.objectWillChange) { _ in
                histogram.scheduleRefresh(controller: controller, source: source)
            }
            .onReceive(NotificationCenter.default.publisher(for: .COVariantProcessSettingsDidChange)) { note in
                guard let changed = note.object as? VariantBase,
                      changed.variantUUID == controller.currentVariant?.variantUUID else { return }
                histogram.scheduleRefresh(controller: controller, source: source)
            }
    }
}
