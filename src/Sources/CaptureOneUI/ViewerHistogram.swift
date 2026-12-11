import Combine
import CoreImage
import ImageCore

/// Owned by one adjustment controller. Publishing display data on the controller
/// itself would trigger the Viewer's objectWillChange render subscription.
/// Requests arrive on the main queue. Retain at most one running job and one
/// replacement so dragging a slider cannot queue a history of large graphs.
final class ViewerHistogram: ObservableObject {
    @Published private(set) var value = POHistogram.empty()
    private var generation: UInt64 = 0
    private var running = false
    private var pending: (() -> CIImage?)?

    func clear() {
        generation &+= 1
        pending = nil
        value = .empty()
    }

    func submit(_ preview: @escaping () -> CIImage?) {
        generation &+= 1
        pending = preview
        startIfNeeded()
    }

    private func startIfNeeded() {
        guard !running, let preview = pending else { return }
        pending = nil
        running = true
        let request = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = autoreleasepool {
                preview().map(HistogramKernels.generatePOHistogram(fromImage:)) ?? .empty()
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if request == self.generation { self.value = result }
                self.running = false
                self.startIfNeeded()
            }
        }
    }
}
