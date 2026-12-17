import AppKit
import CoreGraphics
import DataCore
import Foundation
import ImageCore
import Vision

/// Coordinates real face landmarks and portrait retouch layer creation.
public final class CORetouchFaceDetectionManager {
    public static let shared = CORetouchFaceDetectionManager()

    public enum FeatureRole: String, CaseIterable, Sendable {
        case faceSkin
        case darkCircles
        case teeth
        case leftEye
        case rightEye
        case neck
    }

    public static let featureRoleKey = "ZRETOUCH_FEATURE_ROLE"

    /// The measured retouch settings keys (AppCoreShared's contiguous key
    /// list + the per-feature mask keys, uppercased to the port's column
    /// convention). Each retouch feature is { maskUUID + maskCrop +
    /// amount(s) } stored on the VARIANT - see COMPOSITE_NOTES.md "The
    /// RetouchFaceSkinInspectorTool and the retouch settings model".
    public enum SettingsKeys {
        // The amounts (the RetouchFaceSkin tool's affectedVariantKeys family).
        public static let blemishRemovalAmount = "ZRETOUCHINGBLEMISHREMOVALAMOUNT"
        public static let darkCirclesReductionAmount = "ZRETOUCHINGDARKCIRCLESREDUCTIONAMOUNT"
        public static let faceSculptingContouring = "ZRETOUCHINGFACESCULPTINGCONTOURING"
        public static let opacity = "ZRETOUCHINGOPACITY"
        public static let skinEveningAmount = "ZRETOUCHINGSKINEVENINGAMOUNT"
        public static let skinEveningTexture = "ZRETOUCHINGSKINEVENINGTEXTURE"
        public static let teethWhiteningBrightness = "ZRETOUCHINGTEETHWHITENINGBRIGHTNESS"
        public static let teethWhiteningDesaturation = "ZRETOUCHINGTEETHWHITENINGDESATURATION"
        public static let eyeBrightLeftIrisAmount = "ZRETOUCHINGEYEBRIGHTLEFTIRISAMOUNT"
        public static let eyeBrightLeftScleraAmount = "ZRETOUCHINGEYEBRIGHTLEFTSCLERAAMOUNT"
        public static let eyeBrightRightIrisAmount = "ZRETOUCHINGEYEBRIGHTRIGHTIRISAMOUNT"
        public static let eyeBrightRightScleraAmount = "ZRETOUCHINGEYEBRIGHTRIGHTSCLERAAMOUNT"
        public static let eyeBrightBothIrisAmount = "ZRETOUCHINGEYEBRIGHTBOTHIRISAMOUNT"
        public static let eyeBrightBothScleraAmount = "ZRETOUCHINGEYEBRIGHTBOTHSCLERAAMOUNT"
        public static let blemishProtectionMaskUUID = "ZRETOUCHINGBLEMISHPROTECTIONMASKUUID"
        public static let includeNeckInBlemishRemoval = "ZRETOUCHINGINCLUDENECKINBLEMISHREMOVAL"
        public static let includeNeckInSkinEvening = "ZRETOUCHINGINCLUDENECKINSKINEVENING"
        // The per-feature mask references ({ maskUUID + maskCrop }).
        public static let blemishRemovalMaskUUID = "ZBLEMISHREMOVALMASKUUID"
        public static let blemishRemovalMaskCrop = "ZBLEMISHREMOVALMASKCROP"
        public static let darkCirclesReductionMaskUUID = "ZDARKCIRCLESREDUCTIONMASKUUID"
        public static let darkCirclesReductionMaskCrop = "ZDARKCIRCLESREDUCTIONMASKCROP"
        public static let skinEveningMaskUUID = "ZSKINEVENINGMASKUUID"
        public static let skinEveningMaskCrop = "ZSKINEVENINGMASKCROP"
        public static let faceSculptingMaskUUID = "ZFACESCULPTINGMASKUUID"
        public static let faceSculptingMaskCrop = "ZFACESCULPTINGMASKCROP"
        public static let faceSculptingHighlighting = "ZFACESCULPTINGHIGHLIGHTING"
        public static let teethWhiteningMaskUUID = "ZTEETHWHITENINGMASKUUID"
        public static let teethWhiteningMaskCrop = "ZTEETHWHITENINGMASKCROP"
        public static let eyeBrightLeftScleraMaskUUID = "ZEYEBRIGHTLEFTSCLERAMASKUUID"
        public static let eyeBrightLeftScleraMaskCrop = "ZEYEBRIGHTLEFTSCLERAMASKCROP"
        public static let eyeBrightRightScleraMaskUUID = "ZEYEBRIGHTRIGHTSCLERAMASKUUID"
        public static let eyeBrightRightScleraMaskCrop = "ZEYEBRIGHTRIGHTSCLERAMASKCROP"
        // The iris mask keys: present in the per-feature key list and in
        // ModelCore's MCRetouchingLayerKey singletons (the earlier
        // "no iris mask keys" note was a scan miss).
        public static let eyeBrightLeftIrisMaskUUID = "ZEYEBRIGHTLEFTIRISMASKUUID"
        public static let eyeBrightLeftIrisMaskCrop = "ZEYEBRIGHTLEFTIRISMASKCROP"
        public static let eyeBrightRightIrisMaskUUID = "ZEYEBRIGHTRIGHTIRISMASKUUID"
        public static let eyeBrightRightIrisMaskCrop = "ZEYEBRIGHTRIGHTIRISMASKCROP"
        // The retouching layer link and the surface smoothness.
        public static let retouchingLayer = "ZRETOUCHINGLAYER"
        public static let surfaceSmoothnessAmount = "ZSURFACESMOOTHNESSAMOUNT"
        // The per-face records. The native variant carries ONE
        // RETOUCHING-LAYER DICTIONARY PER FACE as its "RetouchingLayers"
        // complex value (ModelCore VariantKey 4, one ZRETOUCHINGLAYER row
        // per face on disk): the face rect (the ZFACE column) plus the
        // per-feature {maskUUID, maskCrop} records. Measured in
        // POVariantSettingsFiller.fillRetouchingLayerProcessSettings
        // (AppCoreShared 0x119b4) - the render GATE.
        public static let retouchingLayers = "ZRETOUCHINGLAYERS"
        package static let hidden = "OpenC1.PortraitHidden"
        package static func records(in model: MCVariant?) -> [[String: Any]]? {
            (model?.objectForKey(retouchingLayers) ?? model?.objectForKey("RetouchingLayers")) as? [[String: Any]]
        }
        /// LocalizableStrings 49516 excludes individual adjustments from styles.
        package static func isIndividualAdjustment(_ key: String) -> Bool {
            key == retouchingLayers || key == "RetouchingLayers" || key == Geometry.key
        }
        public static let face = "ZFACE"
        /// The record's Face complex value is an MCFaceInfo (measured:
        /// +[MCFaceInfo initWithBoundingBox:eye1:eye2:nose:mouthLeft:
        /// mouthRight:head:confidence:importance:faceSizeRatio:], built per
        /// detected face in the retouch flow at AppCoreShared 0x30cf64).
        /// The port's flat expansion: ZFACE carries the bounding box and
        /// this column carries the faceSizeRatio (or the height for
        /// older Vision records), the two fields the translation reads into the per-face
        /// IC struct (the rect ints and the +0x10 faceScale float). The
        /// landmark set has no render-side consumer in the IC struct.
        public static let faceSizeRatio = "ZFACESIZERATIO"
        /// The per-face record's amount columns (the ZRETOUCHINGLAYER row
        /// schema; the measured RetouchingFace Swift struct carries
        /// exactly these fields).
        public enum FaceRecord {
            public static let blemishRemovalAmount = "ZBLEMISHREMOVALAMOUNT"
            public static let darkCirclesReductionAmount = "ZDARKCIRCLESREDUCTIONAMOUNT"
            public static let faceSculptingContouring = "ZFACESCULPTINGCONTOURING"
            public static let skinEveningAmount = "ZSKINEVENINGAMOUNT"
            public static let skinEveningTexture = "ZSKINEVENINGTEXTURE"
            public static let teethWhiteningBrightness = "ZTEETHWHITENINGBRIGHTNESS"
            public static let teethWhiteningDesaturation = "ZTEETHWHITENINGDESATURATION"
            public static let eyeBrightLeftIrisAmount = "ZEYEBRIGHTLEFTIRISAMOUNT"
            public static let eyeBrightRightIrisAmount = "ZEYEBRIGHTRIGHTIRISAMOUNT"
            public static let eyeBrightBothIrisAmount = "ZEYEBRIGHTBOTHIRISAMOUNT"
            public static let eyeBrightLeftScleraAmount = "ZEYEBRIGHTLEFTSCLERAAMOUNT"
            public static let eyeBrightRightScleraAmount = "ZEYEBRIGHTRIGHTSCLERAAMOUNT"
            public static let eyeBrightBothScleraAmount = "ZEYEBRIGHTBOTHSCLERAAMOUNT"
            public static let opacity = "ZOPACITY"
            public static let includeNeckInBlemishRemoval = "ZINCLUDENECKINBLEMISHREMOVAL"
            public static let includeNeckInSkinEvening = "ZINCLUDENECKINSKINEVENING"

