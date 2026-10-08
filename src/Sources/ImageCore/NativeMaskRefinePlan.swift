/// Radius geometry reconstructed from CRefineMask::Run (0x1292c54..0x1292ccc)
/// and CDrawBuf::Refine (0x125a808..0x125a880), not from the provisional UI blur.
public struct NativeMaskRefinePlan: Equatable, Sendable {
    public let radius: Int
    public let downsample: Int
    public let preparationHalo: Int
    public let processingHalo: Int
    public let tileSize: Int

    public init?(radius: Float) {
        // Bound conversion/allocation to the original dialog's supported range.
        guard radius.isFinite, (0...300).contains(radius) else { return nil }
        let integer = Int(radius.rounded(.toNearestOrAwayFromZero)) // ARM FCVTAS
        self.radius = integer
        guard integer > 0 else {
            downsample = 1
            preparationHalo = 0
            processingHalo = 0
            tileSize = 0
            return
        }
        let scale = integer < 8 ? 1 : integer < 16 ? 2 : integer < 32 ? 4 : 8
        let reducedRadius = (integer + scale - 1) / scale
        let halo = (2 * reducedRadius + 4) * scale
        downsample = scale
        preparationHalo = halo
        // RefineMask_Run 0x1291ab8..0x1291b3c uses a DIFFERENT internal halo.
        processingHalo = scale == 1 ? 2 * integer : (2 * reducedRadius + 3) * scale
        tileSize = halo < 32 ? 128 : halo < 64 ? 256 : halo < 128 ? 512 : 1024
    }
}
