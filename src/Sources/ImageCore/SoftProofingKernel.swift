import CoreImage
import Foundation

/// Display round-trip and gamut check reconstructed from `CLKernelICCOut`,
/// `CLKernelICCScreen` and LittleCMS gamut-check symbols in ImageCore 16.7.
public final class SoftProofingOperation: ICImageOperation, ImageOperation {
    public let name = "Soft Proofing"

    private static let gamutWarningKernel = CIColorKernel(source: """
        kernel vec4 markOutOfGamut(__sample source, __sample proofed) {
            float3 difference = abs(source.rgb - proofed.rgb);
            float transformDelta = max(difference.r, max(difference.g, difference.b));
            float sourceOutside = max(
                max(step(1.0001, source.r), step(source.r, -0.0001)),
                max(
                    max(step(1.0001, source.g), step(source.g, -0.0001)),
                    max(step(1.0001, source.b), step(source.b, -0.0001))
                )
            );
            float warning = max(sourceOutside, smoothstep(0.012, 0.045, transformDelta));
            float3 warningColor = vec3(1.0, 0.0, 0.72);
            return vec4(mix(proofed.rgb, warningColor, warning * 0.88), proofed.a);
        }
        """)

    private var isEnabled = false
    private var targetProfileID: String?
    private var showGamutWarning = false

    public init() {}

    public func setParameters(_ parameters: IC_ProcessSettings) {
        isEnabled = parameters.isSoftProofingEnabled
        targetProfileID = parameters.proofingProfileID
        showGamutWarning = parameters.showGamutWarning
    }

    public func execute(input: Any, output: Any) {
        guard let image = input as? CIImage else { return }
        _ = process(image)
    }

    func execute(
        input: CIImage,
        settings: IC_ProcessSettings,
        parameters: SImageOperationAllParameters
    ) -> CIImage {
        setParameters(settings)
        return process(input)
    }

    private func process(_ image: CIImage) -> CIImage {
        guard isEnabled,
              let profileID = targetProfileID,
              let targetSpace = ICCManager.shared.profile(for: profileID)?.colorSpace,
              let encoded = image.matchedFromWorkingSpace(to: targetSpace),
              let proofed = encoded.matchedToWorkingSpace(from: targetSpace) else {
            return image
        }
        guard showGamutWarning, let kernel = Self.gamutWarningKernel else { return proofed }
        // Measured BLOCKED(original parity): the transform engine is embedded
        // Little CMS ("plugin needs Little CMS %d..." / emulate_LCMS strings) with
        // the compiled CImgOpGamutCompression / CLKernelGamutCompression pair; the
        // recipe's rendering intent, black-point compensation and alarm color are
        // not represented in the port's IC_ProcessSettings yet, so ColorSync's
        // default intent and the recovered high-visibility magenta stay the
        // approximation until those fields are modeled.
        return kernel.apply(
            extent: image.extent,
            arguments: [image, proofed]
        )?.cropped(to: image.extent) ?? proofed
    }
}
