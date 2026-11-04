import AppCoreShared
import Combine
import DataCore
import Foundation
import ImageCore

private final class LumaRangeJob: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}

/// Native source-grid Luma computation with modal preview/Apply/Cancel ownership.
/// Native RAW/ICC arithmetic remains the guide renderer's documented boundary.
public final class COLumaRangeViewController: ObservableObject {
    @Published public var rangeMin: Double = 20
    @Published public var rangeMax: Double = 235
    @Published public var falloffMin: Double = 0
    @Published public var falloffMax: Double = 255
    @Published public var radius: Double = 0
    @Published public var sensitivity: Double = 50
    @Published public var isInverted = false
    @Published public var isDisplayingMask = true
    @Published public private(set) var isBusy = false
    @Published public private(set) var isApplying = false
    @Published public private(set) var isFinished = false
    @Published public private(set) var processingError: String?

    public var canApply: Bool { session != nil && session?.isFinished == false && processingError == nil && !isApplying && !isFinished }
    public var maskDisplayTitle: String { display?.originalMode == 3 ? "Display Grayscale Mask" : "Display Mask" }
    private weak var adjustmentController: AdjustmentToolController?
    private weak var sourceVariant: VariantBase?
    private weak var sourceLayer: LayerBase?
    private let operation: NativeLumaRangeMask.Attachment
    private let queue = DispatchQueue(label: "CaptureOne.LumaRange", qos: .userInitiated)
    private var session: LumaRangeSession?
    private var display: MaskRefinementMaskDisplaySession?
    private var job: LumaRangeJob?
    private var cancellables = Set<AnyCancellable>()
    private var targetObservation: AnyCancellable?
    private var loadingValues = false
    private var initialParameters = NativeLumaRangeParameters.nativeDefault
    var completion: ((Bool) -> Void)?

    public init(adjustmentController: AdjustmentToolController,
                operation: NativeLumaRangeMask.Attachment = .add(.add)) {
        self.adjustmentController = adjustmentController
        self.operation = operation
        let changes: [AnyPublisher<Void, Never>] = [
            $rangeMin.dropFirst().map { _ in }.eraseToAnyPublisher(),
            $rangeMax.dropFirst().map { _ in }.eraseToAnyPublisher(),
            $falloffMin.dropFirst().map { _ in }.eraseToAnyPublisher(),
            $falloffMax.dropFirst().map { _ in }.eraseToAnyPublisher(),
            $radius.dropFirst().map { _ in }.eraseToAnyPublisher(),
            $sensitivity.dropFirst().map { _ in }.eraseToAnyPublisher(),
            $isInverted.dropFirst().map { _ in }.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(changes).filter { [weak self] in self?.loadingValues == false }
            .debounce(for: .milliseconds(16), scheduler: RunLoop.main)
            .sink { [weak self] in self?.updateLivePreview() }.store(in: &cancellables)
        $isDisplayingMask.dropFirst().sink { [weak self] show in
            self?.display?.update(showMask: show)
            self?.adjustmentController?.notifyMaskUpdated()
        }.store(in: &cancellables)
        adjustmentController.$currentVariant.dropFirst().sink { [weak self] variant in
            guard let self, self.session != nil, self.sourceVariant !== variant else { return }
            self.cancel()
        }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: .COAdjustmentUserEditDidBegin, object: adjustmentController)
            .sink { [weak self] _ in
                guard let self, self.session != nil else { return }
                self.cancel()
            }.store(in: &cancellables)
    }

