import Foundation
import CoreGraphics
import CoreImage
import Metal

/// Reconstructed RAW Rendering Engine (IMG-002).
/// Bridges IC_ProcessSettings to the actual GPU rendering pipeline.
public class RawImageEngine {
    
    public static let shared = RawImageEngine()
    private let context: CIContext
    private let proxyCache = ProxyCache()
    
    private init() {
        // In original C1, this would be a Metal-backed context shared with the viewer
        // Setting workingFormat to .RGBAh (16-bit float) to match C1's high-precision pipeline (IMG-002)
        let options: [CIContextOption: Any] = [
            .workingFormat: CIFormat.RGBAh,
            .workingColorSpace: CGColorSpaceCreateDeviceRGB(),
            .cacheIntermediates: false,
            .useSoftwareRenderer: false
        ]
        
        if let device = MTLCreateSystemDefaultDevice() {
            self.context = CIContext(mtlDevice: device, options: options)
        } else {
            self.context = CIContext(options: options)
        }
    }
    
    /// Main entry point for developing a RAW image.
    /// Mimics the behavior of ImageProcessing.framework's development methods.
    public func developImage(at url: URL,
                             with settings: IC_ProcessSettings,
                             isLiveDrag: Bool = false,
                             viewport: CGRect? = nil,
                             quality requestedQuality: IC_ProcessQuality? = nil) -> CIImage? {
        guard let resolvedPipeline = proxyCache.pipeline(for: url, context: context, loader: { [weak self] in
            guard let self = self else { return nil }
            return self.loadSourceImage(from: url)
        }) else {
            return createPlaceholderImage()
        }
        let quality = requestedQuality ?? (isLiveDrag ? .display : .render)
        let output = resolvedPipeline.process(
            settings: settings,
            quality: quality,
            isLiveDrag: isLiveDrag,
            viewport: viewport
        )
        
        // 3. Return CIImage directly to avoid CPU Readback
        return output
    }
    
    /// Encapsulates a persistent CoreImage graph to avoid rebuilding CIFilters during 60fps drag events.
    /// Reconstructed to use a modular OperationChain architecture (C1 Secret Sauce parity).
    final class RenderPipeline {
        let sourceImage: CIImage
        private let context: CIContext
        private let processQueue = DispatchQueue(label: "ImageCore.RenderPipeline.process")
        private let displayChainBuilder = OperationChainBuilder()
        private let renderChainBuilder = OperationChainBuilder()
        private let displayExecutor: TileGPUExecutor
        private let renderExecutor: TileGPUExecutor
        private var lastRenderImage: CIImage?
        private var displayBaseCache: (scale: CGFloat, sourceID: ObjectIdentifier, image: CIImage)?
        
        init(sourceImage: CIImage, context: CIContext) {
            self.sourceImage = sourceImage
            self.context = context
            self.displayExecutor = TileGPUExecutor(context: context)
            self.renderExecutor = TileGPUExecutor(context: context)
        }
        
