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
        develop(at: url, with: settings, isLiveDrag: isLiveDrag, viewport: viewport,
                quality: requestedQuality ?? (isLiveDrag ? .display : .render), requiresFullSource: false)
    }

    func developForExport(at url: URL, with settings: IC_ProcessSettings, requiresFullSource: Bool) -> CIImage? {
        develop(at: url, with: settings, isLiveDrag: false, viewport: nil,
                quality: .export, requiresFullSource: requiresFullSource)
    }

    /// Full-size graph for pixel inspection. Keep Photoshop's region reader
    /// ahead of the generic decoder so a large document stays lazy.
    package func developViewerDetail(at url: URL, with settings: IC_ProcessSettings, viewport: CGRect) -> CIImage? {
        if PhotoshopImageDocument.matchesExtension(url) {
            return developPhotoshopDetail(at: url, with: settings, viewport: viewport)
        }
        return develop(at: url, with: settings, isLiveDrag: false, viewport: viewport,
                       quality: .render, requiresFullSource: true)
    }

    package func developPhotoshopDetail(at url: URL, with settings: IC_ProcessSettings, viewport: CGRect) -> CIImage? {
        guard !settings.lensCorrection.requiresLCC, PhotoshopImageDocument.matchesExtension(url),
              let version = SourceVersion(at: url) else { return nil }
        let usesRawAxes = settings.geometry.nativeCanvasOrientation != nil
        let key = ProxyCache.Key(url: url, usesRawAxes: usesRawAxes, fullSourceVersion: version, usesPhotoshopTiles: true)
        guard let pipeline = proxyCache.pipeline(for: key, context: context, loader: {
            PhotoshopImageDocument.detailImage(at: url, applyOrientation: !usesRawAxes)
        }), SourceVersion(at: url) == version else { return nil }
        return pipeline.process(settings: settings, quality: .render, isLiveDrag: false, viewport: viewport, deferRendering: true)
    }

    private func develop(at url: URL, with settings: IC_ProcessSettings, isLiveDrag: Bool, viewport: CGRect?,
                         quality: IC_ProcessQuality, requiresFullSource: Bool) -> CIImage? {
        let repairs = settings.nativeRepairLayers
        let applySourceOrientation = settings.geometry.nativeCanvasOrientation == nil
        func process(_ pipeline: RenderPipeline) -> CIImage? {
            pipeline.process(settings: settings, quality: quality, isLiveDrag: isLiveDrag, viewport: viewport,
                             deferRendering: requiresFullSource)
        }
        if let version = SourceVersion(at: url),
           let pipeline = cameraSourcePipeline(at: url, version: version, settings: settings,
                                               applySourceOrientation: applySourceOrientation),
           SourceVersion(at: url) == version,
           let image = process(pipeline) {
            return image
        }
        // A proxy or a generic RAW decoder cannot apply sensor-space calibration.
        guard !settings.lensCorrection.requiresLCC else { return nil }
        if !repairs.isEmpty,
           let version = SourceVersion(at: url),
           let pipeline = fullSourcePipeline(at: url, version: version, settings: settings, requiresRAW: true,
                                             requiresHealCoverBasis: repairs.contains { $0.input.requiresHealBasis }),
           repairs.allSatisfy({ repair in
               guard let raster = repair.input.raster else { return false }
               return pipeline.sourceImage.extent.size == CGSize(width: raster.width, height: raster.height)
           }),
           SourceVersion(at: url) == version {
            return process(pipeline)
        }
        let requiresRAW = OriginalImageInput.isPackage(url) || settings.rawWhiteBalance != nil
        if requiresFullSource || requiresRAW {
            guard let version = SourceVersion(at: url),
                  let pipeline = fullSourcePipeline(
                      at: url, version: version, settings: settings, requiresRAW: requiresRAW,
                      applySourceOrientation: applySourceOrientation
                  ),
                  SourceVersion(at: url) == version else { return nil }
            return process(pipeline)
        }
        // A scaled or oriented proxy must never receive raw-grid repair points.
        let previewVersion = PhotoshopImageDocument.matchesExtension(url) ? SourceVersion(at: url) : nil
        let sourceKey = ProxyCache.Key(url: url, usesRawAxes: settings.geometry.nativeCanvasOrientation != nil,
                                       previewSourceVersion: previewVersion)
        guard let resolvedPipeline = proxyCache.pipeline(for: sourceKey, context: context, loader: { [weak self] in
            guard let self = self else { return nil }
            return self.loadSourceImage(from: sourceKey)
        }) else {
            return createPlaceholderImage()
        }
        return process(resolvedPipeline)
    }

    /// Develops the cached camera-RGB frame when the original cannot be read.
    package func developOfflinePreview(at url: URL, rawSize: CGSize, with settings: IC_ProcessSettings,
                                       quality: IC_ProcessQuality, viewport: CGRect?) -> CIImage? {
        guard !settings.lensCorrection.requiresLCC, let version = SourceVersion(at: url),
              let metadata = CaptureOneProxyMetadata.read(at: url),
              rawSize == .zero || metadata.rawSize == rawSize else { return nil }
        let key = ProxyCache.Key(url: url, usesRawAxes: true, fullSourceVersion: version)
        guard let source = proxyCache.pipeline(for: key, context: context, loader: {
            guard let preview = CaptureOneProxy.readFull(at: url, minimumDate: version.modified),
                  CaptureOneProxy.matchesRawSize(preview, metadata.rawSize) else { return nil }
            return Self.cameraRGBImage(preview)
        })?.sourceImage else { return nil }

        guard let (working, processing) = Self.prepareCameraRGB(source, camera: metadata.whiteBalance, settings: settings),
              SourceVersion(at: url) == version else { return nil }
        let oriented = settings.geometry.nativeCanvasOrientation == nil ? working.oriented(forExifOrientation: metadata.orientation) : working
        let pipeline = RenderPipeline(sourceImage: oriented, context: context)
        return pipeline.process(settings: processing, quality: quality, isLiveDrag: quality == .display, viewport: viewport)
    }

    // LensLight is upstream of the RAW output-20 cut (0x1529794, 0x15298f8).
    // Both mask guides and ordinary renders use the unrotated sensor grid.
    static func applyUniformLight(to original: CIImage, lens: IC_LensCorrectionSettings) -> CIImage? {
        guard let model = lens.activeLCCLight else { return original }
        return model.apply(to: original, amount: lens.lccLightFalloffAmount)
    }

    static func prepareCameraRGB(_ original: CIImage, camera: OriginalWhiteBalance,
                                 settings: IC_ProcessSettings) -> (CIImage, IC_ProcessSettings)? {
        guard let gains = camera.sensorGains(for: settings),
              let source = applyUniformLight(to: original, lens: settings.lensCorrection) else { return nil }
        var processing = settings
        processing.rawWhiteBalance = RAWWhiteBalance(target: RAWWhiteBalance.target(from: settings), asShot: nil)
        processing.inputProfileID = nil
        let curveID = CaptureOneFilmCurveID.resourceName(settings.toneCurveID, matching: "CanonEOSR-Auto.fcrv")
        let curve = CaptureOneFilmCurveID.isLinear(curveID) ? nil : CaptureOneColorResources.filmCurve(named: curveID)
        let exposure = exp2(Double(settings.exposure))
        let exposureGains = gains * exposure
        let selection = settings.inputProfileID ?? CaptureOneCameraProfile.eosRDefault
        var working: CIImage?
        if let profile = CaptureOneCameraProfile.colorSpace(named: selection) {
            // The camera's neutral gain and highlight shoulder precede the film curve.
            let cameraGain = exposure * 1.5
            let exposed = CaptureOneCameraProfile.expose(cameraRGB: Self.applyCameraGains(gains, to: source),
                                                         gain: Float(cameraGain))
                ?? Self.applyCameraGains(gains * cameraGain, to: source)
            let curved = curve?.applyMaster(to: exposed)
            working = CaptureOneCameraProfile.convert(cameraRGB: curved ?? exposed, profile: profile)
            if working != nil {
                processing.exposure = 0
                if curved != nil { processing.toneCurveID = "Linear" }
            }
        }
        if working == nil {
            guard let linearSRGB = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { return nil }
            let curved = curve?.applyMaster(to: Self.applyCameraGains(exposureGains, to: source))
            working = Self.offlineLibRawConversion(curved ?? source, gains: curved == nil ? gains : SIMD3(repeating: 1))
                .matchedToWorkingSpace(from: linearSRGB)
            if curved != nil {
                processing.exposure = 0
                processing.toneCurveID = "Linear"
            }
        }
        return working.map { ($0, processing) }
    }

    static func repairCameraRGB(_ source: CIImage, settings: IC_ProcessSettings,
                                preview: NativeRepairSourcePreview? = nil) -> CIImage? {
        let repairs = settings.nativeRepairLayers
        if repairs.isEmpty { return preview == nil ? source : nil }
        let substitution = preview.map { (id: $0.maskID, repair: $0.repair, priorities: $0.priorities) }
        // CloneBlend precedes WhiteBalanceGlobal in the full RAW chain. Heal
        // fits its gains against the same immutable, neutral camera raster.
        return NativeCoverRenderOperation.apply(input: source, repairs: repairs, analysisSource: source,
                                                preview: substitution, usesCameraRGB: true)
    }

    static func applyCameraGains(_ gains: SIMD3<Double>, to source: CIImage) -> CIImage {
        source.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: gains.x, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: gains.y, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: gains.z, w: 0)
        ])
    }

    private static func offlineLibRawConversion(_ source: CIImage, gains: SIMD3<Double>) -> CIImage {
        let vectors = [SIMD3(1.705885053, -0.775012910, 0.069127835),
                       SIMD3(-0.159320176, 1.633560061, -0.474239856),
                       SIMD3(0.000132504, -0.614918649, 1.614786148)].map { row in
            let values = row * gains
            return CIVector(x: values.x, y: values.y, z: values.z, w: 0)
        }
        return source.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": vectors[0], "inputGVector": vectors[1], "inputBVector": vectors[2]
        ])
    }

    private static func cameraRGBImage(_ preview: CaptureOneProxy.RGB16Plane) -> CIImage {
        var rgba = Data(count: preview.width * preview.height * 8)
        rgba.withUnsafeMutableBytes { bytes in
            let pixels = bytes.bindMemory(to: UInt16.self)
            for index in 0..<(preview.width * preview.height) {
                pixels[index * 4] = preview.data[index * 3]
                pixels[index * 4 + 1] = preview.data[index * 3 + 1]
                pixels[index * 4 + 2] = preview.data[index * 3 + 2]
                pixels[index * 4 + 3] = UInt16.max
            }
        }
        return CIImage(bitmapData: rgba, bytesPerRow: preview.width * 8,
                       size: CGSize(width: preview.width, height: preview.height), format: .RGBA16, colorSpace: nil)
    }

    public struct NativeViewerFrame {
        public let image: CIImage
        public let rawCanvas: NativeRawCanvasGeometry
        /// Actual renderer crop in full, bottom-left canvas coordinates.
        public let cropPixelRect: CGRect
        public let sourceURL: URL
        fileprivate let sourceVersion: SourceVersion

        public func isCurrentSource() -> Bool {
            SourceVersion(at: sourceURL) == sourceVersion
        }
    }

    package struct SourceVersion: Hashable {
        package let byteCount: UInt64
        package let modified: Date
        package let fileNumber: UInt64
        package let volume: UInt64

        package init?(at url: URL) {
            guard url.isFileURL,
                  let values = try? FileManager.default.attributesOfItem(atPath: url.path),
                  values[.type] as? FileAttributeType == .typeRegular,
                  let size = values[.size] as? NSNumber, let date = values[.modificationDate] as? Date,
                  let number = values[.systemFileNumber] as? NSNumber,
                  let system = values[.systemNumber] as? NSNumber else { return nil }
            byteCount = size.uint64Value; modified = date
            fileNumber = number.uint64Value; volume = system.uint64Value
        }
    }

    /// An editable frame has provenance from the same full, un-oriented input
    /// grid and operation chain that generated its pixels. It never promotes
    /// a display thumbnail, placeholder or secondary image to a native grid.
    public func developNativeViewerFrame(at url: URL, expectedRawSize: CGSize,
                                         with settings: IC_ProcessSettings) -> NativeViewerFrame? {
        developNativeViewerFrame(at: url, expectedRawSize: expectedRawSize, with: settings, preview: nil)
    }

    /// Uses the normal Viewer pose and adjustments but a transient mode-1
    /// Cover input. Export and regular Viewer settings never carry it.
    package func developNativeRepairPreview(_ preview: NativeRepairSourcePreview, from base: NativeViewerFrame,
                                            with settings: IC_ProcessSettings) -> NativeViewerFrame? {
        guard base.isCurrentSource(),
              let rendered = developNativeViewerFrame(at: base.sourceURL, expectedRawSize: base.rawCanvas.rawSize,
                with: settings, preview: preview),
              rendered.sourceVersion == base.sourceVersion, rendered.rawCanvas == base.rawCanvas,
              rendered.cropPixelRect == base.cropPixelRect, rendered.image.extent == base.image.extent else { return nil }
        return rendered
    }

    private func developNativeViewerFrame(at url: URL, expectedRawSize: CGSize, with settings: IC_ProcessSettings,
                                          preview: NativeRepairSourcePreview?) -> NativeViewerFrame? {
        let geometry = settings.geometry
        let orientation = geometry.nativeCanvasOrientation
        let values = [geometry.keystoneTiltX, geometry.keystoneTiltY, geometry.keystoneAmount,
                      geometry.keystoneAspect, geometry.keystoneSkew]
        guard let w = Int(exactly: expectedRawSize.width), let h = Int(exactly: expectedRawSize.height),
              values.allSatisfy(\.isFinite),
              !ICGeometryMapping.hasEffectiveKeystone(
                tiltX: Double(geometry.keystoneTiltX), tiltY: Double(geometry.keystoneTiltY),
                amount: Double(geometry.keystoneAmount), aspect: Double(geometry.keystoneAspect),
                skew: Double(geometry.keystoneSkew)),
              orientation != nil || (geometry.rotation == 0 && !settings.flipHorizontal && !settings.flipVertical),
              let rawCanvas = NativeRawCanvasGeometry(rawWidth: w, rawHeight: h,
                                                      rotation: orientation?.rotation ?? 0,
                                                      flip: orientation?.flip ?? .none,
                                                      profile: settings.lensCorrection.distortionProfile,
                                                      distortion: settings.lensCorrection.distortion,
                                                      hideDistortedAreas: settings.lensCorrection.hideDistortedAreas),
              let version = SourceVersion(at: url) else { return nil }
        let repairs = settings.nativeRepairLayers
        let cameraPipeline = cameraSourcePipeline(at: url, version: version, settings: settings, applySourceOrientation: false)
        guard cameraPipeline != nil || !settings.lensCorrection.requiresLCC else { return nil }
        let repairPipeline = repairs.isEmpty ? nil : cameraPipeline ??
            fullSourcePipeline(at: url, version: version, settings: settings, requiresRAW: true,
                               requiresHealCoverBasis: repairs.contains { $0.input.requiresHealBasis })
        let pipeline: RenderPipeline?
        if let preview {
            // The preview's owned layer must still be part of the persisted
            // stack; the transient mode-1 input substitutes only that layer.
            guard let owned = repairs.first(where: { $0.owner == preview.maskID }),
                  owned.input.requiresHealBasis == preview.repair.requiresHealBasis,
                  let repairPipeline, let raster = preview.repair.raster,
                  CGSize(width: raster.width, height: raster.height) == expectedRawSize else { return nil }
            pipeline = repairPipeline
        } else {
            pipeline = repairPipeline ?? cameraPipeline ??
                fullSourcePipeline(at: url, version: version, settings: settings, requiresRAW: false)
        }
        guard let pipeline,
            pipeline.sourceImage.extent == CGRect(origin: .zero, size: expectedRawSize),
            let frame = pipeline.processNativeViewerFrame(settings: settings, preview: preview),
            SourceVersion(at: url) == version else { return nil }
        // The neutral camera axes ignore sensor pitch. Distortion curves
        // instead use the profile's physical radius (lens_distortion.md).
        // The decode grid for camera-specific DNGs
        // is the DefaultCropSize, which ImageIO reports identically to the
        // original engine (288x232 for the crop fixture). An inset ActiveArea
        // is rejected by the original for unknown cameras - parked.
        return NativeViewerFrame(image: frame.image, rawCanvas: rawCanvas,
                                 cropPixelRect: frame.crop, sourceURL: url, sourceVersion: version)
    }

    private func cameraSourcePipeline(at url: URL, version: SourceVersion, settings: IC_ProcessSettings,
                                      applySourceOrientation: Bool) -> RenderPipeline? {
        let selection = settings.inputProfileID ?? CaptureOneCameraProfile.eosRDefault
        if settings.lensCorrection.requiresLCC && !settings.lensCorrection.hasLCCCalibration { return nil }
        guard url.pathExtension.lowercased() == "cr3" || OriginalImageInput.isPackage(url),
              selection.hasPrefix("CanonEOSR-"),
              CaptureOneCameraProfile.colorSpace(named: selection) != nil else { return nil }

        let requiresUpright = !applySourceOrientation && settings.geometry.nativeCanvasOrientation == nil
        let key = ProxyCache.Key(url: url, usesRawAxes: !applySourceOrientation, fullSourceVersion: version,
                                 requiresUprightEXIF: requiresUpright, usesCameraRGB: true,
                                 lccColorCast: settings.lensCorrection.lccColorCast,
                                 lccDust: settings.lensCorrection.activeLCCDust)
        return proxyCache.pipeline(for: key) {
            guard let input = try? OriginalImageInput(at: url), input.extensionHint.lowercased() == "cr3",
                  let camera = OriginalWhiteBalance(original: input), let source = input.imageSource(),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
            let orientationValue = (properties[kCGImagePropertyOrientation] as? NSNumber)?.int32Value ?? 1
            guard !requiresUpright || orientationValue == 1,
                  let decoded = input.eosRCameraRGB(lcc: key.lccColorCast, dust: key.lccDust) else { return nil }
            return RenderPipeline(sourceImage: decoded, context: context, hasFullRawSource: true, hasHealCoverBasis: true,
                                  camera: camera, cameraExifOrientation: applySourceOrientation ? orientationValue : 1)
        }
    }

    private func fullSourcePipeline(at url: URL, version: SourceVersion, settings: IC_ProcessSettings,
                                    requiresRAW: Bool, requiresHealCoverBasis: Bool = false,
                                    applySourceOrientation: Bool = false) -> RenderPipeline? {
        let key = ProxyCache.Key(url: url, usesRawAxes: !applySourceOrientation, fullSourceVersion: version,
                                 requiresUprightEXIF: !applySourceOrientation && settings.geometry.nativeCanvasOrientation == nil,
                                 requiresRAW: requiresRAW || settings.rawWhiteBalance != nil,
                                 requiresHealCoverBasis: requiresHealCoverBasis, whiteBalance: settings.rawWhiteBalance)
        return proxyCache.pipeline(for: key, context: context, loader: {
            guard let source = try? FullResolutionImageSource.loadWithMetadata(from: url, whiteBalance: key.whiteBalance),
                  !key.requiresRAW || source.isRAW,
                  !key.requiresHealCoverBasis || source.hasLinearSRGBCoverBasis,
                  !key.requiresUprightEXIF || source.exifOrientation == .up else { return nil }
            return applySourceOrientation
                ? source.image.oriented(forExifOrientation: Int32(source.exifOrientation.rawValue))
                : source.image
        })
    }

    /// Materializes a developed image for consumers such as Match Look inference.
    public func makeCGImage(from image: CIImage) -> CGImage? {
        guard !image.extent.isEmpty, !image.extent.isInfinite, !image.extent.isNull else { return nil }
        return context.createCGImage(image, from: image.extent)
    }
    
    /// Encapsulates a persistent CoreImage graph to avoid rebuilding CIFilters during 60fps drag events.
    /// Reconstructed to use a modular OperationChain architecture (C1 Secret Sauce parity).
    final class RenderPipeline {
        let sourceImage: CIImage
        private let context: CIContext
        private let hasFullRawSource: Bool
        private let hasHealCoverBasis: Bool
        private let camera: OriginalWhiteBalance?
        private let cameraExifOrientation: Int32
        private let processQueue = DispatchQueue(label: "ImageCore.RenderPipeline.process")
        private let displayChainBuilder = OperationChainBuilder()
        private let renderChainBuilder = OperationChainBuilder()
        private let displayExecutor: TileGPUExecutor
        private let renderExecutor: TileGPUExecutor
        private var lastRenderImage: CIImage?
        private var displayBaseCache: (scale: CGFloat, sourceID: ObjectIdentifier, image: CIImage)?
        
        init(sourceImage: CIImage, context: CIContext, hasFullRawSource: Bool = false,
             hasHealCoverBasis: Bool = false, camera: OriginalWhiteBalance? = nil, cameraExifOrientation: Int32 = 1) {
            self.sourceImage = sourceImage
            self.context = context
            self.hasFullRawSource = hasFullRawSource
            self.hasHealCoverBasis = hasHealCoverBasis
            self.camera = camera
            self.cameraExifOrientation = cameraExifOrientation
            self.displayExecutor = TileGPUExecutor(context: context)
            self.renderExecutor = TileGPUExecutor(context: context)
        }

        func processNativeViewerFrame(settings: IC_ProcessSettings,
                                      preview: NativeRepairSourcePreview? = nil) -> (image: CIImage, crop: CGRect)? {
            if let preview {
                // Reuse the immutable decode, not the final render queue,
                // cached CIFilters or GPU tile executors.
                guard canRenderNativeRepair(settings) else { return nil }
                return viewerFrame(settings: settings, builder: OperationChainBuilder(), preview: preview)
            }
            return processQueue.sync { viewerFrame(settings: settings, builder: renderChainBuilder, preview: nil) }
        }

        private func viewerFrame(settings: IC_ProcessSettings, builder: OperationChainBuilder,
                                 preview: NativeRepairSourcePreview?) -> (image: CIImage, crop: CGRect)? {
            guard let (source, settings) = prepareSource(settings: settings, preview: preview) else { return nil }
            let extent = source.extent
            var parameters = SImageOperationAllParameters(settings: settings, quality: .render,
                isInteractive: false, viewport: nil, fullSize: extent.size, destination: .normal)
            parameters.nativeRepairSource = camera == nil && canRenderNativeRepair(settings) ? sourceImage : nil
            let chain = builder.buildChain(parameters)
            var current = source
            var crop = extent
            var appliedPreview = camera != nil && preview != nil
            for operation in chain {
                if operation is GeometryOperation {
                    // Capture the crop actually used by the renderer, once.
                    let mapping = ICGeometryMapping(sourceSize: current.extent.size, settings: settings)
                    current = mapping.apply(to: current)
                    crop = mapping.cropPixelRect
                } else if operation is NativeCoverRenderOperation, let preview {
                    guard let image = NativeCoverRenderOperation.apply(input: current,
                              repairs: settings.nativeRepairLayers, analysisSource: sourceImage,
                              preview: (id: preview.maskID, repair: preview.repair,
                                        priorities: preview.priorities)),
                          image.extent == current.extent else { return nil }
                    current = image
                    appliedPreview = true
                } else {
                    let before = current.extent
                    current = operation.execute(input: current, settings: settings, parameters: parameters)
                    guard before == current.extent else { return nil }
                }
            }
            guard preview == nil || appliedPreview, !crop.isEmpty,
                  current.extent == CGRect(origin: .zero, size: crop.size) else { return nil }
            return (current, crop)
        }
        
        func process(
            settings: IC_ProcessSettings,
            quality: IC_ProcessQuality,
            isLiveDrag: Bool,
            viewport: CGRect?,
            destination: IC_RenderDestination = .normal,
            deferRendering: Bool = false
        ) -> CIImage? {
            processQueue.sync { () -> CIImage? in
                // Guide destinations use the original source-grid/profile/global
                // overrides, not viewer/export settings. Readback performs their
                // single fixed-profile conversion, outside this operation chain.
                let requestedSettings = destination.isMaskGuide
                    ? MaskRefineGuideRenderer.guideSettings(from: settings) : settings
                let lens = requestedSettings.lensCorrection
                guard lens.distortion == 0 || (lens.distortionProfile != nil && (1...100).contains(lens.distortion)),
                      let (source, settings) = prepareSource(settings: requestedSettings, isGuide: destination.isMaskGuide) else { return nil }
                let nativeRepair = !destination.isMaskGuide && canRenderNativeRepair(settings)
                let displayScale = isLiveDrag && !nativeRepair ? displayScaleFactor(for: viewport) : 1
                // The PSB writer renders regions from this graph without a full-frame Metal texture.
                let canTile = !deferRendering && canTileProcess(settings: settings, quality: quality)
                let chainBuilder = isLiveDrag ? displayChainBuilder : renderChainBuilder
                // Input for the tiling pipeline (already scaled for display if needed)
                let sourceForTiles = displayScale < 1
                    ? source.transformed(by: CGAffineTransform(scaleX: displayScale, y: displayScale))
                    : source
                
                let extent = sourceForTiles.extent
                guard !extent.isEmpty, !extent.isNull else { return sourceForTiles }

                var parameters = SImageOperationAllParameters(settings: settings,
                                                              quality: quality,
                                                              isInteractive: isLiveDrag,
                                                              viewport: viewport,
                                                              fullSize: extent.size,
                                                              destination: destination)
                parameters.nativeRepairSource = nativeRepair && camera == nil ? sourceImage : nil
                let chain = chainBuilder.buildChain(parameters)
                let operationKey = operationSignature(for: chain, destination: destination)
                // Without a detail pass, Core Image may merge the final
                // color conversion into a single eye mask but round to
                // RGBAh first for two eyes or a convolution. Give both
                // the neutral and adjusted camera graph the same boundary.
                // Guides and split tone have their own precision contracts.
                let separateReadback = camera != nil && !destination.isMaskGuide && !nativeRepair
                    && !settings.blackAndWhite.hasSplitTone
                    && !chain.contains { $0 is NoiseReductionOperation || $0 is SharpenOperation }
                
                let applyChain: (CIImage) -> CIImage = { input in
                    var current = input
                    for operation in chain {
                        current = operation.execute(input: current, settings: settings, parameters: parameters)
                    }
                    return separateReadback ? current.insertingIntermediate(cache: false) : current
                }
                
                let overlap = Int(round(CGFloat(overlapPixels(for: settings)) * displayScale))
                let keyProvider: (TileStage) -> Int = { stage in
                    self.stageCacheKey(for: requestedSettings, stage: stage, quality: quality,
                                       scale: displayScale, operationKey: operationKey)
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

                // Keep the 16-bit split-tone lookup lazy through final readback.
                // TileGPUExecutor stores intermediate textures in rgba16Float.
                if isLiveDrag || quality == .render || nativeRepair || settings.blackAndWhite.hasSplitTone
                    || (quality == .export && !canTile) {
                    // Export geometry can change the output extent. Let the
                    // writer read the full processed graph when the source-grid
                    // tiles cannot represent that geometry or the repair input.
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

        private func prepareSource(settings: IC_ProcessSettings, preview: NativeRepairSourcePreview? = nil, isGuide: Bool = false)
            -> (CIImage, IC_ProcessSettings)? {
            guard let camera else { return (sourceImage, settings) }
            guard let repaired = RawImageEngine.repairCameraRGB(sourceImage, settings: settings, preview: preview),
                  let (working, remaining) = RawImageEngine.prepareCameraRGB(repaired, camera: camera, settings: settings)
            else { return nil }
            let oriented = cameraExifOrientation == 1 ? working : working.oriented(forExifOrientation: cameraExifOrientation)
            // A mask consumes the same converted camera image twice. Letting
            // Core Image fuse that conversion into different downstream filters
            // changes even unmasked pixels when the first mask is enabled.
            // Keep the boundary identical on both sides of that edit.
            return (isGuide ? oriented : oriented.insertingIntermediate(cache: false), remaining)
        }

        private func canRenderNativeRepair(_ settings: IC_ProcessSettings) -> Bool {
            let repairs = settings.nativeRepairLayers
            guard hasFullRawSource, !repairs.isEmpty else { return false }
            guard !repairs.contains(where: { $0.input.requiresHealBasis }) || hasHealCoverBasis else { return false }
            return repairs.allSatisfy { repair in
                guard let raster = repair.input.raster else { return false }
                return sourceImage.extent == CGRect(x: 0, y: 0, width: raster.width, height: raster.height)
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
                    $0 is BlackAndWhiteOperation ||
                    $0 is HDROperation 
                }
            case .local:
                return chain.filter { $0 is RepairOperation || $0 is LocalAdjustmentsOperation }
            case .nr:
                return chain.filter { 
                    $0 is NoiseReductionOperation || 
                    $0 is SharpenOperation || 
                    $0 is ICCOutputOperation ||
                    $0 is SoftProofingOperation
                }
            }
        }

        private func canTileProcess(settings: IC_ProcessSettings, quality: IC_ProcessQuality) -> Bool {
            // Re-enabling tiling ONLY for very large renders (Export). 
            // For display/render quality in the viewer, we bypass tiling to avoid coordinate mismatch bugs
            // that cause "colored squares" (IMG-009).
            let hasRepairs = settings.localAdjustments.contains { !$0.repairArrows.isEmpty }
            let hasGeometry = settings.lensCorrection.distortion != 0
                || ICGeometryMapping.hasEffectiveOrientation(settings)
                || ICGeometryMapping.hasEffectiveCrop(settings.geometry.cropRect)
                || ICGeometryMapping.hasEffectiveKeystone(
                    tiltX: Double(settings.geometry.keystoneTiltX),
                    tiltY: Double(settings.geometry.keystoneTiltY),
                    amount: Double(settings.geometry.keystoneAmount),
                    aspect: Double(settings.geometry.keystoneAspect),
                    skew: Double(settings.geometry.keystoneSkew)
                )
            // Original export tiling carries a pre-clone source cache across tiles.
            // Its geometry stage also maps output tiles back through crop, rotation and
            // keystone. Until that tile transform is reconstructed, use the full frame.
            // Camera ICC conversion stays in the lazy Core Image graph until
            // the writer applies the requested output profile.
            return camera == nil && quality == .export && !hasRepairs && !hasGeometry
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
        
        func operationSignature(for chain: [ImageOperation], destination: IC_RenderDestination = .normal) -> Int {
            var hasher = Hasher()
            hasher.combine(destination.rawValue)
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
            hasher.combine(settings.lensCorrection.distortionProfile)
            hasher.combine(settings.lensCorrection.distortion.bitPattern)
            hasher.combine(settings.lensCorrection.hideDistortedAreas)
            hasher.combine(settings.lensCorrection.lccColorCast)
            hasher.combine(settings.lensCorrection.activeLCCDust)
            if let light = settings.lensCorrection.activeLCCLight {
                hasher.combine(light)
                hasher.combine(settings.lensCorrection.lccLightFalloffAmount.bitPattern)
            }
            hasher.combine(settings.flipHorizontal)
            hasher.combine(settings.flipVertical)
            hasher.combine(settings.geometry.rotation.bitPattern)
            hasher.combine(settings.geometry.nativeCanvasOrientation?.rotation.bitPattern)
            hasher.combine(settings.geometry.nativeCanvasOrientation?.flip.rawValue)
            hasher.combine(Double(settings.geometry.cropRect.minX).bitPattern)
            hasher.combine(Double(settings.geometry.cropRect.minY).bitPattern)
            hasher.combine(Double(settings.geometry.cropRect.width).bitPattern)
            hasher.combine(Double(settings.geometry.cropRect.height).bitPattern)
            hasher.combine(settings.geometry.keystoneTiltX.bitPattern)
            hasher.combine(settings.geometry.keystoneTiltY.bitPattern)
            hasher.combine(settings.geometry.keystoneAmount.bitPattern)
            hasher.combine(settings.geometry.keystoneAspect.bitPattern)
            hasher.combine(settings.geometry.keystoneSkew.bitPattern)
            hasher.combine(settings.geometry.keystoneFocalLength.bitPattern)
            
            // precolor dependencies
            hasher.combine(settings.exposure.bitPattern)
            hasher.combine(settings.kelvin.bitPattern)
            hasher.combine(settings.tint.bitPattern)
            hasher.combine(settings.rawWhiteBalance)
            hasher.combine(settings.inputProfileID)
            hasher.combine(settings.toneCurveID)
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
            for curve in [
                settings.gradationCurves.curveX,
                settings.gradationCurves.curveR,
                settings.gradationCurves.curveG,
                settings.gradationCurves.curveB,
                settings.gradationCurves.curveL
            ] {
                hasher.combine(curve.count)
                for point in curve.points.prefix(Int(max(0, curve.count))) {
                    hasher.combine(point.x.bitPattern)
                    hasher.combine(point.y.bitPattern)
                }
            }
            for levels in [
                settings.levels.levelsRGB,
                settings.levels.levelsR,
                settings.levels.levelsG,
                settings.levels.levelsB
            ] {
                hasher.combine(levels.shadow.bitPattern)
                hasher.combine(levels.highlight.bitPattern)
                hasher.combine(levels.midtone.bitPattern)
                hasher.combine(levels.targetShadow.bitPattern)
                hasher.combine(levels.targetHighlight.bitPattern)
            }
            hasher.combine(settings.colorCorrectionList.count)
            for correction in settings.colorCorrectionList.corrections.prefix(Int(settings.colorCorrectionList.count)) {
                hasher.combine(correction.id)
                hasher.combine(correction.hueRotation.bitPattern)
                hasher.combine(correction.saturationChange.bitPattern)
                hasher.combine(correction.lightnessChange.bitPattern)
            }
            hasher.combine(settings.blackAndWhite.enabled)
            hasher.combine(settings.blackAndWhite.red.bitPattern)
            hasher.combine(settings.blackAndWhite.yellow.bitPattern)
            hasher.combine(settings.blackAndWhite.green.bitPattern)
            hasher.combine(settings.blackAndWhite.cyan.bitPattern)
            hasher.combine(settings.blackAndWhite.blue.bitPattern)
            hasher.combine(settings.blackAndWhite.magenta.bitPattern)
            if settings.blackAndWhite.enabled {
                hasher.combine(settings.blackAndWhite.splitToneShadowHue.bitPattern)
                hasher.combine(settings.blackAndWhite.splitToneShadowSaturation.bitPattern)
                hasher.combine(settings.blackAndWhite.splitToneHighlightHue.bitPattern)
                hasher.combine(settings.blackAndWhite.splitToneHighlightSaturation.bitPattern)
            }
            if stage == .lut { return hasher.finalize() }
            
            // local dependencies (includes lut)
            hasher.combine(settings.localAdjustments.count)
            hasher.combine(settings.portraitAdjustments.count)
            for layer in settings.renderAdjustments where layer.isVisible && layer.opacity > 0 {
                hasher.combine(layer.opacity.bitPattern)
                hasher.combine(layer.settings.exposure.bitPattern)
                hasher.combine(layer.settings.contrast.bitPattern)
                hasher.combine(layer.settings.brightness.bitPattern)
                hasher.combine(layer.settings.saturation.bitPattern)
                hasher.combine(layer.settings.kelvin.bitPattern)
                hasher.combine(layer.settings.tint.bitPattern)
                hasher.combine(layer.settings.clarity.amount.bitPattern)
                hasher.combine(layer.settings.clarity.structureAmount.bitPattern)
                hasher.combine(layer.settings.clarity.clarityMethod)
                hasher.combine(layer.settings.moire.amount.bitPattern)
                hasher.combine(layer.settings.moire.type)
                hasher.combine(layer.settings.hdr.highlights.bitPattern)
                hasher.combine(layer.settings.hdr.shadows.bitPattern)
                hasher.combine(layer.settings.hdr.whites.bitPattern)
                hasher.combine(layer.settings.hdr.blacks.bitPattern)
                hasher.combine(layer.settings.dehazeAmount.bitPattern)
                hasher.combine(layer.settings.dehazeShadowHue.bitPattern)
                hasher.combine(layer.settings.sharpening.amount.bitPattern)
                hasher.combine(layer.settings.sharpening.radius.bitPattern)
                hasher.combine(layer.settings.sharpening.threshold.bitPattern)
                hasher.combine(layer.settings.sharpening.haloControl.bitPattern)
                let retouching = layer.settings.retouching
                hasher.combine(retouching.layerOpacity.bitPattern)
                hasher.combine(retouching.faces)
                hasher.combine(retouching.includeNeckInSkinEvening)
                hasher.combine(retouching.includeNeckInBlemishRemoval)
                hasher.combine(retouching.blemishRemovalAmount.bitPattern)
                hasher.combine(retouching.darkCirclesReductionAmount.bitPattern)
                hasher.combine(retouching.faceSculptingContouring.bitPattern)
                hasher.combine(retouching.skinEveningAmount.bitPattern)
                hasher.combine(retouching.skinEveningTexture.bitPattern)
                hasher.combine(retouching.teethWhiteningBrightness.bitPattern)
                hasher.combine(retouching.teethWhiteningDesaturation.bitPattern)
                hasher.combine(retouching.eyeBrightLeftIrisAmount.bitPattern)
                hasher.combine(retouching.eyeBrightLeftScleraAmount.bitPattern)
                hasher.combine(retouching.eyeBrightRightIrisAmount.bitPattern)
                hasher.combine(retouching.eyeBrightRightScleraAmount.bitPattern)
                hasher.combine(retouching.eyeBrightBothIrisAmount.bitPattern)
                hasher.combine(retouching.eyeBrightBothScleraAmount.bitPattern)
                // The variant-owned protection raster rides the cache key:
                // two strokes that differ only in coverage must not collide.
                // The fold keeps the hash cheap on the raw grid - the sample
                // count, its coverage total, and the stroke head.
                if let protection = retouching.blemishProtectionMask {
                    hasher.combine(protection.width)
                    hasher.combine(protection.height)
                    hasher.combine(protection.samples.count)
                    var coverageTotal: Float = 0
                    for sample in protection.samples { coverageTotal += sample }
                    hasher.combine(coverageTotal.bitPattern)
                    for sample in protection.samples.prefix(64) {
                        hasher.combine(sample.bitPattern)
                    }
                } else {
                    hasher.combine(0)
                }
                for balance in [
                    layer.settings.colorBalance.master,
                    layer.settings.colorBalance.shadow,
                    layer.settings.colorBalance.midtone,
                    layer.settings.colorBalance.highlight
                ] {
                    hasher.combine(balance.hue.bitPattern)
                    hasher.combine(balance.saturation.bitPattern)
                    hasher.combine(balance.brightness.bitPattern)
                }
                for levels in [
                    layer.settings.levels.levelsRGB,
                    layer.settings.levels.levelsR,
                    layer.settings.levels.levelsG,
                    layer.settings.levels.levelsB
                ] {
                    hasher.combine(levels.shadow.bitPattern)
                    hasher.combine(levels.highlight.bitPattern)
                    hasher.combine(levels.midtone.bitPattern)
                    hasher.combine(levels.targetShadow.bitPattern)
                    hasher.combine(levels.targetHighlight.bitPattern)
                }
                for curve in [
                    layer.settings.gradationCurves.curveX,
                    layer.settings.gradationCurves.curveR,
                    layer.settings.gradationCurves.curveG,
                    layer.settings.gradationCurves.curveB,
                    layer.settings.gradationCurves.curveL
                ] {
                    hasher.combine(curve.count)
                    for point in curve.points.prefix(Int(max(0, curve.count))) {
                        hasher.combine(point.x.bitPattern)
                        hasher.combine(point.y.bitPattern)
                    }
                }
                hasher.combine(layer.settings.colorCorrectionList.count)
                for correction in layer.settings.colorCorrectionList.corrections.prefix(Int(layer.settings.colorCorrectionList.count)) {
                    hasher.combine(correction.id)
                    hasher.combine(correction.hueRotation.bitPattern)
                    hasher.combine(correction.saturationChange.bitPattern)
                    hasher.combine(correction.lightnessChange.bitPattern)
                }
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
                    hasher.combine(layer.portraitPlacement)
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
            hasher.combine(settings.outputProfileID)
            hasher.combine(settings.isSoftProofingEnabled)
            hasher.combine(settings.proofingProfileID)
            hasher.combine(settings.showGamutWarning)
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
    
    private func extractSourceImage(from source: CGImageSource, usesRawAxes: Bool) -> CIImage? {
        // Saved rotation/crop use un-oriented raw axes. ImageIO's EXIF
        // transform belongs only to the compatibility path. TODO(original
        // proxy parity): prove source index, full-grid alignment and any
        // separate camera orientation composition before enabling raw edits.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: !usesRawAxes,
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
    
    private func loadSourceImage(from key: ProxyCache.Key) -> CIImage? {
        let url = key.url
        print("[Engine] Loading RAW into Proxy Cache: \(url.lastPathComponent)")
        guard let source = OriginalImageInput.imageSource(at: url) else {
            print("[Engine] Failed to create ImageSource for \(url.path)")
            return nil
        }
        guard let extracted = extractSourceImage(from: source, usesRawAxes: key.usesRawAxes) else {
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
        let mapping = ICGeometryMapping(sourceSize: input.extent.size, settings: settings)
        // Measured BLOCKED(original parity): the native keystone kernels exist and
        // are measured - IC_KeystoneGet 0x11d36e0 / IC_KeystoneSet 0x11d3780,
        // IC_KeystoneParallelize1 0x11d3188 / Parallelize2 0x11d32e8 /
        // IC_KeystoneStraighten 0x11d344c, plus ICP_GetAutoKeystoneLines 0x11c90e4 -
        // but the projection coefficients are compiled inside the C kernels, so the
        // reconstructed pinhole constants stay the port's approximation.
        return mapping.apply(to: input)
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

internal final class BlackAndWhiteOperation: ImageOperation {
    private let lock = NSLock()
    private var lastTable: (curve: SplitTone, image: CIImage)?

    private func table(for curve: SplitTone) -> CIImage {
        lock.lock()
        defer { lock.unlock() }
        if let lastTable, lastTable.curve == curve { return lastTable.image }
        let image = curve.lookupImage()
        lastTable = (curve, image)
        return image
    }

    private static let linear = CGColorSpace(name: CGColorSpace.linearSRGB)
    private static let splitKernel = CIKernel(source: """
        kernel vec4 splitTone(sampler gray, sampler table) {
            vec4 source = sample(gray, samplerCoord(gray));
            float y = clamp(unpremultiply(source).r, 0.0, 1.0);
            float level = floor(y * 65535.0 + 0.5);
            float row = floor(level / 256.0);
            // Bitmap rows start at the top. Core Image coordinates start at the bottom.
            vec2 position = vec2(level - row * 256.0, 255.0 - row) + vec2(0.5);
            vec3 tint = sample(table, samplerTransform(table, position)).rgb;
            return premultiply(vec4(tint, source.a));
        }
        """)

    private let kernel = CIColorKernel(source: """
        kernel vec4 captureOneBlackAndWhite(
            __sample pixel,
            float red, float yellow, float green,
            float cyan, float blue, float magenta
        ) {
            float maximum = max(pixel.r, max(pixel.g, pixel.b));
            float minimum = min(pixel.r, min(pixel.g, pixel.b));
            float chroma = maximum - minimum;
            float hue = 0.0;
            if (chroma > 0.00001) {
                if (maximum == pixel.r) {
                    hue = mod((pixel.g - pixel.b) / chroma, 6.0);
                } else if (maximum == pixel.g) {
                    hue = ((pixel.b - pixel.r) / chroma) + 2.0;
                } else {
                    hue = ((pixel.r - pixel.g) / chroma) + 4.0;
                }
                hue = hue / 6.0;
                if (hue < 0.0) { hue += 1.0; }
            }
            float sector = hue * 6.0;
            float sensitivity = red;
            if (sector < 1.0) sensitivity = mix(red, yellow, sector);
            else if (sector < 2.0) sensitivity = mix(yellow, green, sector - 1.0);
            else if (sector < 3.0) sensitivity = mix(green, cyan, sector - 2.0);
            else if (sector < 4.0) sensitivity = mix(cyan, blue, sector - 3.0);
            else if (sector < 5.0) sensitivity = mix(blue, magenta, sector - 4.0);
            else sensitivity = mix(magenta, red, sector - 5.0);

            float luminance = dot(pixel.rgb, vec3(0.2126, 0.7152, 0.0722));
            luminance = clamp(luminance * (1.0 + sensitivity / 200.0), 0.0, 1.0);
            return vec4(vec3(luminance), pixel.a);
        }
        """)

    func execute(input: CIImage, settings: IC_ProcessSettings, parameters: SImageOperationAllParameters) -> CIImage {
        let blackAndWhite = settings.blackAndWhite
        guard blackAndWhite.enabled, let kernel else { return input }
        let gray = kernel.apply(extent: input.extent, arguments: [
            input,
            blackAndWhite.red,
            blackAndWhite.yellow,
            blackAndWhite.green,
            blackAndWhite.cyan,
            blackAndWhite.blue,
            blackAndWhite.magenta
        ]) ?? input
        guard let curve = SplitTone(blackAndWhite), let linear = Self.linear,
              let monochrome = gray.matchedFromWorkingSpace(to: linear),
              let split = Self.splitKernel else { return gray }
        let lookup = table(for: curve)
        return split.apply(extent: gray.extent, roiCallback: { index, rect in
            index == 0 ? rect : lookup.extent
        }, arguments: [monochrome, lookup]) ?? gray
    }
}

internal class LocalAdjustmentsOperation: ImageOperation {
    func execute(input: CIImage, settings: IC_ProcessSettings, parameters: SImageOperationAllParameters) -> CIImage {
        var output = input
        for layerCfg in settings.renderAdjustments where layerCfg.isVisible && layerCfg.opacity > 0 {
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
            layerAdjusted = layerAdjusted.applyingFilter("CIExposureAdjust", parameters: [
                kCIInputEVKey: s.exposure
            ])
        }

        if s.contrast != 0 || s.brightness != 0 || s.saturation != 0 {
            layerAdjusted = layerAdjusted.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1 + s.contrast / 100,
                kCIInputBrightnessKey: s.brightness / 100,
                kCIInputSaturationKey: 1 + s.saturation / 100
            ])
        }

        if s.kelvin > 0, s.kelvin != 5_000 {
            layerAdjusted = layerAdjusted.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: CGFloat(s.kelvin), y: CGFloat(s.tint)),
                "inputTargetNeutral": CIVector(x: 5_000, y: 0)
            ])
        }

        layerAdjusted = applyHDR(s.hdr, to: layerAdjusted)
        layerAdjusted = applyClarity(s.clarity, to: layerAdjusted)
        layerAdjusted = applyDehaze(s.dehazeAmount, to: layerAdjusted)
        layerAdjusted = applyMoire(s.moire, to: layerAdjusted)
        layerAdjusted = applyColorLUT(s, to: layerAdjusted)
        layerAdjusted = applyRetouching(s.retouching, to: layerAdjusted, parameters: parameters)
        layerAdjusted = applySharpening(s.sharpening, to: layerAdjusted)

        guard var mask = createCIImage(
            from: realData,
            width: layer.maskWidth,
            height: layer.maskHeight,
            placement: layer.portraitPlacement,
            imageExtent: CGRect(origin: .zero, size: parameters.fullSize ?? currentImage.extent.size),
            tileRect: parameters.tileRect,
            outputExtent: currentImage.extent
        ) else { return currentImage }
        
        if layer.opacity < 1.0 {
            let opacity = CGFloat(max(0, min(1, layer.opacity)))
            mask = mask.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: opacity, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: opacity, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: opacity, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
            ])
        }
        
        return layerAdjusted.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: currentImage,
            kCIInputMaskImageKey: mask
        ])
    }

    private func applyRetouching(_ settings: IC_RetouchingSettings, to image: CIImage,
                                 parameters: SImageOperationAllParameters) -> CIImage {
        if settings.faces.isEmpty {
            guard !settings.isNeutral else { return image }
            return applyRetouchEffects(settings, to: image)
        }

        // THE MEASURED PER-FACE CONTRACT: each face's record amounts (the
        // per-face dictionary values) override the variant mirrors - the
        // GetRetouchingLayerValue precedence - and every effect is bounded
        // by its face rect (the per-face struct's header rect / maskRoI).
        // Each face renders with its own effective amounts, cropped to its
        // rect, composited over the accumulated result.
        var output = image
        let tile = parameters.tileRect?.origin ?? .zero
        let extent = CGRect(origin: CGPoint(x: image.extent.minX - tile.x, y: image.extent.minY - tile.y),
                            size: parameters.fullSize ?? image.extent.size)
        for face in settings.faces.prefix(32) {
            let rect = CGRect(
                x: extent.minX + face.rect.minX * extent.width,
                y: extent.minY + (1 - face.rect.maxY) * extent.height,
                width: face.rect.width * extent.width,
                height: face.rect.height * extent.height
            ).intersection(image.extent)
            guard !rect.isEmpty else { continue }

            let perFace = settings.resolving(face)
            let adjusted = applyRetouchEffects(perFace, to: output)
            output = adjusted.cropped(to: rect).composited(over: output)
        }
        return output
    }

    private func applyRetouchEffects(_ settings: IC_RetouchingSettings, to image: CIImage) -> CIImage {
        guard !settings.isNeutral else { return image }
        var output = image

        // Measured in TranslateToICRetouchingSettings: the layer opacity
        // (ZRETOUCHINGOPACITY, default 100) scales ONLY the five skin
        // fields - blemish, dark circles, sculpting, skin evening amount
        // and texture - by a single unclamped multiply of opacity/100.
        // Teeth and the eye amounts bypass the opacity entirely.
        let layerOpacity = settings.layerOpacity / 100

        if settings.blemishRemovalAmount > 0 {
            let amount = unitAmount(settings.blemishRemovalAmount * layerOpacity)
            let filtered = output
                .applyingFilter("CIMedianFilter")
                .cropped(to: output.extent)
            let blended = blend(filtered, over: output, amount: amount * 0.85)
            // THE MEASURED PROTECTION LAW (the IC tail's blemishProtectionMask
            // handle at +0x1f04; the native tooltip: "Brush over areas to keep
            // them protected from blemish removal"): the variant-owned
            // protection coverage suppresses the blemish effect - fully
            // protected pixels keep the original. The compiled engine's exact
            // consumption is engine-side; the port restores protected pixels
            // by the inverse coverage.
            output = suppressBlemishUnderProtection(blended, original: output, settings: settings)
        }

        if settings.skinEveningAmount > 0 {
            let amount = unitAmount(settings.skinEveningAmount * layerOpacity)
            let texture = unitAmount(settings.skinEveningTexture * layerOpacity)
            let centerWeight = 0.2 + 0.7 * texture
            let surroundingWeight = (1 - centerWeight) / 8
            let weights: [CGFloat] = [
                surroundingWeight, surroundingWeight, surroundingWeight,
                surroundingWeight, centerWeight, surroundingWeight,
                surroundingWeight, surroundingWeight, surroundingWeight
            ]
            var filtered = output.applyingFilter("CIConvolution3X3", parameters: [
                "inputWeights": CIVector(values: weights, count: weights.count),
                "inputBias": 0
            ])
            if amount > 0.6, texture < 0.5 {
                filtered = filtered.applyingFilter("CIConvolution3X3", parameters: [
                    "inputWeights": CIVector(values: weights, count: weights.count),
                    "inputBias": 0
                ])
            }
            filtered = filtered.cropped(to: output.extent)
            output = blend(filtered, over: output, amount: amount * (0.9 - 0.55 * texture))
        }

        if settings.darkCirclesReductionAmount > 0 {
            let amount = unitAmount(settings.darkCirclesReductionAmount * layerOpacity)
            let filtered = output.applyingFilter("CIExposureAdjust", parameters: [
                kCIInputEVKey: amount * 0.55
            ])
            output = blend(filtered, over: output, amount: amount)
        }

        if settings.faceSculptingContouring != 0 {
            let amount = signedUnitAmount(settings.faceSculptingContouring * layerOpacity)
            let filtered = output.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1 + amount * 0.22,
                kCIInputBrightnessKey: -amount * 0.035
            ])
            output = blend(filtered, over: output, amount: abs(amount))
        }

        if settings.teethWhiteningBrightness > 0 || settings.teethWhiteningDesaturation > 0 {
            let brightness = unitAmount(settings.teethWhiteningBrightness)
            let desaturation = unitAmount(settings.teethWhiteningDesaturation)
            let filtered = output.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: brightness * 0.28,
                kCIInputSaturationKey: 1 - desaturation * 0.75
            ])
            output = blend(filtered, over: output, amount: max(brightness, desaturation))
        }

        // The native engine folds the "both" eye amounts into EACH eye
        // by ADDITION clamped to [0, 100] (measured in
        // TranslateToICRetouchingSettings: fadd then fcsel against
        // 100.0 and 0). Segmented portraits arrive as one eye and one
        // feature per mask. Legacy combined layers use the larger amount.
        let leftIris = min(100, max(0, settings.eyeBrightLeftIrisAmount + settings.eyeBrightBothIrisAmount))
        let rightIris = min(100, max(0, settings.eyeBrightRightIrisAmount + settings.eyeBrightBothIrisAmount))
        let leftSclera = min(100, max(0, settings.eyeBrightLeftScleraAmount + settings.eyeBrightBothScleraAmount))
        let rightSclera = min(100, max(0, settings.eyeBrightRightScleraAmount + settings.eyeBrightBothScleraAmount))
        let iris = unitAmount(max(leftIris, rightIris))
        let sclera = unitAmount(max(leftSclera, rightSclera))
        if iris > 0 || sclera > 0 {
            var filtered = output.applyingFilter("CIExposureAdjust", parameters: [
                kCIInputEVKey: iris * 0.42 + sclera * 0.28
            ])
            if iris > 0 {
                filtered = filtered.applyingFilter("CISharpenLuminance", parameters: [
                    kCIInputSharpnessKey: iris * 0.7
                ])
            }
            output = blend(filtered, over: output, amount: max(iris, sclera))
        }

        // PortraitParser supplies preview-resolution segmentations upstream.
        // Native full-resolution mask refinement and these effect curves
        // still need comparison against IC_RetouchingCreateMask and its renderer.
        return output
    }

    /// The protection coverage image on the retouching face-rect space (the
    /// raw grid normalized top-left), mapped onto the processed extent.
    /// The mask is the coverage's INVERSE: white keeps the blemish result,
    /// black restores the protected original.
    private func suppressBlemishUnderProtection(_ blended: CIImage, original: CIImage,
                                                 settings: IC_RetouchingSettings) -> CIImage {
        guard let protection = settings.blemishProtectionMask,
              protection.width > 0, protection.height > 0,
              protection.samples.count == protection.width * protection.height else { return blended }
        let extent = original.extent
        guard extent.width > 0, extent.height > 0 else { return blended }
        // The blend mask is the INVERSE coverage: 0 coverage -> the blemish
        // result, full coverage -> the original. The raster rides the same
        // top-down grid the layer masks use, so it goes through the same
        // CIImage(bitmapData:) construction createCIImage pins with the
        // passing mask-render tests.
        let inverse = protection.samples.map { 1 - $0 }
        guard let mask = createCIImage(
            from: inverse,
            width: protection.width,
            height: protection.height,
            imageExtent: extent,
            tileRect: nil,
            outputExtent: extent
        ) else { return blended }
        return blended.applyingFilter("CIBlendWithMask", parameters: [
            "inputBackgroundImage": original,
            "inputMaskImage": mask
        ])
    }

    private func blend(_ adjusted: CIImage, over original: CIImage, amount: CGFloat) -> CIImage {
        let alpha = max(0, min(1, amount))
        guard alpha > 0 else { return original }
        guard alpha < 1 else { return adjusted }
        let translucent = adjusted.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)
        ])
        return translucent.composited(over: original)
    }

    private func unitAmount(_ value: Float) -> CGFloat {
        CGFloat(max(0, min(100, value))) / 100
    }

    private func signedUnitAmount(_ value: Float) -> CGFloat {
        CGFloat(max(-100, min(100, value))) / 100
    }

    private func applyHDR(_ hdr: IC_HDRSettings, to image: CIImage) -> CIImage {
        var output = image
        if hdr.highlights != 0 || hdr.shadows != 0 {
            output = output.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputShadowAmount": max(-1, min(1, hdr.shadows / 100)),
                "inputHighlightAmount": max(0, min(2, 1 - hdr.highlights / 100))
            ])
        }
        if hdr.whites != 0 || hdr.blacks != 0 {
            let white = CGFloat(max(-1, min(1, hdr.whites / 100))) * 0.25
            let black = CGFloat(max(-1, min(1, hdr.blacks / 100))) * 0.25
            let coefficients = CIVector(x: black, y: 1 - 2 * black, z: black + white, w: 0)
            output = output.applyingFilter("CIColorPolynomial", parameters: [
                "inputRedCoefficients": coefficients,
                "inputGreenCoefficients": coefficients,
                "inputBlueCoefficients": coefficients,
                "inputAlphaCoefficients": CIVector(x: 0, y: 1, z: 0, w: 0)
            ])
        }
        return output
    }

    private func applyClarity(_ clarity: IC_Clarity, to image: CIImage) -> CIImage {
        var output = image
        if clarity.amount != 0 {
            let methodScale: Float
            switch clarity.clarityMethod {
            case 1: methodScale = 1.25 // Punch
            case 2: methodScale = 0.72 // Neutral
            case 3: methodScale = 0.9  // Natural
            default: methodScale = 1   // Classic
            }
            output = output.applyingFilter("CIUnsharpMask", parameters: [
                kCIInputRadiusKey: 12,
                kCIInputIntensityKey: max(-2, min(2, clarity.amount / 100 * methodScale))
            ])
        }
        if clarity.structureAmount != 0 {
            output = output.applyingFilter("CIUnsharpMask", parameters: [
                kCIInputRadiusKey: 1.2,
                kCIInputIntensityKey: max(-2, min(2, clarity.structureAmount / 80))
            ])
        }
        return output
    }

    private func applyDehaze(_ amount: Float, to image: CIImage) -> CIImage {
        guard amount != 0 else { return image }
        let normalized = max(-1, min(1, amount / 100))
        // The original estimates atmospheric light from the RAW image. Local layers
        // retain that calculated color in ModelCore; this contrast/saturation path is
        // deterministic until the per-layer atmospheric-light kernel is reconstructed.
        return image.applyingFilter("CIColorControls", parameters: [
            kCIInputContrastKey: 1 + normalized * 0.45,
            kCIInputSaturationKey: 1 + normalized * 0.18
        ])
    }

    private func applyMoire(_ moire: IC_Moire, to image: CIImage) -> CIImage {
        guard moire.amount > 0 else { return image }
        return image.applyingFilter("CINoiseReduction", parameters: [
            "inputNoiseLevel": max(0, min(0.1, moire.amount / 1_000)),
            "inputSharpness": max(0, min(1, 0.55 - moire.amount / 400))
        ])
    }

    private func applyColorLUT(_ settings: IC_LocalAdjustSettings, to image: CIImage) -> CIImage {
        guard settings.colorBalance != ColorBalanceSettings()
                || !levelsAreNeutral(settings.levels)
                || settings.gradationCurves.curveX.count > 1
                || settings.gradationCurves.curveL.count > 1
                || settings.gradationCurves.curveR.count > 1
                || settings.gradationCurves.curveG.count > 1
                || settings.gradationCurves.curveB.count > 1
                || settings.colorCorrectionList.count > 0 else {
            return image
        }
        var processSettings = IC_ProcessSettings()
        processSettings.colorBalance = settings.colorBalance
        processSettings.levels = settings.levels
        processSettings.gradationCurves = settings.gradationCurves
        processSettings.colorCorrectionList = settings.colorCorrectionList
        let lut = LocalColorLUTCache.shared.lut(for: processSettings)
        return image.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": lut.dimension,
            "inputCubeData": lut.data
        ])
    }

    private func applySharpening(_ sharpening: IC_Sharpening, to image: CIImage) -> CIImage {
        guard sharpening.amount != 0 else { return image }
        let radius = max(0.1, min(10, sharpening.radius))
        let intensity = max(-2, min(2, sharpening.amount / 100))
        // Measured BLOCKED(original parity): no ICS_ApplySharpening/ICS_ApplyHaloControl
        // symbols exist; the native sharpening is the compiled CImgOpCaptureSharpening /
        // CLKernelCaptureSharpening pair (GaussFilter_32f / TransferLuma internals) with
        // the USM settings ranges IB_F_USMAMOUNT_START/_DEFAULT/_END and
        // IB_F_USMHALOCONTROL_START/_DEFAULT/_END. Core Image's unsharp mask covers the
        // observed amount/radius behavior but exposes neither compiled control.
        return image.applyingFilter("CIUnsharpMask", parameters: [
            kCIInputRadiusKey: radius,
            kCIInputIntensityKey: intensity
        ])
    }
    
    /// Expose a full sensor grid to the sampler without storing a full
    /// bitmap per facial feature. Padding with zeroes in the original Lf
    /// format keeps interpolation identical to a dense mask at crop edges.
    private final class PortraitMaskProvider: NSObject {
        let samples: [Float]
        let rect: IC_LocalAdjustCfg.PortraitPlacement
        let stride: Int

        init(_ samples: [Float], width: Int, at rect: IC_LocalAdjustCfg.PortraitPlacement) {
            self.samples = samples
            self.rect = rect
            self.stride = width
        }

        override func provideImageData(
            _ data: UnsafeMutableRawPointer, bytesPerRow rowBytes: Int, origin x: Int, _ y: Int,
            size width: Int, _ height: Int, userInfo: Any?
        ) {
            let size = MemoryLayout<Float>.stride
            let left = max(x, rect.x), right = min(x + width, rect.x + stride)
            let bottom = rect.y + samples.count / stride
            samples.withUnsafeBytes { source in
                for row in 0..<height {
                    let destination = data.advanced(by: row * rowBytes)
                    memset(destination, 0, width * size)
                    guard left < right, y + row >= rect.y, y + row < bottom else { continue }
                    let index = (y + row - rect.y) * stride + (left - rect.x)
                    destination.advanced(by: (left - x) * size).copyMemory(
                        from: source.baseAddress!.advanced(by: index * size), byteCount: (right - left) * size
                    )
                }
            }
        }
    }

    private func createCIImage(
        from maskData: [Float],
        width: Int,
        height: Int,
        placement: IC_LocalAdjustCfg.PortraitPlacement? = nil,
        imageExtent: CGRect,
        tileRect: CGRect?,
        outputExtent: CGRect
    ) -> CIImage? {
        guard width > 0, height > 0, width <= Int.max / height, maskData.count == width * height,
              imageExtent.width > 0, imageExtent.height > 0 else { return nil }
        var image: CIImage
        if let location = placement {
            guard location.x >= 0, location.y >= 0, location.width >= width, location.height >= height,
                  location.width <= 1600, location.height <= 1600,
                  location.x <= location.width - width, location.y <= location.height - height else { return nil }
            let provider = PortraitMaskProvider(maskData, width: width, at: location)
            image = CIImage(imageProvider: provider, size: location.width, location.height,
                            format: .Lf, colorSpace: nil, options: [.providerTileSize: 256])
        } else {
            image = CIImage(
                bitmapData: Data(bytes: maskData, count: maskData.count * MemoryLayout<Float>.size),
                bytesPerRow: width * MemoryLayout<Float>.size,
                size: CGSize(width: width, height: height),
                format: .Lf,
                colorSpace: nil
            )
        }
        image = image.transformed(by: CGAffineTransform(
            scaleX: imageExtent.width / image.extent.width,
            y: imageExtent.height / image.extent.height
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
    private let blackAndWhite = BlackAndWhiteOperation()
    private let colorLUT = ColorLUTOperation()
    private let hdrOperation = HDROperation()
    private let noiseReduction = NoiseReductionOperation()
    private let sharpen = SharpenOperation()
    private let repairs = RepairOperation()
    private let nativeRepair = NativeCoverRenderOperation()
    private let localAdjustments = LocalAdjustmentsOperation()
    private let iccOutput = ICCOutputOperation()
    private let softProofing = SoftProofingOperation()
    
    func buildChain(_ parameters: SImageOperationAllParameters) -> [ImageOperation] {
        let isGuide = parameters.destination.isMaskGuide
        let settings = isGuide ? MaskRefineGuideRenderer.guideSettings(from: parameters.settings) : parameters.settings
        var chain: [ImageOperation] = []
        
        if !isGuide, parameters.nativeRepairSource != nil {
            // Raw BuildChain 0x1523ac0..3acc, 0x1525774..5788 and 0x1529d18:
            // apply repair after linear RAW preparation, before finishing.
            if settings.nativeRepairLayers.contains(where: { $0.input.requiresHealBasis }) {
                // Original RAW WB is a diagonal gain and commutes with Heal
                // in the same sensor basis. Core Image's adaptation mixes
                // channels, so keep the neutral-basis Heal ahead of it.
                chain.append(nativeRepair)
                if shouldApplyWhiteBalance(settings) { chain.append(whiteBalance) }
            } else {
                if shouldApplyWhiteBalance(settings) { chain.append(whiteBalance) }
                chain.append(nativeRepair)
            }
            if shouldApplyExposure(settings) { chain.append(exposure) }
        } else {
            if shouldApplyExposure(settings) { chain.append(exposure) }
            if shouldApplyWhiteBalance(settings) { chain.append(whiteBalance) }
        }
        if shouldApplyICCInput(settings) { chain.append(iccInput) }
        if shouldApplyFilmCurve(settings) { chain.append(filmCurve) }
        if shouldApplyColorControls(settings) { chain.append(colorControls) }
        if shouldApplyHDR(settings) { chain.append(hdrOperation) }
        if shouldApplyColorGrading(settings) { chain.append(colorGrading) }
        if shouldApplyColorLUT(settings) { chain.append(colorLUT) }
        if settings.blackAndWhite.enabled { chain.append(blackAndWhite) }
        if shouldApplyRepairs(settings) { chain.append(repairs) }
        if shouldApplyLocalAdjustments(settings) { chain.append(localAdjustments) }
        // Masks and repair arrows are stored in source-image coordinates. Geometry is
        // consequently applied after their pixels have been composited.
        if !isGuide, shouldApplyGeometry(settings) { chain.append(geometry) }
        
        if parameters.quality != .display {
            if shouldApplyNoiseReduction(settings) { chain.append(noiseReduction) }
            if !isGuide, shouldApplySharpen(settings) { chain.append(sharpen) }
        }
        if !isGuide {
            if settings.isSoftProofingEnabled { chain.append(softProofing) }
            else if parameters.quality != .display, shouldApplyICCOutput(settings) { chain.append(iccOutput) }
        }
        // Native 23 returns after ApplyICCOut/ConvertNormalised32fTo16 at
        // 0x152b6e8..0x152b710. The guide renderer performs the fixed-profile
        // RGB16 readback and dispatches supported early output-20 paths separately.
        
        return chain
    }
    
    private func shouldApplyExposure(_ settings: IC_ProcessSettings) -> Bool {
        settings.exposure != 0
    }
    
    private func shouldApplyWhiteBalance(_ settings: IC_ProcessSettings) -> Bool {
        settings.rawWhiteBalance == nil && (settings.kelvin != 5000.0 || settings.tint != 0.0)
    }
    
    private func shouldApplyGeometry(_ settings: IC_ProcessSettings) -> Bool {
        return settings.lensCorrection.distortion != 0
            || ICGeometryMapping.hasEffectiveOrientation(settings)
            || ICGeometryMapping.hasEffectiveCrop(settings.geometry.cropRect)
            || ICGeometryMapping.hasEffectiveKeystone(
                tiltX: Double(settings.geometry.keystoneTiltX),
                tiltY: Double(settings.geometry.keystoneTiltY),
                amount: Double(settings.geometry.keystoneAmount),
                aspect: Double(settings.geometry.keystoneAspect),
                skew: Double(settings.geometry.keystoneSkew)
            )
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
        if !levelsAreNeutral(settings.levels) { return true }
        return false
    }
    
    private func shouldApplyICCInput(_ settings: IC_ProcessSettings) -> Bool {
        settings.inputProfileID != nil
    }
    
    private func shouldApplyICCOutput(_ settings: IC_ProcessSettings) -> Bool {
        settings.outputProfileID != nil
    }
    
    private func shouldApplyFilmCurve(_ settings: IC_ProcessSettings) -> Bool {
        !CaptureOneFilmCurveID.isLinear(settings.toneCurveID)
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
        settings.renderAdjustments.contains { layer in
            guard layer.isVisible, layer.opacity > 0 else { return false }
            if layer.maskData != nil { return true }
            if layer.settings.exposure != 0 { return true }
            if layer.settings.contrast != 0 { return true }
            if layer.settings.brightness != 0 { return true }
            if layer.settings.saturation != 0 { return true }
            if layer.settings.kelvin != 0 { return true }
            if layer.settings.clarity.amount != 0 { return true }
            if layer.settings.clarity.structureAmount != 0 { return true }
            if layer.settings.moire.amount != 0 { return true }
            if layer.settings.hdr.highlights != 0 || layer.settings.hdr.shadows != 0
                || layer.settings.hdr.whites != 0 || layer.settings.hdr.blacks != 0 { return true }
            if layer.settings.dehazeAmount != 0 { return true }
            if layer.settings.sharpening.amount != 0 { return true }
            if !layer.settings.retouching.isNeutral { return true }
            if layer.settings.colorBalance != ColorBalanceSettings() { return true }
            if !levelsAreNeutral(layer.settings.levels) { return true }
            if layer.settings.gradationCurves.curveX.count > 1
                || layer.settings.gradationCurves.curveL.count > 1
                || layer.settings.gradationCurves.curveR.count > 1
                || layer.settings.gradationCurves.curveG.count > 1
                || layer.settings.gradationCurves.curveB.count > 1 { return true }
            if layer.settings.colorCorrectionList.count > 0 { return true }
            return false
        }
    }
}