            /// The variant mirror key for each record column (the derived-state
            /// snapshot/refresh pairs).
            public static let variantKeysByColumn: [String: String] = [
                blemishRemovalAmount: SettingsKeys.blemishRemovalAmount,
                darkCirclesReductionAmount: SettingsKeys.darkCirclesReductionAmount,
                faceSculptingContouring: SettingsKeys.faceSculptingContouring,
                skinEveningAmount: SettingsKeys.skinEveningAmount,
                skinEveningTexture: SettingsKeys.skinEveningTexture,
                teethWhiteningBrightness: SettingsKeys.teethWhiteningBrightness,
                teethWhiteningDesaturation: SettingsKeys.teethWhiteningDesaturation,
                eyeBrightLeftIrisAmount: SettingsKeys.eyeBrightLeftIrisAmount,
                eyeBrightRightIrisAmount: SettingsKeys.eyeBrightRightIrisAmount,
                eyeBrightBothIrisAmount: SettingsKeys.eyeBrightBothIrisAmount,
                eyeBrightLeftScleraAmount: SettingsKeys.eyeBrightLeftScleraAmount,
                eyeBrightRightScleraAmount: SettingsKeys.eyeBrightRightScleraAmount,
                eyeBrightBothScleraAmount: SettingsKeys.eyeBrightBothScleraAmount,
                opacity: SettingsKeys.opacity,
                includeNeckInBlemishRemoval: SettingsKeys.includeNeckInBlemishRemoval,
                includeNeckInSkinEvening: SettingsKeys.includeNeckInSkinEvening
            ]
        }
    }