        func process(
            settings: IC_ProcessSettings,
            quality: IC_ProcessQuality,
            isLiveDrag: Bool,
            viewport: CGRect?
        ) -> CIImage {
            processQueue.sync { () -> CIImage in
                let displayScale = isLiveDrag ? displayScaleFactor(for: viewport) : 1
                let canTile = canTileProcess(settings: settings, quality: quality)
                let chainBuilder = isLiveDrag ? displayChainBuilder : renderChainBuilder
                // Input for the tiling pipeline (already scaled for display if needed)
                let sourceForTiles = displayScale < 1
                    ? sourceImage.transformed(by: CGAffineTransform(scaleX: displayScale, y: displayScale))
                    : sourceImage
                
                let extent = sourceForTiles.extent
                guard !extent.isEmpty, !extent.isNull else { return sourceForTiles }

                let parameters = SImageOperationAllParameters(settings: settings,
                                                              quality: quality,
                                                              isInteractive: isLiveDrag,
                                                              viewport: viewport,
                                                              fullSize: extent.size)
                let chain = chainBuilder.buildChain(parameters)
                let operationKey = operationSignature(for: chain)
                
                let applyChain: (CIImage) -> CIImage = { input in
                    var current = input
                    for operation in chain {
                        current = operation.execute(input: current, settings: settings, parameters: parameters)
                    }
                    return current
                }
                
                let overlap = Int(round(CGFloat(overlapPixels(for: settings)) * displayScale))
                let keyProvider: (TileStage) -> Int = { stage in
                    self.stageCacheKey(for: settings, stage: stage, quality: quality, scale: displayScale, operationKey: operationKey)
                }

                let applyStage: (TileStage, [ImageOperation], CIImage, CGRect) -> CIImage = { stage, chain, input, tileRect in
                    let stageOps = self.operations(for: stage, in: chain)
                    var tileParameters = parameters
                    tileParameters.tileRect = tileRect
                    var current = input
                    for op in stageOps {
                        current = op.execute(input: current, settings: settings, parameters: tileParameters)
                    }
                    return current
                }

                if isLiveDrag || quality == .render {
                    // PERFORMANCE: For viewer rendering (both live and static), we bypass 
                    // the tiling TileGPUExecutor and return the full CIImage graph directly.
                    // This avoids coordinate mismatch bugs ("cut in two") and ensures 
                    // high-fidelity previews.
                    return applyChain(sourceForTiles)
                }

                // Non-interactive Render (Export only path now)
                let finalImage: CIImage
                if canTile {
                    finalImage = renderExecutor.renderTiles(baseImage: nil,
                                                           viewport: nil,
                                                           fullSize: extent.size,
                                                           overlap: overlap,
                                                           settingsKeyProvider: keyProvider,
                                                           quality: quality,
                                                           scale: displayScale,
                                                           operationKey: operationKey,
                                                           sourceImage: sourceForTiles,
                                                           stageProvider: { stage, rect, input in
                        let transform = self.transformForTile(rect: rect, extent: extent.size, settings: settings)
                        let sourceRect = rect.applying(transform)
                        let stageInput = (stage == .precolor) ? sourceForTiles.cropped(to: sourceRect) : input
                        return applyStage(stage, chain, stageInput, rect)
                    })
                } else {
                    let applyChain: (CIImage) -> CIImage = { input in
                        var current = input
                        for operation in chain {
                            current = operation.execute(input: current, settings: settings, parameters: parameters)
                        }
                        return current
                    }
                    let fullProcessed = applyChain(sourceForTiles)
                    finalImage = renderExecutor.render(image: fullProcessed,
                                                       baseImage: nil,
                                                       viewport: nil,
                                                       fullSize: extent.size,
                                                       overlap: overlap,
                                                       cacheKey: keyProvider(.nr),
                                                       quality: quality,
                                                       scale: displayScale,
                                                       operationKey: operationKey)
                }
                
                if !isLiveDrag {
                    lastRenderImage = finalImage
                    displayBaseCache = nil
                }
                return finalImage
            }
        }

        private func operations(for stage: TileStage, in chain: [ImageOperation]) -> [ImageOperation] {
            switch stage {
            case .precolor:
                return chain.filter { 
                    $0 is ExposureOperation || 
                    $0 is WhiteBalanceOperation || 
                    $0 is ICCInputOperation || 
                    $0 is FilmCurveOperation || 
                    $0 is GeometryOperation || 
                    $0 is ColorControlsOperation 
                }
            case .lut:
                return chain.filter { 
                    $0 is ColorLUTOperation || 
                    $0 is ColorGradingOperation || 
                    $0 is HDROperation 
                }
            case .local:
                return chain.filter { $0 is RepairOperation || $0 is LocalAdjustmentsOperation }
            case .nr:
                return chain.filter { 
                    $0 is NoiseReductionOperation || 
                    $0 is SharpenOperation || 
                    $0 is ICCOutputOperation 
                }
            }
        }

        private func canTileProcess(settings: IC_ProcessSettings, quality: IC_ProcessQuality) -> Bool {
            // Re-enabling tiling ONLY for very large renders (Export). 
            // For display/render quality in the viewer, we bypass tiling to avoid coordinate mismatch bugs
            // that cause "colored squares" (IMG-009).
            let hasRepairs = settings.localAdjustments.contains { !$0.repairArrows.isEmpty }
            // Original export tiling carries a pre-clone source cache across tiles.
            // Until that cache is reconstructed, full-frame processing prevents seams.
            return quality == .export && !hasRepairs
        }

