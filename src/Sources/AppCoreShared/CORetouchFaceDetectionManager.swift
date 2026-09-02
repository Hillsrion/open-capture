import AppKit
import CoreGraphics
import Foundation
import ImageCore
import Vision

/// Coordinates real face landmarks and portrait retouch layer creation.
public final class CORetouchFaceDetectionManager {
    public static let shared = CORetouchFaceDetectionManager()

    private init() {}

    public struct FaceLandmarks: Equatable, Sendable {
        public var faceRect: CGRect
        public var leftEye: CGPoint
        public var rightEye: CGPoint
        public var nose: CGPoint
        public var mouth: CGPoint
        public var blemishes: [CGPoint]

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

    /// Detects every visible face and converts Vision's lower-left coordinates to
    /// the normalized top-left image coordinates used by masks and repair arrows.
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
                let request = VNDetectFaceLandmarksRequest()
                let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up)
                try handler.perform([request])
                let raster = Self.makeLumaRaster(from: cgImage, maximumDimension: 1_024)
                let faces = (request.results ?? []).compactMap {
                    Self.faceLandmarks(from: $0, lumaRaster: raster)
                }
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
        detectFaceFeatures(in: variant) { [weak variant] faces in
            guard let variant, variant.isAlive, let sourceImage = variant.image else {
                completion?(0)
                return
            }
            guard !faces.isEmpty else {
                print("[CORetouchFaceDetectionManager] No faces detected for retouch.")
                completion?(0)
                return
            }

            let imageSize = variant.image?.fullImage?.size ?? .zero
            let maskSize = Self.maskSize(for: imageSize, maximumDimension: 512)
            let blemishes = faces.flatMap(\.blemishes)
            let eyePoints = faces.flatMap { [$0.leftEye, $0.rightEye] }.filter { $0 != .zero }

            COUndoRedoManager.shared.performGrouped(for: variant, actionName: "AI Portrait Retouch") {
                if !blemishes.isEmpty {
                    let healLayer = COLayerManager.shared.createLayer(
                        for: variant,
                        name: "AI Blemish Removal",
                        type: .heal
                    )
                    for blemish in blemishes {
                        let source = RetouchEngine.shared.autoPickSource(
                            for: blemish,
                            in: sourceImage
                        )
                        healLayer.repairArrows.append(RepairArrow(
                            source: source,
                            destination: blemish,
                            type: .heal,
                            radius: 0.008,
                            hardness: 0.35
                        ))
                    }
                }

                if maskSize.width > 0, maskSize.height > 0, !eyePoints.isEmpty {
                    let eyeLayer = COLayerManager.shared.createLayer(
                        for: variant,
                        name: "AI Eye Sharpening",
                        type: .adjustment
                    )
                    let eyeMask = Self.makeEyeMask(
                        width: maskSize.width,
                        height: maskSize.height,
                        faces: faces
                    )
                    eyeLayer.setMask(eyeMask, width: maskSize.width, height: maskSize.height)
                    if eyeLayer.mcLayer == nil { eyeLayer.mcLayer = MCAdjLayer(dictionary: [:]) }
                    eyeLayer.mcLayer?.setObject(100.0, forKey: "ZSHARP_AMOUNT")
                    eyeLayer.mcLayer?.setObject(1.2, forKey: "ZSHARP_RADIUS")
                }

                variant.isModified = true
            }
            print("[CORetouchFaceDetectionManager] Retouched \(faces.count) detected face(s).")
            completion?(faces.count)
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
        guard width > 0, height > 0 else { return [] }
        var mask = [Float](repeating: 0, count: width * height)
        for face in faces {
            let radius = max(0.006, face.faceRect.width * 0.075)
            for eye in [face.leftEye, face.rightEye] where eye != .zero {
                let minX = max(0, Int((eye.x - radius) * CGFloat(width)))
                let maxX = min(width - 1, Int((eye.x + radius) * CGFloat(width)))
                let minY = max(0, Int((eye.y - radius) * CGFloat(height)))
                let maxY = min(height - 1, Int((eye.y + radius) * CGFloat(height)))
                for y in minY...maxY {
                    for x in minX...maxX {
                        let nx = (CGFloat(x) + 0.5) / CGFloat(width)
                        let ny = (CGFloat(y) + 0.5) / CGFloat(height)
                        let normalizedDistance = distance(CGPoint(x: nx, y: ny), eye) / radius
                        let value = Float(min(1, max(0, (1 - normalizedDistance) / 0.45)))
                        mask[y * width + x] = max(mask[y * width + x], value)
                    }
                }
            }
        }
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