    private init() {}

    public struct FaceLandmarks: Equatable, Sendable, Codable {
        public var faceRect: CGRect
        public var leftEye: CGPoint
        public var rightEye: CGPoint
        public var nose: CGPoint
        public var mouth: CGPoint
        public var blemishes: [CGPoint]
        // Optional for v1 companions created with the Vision fallback.
        public var mouthLeft: CGPoint?
        public var mouthRight: CGPoint?
        public var head: CGPoint?
        public var sizeRatio: CGFloat?
        public var confidence: Float?
        var regions: PortraitRegions?

        public init(
            faceRect: CGRect,
            leftEye: CGPoint,
            rightEye: CGPoint,
            nose: CGPoint,
            mouth: CGPoint,
            blemishes: [CGPoint]
        ) {
            self.faceRect = faceRect
            self.leftEye = leftEye
            self.rightEye = rightEye
            self.nose = nose
            self.mouth = mouth
            self.blemishes = blemishes
        }
    }

    // Geometry derived by OpenC1 is kept separate from native mask UUIDs.
    // It supports regeneration after a document is reopened without running
    // Vision again or allocating editable local-layer slots.
    package struct Geometry: Codable {
        let landmarks: FaceLandmarks
        let imageSize: CGSize
        let exifOrientation: Int
        package static let key = "OpenC1.PortraitGeometry"
    }

    package static func makeRecords(faces: [FaceLandmarks], imageSize: CGSize, exifOrientation: Int = 1) -> [[String: Any]] {
        faces.prefix(32).compactMap { face in
            let geometry = Geometry(landmarks: face, imageSize: imageSize, exifOrientation: exifOrientation)
            guard let data = try? JSONEncoder().encode(geometry) else { return nil }
            return [SettingsKeys.face: face.faceRect, SettingsKeys.faceSizeRatio: face.sizeRatio ?? face.faceRect.height,
                    Geometry.key: data]
        }
    }

    static func renderMask(for role: FeatureRole, geometry: Geometry, rawAxes: Bool) -> ICMaskResult? {
        let size = geometry.imageSize
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              max(size.width, size.height) <= 100_000 else { return nil }
        let (w, h) = maskSize(for: size, maximumDimension: 512)
        let faces = [geometry.landmarks]
        let samples: [Float]
        switch role {
        case .faceSkin: samples = makeFaceMask(width: w, height: h, faces: faces)
        case .darkCircles: samples = makeDarkCirclesMask(width: w, height: h, faces: faces)
        case .teeth: samples = makeTeethMask(width: w, height: h, faces: faces)
        case .leftEye, .rightEye: samples = makeEyeMask(width: w, height: h, faces: faces, side: role)
        case .neck: samples = makeNeckMask(width: w, height: h, faces: faces)
        }
        guard samples.contains(where: { $0 > 0 }) else { return nil }
        let mask = ICMaskResult(samples: samples, width: w, height: h)
        return rawAxes ? rawMask(mask, orientation: geometry.exifOrientation) : mask
    }

    static func placement(_ frame: CGRect, in size: CGSize, orientation: Int) -> IC_LocalAdjustCfg.PortraitPlacement {
        let w = Int(size.width), h = Int(size.height)
        let x = Int(frame.minX), y = Int(frame.minY)
        let right = w - Int(frame.maxX), bottom = h - Int(frame.maxY)
        switch orientation {
        case 2: return .init(x: right, y: y, width: w, height: h)
        case 3: return .init(x: right, y: bottom, width: w, height: h)
        case 4: return .init(x: x, y: bottom, width: w, height: h)
        case 5: return .init(x: y, y: x, width: h, height: w)
        case 6: return .init(x: y, y: right, width: h, height: w)
        case 7: return .init(x: bottom, y: right, width: h, height: w)
        case 8: return .init(x: bottom, y: x, width: h, height: w)
        default: return .init(x: x, y: y, width: w, height: h)
        }
    }