        private func transformForTile(rect: CGRect, extent: CGSize, settings: IC_ProcessSettings) -> CGAffineTransform {
            var transform = CGAffineTransform.identity
            if settings.flipHorizontal {
                transform = transform.translatedBy(x: extent.width, y: 0).scaledBy(x: -1, y: 1)
            }
            if settings.flipVertical {
                transform = transform.translatedBy(x: 0, y: extent.height).scaledBy(x: 1, y: -1)
            }
            return transform
        }

        private func pixelViewport(from normalized: CGRect, extent: CGRect) -> CGRect? {
            let clampRect = CGRect(x: 0, y: 0, width: 1, height: 1)
            let clamped = normalized.intersection(clampRect)
            guard !clamped.isNull, clamped.width > 0, clamped.height > 0 else { return nil }
            let x = clamped.origin.x * extent.width
            let y = (CGFloat(1) - clamped.origin.y - clamped.height) * extent.height
            let width = clamped.width * extent.width
            let height = clamped.height * extent.height
            return CGRect(x: x, y: y, width: width, height: height)
        }

        private func overlapPixels(for settings: IC_ProcessSettings) -> Int {
            if settings.sharpening.amount > 0 { return 16 }
            if settings.noiseReduction.luminance > 0 || settings.noiseReduction.color > 0 { return 16 }
            if settings.noiseReduction.singlePixel > 0 || settings.noiseReduction.details > 0 { return 16 }
            if settings.clarity.amount != 0 { return 16 }
            if settings.filmGrain.amount != 0 { return 16 }
            if settings.localAdjustments.contains(where: { $0.settings.clarity.amount != 0 || $0.settings.moire.amount != 0 }) {
                return 16
            }
            return 0
        }
        
        private func operationSignature(for chain: [ImageOperation]) -> Int {
            var hasher = Hasher()
            for operation in chain {
                hasher.combine(ObjectIdentifier(type(of: operation)))
            }
            return hasher.finalize()
        }
        
        private func stageCacheKey(for settings: IC_ProcessSettings,
                                   stage: TileStage,
                                   quality: IC_ProcessQuality,
                                   scale: CGFloat,
                                   operationKey: Int) -> Int {
            var hasher = Hasher()
            hasher.combine(Int(quality.rawValue))
            hasher.combine(Double(scale).bitPattern)
            hasher.combine(operationKey)
            hasher.combine(settings.flipHorizontal)
            hasher.combine(settings.flipVertical)
            
            // precolor dependencies
            hasher.combine(settings.exposure.bitPattern)
            hasher.combine(settings.kelvin.bitPattern)
            hasher.combine(settings.tint.bitPattern)
            if stage == .precolor { return hasher.finalize() }
            
            // lut dependencies (includes precolor)
            hasher.combine(settings.contrast.bitPattern)
            hasher.combine(settings.brightness.bitPattern)
            hasher.combine(settings.saturation.bitPattern)
            hasher.combine(settings.hdr.highlights.bitPattern)
            hasher.combine(settings.hdr.shadows.bitPattern)
            hasher.combine(settings.hdr.whites.bitPattern)
            hasher.combine(settings.hdr.blacks.bitPattern)
            hasher.combine(settings.colorBalance.shadow.hue.bitPattern)
            hasher.combine(settings.colorBalance.shadow.saturation.bitPattern)
            hasher.combine(settings.colorBalance.midtone.hue.bitPattern)
            hasher.combine(settings.colorBalance.midtone.saturation.bitPattern)
            hasher.combine(settings.colorBalance.highlight.hue.bitPattern)
            hasher.combine(settings.colorBalance.highlight.saturation.bitPattern)
            hasher.combine(settings.gradationCurves.curveX.points.count)
            hasher.combine(settings.gradationCurves.curveR.points.count)
            hasher.combine(settings.gradationCurves.curveG.points.count)
            hasher.combine(settings.gradationCurves.curveB.points.count)
            hasher.combine(settings.gradationCurves.curveL.points.count)
            hasher.combine(settings.colorCorrectionList.count)
            if stage == .lut { return hasher.finalize() }
            
            // local dependencies (includes lut)
            hasher.combine(settings.localAdjustments.count)
            for layer in settings.localAdjustments where layer.isVisible && layer.opacity > 0 {
                hasher.combine(layer.opacity.bitPattern)
                hasher.combine(layer.settings.exposure.bitPattern)
                hasher.combine(layer.settings.contrast.bitPattern)
                hasher.combine(layer.settings.brightness.bitPattern)
                hasher.combine(layer.settings.saturation.bitPattern)
                hasher.combine(layer.settings.kelvin.bitPattern)
                hasher.combine(layer.settings.clarity.amount.bitPattern)
                hasher.combine(layer.settings.moire.amount.bitPattern)
                for repair in layer.repairArrows {
                    hasher.combine(repair.source.x.bitPattern)
                    hasher.combine(repair.source.y.bitPattern)
                    hasher.combine(repair.destination.x.bitPattern)
                    hasher.combine(repair.destination.y.bitPattern)
                    hasher.combine(repair.kind.rawValue)
                    hasher.combine(repair.radius.bitPattern)
                    hasher.combine(repair.hardness.bitPattern)
                    hasher.combine(repair.opacity.bitPattern)
                }
                if let mask = layer.maskData {
                    hasher.combine(mask.count)
                    hasher.combine(layer.maskWidth)
                    hasher.combine(layer.maskHeight)
                    // Original mask handles expose a generation token; hashing samples is
                    // the equivalent until opaque handle identity is reconstructed.
                    for sample in mask { hasher.combine(sample.bitPattern) }
                }
            }
            if stage == .local { return hasher.finalize() }
            
            // nr dependencies (includes local)
            hasher.combine(settings.sharpening.amount.bitPattern)
            hasher.combine(settings.sharpening.radius.bitPattern)
            hasher.combine(settings.sharpening.threshold.bitPattern)
            hasher.combine(settings.noiseReduction.luminance.bitPattern)
            hasher.combine(settings.noiseReduction.color.bitPattern)
            hasher.combine(settings.noiseReduction.singlePixel.bitPattern)
            hasher.combine(settings.noiseReduction.details.bitPattern)
            hasher.combine(settings.clarity.amount.bitPattern)
            hasher.combine(settings.filmGrain.amount.bitPattern)
            hasher.combine(settings.filmGrain.size.bitPattern)
            return hasher.finalize()
        }

