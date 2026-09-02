import CoreGraphics
import Foundation

/// Pixel-based source search for Heal and Clone operations.
public final class RetouchEngine {
    public static let shared = RetouchEngine()

    private struct Raster {
        let rgba: [UInt8]
        let width: Int
        let height: Int
    }

    private let cacheLock = NSLock()
    private var cachedRaster: (url: URL, modificationDate: Date?, raster: Raster)?

    private init() {}

    /// Finds a nearby patch with similar color and texture while avoiding another
    /// isolated high-contrast defect at the candidate center.
    public func autoPickSource(for targetPoint: CGPoint, in image: Any) -> CGPoint {
        print("[RetouchEngine] Auto-picking source for target at \(targetPoint)")
        if let provider = unwrapImageProvider(image),
           let raster = raster(for: provider),
           let source = Self.bestSourcePoint(
               target: targetPoint,
               rgba: raster.rgba,
               width: raster.width,
               height: raster.height
           ) {
            return source
        }
        return fallbackSource(for: targetPoint)
    }

    static func bestSourcePoint(
        target: CGPoint,
        rgba: [UInt8],
        width: Int,
        height: Int
    ) -> CGPoint? {
        guard width > 8,
              height > 8,
              rgba.count == width * height * 4,
              (0...1).contains(target.x),
              (0...1).contains(target.y) else { return nil }

        let targetX = min(width - 1, max(0, Int(target.x * CGFloat(width))))
        let targetY = min(height - 1, max(0, Int(target.y * CGFloat(height))))
        let minimumDimension = min(width, height)
        let patchRadius = max(2, minimumDimension / 90)
        guard targetX - patchRadius >= 0,
              targetY - patchRadius >= 0,
              targetX + patchRadius < width,
              targetY + patchRadius < height else { return nil }
        let searchRadii = [0.055, 0.09, 0.135, 0.19, 0.25].map {
            max(patchRadius * 3, Int(CGFloat(minimumDimension) * $0))
        }
        var best: (x: Int, y: Int, score: Float)?

        for radius in searchRadii {
            for angleIndex in 0..<24 {
                let angle = CGFloat(angleIndex) * 2 * .pi / 24
                let candidateX = targetX + Int((cos(angle) * CGFloat(radius)).rounded())
                let candidateY = targetY + Int((sin(angle) * CGFloat(radius)).rounded())
                guard candidateX - patchRadius >= 0,
                      candidateY - patchRadius >= 0,
                      candidateX + patchRadius < width,
                      candidateY + patchRadius < height else { continue }

                let score = patchDistance(
                    rgba: rgba,
                    width: width,
                    targetX: targetX,
                    targetY: targetY,
                    candidateX: candidateX,
                    candidateY: candidateY,
                    radius: patchRadius
                ) + centerDefectPenalty(
                    rgba: rgba,
                    width: width,
                    x: candidateX,
                    y: candidateY,
                    radius: patchRadius
                )
                if best == nil || score < best!.score {
                    best = (candidateX, candidateY, score)
                }
            }
        }

        guard let best else { return nil }
        return CGPoint(
            x: (CGFloat(best.x) + 0.5) / CGFloat(width),
            y: (CGFloat(best.y) + 0.5) / CGFloat(height)
        )
    }

    static func patchDistance(
        rgba: [UInt8],
        width: Int,
        targetX: Int,
        targetY: Int,
        candidateX: Int,
        candidateY: Int,
        radius: Int
    ) -> Float {
        let step = max(1, radius / 3)
        let excludedCenter = max(1, radius / 3)
        var difference: Float = 0
        var sampleCount: Float = 0
        for offsetY in stride(from: -radius, through: radius, by: step) {
            for offsetX in stride(from: -radius, through: radius, by: step) {
                if abs(offsetX) <= excludedCenter, abs(offsetY) <= excludedCenter { continue }
                let targetIndex = ((targetY + offsetY) * width + targetX + offsetX) * 4
                let candidateIndex = ((candidateY + offsetY) * width + candidateX + offsetX) * 4
                for channel in 0..<3 {
                    difference += abs(
                        Float(rgba[targetIndex + channel]) - Float(rgba[candidateIndex + channel])
                    ) / 255
                    sampleCount += 1
                }
            }
        }
        return sampleCount > 0 ? difference / sampleCount : .greatestFiniteMagnitude
    }

