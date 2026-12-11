import SwiftUI
import AppCoreShared
import ImageCore
import Combine

/// Focus and the Viewer picker share one point in cropped image coordinates.
public final class COFocusToolController: ObservableObject {
    public static let shared = COFocusToolController()
    private static let zoomKey = "OpenC1.FocusZoomIndex"
    private let adjustments: AdjustmentToolController
    private let defaults: UserDefaults
    private var detectionID: UUID?
    private var changes: AnyCancellable?

    public var focusPoint: CGPoint {
        get { adjustments.focusPoint }
        set { adjustments.focusPoint = newValue }
    }
    public var aiMode: Int {
        get { adjustments.focusAIMode }
        set { adjustments.focusAIMode = newValue }
    }
    @Published public private(set) var isDetecting = false
    @Published private var storedZoom: Int
    public var zoomIndex: Int {
        get { storedZoom }
        set {
            storedZoom = min(2, max(0, newValue))
            defaults.set(storedZoom, forKey: Self.zoomKey)
        }
    }

    init(adjustments: AdjustmentToolController = .shared, defaults: UserDefaults = .standard) {
        self.adjustments = adjustments
        self.defaults = defaults
        storedZoom = min(2, max(0, defaults.integer(forKey: Self.zoomKey)))
        changes = adjustments.$focusPoint.map { _ in () }
            .merge(with: adjustments.$focusAIMode.map { _ in () })
            .sink { [weak self] in self?.objectWillChange.send() }
    }

    @MainActor public func syncFocusPoint() {
        adjustments.syncFocusPoint()
    }

    public func centerToEye() { detect(mode: 1) }

    func detect(mode: Int) {
        detectionID = nil
        isDetecting = false
        guard mode == 1 || mode == 2, let variant = adjustments.currentVariant,
              let frame = adjustments.viewerInspection.frame,
              variant.image?.path == frame.path else { return }
        let id = UUID()
        detectionID = id
        isDetecting = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result: CGPoint? = autoreleasepool {
                guard let image = frame.preview(), !image.extent.isEmpty else { return nil }
                let scale = min(1, 1500 / max(image.extent.width, image.extent.height))
                let preview = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                guard let bitmap = RawImageEngine.shared.makeCGImage(from: preview) else { return nil }
                return COEyeDetector.shared.focusPoint(in: bitmap, eye: mode == 1)
            }
            DispatchQueue.main.async { [weak self, weak variant] in
                guard let self, self.detectionID == id else { return }
                self.isDetecting = false
                guard let variant, self.adjustments.currentVariant === variant,
                      variant.image?.path == frame.path, let result else { return }
                self.focusPoint = result
            }
        }
    }
}