        private func displayScaleFactor(for viewport: CGRect?) -> CGFloat {
            guard let viewport else { return 1 }
            let clamped = viewport.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !clamped.isNull, clamped.width > 0, clamped.height > 0 else { return 1 }
            let area = clamped.width * clamped.height
            if area >= CGFloat(0.64) { return 0.5 }
            if area >= CGFloat(0.36) { return 0.66 }
            if area >= CGFloat(0.16) { return 0.75 }
            return 1
        }

        private func displayBaseImage(scale: CGFloat) -> CIImage? {
            guard let base = lastRenderImage else { return nil }
            if scale >= 1 { return base }
            let sourceID = ObjectIdentifier(base)
            if let cached = displayBaseCache,
               cached.scale == scale,
               cached.sourceID == sourceID {
                return cached.image
            }
            let scaled = base.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            displayBaseCache = (scale: scale, sourceID: sourceID, image: scaled)
            return scaled
        }
    }
    
    // MARK: - Internal Helpers
    
    private func extractSourceImage(from source: CGImageSource) -> CIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
            kCGImageSourceShouldCache: true
        ]
        for index in 0...1 {
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) {
                print("[Engine] Successfully extracted image at index \(index)")
                return CIImage(cgImage: cgImage)
            }
        }
        return nil
    }
    
    private func loadSourceImage(from url: URL) -> CIImage? {
        print("[Engine] Loading RAW into Proxy Cache: \(url.lastPathComponent)")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            print("[Engine] Failed to create ImageSource for \(url.path)")
            return nil
        }
        guard let extracted = extractSourceImage(from: source) else {
            print("[Engine] Failed to extract source image from \(url.lastPathComponent)")
            return nil
        }
        return extracted
    }
    
    private func createPlaceholderImage() -> CIImage? {
        let color = CIColor(red: 0.2, green: 0.2, blue: 0.2)
        return CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    }
}

// MARK: - Operation Chain Infrastructure

internal protocol ImageOperation {
    func execute(input: CIImage, settings: IC_ProcessSettings, parameters: SImageOperationAllParameters) -> CIImage
}