    /// Detection sees an upright thumbnail. With ZROTATION the local operation
    /// runs on sensor axes, before the document's own crop, flip and rotation.
    static func rawMask(_ mask: ICMaskResult, orientation: Int) -> ICMaskResult {
        guard (2...8).contains(orientation) else { return mask }
        let w = mask.width, h = mask.height
        let width = orientation >= 5 ? h : w
        var result = [Float](repeating: 0, count: mask.samples.count)
        for y in 0..<h {
            for x in 0..<w {
                let raw: (Int, Int)
                switch orientation {
                case 2: raw = (w - 1 - x, y)
                case 3: raw = (w - 1 - x, h - 1 - y)
                case 4: raw = (x, h - 1 - y)
                case 5: raw = (y, x)
                case 6: raw = (y, w - 1 - x)
                case 7: raw = (h - 1 - y, w - 1 - x)
                default: raw = (h - 1 - y, x)
                }
                result[raw.1 * width + raw.0] = mask.samples[y * w + x]
            }
        }
        return ICMaskResult(samples: result, width: width, height: orientation >= 5 ? w : h)
    }

    /// The selector owns a preview only. Detecting a face is navigation,
    /// so the model and its undo stack are untouched until the first edit.
    package struct Preview {
        package let image: CGImage
        package let faces: [FaceLandmarks]
        package let exifOrientation: Int
    }

    private static let previewQueue = DispatchQueue(label: "OpenC1.RetouchSelector", qos: .userInitiated)

