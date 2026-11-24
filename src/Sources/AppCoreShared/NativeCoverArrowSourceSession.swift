import Combine
import Foundation
import ImageCore

/// One source-handle interaction on a frozen native vector ordinal. Original
/// VariantMaskSelectionLayer uses mode1 during drag and mode0 on release.
/// Preview metadata is transient: it never replaces layer ownership or writes
/// SQL/history/files. The Viewer may request pixels from those same records.
public final class NativeCoverArrowSourceSession: ObservableObject {
    public enum State: Equatable { case active, committed, cancelled, failed }

    public let source: NativeMaskAsset
    public let index: Int
    public let objectWillChange = ObservableObjectPublisher()
    public private(set) var previewArrows: [NativeCoverArrow]
    public private(set) var state: State = .active
    package var renderPreview: NativeRepairSourcePreview? {
        guard state == .active, !isCommitting, lastPoint != nil else { return nil }
        return source.sourcePreview(arrows: previewArrows, selected: index)
    }

    package func canPresentPreview() -> Bool {
        guard state == .active, !isCommitting, lastPoint != nil else { return false }
        do { try transaction.validateContext(); return true }
        catch { return false }
    }
    private let transaction: NativeCoverArrowTransaction
    private let originalArrows: [NativeCoverArrow]
    private var lastPoint: NativeCoverArrow.Point?
    private var isCommitting = false
    private var isPublishing = false
    private var publicationPending = false

    /// The caller flushes pending adjustments, resolves a source-handle hit and
    /// captures viewer geometry BEFORE opening this interaction. Coordinates
    /// passed below are native raw pixels, never normalized image fractions.
    /// Viewer callers supply the frame's proven raw projection and cancel
    /// when the frame, tool, viewport, or current layer changes.
    public init(variant: VariantBase, layer: LayerBase, index: Int) throws {
        let transaction = try NativeCoverArrowTransaction(variant: variant, layer: layer)
        let arrows = transaction.source.coverMetadata?.arrows ?? []
        guard arrows.indices.contains(index) else { throw Self.failure() }
        self.transaction = transaction
        source = transaction.source; self.index = index
        originalArrows = arrows; previewArrows = arrows
    }

    public func updateSource(_ point: NativeCoverArrow.Point) throws {
        try requireActive()
        do {
            try transaction.validateContext()
            let preview = try arrows(at: point, mode: .mode1)
            lastPoint = point
            previewArrows = preview
            publish()
        } catch { fail(); throw error }
    }

    /// Release may provide a newer point than the last drag sample. No sample
    /// means selection-only, with no fabricated mask edit or Undo item.
    @discardableResult
    public func commitSource(_ point: NativeCoverArrow.Point? = nil) throws -> Bool {
        try commitSource(point, actionName: "Move Repair Arrow")
    }

    package func commitNudgedSource(_ point: NativeCoverArrow.Point) throws -> Bool {
        try commitSource(point, actionName: "Move Mask Selection Point")
    }

    private func commitSource(_ point: NativeCoverArrow.Point?, actionName: String) throws -> Bool {
        try requireActive()
        isCommitting = true
        defer { isCommitting = false }
        do {
            try transaction.validateContext()
            guard let point = point ?? lastPoint else {
                state = .committed
                publish()
                return true
            }
            let finalArrows = try arrows(at: point, mode: .mode0)
            let committed = try transaction.apply(.sourcePlacement(index: index, source: point, mode: .mode0),
                                                  actionName: actionName)
            if committed { previewArrows = finalArrows; state = .committed; publish() }
            else { fail() }
            return committed
        } catch { fail(); throw error }
    }

    public func cancel() {
        guard state == .active, !isCommitting else { return }
        previewArrows = originalArrows; lastPoint = nil; state = .cancelled
        publish()
    }

    private func arrows(at point: NativeCoverArrow.Point, mode: NativeCoverArrowPlacementMode) throws -> [NativeCoverArrow] {
        if mode == .mode1, let placed = source.mode1SourcePlacement(index: index, source: point) { return placed }
        let result = try source.archive.editingCoverArrows(for: source.id,
            .sourcePlacement(index: index, source: point, mode: mode))
        guard let arrows = try result.coverMetadata(for: source.id)?.arrows else { throw Self.failure() }
        return arrows
    }

    private func requireActive() throws {
        guard state == .active, !isCommitting else { throw Self.failure() }
    }

    private func fail() {
        previewArrows = originalArrows; lastPoint = nil; state = .failed
        publish()
    }

    private func publish() {
        // Finish all storage transitions BEFORE notifying synchronous observers.
        // @Published willSet can otherwise release the previous point or revive
        // a cancelled preview. Reentrant transitions queue a nonrecursive signal.
        if isPublishing { publicationPending = true; return }
        isPublishing = true
        repeat {
            publicationPending = false
            objectWillChange.send()
        } while publicationPending
        isPublishing = false
    }

    private static func failure() -> NSError {
        NSError(domain: "NativeCoverArrowSourceSession", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "The native source-handle interaction is not active or its selection is invalid."])
    }
}
