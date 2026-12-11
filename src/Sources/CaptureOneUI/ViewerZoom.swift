import SwiftUI

/// ViewerZoomLevels in AppCoreShared (0x10e0f8...0x10e5dc).
/// These are device pixels per image pixel. The Viewer stores a multiplier of fit.
enum ViewerZoomLevels {
    static let levels: [Float] = [
        0.001, 0.002, 0.003, 0.004, 0.005, 0.007, 0.01, 0.015, 0.02, 0.03, 0.04, 0.05,
        0.0625, 0.0833, 0.125, 0.1667, 0.25, 0.3333, 0.5, 0.6667
    ] + (1...16).map { Float($0) }

    static func step(from value: Double, by steps: Int) -> Double {
        guard steps != 0, value.isFinite else { return value }
        let current = Float(value)
        // The native scan visits the higher level first and keeps it on a tie.
        var index = levels.count - 1
        for candidate in levels.indices.reversed() where abs(levels[candidate] - current) < abs(levels[index] - current) {
            index = candidate
        }
        let distance = levels[index] - current
        if abs(distance) >= 0.00001 && (distance > 0) == (steps > 0) {
            index += steps > 0 ? -1 : 1
        }
        let delta = min(levels.count, max(-levels.count, steps))
        return Double(levels[min(levels.count - 1, max(0, index + delta))])
    }
}

public enum ViewerZoomCommand: Int {
    case fit, actual, twice, fourTimes, increase, decrease

    @MainActor public func sendToKeyWindow() {
        guard let window = NSApp.keyWindow else { return }
        NotificationCenter.default.post(name: Self.request, object: window, userInfo: ["command": rawValue])
    }

    fileprivate static let request = Notification.Name("COViewerZoomRequested")

    func zoom(current: Double, actual: Double) -> Double {
        switch self {
        case .fit: return 1
        case .actual: return actual
        case .twice: return 2 * actual
        case .fourTimes: return 4 * actual
        case .increase, .decrease:
            let magnification = (current > 0 ? current : 1) / actual
            return actual * ViewerZoomLevels.step(from: magnification, by: self == .increase ? 1 : -1)
        }
    }
}

extension ViewerViewportPresentation {
    /// Point and size are in top-down Viewer coordinates. A wheel step anchors
    /// the pixel under the pointer. Pan's double-click brings it to the center.
    func zoomCenter(at point: CGPoint, in size: CGSize, image: CGSize, to newZoom: Double,
                    centering: Bool) -> CGPoint {
        guard size.width > 0, size.height > 0, newZoom > 0 else { return center }
        let old = visibleCenter(image: image, drawable: size)
        let factor = 1 / zoom - (centering ? 0 : 1 / newZoom)
        let target = CGPoint(x: old.x + (point.x / size.width - 0.5) * factor,
                             y: old.y + (point.y / size.height - 0.5) * factor)
        return ViewerViewportPresentation(zoom: newZoom, center: target).visibleCenter(image: image, drawable: size)
    }
}

/// Limit wheel zoom to the Viewer under the pointer. Tool palettes and the
/// browser keep their own scrolling even when the Pan cursor is selected.
struct ViewerZoomInput: NSViewRepresentable {
    let perform: (ViewerZoomCommand, CGPoint?) -> Void

    final class Surface: NSView {
        var performZoom: ((ViewerZoomCommand, CGPoint?) -> Void)?
        private var monitor: Any?
        private var accumulated: CGFloat = 0

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(receive(_:)),
                                                   name: ViewerZoomCommand.request, object: window)
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      !self.isHiddenOrHasHiddenAncestor, COSpeedEditController.shared.activeAction == nil else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.visibleRect.contains(point), event.scrollingDeltaY != 0 else { return event }
                if event.hasPreciseScrollingDeltas {
                    if event.phase == .began { self.accumulated = 0 }
                    if !event.momentumPhase.isEmpty { return nil }
                    self.accumulated += event.scrollingDeltaY
                    guard abs(self.accumulated) >= 24 else { return nil }
                    self.accumulated = 0
                }
                self.performZoom?(event.scrollingDeltaY > 0 ? .increase : .decrease, point)
                return nil
            }
        }

        @objc private func receive(_ notification: Notification) {
            guard !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty,
                  let raw = notification.userInfo?["command"] as? Int,
                  let command = ViewerZoomCommand(rawValue: raw) else { return }
            performZoom?(command, nil)
        }

        func stop() {
            NotificationCenter.default.removeObserver(self, name: ViewerZoomCommand.request, object: nil)
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.performZoom = perform }
    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.stop() }
}
