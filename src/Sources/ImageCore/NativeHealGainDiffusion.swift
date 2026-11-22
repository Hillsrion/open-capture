/// Scalar port of ImageCore's TiledCoverSolve at 0x1280ba8. Solve one
/// channel in log-gain space, with confidence shared across RGB channels.
enum NativeHealGainDiffusion {
    static func solve(observations: [Float], confidence: [Float], width: Int, height: Int) -> [Float]? {
        let (count, overflow) = width.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, !overflow, count == observations.count,
              count == confidence.count, count > 1, count <= Int(Int32.max) / 1000,
              observations.allSatisfy(\.isFinite),
              confidence.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else { return nil }
        return solveLevel(observations, confidence, width, height)
    }

    private static func solveLevel(_ observations: [Float], _ confidence: [Float], _ width: Int, _ height: Int) -> [Float] {
        var values: [Float]
        if min(width, height) >= 2, max(width, height) >= 5 {
            let coarseWidth = (width + 1) / 2, coarseHeight = (height + 1) / 2
            let coarseCount = coarseWidth * coarseHeight
            var coarseObservations = [Float](repeating: 0, count: coarseCount)
            var coarseConfidence = coarseObservations
            for j in 0..<coarseHeight {
                let top = 2 * j * width, bottom = min(2 * j + 1, height - 1) * width
                for i in 0..<coarseWidth {
                    let left = 2 * i, right = min(left + 1, width - 1)
                    let a = top + left, b = top + right, c = bottom + left, d = bottom + right
                    let offset = j * coarseWidth + i
                    // Repeat the last fine-grid row/column, then average
                    // observations and sum (not average) their confidences.
                    coarseObservations[offset] = (((observations[a] + observations[b]) + observations[c]) + observations[d]) * 0.25
                    coarseConfidence[offset] = ((confidence[a] + confidence[b]) + confidence[c]) + confidence[d]
                }
            }
            let coarse = solveLevel(coarseObservations, coarseConfidence, coarseWidth, coarseHeight)
            values = [Float](repeating: 0, count: observations.count)
            for y in 0..<height {
                for x in 0..<width {
                    values[y * width + x] = coarse[(y / 2) * coarseWidth + x / 2]
                }
            }
        } else {
            values = observations
        }

        var next = [Float](repeating: 0, count: values.count)
        for _ in 0..<(1000 * (width + height)) {
            var converged = true
            for y in 0..<height {
                for x in 0..<width {
                    let i = y * width + x
                    let weight = confidence[i]
                    if weight >= 1 {
                        next[i] = observations[i]
                        continue
                    }
                    var sum: Float = 0
                    var degree = 0
                    if x > 0 { sum += values[i - 1]; degree += 1 }
                    if y > 0 { sum += values[i - width]; degree += 1 }
                    if x + 1 < width { sum += values[i + 1]; degree += 1 }
                    if y + 1 < height { sum += values[i + width]; degree += 1 }
                    let local = weight * observations[i]
                    let neighbors = ((1 - weight) / Float(degree)) * sum
                    next[i] = local + neighbors
                    if abs(next[i] - values[i]) > 0.001 { converged = false }
                }
            }
            swap(&values, &next)
            if converged { break }
        }
        return values
    }
}
