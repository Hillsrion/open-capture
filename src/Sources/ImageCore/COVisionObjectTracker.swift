import Foundation
import CoreGraphics

/// Structure representing a detected subject for AI Crop.
public struct COVisionSubject: Codable, Equatable {
    public var rect: CGRect
    public var confidence: Float
    public var label: String
    
    public init(rect: CGRect, confidence: Float = 1.0, label: String = "subject") {
        self.rect = rect
        self.confidence = confidence
        self.label = label
    }
}

/// Reconstructed Vision-based object tracker for AI Crop (Consistency).
/// Provides detection and tracking of subjects to calculate stable crop rectangles.
public class COVisionObjectTracker {
    public static let shared = COVisionObjectTracker()
    
    private init() {}
    
    /// Detects the primary subject in an image.
    public func detectSubject(in imagePath: String, completion: @escaping (COVisionSubject?) -> Void) {
        let url = URL(fileURLWithPath: imagePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            DispatchQueue.main.async { completion(nil) }
            return
        }

        SubjectMaskingEngine.shared.selectSubjectResult(
            for: PathImageProvider(url: url)
        ) { result in
            completion(result.flatMap { Self.primarySubject(from: $0) })
        }
    }
    
    /// Detects multiple subjects.
    public func detectSubjects(in imagePath: String, completion: @escaping ([COVisionSubject]) -> Void) {
        // Measured BLOCKED(original parity): per-instance identities come from the
        // compiled segmentation session - IC_SegmentationSessionFindMaskAtPoint /
        // FindMaskFromRectangle return region masks over the session family
        // (CreateV1 0x11e173c), which is how the native separates foreground
        // instances - but the instance semantics are compiled inside the model
        // wrapper. The combined foreground stays the port's only faithful surface.
        detectSubject(in: imagePath) { subject in
            if let s = subject {
                completion([s])
            } else {
                completion([])
            }
        }
    }

    /// Finds the strongest connected foreground component and reports its
    /// normalized top-left bounding rectangle.
    static func primarySubject(
        from result: ICMaskResult,
        threshold: Float = 0.35
    ) -> COVisionSubject? {
        let width = result.width
        let height = result.height
        let samples = result.samples
        guard width > 0, height > 0, samples.count == width * height else { return nil }

        var visited = [Bool](repeating: false, count: samples.count)
        var best: Component?
        var queue = [Int]()
        queue.reserveCapacity(samples.count / 8)

        for start in samples.indices where !visited[start] && samples[start] >= threshold {
            visited[start] = true
            queue.removeAll(keepingCapacity: true)
            queue.append(start)
            var cursor = 0
            var component = Component(seed: start, width: width)

            while cursor < queue.count {
                let index = queue[cursor]
                cursor += 1
                let x = index % width
                let y = index / width
                component.include(x: x, y: y, confidence: samples[index])

                if x > 0 { append(index - 1, samples: samples, threshold: threshold, visited: &visited, queue: &queue) }
                if x + 1 < width { append(index + 1, samples: samples, threshold: threshold, visited: &visited, queue: &queue) }
                if y > 0 { append(index - width, samples: samples, threshold: threshold, visited: &visited, queue: &queue) }
                if y + 1 < height { append(index + width, samples: samples, threshold: threshold, visited: &visited, queue: &queue) }
            }

            if let current = best {
                if component.pixelCount > current.pixelCount
                    || component.pixelCount == current.pixelCount
                    && component.confidenceTotal > current.confidenceTotal {
                    best = component
                }
            } else {
                best = component
            }
        }

        guard let best, best.pixelCount > 0 else { return nil }
        let rect = CGRect(
            x: CGFloat(best.minX) / CGFloat(width),
            y: CGFloat(best.minY) / CGFloat(height),
            width: CGFloat(best.maxX - best.minX + 1) / CGFloat(width),
            height: CGFloat(best.maxY - best.minY + 1) / CGFloat(height)
        )
        return COVisionSubject(
            rect: rect,
            confidence: min(1, max(0, best.confidenceTotal / Float(best.pixelCount))),
            label: "foreground"
        )
    }

    private static func append(
        _ index: Int,
        samples: [Float],
        threshold: Float,
        visited: inout [Bool],
        queue: inout [Int]
    ) {
        guard !visited[index], samples[index] >= threshold else { return }
        visited[index] = true
        queue.append(index)
    }

    private struct Component {
        var minX: Int
        var maxX: Int
        var minY: Int
        var maxY: Int
        var pixelCount = 0
        var confidenceTotal: Float = 0

        init(seed: Int, width: Int) {
            let x = seed % width
            let y = seed / width
            minX = x
            maxX = x
            minY = y
            maxY = y
        }

        mutating func include(x: Int, y: Int, confidence: Float) {
            minX = min(minX, x)
            maxX = max(maxX, x)
            minY = min(minY, y)
            maxY = max(maxY, y)
            pixelCount += 1
            confidenceTotal += confidence
        }
    }
}

private struct PathImageProvider: ICImageMetadataProvider {
    let url: URL

    var displayName: String { url.lastPathComponent }
    var maskingImageURL: URL? { url }
}
