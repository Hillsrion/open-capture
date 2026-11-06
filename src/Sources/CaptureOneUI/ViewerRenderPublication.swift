/// One request can deliver a display pass and a final pass. Asynchronous
/// thumbnail callbacks need both generation and pass ordering.
struct ViewerRenderPublication {
    private enum Pass { case pending, display, final }
    private var pass = Pass.pending
    private(set) var generation: UInt64 = 0
    private(set) var isPresented = false

    mutating func beginRequest() -> UInt64 {
        generation &+= 1
        pass = .pending
        isPresented = false
        return generation
    }

    func canPublish(_ generation: UInt64, final: Bool) -> Bool {
        generation == self.generation && (final || pass != .final)
    }

    mutating func publish(_ generation: UInt64, final: Bool) -> Bool {
        guard canPublish(generation, final: final) else { return false }
        pass = final ? .final : .display
        isPresented = false
        return true
    }

    mutating func didPresentFinal(_ generation: UInt64) {
        if generation == self.generation && pass == .final { isPresented = true }
    }

    mutating func invalidatePresentation() {
        isPresented = false
    }
}