    private static func centerDefectPenalty(
        rgba: [UInt8],
        width: Int,
        x: Int,
        y: Int,
        radius: Int
    ) -> Float {
        let center = luma(rgba, index: (y * width + x) * 4)
        let ringPoints = [
            (x - radius, y), (x + radius, y),
            (x, y - radius), (x, y + radius),
            (x - radius, y - radius), (x + radius, y - radius),
            (x - radius, y + radius), (x + radius, y + radius)
        ]
        let ringMean = ringPoints.reduce(Float.zero) {
            $0 + luma(rgba, index: ($1.1 * width + $1.0) * 4)
        } / Float(ringPoints.count)
        return abs(center - ringMean) * 1.8
    }

    private static func luma(_ rgba: [UInt8], index: Int) -> Float {
        (0.2126 * Float(rgba[index])
            + 0.7152 * Float(rgba[index + 1])
            + 0.0722 * Float(rgba[index + 2])) / 255
    }

    private func raster(for provider: ICImageMetadataProvider) -> Raster? {
        guard let url = provider.maskingImageURL else { return nil }
        let modificationDate = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate

        cacheLock.lock()
        if let cachedRaster,
           cachedRaster.url == url,
           cachedRaster.modificationDate == modificationDate {
            cacheLock.unlock()
            return cachedRaster.raster
        }
        cacheLock.unlock()

        guard let prepared = try? SegmentationImagePreprocessor.prepare(
            imageURL: url,
            targetSize: 512,
            normalization: .zeroToOne
        ) else { return nil }
        let width = prepared.contentWidth
        let height = prepared.contentHeight
        let offsetX = Int(prepared.contentRect.minX.rounded())
        let offsetY = Int(prepared.contentRect.minY.rounded())
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            let sourceStart = ((y + offsetY) * prepared.targetSize + offsetX) * 4
            let destinationStart = y * width * 4
            pixels.replaceSubrange(
                destinationStart..<(destinationStart + width * 4),
                with: prepared.pixels[sourceStart..<(sourceStart + width * 4)]
            )
        }
        let raster = Raster(rgba: pixels, width: width, height: height)
        cacheLock.lock()
        cachedRaster = (url, modificationDate, raster)
        cacheLock.unlock()
        return raster
    }

    private func unwrapImageProvider(_ image: Any) -> ICImageMetadataProvider? {
        if let provider = image as? ICImageMetadataProvider { return provider }
        let mirror = Mirror(reflecting: image)
        if mirror.displayStyle == .optional,
           let value = mirror.children.first?.value as? ICImageMetadataProvider {
            return value
        }
        return nil
    }

    private func fallbackSource(for targetPoint: CGPoint) -> CGPoint {
        if (0...1).contains(targetPoint.x), (0...1).contains(targetPoint.y) {
            let horizontalOffset: CGFloat = targetPoint.x > 0.65 ? -0.12 : 0.12
            let verticalOffset: CGFloat = targetPoint.y > 0.65 ? -0.08 : 0.08
            // TODO(original parity): C1's private CCloneSrcInfo search also excludes
            // semantic face features and previously repaired regions. This fallback
            // remains only for undecodable/offline image sources.
            return CGPoint(
                x: max(0, min(1, targetPoint.x + horizontalOffset)),
                y: max(0, min(1, targetPoint.y + verticalOffset))
            )
        }
        return CGPoint(x: targetPoint.x + 120, y: targetPoint.y + 120)
    }
}