    public func begin() {
        precondition(Thread.isMainThread)
        guard session == nil || session?.isFinished == true else { return }
        isFinished = false; processingError = nil
        do {
            adjustmentController?.flushPendingAdjustments()
            guard let controller = adjustmentController, let variant = controller.currentVariant,
                  let layer = variant.activeLayer, let image = variant.image,
                  let settings = VariantProcessSettingsBuilder.makeLumaRangeSettings(for: variant, layer: layer) else {
                throw failure("Select a supported adjustment-layer mask before opening Luma Range.")
            }
            let size = try GradientMaskGeometry.dimensions(layer: layer, image: image)
            let guide = MaskRefineGuideRenderer.Source(url: URL(fileURLWithPath: image.path),
                width: size.width, height: size.height, settings: settings, destination: .computedLuma23)
            let opened = try LumaRangeSession(variant: variant, layer: layer, operation: operation, guideSource: guide)
            session = opened; sourceVariant = variant; sourceLayer = layer
            initialParameters = opened.initialParameters ?? .nativeDefault
            loadingValues = true
            rangeMin = Double(initialParameters.start); rangeMax = Double(initialParameters.end)
            falloffMin = Double(initialParameters.falloffStart); falloffMax = Double(initialParameters.falloffEnd)
            radius = Double(initialParameters.radius); sensitivity = Double(initialParameters.sensitivity)
            isInverted = initialParameters.inverted
            loadingValues = false
            let lease = MaskRefinementMaskDisplaySession(controller: controller)
            guard lease.hasOwnership else { throw failure("Another mask dialog already owns the viewer preview.") }
            display = lease
            isDisplayingMask = true
            display?.update(showMask: true)
            targetObservation = variant.objectWillChange.sink { [weak self] in
                guard let self, let variant = self.sourceVariant, variant.activeLayer !== self.sourceLayer else { return }
                self.cancel()
            }
            updateLivePreview()
        } catch { report(error) }
    }

    public func updateLivePreview() {
        precondition(Thread.isMainThread)
        guard !isApplying, !isFinished, processingError == nil, session != nil else { return }
        submit(applying: false)
    }

    public func apply() {
        precondition(Thread.isMainThread)
        guard canApply else { return }
        submit(applying: true)
    }

    public func cancel() {
        precondition(Thread.isMainThread)
        guard !isFinished else { return }
        job?.cancel(); session?.cancel(); display?.restore()
        isBusy = false; isApplying = false; isFinished = true
        targetObservation = nil
        adjustmentController?.notifyMaskUpdated()
        finishCompletion(false)
    }

    private func submit(applying: Bool) {
        guard let session else { return }
        do {
            let parameters = try currentParameters()
            guard let request = session.request(parameters: parameters, applying: applying) else {
                throw failure("The source mask or active document changed. Close Luma Range and try again.")
            }
            job?.cancel()
            let job = LumaRangeJob(); self.job = job
            isBusy = true; isApplying = applying
            queue.async { [weak self] in
                guard !job.isCancelled else { return }
                let result = Result { try request.process() }
                guard !job.isCancelled else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.session === session, session.isCurrent(request), !job.isCancelled else { return }
                    do {
                        let processed = try result.get()
                        if applying {
                            let saved = try session.apply(processed, for: request) == true
                            self.isBusy = false; self.isApplying = false
                            self.display?.restore(); self.adjustmentController?.notifyMaskUpdated()
                            if saved {
                                self.isFinished = true; self.targetObservation = nil
                                self.finishCompletion(true)
                            } else { self.report(self.failure("Luma Range could not save the native mask. The previous mask was retained.")) }
                        } else {
                            guard session.showPreview(processed, for: request) else {
                                throw self.failure("The source mask changed before the preview finished.")
                            }
                            self.isBusy = false
                            self.adjustmentController?.notifyMaskUpdated()
                        }
                    } catch { _ = session.fail(request); self.report(error) }
                }
            }
        } catch { report(error) }
    }

    func currentParameters() throws -> NativeLumaRangeParameters {
        let values = [rangeMin, rangeMax, falloffMin, falloffMax, radius, sensitivity].map(Float.init)
        guard values.allSatisfy(\.isFinite) else { throw failure("Luma parameters must be finite native Float values.") }
        var data = initialParameters.data
        for (index, value) in values.enumerated() {
            data.replaceSubrange(index * 4..<(index + 1) * 4,
                with: (0..<4).map { UInt8(truncatingIfNeeded: value.bitPattern >> ($0 * 8)) })
        }
        data[24] = isInverted ? 1 : 0
        return try NativeLumaRangeParameters(data: data)
    }

    private func report(_ error: Error) {
        job?.cancel(); session?.cancel(); display?.restore()
        isBusy = false; isApplying = false; processingError = error.localizedDescription
        adjustmentController?.notifyMaskUpdated()
        finishCompletion(false)
    }
    private func finishCompletion(_ succeeded: Bool) {
        let callback = completion; completion = nil; callback?(succeeded)
    }
    private func failure(_ message: String) -> NSError {
        NSError(domain: "LumaRangeDialog", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    deinit {
        job?.cancel()
        let session = session, display = display
        if Thread.isMainThread { session?.cancel(); display?.restore() }
        else { DispatchQueue.main.async { session?.cancel(); display?.restore() } }
    }
}
