import AppKit
import Combine
import CoreImage

enum NativeRepairPreviewImage {
    case coreImage(CIImage)
    case bitmap(NSImage)

    var coreImage: CIImage? {
        if case let .coreImage(image) = self { return image }
        return nil
    }

    var bitmap: NSImage? {
        if case let .bitmap(image) = self { return image }
        return nil
    }
}

/// Bounded Viewer-only work: one render in flight and one replaceable
/// pending sample. Publication never changes the committed frame or pose.
final class NativeRepairPreviewPresenter: ObservableObject {
    typealias Schedule = (@escaping () -> Void) -> Void
    private struct Request {
        let id = UUID()
        let render: () -> NativeRepairPreviewImage?
        let isCurrent: () -> Bool
    }

    let objectWillChange = ObservableObjectPublisher()
    private(set) var image: NativeRepairPreviewImage?
    private var latest: UUID?
    private var running, pending: Request?
    private let launch, deliver: Schedule

    convenience init() {
        let worker = DispatchQueue(label: "CaptureOne.Viewer.RepairPreview", qos: .userInteractive)
        self.init(launch: { worker.async(execute: DispatchWorkItem(block: $0)) },
                  deliver: { DispatchQueue.main.async(execute: DispatchWorkItem(block: $0)) })
    }

    init(launch: @escaping Schedule, deliver: @escaping Schedule) {
        self.launch = launch; self.deliver = deliver
    }

    func submit(render: @escaping () -> NativeRepairPreviewImage?, isCurrent: @escaping () -> Bool) {
        let request = Request(render: render, isCurrent: isCurrent)
        latest = request.id
        pending = request
        startIfIdle()
    }

    func cancel() {
        latest = nil
        pending = nil
        if image != nil { show(nil) }
    }

    private func startIfIdle() {
        guard running == nil, let request = pending else { return }
        pending = nil
        running = request
        let id = request.id, render = request.render, deliver = self.deliver
        launch { [weak self] in
            let value = render()
            deliver { [weak self] in self?.complete(id, with: value) }
        }
    }

    private func complete(_ id: UUID, with value: NativeRepairPreviewImage?) {
        guard let request = running, id == request.id else { return }
        running = nil
        if id == latest {
            let valid = request.isCurrent()
            if id == latest { show(valid ? value : nil) }
        }
        startIfIdle()
    }

    private func show(_ value: NativeRepairPreviewImage?) {
        image = value
        objectWillChange.send()
    }
}