internal class ExposureOperation: ImageOperation {
    private let filter = CIFilter(name: "CIExposureAdjust")!
    func execute(input: CIImage, settings: IC_ProcessSettings, parameters: SImageOperationAllParameters) -> CIImage {
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(settings.exposure, forKey: kCIInputEVKey)
        return filter.outputImage ?? input
    }
}

internal class WhiteBalanceOperation: ImageOperation {
    private let filter = CIFilter(name: "CITemperatureAndTint")!
    func execute(input: CIImage, settings: IC_ProcessSettings, parameters: SImageOperationAllParameters) -> CIImage {
        filter.setValue(input, forKey: kCIInputImageKey)
        // Neutral point for the filter (reference)
        let neutral = CIVector(x: 6500, y: 0)
        // Target point from settings
        let target = CIVector(x: CGFloat(settings.kelvin), y: CGFloat(settings.tint))
        filter.setValue(neutral, forKey: "inputNeutral")
        filter.setValue(target, forKey: "inputTargetNeutral")
        return filter.outputImage ?? input
    }
}

internal class GeometryOperation: ImageOperation {
    func execute(input: CIImage, settings: IC_ProcessSettings, parameters: SImageOperationAllParameters) -> CIImage {
        var output = input
        let globalSize = parameters.fullSize ?? input.extent.size
        
        if settings.flipHorizontal {
            output = output.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -globalSize.width, y: 0))
        }
        if settings.flipVertical {
            output = output.transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -globalSize.height))
        }
        return output
    }
}

internal class ColorControlsOperation: ImageOperation {
    private let filter = CIFilter(name: "CIColorControls")!
    func execute(input: CIImage, settings: IC_ProcessSettings, parameters: SImageOperationAllParameters) -> CIImage {
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(1.0 + settings.saturation / 100.0, forKey: kCIInputSaturationKey)
        filter.setValue(1.0 + settings.contrast / 50.0, forKey: kCIInputContrastKey)
        filter.setValue(settings.brightness / 100.0, forKey: kCIInputBrightnessKey)
        return filter.outputImage ?? input
    }
}

internal class ColorGradingOperation: ImageOperation {
    private let filter = CIFilter(name: "CIColorMonochrome")!
    func execute(input: CIImage, settings: IC_ProcessSettings, parameters: SImageOperationAllParameters) -> CIImage {
        guard settings.colorBalance != ColorBalanceSettings() && settings.colorBalance.midtone.saturation > 0 else { return input }
        
        let radians = CGFloat(settings.colorBalance.midtone.hue - 90) * .pi / 180.0
        let strength = CGFloat(settings.colorBalance.midtone.saturation / 500.0)
        let color = CIColor(red: 0.5 + cos(radians) * strength, 
                            green: 0.5 + sin(radians) * strength, 
                            blue: 0.5 - 0.5 * strength)
        
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(color, forKey: kCIInputColorKey)
        filter.setValue(strength, forKey: kCIInputIntensityKey)
        return filter.outputImage?.composited(over: input) ?? input
    }
}

internal class LocalAdjustmentsOperation: ImageOperation {
    private let layerBlendFilter = CIFilter(name: "CIBlendWithMask")!
    private let layerExposureFilter = CIFilter(name: "CIExposureAdjust")!
    private let layerColorFilter = CIFilter(name: "CIColorControls")!
    private let layerWhiteBalanceFilter = CIFilter(name: "CITemperatureAndTint")!
    private let layerOpacityFilter = CIFilter(name: "CIColorMatrix")!
    
    func execute(input: CIImage, settings: IC_ProcessSettings, parameters: SImageOperationAllParameters) -> CIImage {
        var output = input
        for layerCfg in settings.localAdjustments where layerCfg.isVisible && layerCfg.opacity > 0 {
            output = applyLayer(layerCfg, to: output, parameters: parameters)
        }
        return output
    }
    