    @discardableResult
    package func preview(at url: URL, needsDetection: Bool,
                         completion: @escaping (Preview?) -> Void) -> DispatchWorkItem {
        let work = DispatchWorkItem {
            guard let source = OriginalImageInput.imageSource(at: url),
                  let image = OriginalImageInput.thumbnail(from: source, maximumSize: 1600) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            var faces: [FaceLandmarks] = []
            if needsDetection {
                do {
                    faces = try Self.detectedLandmarks(in: image)
                    faces.sort { a, b in
                        a.faceRect.midX == b.faceRect.midX ? a.faceRect.midY < b.faceRect.midY :
                            a.faceRect.midX < b.faceRect.midX
                    }
                    faces = Array(faces.prefix(32))
                    if !faces.isEmpty, PortraitParser.available {
                        let maps = try PortraitParser.regions(in: image, faces: faces.map(\.faceRect))
                        for i in faces.indices { faces[i].regions = maps[i] }
                    }
                } catch {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
            }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            let preview = Preview(image: image, faces: faces, exifOrientation: orientation)
            DispatchQueue.main.async { completion(preview) }
        }
        Self.previewQueue.async(execute: work)
        return work
    }

    // The shared predictor returns unbounded boxes including candidates in
    // the square padding. Only complete faces can own a selector thumbnail.
    static func detectedLandmarks(in image: CGImage) throws -> [FaceLandmarks] {
        let raster = makeLumaRaster(from: image, maximumDimension: 1024)
        let bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        if let candidates = try? PortraitDetector.detect(image) {
            return candidates.compactMap { face in
                guard !face.rect.isEmpty, bounds.contains(face.rect) else { return nil }
                let mouth = CGPoint(x: (face.mouthLeft.x + face.mouthRight.x) * 0.5,
                                    y: (face.mouthLeft.y + face.mouthRight.y) * 0.5)
                let blemishes = raster.map {
                    detectBlemishCandidates(luma: $0.samples, width: $0.width, height: $0.height,
                                            faceRect: face.rect, excludedLandmarks: [face.eye1, face.eye2, face.nose, mouth])
                } ?? []
                var result = FaceLandmarks(faceRect: face.rect, leftEye: face.eye1, rightEye: face.eye2,
                                           nose: face.nose, mouth: mouth, blemishes: blemishes)
                result.mouthLeft = face.mouthLeft
                result.mouthRight = face.mouthRight
                result.head = face.head
                result.sizeRatio = CGFloat(face.sizeRatio)
                result.confidence = face.confidence
                return result
            }
        }
        // Compiled models are local resources. Keep Vision available on
        // installations without them, but never override a valid empty result.
        let request = VNDetectFaceLandmarksRequest()
        try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
        return (request.results ?? []).compactMap {
            faceLandmarks(from: $0, lumaRaster: raster)
        }.filter { !$0.faceRect.isEmpty && bounds.contains($0.faceRect) }
    }

    /// Coordinates are normalized with a top-left origin.
    public func detectFaceFeatures(
        in variant: VariantBase,
        completion: @escaping ([FaceLandmarks]) -> Void
    ) {
        guard let sourceImage = variant.image?.fullImage,
              let cgImage = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            completion([])
            return
        }
        print("[CORetouchFaceDetectionManager] Detecting face features for \(variant.variantUUID)")

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let faces = try Self.detectedLandmarks(in: cgImage)
                DispatchQueue.main.async { completion(faces) }
            } catch {
                print("[CORetouchFaceDetectionManager] Face detection failed: \(error)")
                DispatchQueue.main.async { completion([]) }
            }
        }
    }

    /// Creates pixel-aligned heal and eye-sharpening layers for all detected faces.
    public func runAIPortraitRetouch(
        for variant: VariantBase,
        completion: ((Int) -> Void)? = nil
    ) {
        let targets = FeatureRole.allCases.map { (role: $0, layer: featureLayer(for: $0, in: variant)) }
        let image = variant.image
        let generation = DataCoreManager.shared.databaseGeneration
        func targetsAreCurrent(_ variant: VariantBase) -> Bool {
            variant.isAlive && variant.image === image && generation == DataCoreManager.shared.databaseGeneration
                && targets.allSatisfy {
                    self.featureLayer(for: $0.role, in: variant) === $0.layer && $0.layer?.nativeMaskAsset == nil
                }
        }
        guard targetsAreCurrent(variant) else {
            completion?(0)
            return
        }
        detectFaceFeatures(in: variant) { [weak variant] faces in
            guard let variant, variant.isAlive, let sourceImage = variant.image else {
                completion?(0)
                return
            }
            guard targetsAreCurrent(variant) else {
                completion?(0)
                return
            }
            guard !faces.isEmpty else {
                print("[CORetouchFaceDetectionManager] No faces detected for retouch.")
                completion?(0)
                return
            }

            SkinSegmentationEngine.shared.generateSkinMaskResult(
                for: sourceImage,
                options: SkinMaskingOptions(includeBodySkin: false, includeFaceSkin: true)
            ) { [weak self, weak variant] skinResult in
                guard let self, let variant, variant.isAlive else {
                    completion?(0)
                    return
                }
                guard targetsAreCurrent(variant) else {
                    completion?(0)
                    return
                }
                self.installFeatureLayers(for: variant, faces: faces, skinResult: skinResult)
                print("[CORetouchFaceDetectionManager] Prepared \(faces.count) detected face(s).")
                completion?(faces.count)
            }
        }
    }

    /// Materializes the generated submasks as local layers so each recovered
    /// retouching control is rendered only on its intended facial feature.
    public func installFeatureLayers(
        for variant: VariantBase,
        faces: [FaceLandmarks],
        skinResult: ICMaskResult? = nil
    ) {
        guard !faces.isEmpty else { return }
        // TODO(native component editing parity): the native install flow is
        // now MEASURED (COMPOSITE_NOTES.md "The RetouchFaceSkinInspectorTool
        // and the retouch settings model"): the native does NOT create one
        // layer per feature - each retouch feature is { maskUUID + maskCrop +
        // amount(s) } in the variant's Z-settings (blemishremoval,
        // darkcirclesreduction, skinevening {amount, texture, includeneck},
        // facesculpting {contouring, highlighting}, teethwhitening
        // {brightness, desaturation}, eyebright per-eye/per-part {iris,
        // sclera}), plus retouchingopacity / retouchinglayer /
        // retouchingblemishprotectionmaskuuid, over the segmentation feature
        // masks. Migrating this reconstruction (one local layer per role,
        // float masks) to the measured Z-key model is the next retouch arc;
        // until then a feature-graph layer still cannot be replaced via
        // cached pixels, and unrelated native layers do not block creation
        // of independent AI feature layers.
        guard FeatureRole.allCases.allSatisfy({ featureLayer(for: $0, in: variant)?.nativeMaskAsset == nil }) else { return }
        let fallbackSize = Self.maskSize(
            for: variant.image?.fullImage?.size ?? variant.image?.size ?? .zero,
            maximumDimension: 512
        )
        let width = skinResult?.width ?? fallbackSize.width
        let height = skinResult?.height ?? fallbackSize.height
        guard width > 0, height > 0 else { return }

        let faceMask = Self.makeFaceMask(width: width, height: height, faces: faces)
        let detectedSkin = skinResult.flatMap { result -> [Float]? in
            guard result.width == width, result.height == height,
                  result.samples.count == faceMask.count else { return nil }
            let constrained = zip(result.samples, faceMask).map { min($0.0, $0.1) }
            return constrained.contains(where: { $0 > 0.05 }) ? constrained : nil
        }
        let masks: [(FeatureRole, String, [Float])] = [
            (.faceSkin, "Retouch Face & Skin", detectedSkin ?? faceMask),
            (.darkCircles, "Retouch Dark Circles", Self.makeDarkCirclesMask(width: width, height: height, faces: faces)),
            (.teeth, "Retouch Teeth", Self.makeTeethMask(width: width, height: height, faces: faces)),
            (.leftEye, "Retouch Left Eye", Self.makeEyeMask(width: width, height: height, faces: faces, side: .leftEye)),
            (.rightEye, "Retouch Right Eye", Self.makeEyeMask(width: width, height: height, faces: faces, side: .rightEye)),
            (.neck, "Retouch Neck", Self.makeNeckMask(width: width, height: height, faces: faces))
        ]

        COUndoRedoManager.shared.performGrouped(for: variant, actionName: "Detect Retouch Faces") {
            var roleLayers: [FeatureRole: LayerBase] = [:]
            for (role, name, mask) in masks where mask.contains(where: { $0 > 0 }) {
                let layer = self.featureLayer(for: role, in: variant) ?? COLayerManager.shared.createLayer(
                    for: variant,
                    name: name,
                    type: .adjustment
                )
                if layer.mcLayer == nil { layer.mcLayer = MCAdjLayer(dictionary: [:]) }
                layer.mcLayer?.setObject(role.rawValue, forKey: Self.featureRoleKey)
                layer.setMask(mask, width: width, height: height)
                if layer.maskUUID == nil { layer.maskUUID = UUID().uuidString }
                roleLayers[role] = layer
            }
            // Native Capture One stores ONE RETOUCHING-LAYER RECORD PER
            // FACE on the variant (the "RetouchingLayers" complex value,
            // ModelCore VariantKey 4; one ZRETOUCHINGLAYER row per face on
            // disk): each record carries the face rect plus the
            // per-feature {maskUUID, maskCrop} references. The face-skin
            // mask serves both blemish removal and skin evening; the neck
            // has no mask key (it is driven by the include-neck flags).
            // The port's generated feature masks are shared full-frame
            // rasters, so every face record references them with the
            // full-frame crop. The render gate (measured at
            // fillRetouchingLayerProcessSettings 0x119b4) requires these
            // records: variant-level amounts alone never render.
            let fullFrame = CGRect(x: 0, y: 0, width: width, height: height)
            // THE MEASURED DERIVED-STATE LAW: each record also snapshots
            // the variant's current amounts + neck flags (the
            // RetouchingFace Swift struct's fields); the slider commits
            // refresh them (refreshRetouchingLayerRecords), so the records
            // never go stale against the variant mirrors.
            var faceRecords: [[String: Any]] = []
            for face in faces.prefix(32) {
                var record: [String: Any] = [
                    SettingsKeys.face: face.faceRect,
                    SettingsKeys.faceSizeRatio: face.sizeRatio ?? face.faceRect.height
                ]
                for (column, variantKey) in SettingsKeys.FaceRecord.variantKeysByColumn {
                    if let value = variant.mcVariant?.objectForKey(variantKey) {
                        record[column] = value
                    }
                }
                if let faceSkin = roleLayers[.faceSkin] {
                    record[SettingsKeys.blemishRemovalMaskUUID] = faceSkin.maskUUID
                    record[SettingsKeys.blemishRemovalMaskCrop] = fullFrame
                    record[SettingsKeys.skinEveningMaskUUID] = faceSkin.maskUUID
                    record[SettingsKeys.skinEveningMaskCrop] = fullFrame
                }
                if let darkCircles = roleLayers[.darkCircles] {
                    record[SettingsKeys.darkCirclesReductionMaskUUID] = darkCircles.maskUUID
                    record[SettingsKeys.darkCirclesReductionMaskCrop] = fullFrame
                }
                if let teeth = roleLayers[.teeth] {
                    record[SettingsKeys.teethWhiteningMaskUUID] = teeth.maskUUID
                    record[SettingsKeys.teethWhiteningMaskCrop] = fullFrame
                }
                if let leftEye = roleLayers[.leftEye] {
                    record[SettingsKeys.eyeBrightLeftScleraMaskUUID] = leftEye.maskUUID
                    record[SettingsKeys.eyeBrightLeftScleraMaskCrop] = fullFrame
                }
                if let rightEye = roleLayers[.rightEye] {
                    record[SettingsKeys.eyeBrightRightScleraMaskUUID] = rightEye.maskUUID
                    record[SettingsKeys.eyeBrightRightScleraMaskCrop] = fullFrame
                }
                faceRecords.append(record)
            }
            variant.mcVariant?.setObject(faceRecords, forKey: SettingsKeys.retouchingLayers)
            variant.isModified = true
        }
    }

    /// Records take precedence over the variant mirrors. A global edit
    /// propagates only the changed columns, an individual edit only one row.
    public static func refreshRetouchingLayerRecords(
        on variant: VariantBase, values: [String: Any], recordIndex: Int? = nil
    ) {
        guard !values.isEmpty, let model = variant.mcVariant,
              var records = SettingsKeys.records(in: model),
              !records.isEmpty else { return }
        if let recordIndex, !records.indices.contains(recordIndex) { return }
        for index in records.indices where recordIndex == nil || index == recordIndex {
            for (column, key) in SettingsKeys.FaceRecord.variantKeysByColumn {
                if let value = values[key] { records[index][column] = value }
            }
        }
        model.setObject(records, forKey: SettingsKeys.retouchingLayers)
    }

    private func featureLayer(for role: FeatureRole, in variant: VariantBase) -> LayerBase? {
        variant.layers.first {
            $0.mcLayer?.objectForKey(Self.featureRoleKey) as? String == role.rawValue
        }
    }

    private static func faceLandmarks(
        from observation: VNFaceObservation,
        lumaRaster: LumaRaster?
    ) -> FaceLandmarks? {
        guard let landmarks = observation.landmarks else { return nil }
        let faceRect = topLeftRect(fromVisionRect: observation.boundingBox)
        let leftEye = center(of: landmarks.leftEye, faceBox: observation.boundingBox)
        let rightEye = center(of: landmarks.rightEye, faceBox: observation.boundingBox)
        let nose = center(
            of: landmarks.nose ?? landmarks.noseCrest,
            faceBox: observation.boundingBox
        )
        let mouth = center(
            of: landmarks.outerLips ?? landmarks.innerLips,
            faceBox: observation.boundingBox
        )
        let blemishes = lumaRaster.map {
            detectBlemishCandidates(
                luma: $0.samples,
                width: $0.width,
                height: $0.height,
                faceRect: faceRect,
                excludedLandmarks: [leftEye, rightEye, nose, mouth].filter { $0 != .zero }
            )
        } ?? []
        return FaceLandmarks(
            faceRect: faceRect,
            leftEye: leftEye,
            rightEye: rightEye,
            nose: nose,
            mouth: mouth,
            blemishes: blemishes
        )
    }

    static func topLeftRect(fromVisionRect rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
    }

    static func topLeftPoint(_ point: CGPoint, faceBox: CGRect) -> CGPoint {
        let imageX = faceBox.minX + point.x * faceBox.width
        let imageYFromBottom = faceBox.minY + point.y * faceBox.height
        return CGPoint(x: imageX, y: 1 - imageYFromBottom)
    }

    private static func center(
        of region: VNFaceLandmarkRegion2D?,
        faceBox: CGRect
    ) -> CGPoint {
        guard let points = region?.normalizedPoints, !points.isEmpty else { return .zero }
        let center = points.reduce(CGPoint.zero) {
            CGPoint(x: $0.x + $1.x, y: $0.y + $1.y)
        }
        return topLeftPoint(
            CGPoint(x: center.x / CGFloat(points.count), y: center.y / CGFloat(points.count)),
            faceBox: faceBox
        )
    }

    static func detectBlemishCandidates(
        luma: [Float],
        width: Int,
        height: Int,
        faceRect: CGRect,
        excludedLandmarks: [CGPoint],
        maximumCount: Int = 12
    ) -> [CGPoint] {
        guard width > 0, height > 0, luma.count == width * height, maximumCount > 0 else {
            return []
        }
        let minX = max(2, Int(faceRect.minX * CGFloat(width)))
        let maxX = min(width - 3, Int(faceRect.maxX * CGFloat(width)))
        let minY = max(2, Int(faceRect.minY * CGFloat(height)))
        let maxY = min(height - 3, Int(faceRect.maxY * CGFloat(height)))
        guard minX < maxX, minY < maxY else { return [] }

        let facePixelWidth = maxX - minX
        let step = max(1, facePixelWidth / 100)
        let radius = max(2, facePixelWidth / 45)
        var scored: [(point: CGPoint, score: Float)] = []

        for y in stride(from: minY + radius, through: maxY - radius, by: step) {
            for x in stride(from: minX + radius, through: maxX - radius, by: step) {
                let nx = CGFloat(x) / CGFloat(width)
                let ny = CGFloat(y) / CGFloat(height)
                let ellipseX = (nx - faceRect.midX) / max(0.0001, faceRect.width * 0.46)
                let ellipseY = (ny - faceRect.midY) / max(0.0001, faceRect.height * 0.48)
                guard ellipseX * ellipseX + ellipseY * ellipseY < 1 else { continue }
                let point = CGPoint(x: nx, y: ny)
                let exclusionRadius = faceRect.width * 0.11
                guard excludedLandmarks.allSatisfy({ Self.distance($0, point) > exclusionRadius }) else {
                    continue
                }

                let centerValue = luma[y * width + x]
                let ring = [
                    luma[(y - radius) * width + x],
                    luma[(y + radius) * width + x],
                    luma[y * width + x - radius],
                    luma[y * width + x + radius],
                    luma[(y - radius) * width + x - radius],
                    luma[(y - radius) * width + x + radius],
                    luma[(y + radius) * width + x - radius],
                    luma[(y + radius) * width + x + radius]
                ]
                let localMean = ring.reduce(0, +) / Float(ring.count)
                let contrast = abs(centerValue - localMean)
                let directionalEdge = max(
                    abs(ring[2] - ring[3]),
                    abs(ring[0] - ring[1])
                )
                let score = contrast - directionalEdge * 0.35
                if score > 0.055 { scored.append((point, score)) }
            }
        }

        var selected: [CGPoint] = []
        let suppressionDistance = max(faceRect.width, faceRect.height) * 0.065
        for candidate in scored.sorted(by: { $0.score > $1.score }) {
            guard selected.allSatisfy({ distance($0, candidate.point) > suppressionDistance }) else {
                continue
            }
            selected.append(candidate.point)
            if selected.count == maximumCount { break }
        }
        return selected
    }

    static func makeEyeMask(width: Int, height: Int, faces: [FaceLandmarks]) -> [Float] {
        let left = makeEyeMask(width: width, height: height, faces: faces, side: .leftEye)
        let right = makeEyeMask(width: width, height: height, faces: faces, side: .rightEye)
        return zip(left, right).map { max($0.0, $0.1) }
    }

    static func makeEyeMask(
        width: Int,
        height: Int,
        faces: [FaceLandmarks],
        side: FeatureRole
    ) -> [Float] {
        let ellipses = faces.compactMap { face -> Ellipse? in
            let eye = side == .leftEye ? face.leftEye : face.rightEye
            guard eye != .zero else { return nil }
            return Ellipse(
                center: eye,
                radiusX: max(0.006, face.faceRect.width * 0.09),
                radiusY: max(0.004, face.faceRect.height * 0.045)
            )
        }
        return makeSoftEllipseMask(width: width, height: height, ellipses: ellipses)
    }

    static func makeFaceMask(width: Int, height: Int, faces: [FaceLandmarks]) -> [Float] {
        makeSoftEllipseMask(width: width, height: height, ellipses: faces.map {
            Ellipse(
                center: CGPoint(x: $0.faceRect.midX, y: $0.faceRect.midY),
                radiusX: $0.faceRect.width * 0.48,
                radiusY: $0.faceRect.height * 0.5
            )
        })
    }

    static func makeDarkCirclesMask(width: Int, height: Int, faces: [FaceLandmarks]) -> [Float] {
        let ellipses = faces.flatMap { face in
            [face.leftEye, face.rightEye].compactMap { eye -> Ellipse? in
                guard eye != .zero else { return nil }
                return Ellipse(
                    center: CGPoint(x: eye.x, y: eye.y + face.faceRect.height * 0.055),
                    radiusX: face.faceRect.width * 0.105,
                    radiusY: face.faceRect.height * 0.04
                )
            }
        }
        return makeSoftEllipseMask(width: width, height: height, ellipses: ellipses)
    }

    static func makeTeethMask(width: Int, height: Int, faces: [FaceLandmarks]) -> [Float] {
        makeSoftEllipseMask(width: width, height: height, ellipses: faces.compactMap { face in
            guard face.mouth != .zero else { return nil }
            return Ellipse(
                center: face.mouth,
                radiusX: face.faceRect.width * 0.105,
                radiusY: face.faceRect.height * 0.035
            )
        })
    }

    static func makeNeckMask(width: Int, height: Int, faces: [FaceLandmarks]) -> [Float] {
        makeSoftEllipseMask(width: width, height: height, ellipses: faces.map { face in
            Ellipse(
                center: CGPoint(
                    x: face.faceRect.midX,
                    y: min(0.98, face.faceRect.maxY + face.faceRect.height * 0.16)
                ),
                radiusX: face.faceRect.width * 0.25,
                radiusY: face.faceRect.height * 0.22
            )
        })
    }

    private struct Ellipse {
        let center: CGPoint
        let radiusX: CGFloat
        let radiusY: CGFloat
    }

    private static func makeSoftEllipseMask(
        width: Int,
        height: Int,
        ellipses: [Ellipse]
    ) -> [Float] {
        guard width > 0, height > 0, !ellipses.isEmpty else {
            return width > 0 && height > 0 ? [Float](repeating: 0, count: width * height) : []
        }
        var mask = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            let normalizedY = (CGFloat(y) + 0.5) / CGFloat(height)
            for x in 0..<width {
                let normalizedX = (CGFloat(x) + 0.5) / CGFloat(width)
                for ellipse in ellipses {
                    let dx = (normalizedX - ellipse.center.x) / max(0.0001, ellipse.radiusX)
                    let dy = (normalizedY - ellipse.center.y) / max(0.0001, ellipse.radiusY)
                    let distance = sqrt(dx * dx + dy * dy)
                    let value = Float(min(1, max(0, (1 - distance) / 0.18)))
                    mask[y * width + x] = max(mask[y * width + x], value)
                }
            }
        }
        // Measured BLOCKED(original parity): the native per-face matting head is
        // compiled C++ inside IC::Automation::SmartAnalysis - GetFaceStatistics
        // (symbol at 0x1ad558f) and the GetFaceMaskRGB16 pipeline, whose logged
        // stages are measured: downscale the input, convert to BGR and sqrt,
        // initialize the mask, apply GrabCut, then convert to a 16-bit output
        // mask. The bundled model assets are FaceDetectionFP16-1080/640.mlmodelc,
        // faceMesh.onnx and FaceMaskingModel.mlmodelc. The GrabCut kernel is not
        // statically portable, so the port keeps these synthetic landmark masks
        // (spatially isolated ellipses) until the matting heads are recoverable;
        // the per-person/feature UUID + crop records the native stores remain
        // documented in the ZRETOUCHINGLAYER record law above.
        return mask
    }

    private struct LumaRaster {
        let samples: [Float]
        let width: Int
        let height: Int
    }

    private static func makeLumaRaster(
        from image: CGImage,
        maximumDimension: Int
    ) -> LumaRaster? {
        let scale = min(1, CGFloat(maximumDimension) / CGFloat(max(image.width, image.height)))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        var bytes = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return LumaRaster(
            samples: bytes.map { Float($0) / 255 },
            width: width,
            height: height
        )
    }

    private static func maskSize(for imageSize: CGSize, maximumDimension: Int) -> (width: Int, height: Int) {
        guard imageSize.width > 0, imageSize.height > 0 else { return (0, 0) }
        let scale = CGFloat(maximumDimension) / max(imageSize.width, imageSize.height)
        return (
            max(1, Int((imageSize.width * scale).rounded())),
            max(1, Int((imageSize.height * scale).rounded()))
        )
    }

    private static func distance(_ lhs: CGPoint, _ rhs: CGPoint) -> CGFloat {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }
}
