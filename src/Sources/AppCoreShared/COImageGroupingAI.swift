import Combine
import Foundation
import ImageCore
import ImageIO
import Vision

/// Reconstructed image grouping used by the Browser and import window.
///
/// Capture One 16.7 computes and compares proprietary ImageCore similarity
/// descriptors. This implementation preserves that data flow with Vision feature
/// prints and uses capture time as supporting burst metadata.
public final class COImageGroupingAI: ObservableObject {
    public struct Group: Identifiable {
        public let id = UUID()
        public let name: String
        public var urls: [URL]
    }

    @Published public private(set) var groups: [Group] = []
    @Published public private(set) var isGrouping = false

    /// Higher values require stronger visual and temporal similarity.
    @Published public var similarityThreshold: Double = 0.8

    private struct Candidate {
        let url: URL
        let captureDate: Date?
        let featurePrint: VNFeaturePrintObservation?
    }

    private let processingQueue = DispatchQueue(
        label: "com.captureone.image-grouping",
        qos: .userInitiated
    )
    private let generationLock = NSLock()
    private var generation = 0

    public init() {}

    /// Groups URLs without blocking the Browser while descriptors are generated.
    public func performGrouping(urls: [URL]) {
        let currentGeneration = beginGeneration()
        let threshold = min(1, max(0, similarityThreshold))

        guard !urls.isEmpty else {
            publish(groups: [], generation: currentGeneration)
            return
        }

        setGrouping(true, generation: currentGeneration)
        processingQueue.async { [weak self] in
            guard let self else { return }

            var candidates: [Candidate] = []
            candidates.reserveCapacity(urls.count)
            for url in urls {
                guard self.isCurrentGeneration(currentGeneration) else { return }
                candidates.append(Candidate(
                    url: url,
                    captureDate: Self.captureDate(for: url),
                    featurePrint: Self.featurePrint(for: url)
                ))
            }
            guard self.isCurrentGeneration(currentGeneration) else { return }

            var dates: [URL: Date] = [:]
            var descriptors: [URL: VNFeaturePrintObservation] = [:]
            for candidate in candidates {
                dates[candidate.url] = candidate.captureDate
                descriptors[candidate.url] = candidate.featurePrint
            }
            let clusters = Self.clusteredURLs(
                urls: urls,
                captureDates: dates,
                threshold: threshold
            ) { first, second in
                guard let firstPrint = descriptors[first],
                      let secondPrint = descriptors[second] else {
                    return nil
                }
                return Self.visualSimilarity(firstPrint, secondPrint)
            }

            // BLOCKED on the compiled engine: ImageCore's similarity family
            // (IC_CreateSimilarityProcessor 0x11df46c, IC_CalculateSimilarityDescriptor
            // 0x11df5bc, IC_CalculateSimilarityDescriptorV1 0x11df974,
            // IC_CalculateSimilarityDescriptorFromBitmap 0x11dfd34,
            // IC_CompareSimilarityDescriptors 0x11e0148) holds the descriptor format
            // and threshold mapping; until those are recovered, Vision's feature
            // print and calibrated affinity remain the stand-in.
            let result = clusters.enumerated().map { index, groupedURLs in
                Group(name: "Group \(index + 1)", urls: groupedURLs)
            }
            self.publish(groups: result, generation: currentGeneration)
        }
    }

    /// Invalidates in-flight work and clears all grouping state.
    public func cancelGrouping() {
        let currentGeneration = beginGeneration()
        publish(groups: [], generation: currentGeneration)
    }

    private func beginGeneration() -> Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        generation += 1
        return generation
    }

    private func isCurrentGeneration(_ value: Int) -> Bool {
        generationLock.lock()
        defer { generationLock.unlock() }
        return generation == value
    }

    private func publish(groups: [Group], generation: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isCurrentGeneration(generation) else { return }
            self.groups = groups
            self.isGrouping = false
        }
    }

    private func setGrouping(_ value: Bool, generation: Int) {
        let update = { [weak self] in
            guard let self, self.isCurrentGeneration(generation) else { return }
            self.isGrouping = value
        }
        if Thread.isMainThread {
            update()
        } else {
            DispatchQueue.main.async(execute: update)
        }
    }

    /// Greedy complete-link clustering keeps every image in a group above the
    /// requested threshold, avoiding chains where only neighbouring frames match.
    static func clusteredURLs(
        urls: [URL],
        captureDates: [URL: Date],
        threshold: Double,
        visualSimilarity: (URL, URL) -> Double?
    ) -> [[URL]] {
        let clampedThreshold = min(1, max(0, threshold))
        var clusters: [[URL]] = []

        for url in urls {
            var bestClusterIndex: Int?
            var bestClusterSimilarity = -Double.infinity

            for (index, cluster) in clusters.enumerated() {
                let scores = cluster.compactMap { member -> Double? in
                    guard let visualScore = visualSimilarity(url, member) else { return nil }
                    return combinedSimilarity(
                        visual: visualScore,
                        firstDate: captureDates[url],
                        secondDate: captureDates[member]
                    )
                }
                guard scores.count == cluster.count, let weakestMatch = scores.min() else { continue }
                if weakestMatch >= clampedThreshold && weakestMatch > bestClusterSimilarity {
                    bestClusterIndex = index
                    bestClusterSimilarity = weakestMatch
                }
            }

            if let bestClusterIndex {
                clusters[bestClusterIndex].append(url)
            } else {
                clusters.append([url])
            }
        }

        return clusters
    }

    private static func combinedSimilarity(
        visual: Double,
        firstDate: Date?,
        secondDate: Date?
    ) -> Double {
        let visualScore = min(1, max(0, visual))
        guard let firstDate, let secondDate else { return visualScore }

        let gap = abs(firstDate.timeIntervalSince(secondDate))
        let temporalScore = exp(-gap / 120)
        return visualScore * 0.88 + temporalScore * 0.12
    }

    private static func featurePrint(for url: URL) -> VNFeaturePrintObservation? {
        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(url: url, options: [:])
        do {
            try handler.perform([request])
            return request.results?.first as? VNFeaturePrintObservation
        } catch {
            return nil
        }
    }

    private static func visualSimilarity(
        _ first: VNFeaturePrintObservation,
        _ second: VNFeaturePrintObservation
    ) -> Double? {
        var distance: Float = 0
        do {
            try first.computeDistance(&distance, to: second)
            // Vision distances are unbounded. This smooth mapping gives the public
            // 0...1 threshold the same direction as ImageCore's comparison score.
            return exp(-Double(distance) / 10)
        } catch {
            return nil
        }
    }

    private static func captureDate(for url: URL) -> Date? {
        if let source = OriginalImageInput.imageSource(at: url),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] {
            if let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
               let value = (exif[kCGImagePropertyExifDateTimeOriginal as String] as? String)
                ?? (exif[kCGImagePropertyExifDateTimeDigitized as String] as? String),
               let date = exifDateFormatter().date(from: value) {
                return date
            }

            if let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any],
               let value = tiff[kCGImagePropertyTIFFDateTime as String] as? String,
               let date = exifDateFormatter().date(from: value) {
                return date
            }
        }

        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.creationDate] as? Date) ?? (attributes?[.modificationDate] as? Date)
    }

    private static func exifDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }
}