    private func applyLayer(
        _ layer: IC_LocalAdjustCfg,
        to currentImage: CIImage,
        parameters: SImageOperationAllParameters
    ) -> CIImage {
        guard let realData = layer.maskData,
              layer.maskWidth > 0,
              layer.maskHeight > 0,
              layer.maskWidth * layer.maskHeight == realData.count else {
            return currentImage
        }

        var layerAdjusted = currentImage
        let s = layer.settings
        
        if s.exposure != 0 {
            layerExposureFilter.setValue(layerAdjusted, forKey: kCIInputImageKey)
            layerExposureFilter.setValue(s.exposure, forKey: kCIInputEVKey)
            layerAdjusted = layerExposureFilter.outputImage ?? layerAdjusted
        }

        if s.contrast != 0 || s.brightness != 0 || s.saturation != 0 {
            layerColorFilter.setValue(layerAdjusted, forKey: kCIInputImageKey)
            layerColorFilter.setValue(1 + s.contrast / 100, forKey: kCIInputContrastKey)
            layerColorFilter.setValue(s.brightness / 100, forKey: kCIInputBrightnessKey)
            layerColorFilter.setValue(1 + s.saturation / 100, forKey: kCIInputSaturationKey)
            layerAdjusted = layerColorFilter.outputImage ?? layerAdjusted
        }

        if s.kelvin > 0, s.kelvin != 5_000 {
            layerWhiteBalanceFilter.setValue(layerAdjusted, forKey: kCIInputImageKey)
            layerWhiteBalanceFilter.setValue(CIVector(x: CGFloat(s.kelvin), y: 0), forKey: "inputNeutral")
            layerWhiteBalanceFilter.setValue(CIVector(x: 5_000, y: 0), forKey: "inputTargetNeutral")
            layerAdjusted = layerWhiteBalanceFilter.outputImage ?? layerAdjusted
        }

        // TODO: Match the original local-operation set for clarity/structure, moire,
        // HDR, levels/curves, Color Editor and per-layer sharpening. Their values are
        // preserved in settings but require dedicated mask-aware kernels.

        guard var mask = createCIImage(
            from: realData,
            width: layer.maskWidth,
            height: layer.maskHeight,
            imageExtent: CGRect(origin: .zero, size: parameters.fullSize ?? currentImage.extent.size),
            tileRect: parameters.tileRect,
            outputExtent: currentImage.extent
        ) else { return currentImage }
        
        layerBlendFilter.setValue(layerAdjusted, forKey: kCIInputImageKey)
        layerBlendFilter.setValue(currentImage, forKey: kCIInputBackgroundImageKey)
        
        if layer.opacity < 1.0 {
            let opacity = CGFloat(max(0, min(1, layer.opacity)))
            layerOpacityFilter.setValue(mask, forKey: kCIInputImageKey)
            layerOpacityFilter.setValue(CIVector(x: opacity, y: 0, z: 0, w: 0), forKey: "inputRVector")
            layerOpacityFilter.setValue(CIVector(x: 0, y: opacity, z: 0, w: 0), forKey: "inputGVector")
            layerOpacityFilter.setValue(CIVector(x: 0, y: 0, z: opacity, w: 0), forKey: "inputBVector")
            layerOpacityFilter.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
            mask = layerOpacityFilter.outputImage ?? mask
        }
        
        layerBlendFilter.setValue(mask, forKey: kCIInputMaskImageKey)
        return layerBlendFilter.outputImage ?? currentImage
    }
    
    private func createCIImage(
        from maskData: [Float],
        width: Int,
        height: Int,
        imageExtent: CGRect,
        tileRect: CGRect?,
        outputExtent: CGRect
    ) -> CIImage? {
        guard width > 0, height > 0, maskData.count == width * height,
              imageExtent.width > 0, imageExtent.height > 0 else { return nil }
        let data = Data(bytes: maskData, count: maskData.count * MemoryLayout<Float>.size)
        var image = CIImage(
            bitmapData: data,
            bytesPerRow: width * MemoryLayout<Float>.size,
            size: CGSize(width: width, height: height),
            format: .Lf,
            colorSpace: nil
        )
        image = image.transformed(by: CGAffineTransform(
            scaleX: imageExtent.width / CGFloat(width),
            y: imageExtent.height / CGFloat(height)
        ))
        image = image.transformed(by: CGAffineTransform(
            translationX: imageExtent.minX,
            y: imageExtent.minY
        ))

        let sampledRect = tileRect ?? imageExtent
        image = image.cropped(to: sampledRect)
        if sampledRect.origin != outputExtent.origin {
            image = image.transformed(by: CGAffineTransform(
                translationX: outputExtent.minX - sampledRect.minX,
                y: outputExtent.minY - sampledRect.minY
            ))
        }
        return image.cropped(to: outputExtent)
    }
}

internal final class RepairOperation: ImageOperation {
    func execute(
        input: CIImage,
        settings: IC_ProcessSettings,
        parameters: SImageOperationAllParameters
    ) -> CIImage {
        let immutableSource = input
        var output = input
        for layer in settings.localAdjustments where layer.isVisible && layer.opacity > 0 {
            for arrow in layer.repairArrows where arrow.opacity > 0 && arrow.radius > 0 {
                output = apply(
                    arrow,
                    layerOpacity: layer.opacity,
                    sourceImage: immutableSource,
                    destinationImage: output
                )
            }
        }
        return output
    }

    private func apply(
        _ arrow: IC_RepairArrow,
        layerOpacity: Float,
        sourceImage: CIImage,
        destinationImage: CIImage
    ) -> CIImage {
        let extent = destinationImage.extent
        guard !extent.isEmpty else { return destinationImage }
        let source = imagePoint(arrow.source, extent: extent)
        let destination = imagePoint(arrow.destination, extent: extent)
        let radius = max(1, arrow.radius * max(extent.width, extent.height))
        let translatedSource = sourceImage
            .transformed(by: CGAffineTransform(
                translationX: destination.x - source.x,
                y: destination.y - source.y
            ))
            .cropped(to: extent)

        let repairedPatch: CIImage
        switch arrow.kind {
        case .clone:
            repairedPatch = translatedSource
        case .heal:
            let blurRadius = max(1, radius * 0.35)
            let sourceBlur = translatedSource
                .clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blurRadius])
                .cropped(to: extent)
            let destinationBlur = destinationImage
                .clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blurRadius])
                .cropped(to: extent)
            let negativeSourceBlur = sourceBlur.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: -1, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: -1, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: -1, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0)
            ])
            let sourceDetail = translatedSource.applyingFilter("CIAdditionCompositing", parameters: [
                kCIInputBackgroundImageKey: negativeSourceBlur
            ])
            repairedPatch = sourceDetail
                .applyingFilter("CIAdditionCompositing", parameters: [
                    kCIInputBackgroundImageKey: destinationBlur
                ])
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)
                ])
                .applyingFilter("CIColorClamp")
                .cropped(to: extent)
        }

        guard var mask = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(cgPoint: destination),
            "inputRadius0": radius * CGFloat(max(0, min(1, arrow.hardness))),
            "inputRadius1": radius,
            "inputColor0": CIColor.white,
            "inputColor1": CIColor.black
        ])?.outputImage?.cropped(to: extent) else { return destinationImage }

        let opacity = CGFloat(max(0, min(1, arrow.opacity * layerOpacity)))
        if opacity < 1 {
            mask = mask.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: opacity, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: opacity, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: opacity, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
            ])
        }

        return repairedPatch.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: destinationImage,
            kCIInputMaskImageKey: mask
        ]).cropped(to: extent)
    }

    private func imagePoint(_ normalizedPoint: CGPoint, extent: CGRect) -> CGPoint {
        CGPoint(
            x: extent.minX + max(0, min(1, normalizedPoint.x)) * extent.width,
            y: extent.minY + (1 - max(0, min(1, normalizedPoint.y))) * extent.height
        )
    }
}

// MARK: - Dynamic OperationChain Builder

internal final class OperationChainBuilder {
    private let exposure = ExposureOperation()
    private let whiteBalance = WhiteBalanceOperation()
    private let geometry = GeometryOperation()
    private let iccInput = ICCInputOperation()
    private let filmCurve = FilmCurveOperation()
    private let colorControls = ColorControlsOperation()
    private let colorGrading = ColorGradingOperation()
    private let colorLUT = ColorLUTOperation()
    private let hdrOperation = HDROperation()
    private let noiseReduction = NoiseReductionOperation()
    private let sharpen = SharpenOperation()
    private let repairs = RepairOperation()
    private let localAdjustments = LocalAdjustmentsOperation()
    private let iccOutput = ICCOutputOperation()
    
    func buildChain(_ parameters: SImageOperationAllParameters) -> [ImageOperation] {
        let settings = parameters.settings
        var chain: [ImageOperation] = []
        
        if shouldApplyExposure(settings) { chain.append(exposure) }
        if shouldApplyWhiteBalance(settings) { chain.append(whiteBalance) }
        if shouldApplyICCInput(settings) { chain.append(iccInput) }
        if shouldApplyFilmCurve(settings) { chain.append(filmCurve) }
        if shouldApplyGeometry(settings) { chain.append(geometry) }
        if shouldApplyColorControls(settings) { chain.append(colorControls) }
        if shouldApplyHDR(settings) { chain.append(hdrOperation) }
        if shouldApplyColorGrading(settings) { chain.append(colorGrading) }
        if shouldApplyColorLUT(settings) { chain.append(colorLUT) }
        if shouldApplyRepairs(settings) { chain.append(repairs) }
        if shouldApplyLocalAdjustments(settings) { chain.append(localAdjustments) }
        
        if parameters.quality != .display {
            if shouldApplyNoiseReduction(settings) { chain.append(noiseReduction) }
            if shouldApplySharpen(settings) { chain.append(sharpen) }
            if shouldApplyICCOutput(settings) { chain.append(iccOutput) }
        }
        
        return chain
    }
    
    private func shouldApplyExposure(_ settings: IC_ProcessSettings) -> Bool {
        settings.exposure != 0
    }
    
    private func shouldApplyWhiteBalance(_ settings: IC_ProcessSettings) -> Bool {
        settings.kelvin != 5000.0 || settings.tint != 0.0
    }
    
    private func shouldApplyGeometry(_ settings: IC_ProcessSettings) -> Bool {
        settings.flipHorizontal || settings.flipVertical
    }
    
    private func shouldApplyColorControls(_ settings: IC_ProcessSettings) -> Bool {
        settings.saturation != 0 || settings.contrast != 0 || settings.brightness != 0
    }
    
    private func shouldApplyColorGrading(_ settings: IC_ProcessSettings) -> Bool {
        settings.colorBalance != ColorBalanceSettings()
    }
    
    private func shouldApplyColorLUT(_ settings: IC_ProcessSettings) -> Bool {
        if settings.colorBalance != ColorBalanceSettings() { return true }
        if settings.colorCorrectionList.count > 0 { return true }
        if settings.gradationCurves.curveX.count > 1 { return true }
        if settings.gradationCurves.curveL.count > 1 { return true }
        if settings.gradationCurves.curveR.count > 1 { return true }
        if settings.gradationCurves.curveG.count > 1 { return true }
        if settings.gradationCurves.curveB.count > 1 { return true }
        return false
    }
    
    private func shouldApplyICCInput(_ settings: IC_ProcessSettings) -> Bool {
        settings.inputProfileID != nil
    }
    
    private func shouldApplyICCOutput(_ settings: IC_ProcessSettings) -> Bool {
        settings.outputProfileID != nil
    }
    
    private func shouldApplyFilmCurve(_ settings: IC_ProcessSettings) -> Bool {
        settings.toneCurveID.lowercased() != "linear"
    }
    
    private func shouldApplyHDR(_ settings: IC_ProcessSettings) -> Bool {
        settings.hdr.highlights != 0 || settings.hdr.shadows != 0 || settings.hdr.whites != 0 || settings.hdr.blacks != 0
    }

    private func shouldApplyRepairs(_ settings: IC_ProcessSettings) -> Bool {
        settings.localAdjustments.contains {
            $0.isVisible && $0.opacity > 0 && !$0.repairArrows.isEmpty
        }
    }
    
    private func shouldApplyNoiseReduction(_ settings: IC_ProcessSettings) -> Bool {
        settings.noiseReduction.luminance > 0 || settings.noiseReduction.color > 0 || settings.noiseReduction.singlePixel > 0
    }
    
    private func shouldApplySharpen(_ settings: IC_ProcessSettings) -> Bool {
        settings.sharpening.amount > 0
    }
    
    private func shouldApplyLocalAdjustments(_ settings: IC_ProcessSettings) -> Bool {
        settings.localAdjustments.contains { layer in
            guard layer.isVisible, layer.opacity > 0 else { return false }
            if layer.maskData != nil { return true }
            if layer.settings.exposure != 0 { return true }
            if layer.settings.contrast != 0 { return true }
            if layer.settings.brightness != 0 { return true }
            if layer.settings.saturation != 0 { return true }
            if layer.settings.kelvin != 0 { return true }
            if layer.settings.clarity.amount != 0 { return true }
            if layer.settings.moire.amount != 0 { return true }
            return false
        }
    }
}
