import CoreGraphics
import CoreML
import Foundation

/// The FaceMaskingModel expects a polar transform per face, not a list
/// of normalized boxes. See ImageCore FaceMasks and ParseFace.
package enum PortraitParser {
  enum Failure: Error { case invalidOutput, invalidRegion, encoding }

  private static let model = Result {
    let configuration = MLModelConfiguration()
    configuration.computeUnits = .cpuOnly
    return try FaceMaskingModel(configuration: configuration).model
  }

  package static var available: Bool { (try? model.get()) != nil }
  static let side = 513
  static let count = side * side

  struct Region {
    let center: SIMD2<Float>
    let radius: Float

    init(_ rect: CGRect, width: Int, height: Int) {
      let w = Float(width)
      let h = Float(height)
      let extent = max(Float(rect.width) * w, Float(rect.height) * h)
      let box = Float(max(1, Int(extent.rounded()) * 5 / 4))
      radius = Float(Double(box) / sqrt(Double.pi))
      center = SIMD2(Float(rect.midX) * w, Float(rect.midY) * h)
    }

    func source(_ u: Int, _ v: Int) -> SIMD2<Float> {
      let theta = (Float(2 * Double.pi) / Float(side)) * Float(v)
      let delta = SIMD2(cosf(theta), sinf(theta))
      let squares = (SIMD2<Float>(repeating: radius * radius) * delta) * delta
      let scale = (radius * radius) / sqrtf(squares.sum())
      return center + delta * (scale * atanhf(Float(u) / Float(side)))
    }

    func index(_ x: Int, _ y: Int) -> Int? {
      let d = SIMD2(Float(x), Float(y)) - center
      let length = sqrtf((d * d).sum())
      let u = Int((tanhf(length / radius) * Float(side)).rounded(.toNearestOrEven))
      var v = atan2f(d.y, d.x) * (1 / Float(2 * Double.pi)) * Float(side)
      if v < 0 { v += Float(side) }
      guard u < side else { return nil }
      return Int(v.rounded(.toNearestOrEven)) % side * side + u
    }
  }

  static func sample(_ raster: PortraitDetector.Raster, _ p: SIMD2<Float>, _ channel: Int) -> Float
  {
    let a = Int((p.x * 32).rounded(.toNearestOrEven))
    let b = Int((p.y * 32).rounded(.toNearestOrEven))
    let x = a >> 5
    let y = b >> 5
    let dx = a & 31
    let dy = b & 31
    func value(_ x: Int, _ y: Int) -> Int {
      guard x >= 0, x < raster.width, y >= 0, y < raster.height else { return 0 }
      return Int(raster.pixels[(y * raster.width + x) * 4 + channel])
    }
    let top = value(x, y) * (32 - dx) + value(x + 1, y) * dx
    let bottom = value(x, y + 1) * (32 - dx) + value(x + 1, y + 1) * dx
    return Float((top * (32 - dy) + bottom * dy + 512) >> 10) / 128 - 1
  }

  static func parse(_ raster: PortraitDetector.Raster, region: Region, model: MLModel) throws
    -> [UInt8]
  {
    let input = try MLMultiArray(shape: [1, 3, 513, 513], dataType: .float32)
    let roi = try MLMultiArray(shape: [1, 15], dataType: .float32)
    roi.dataPointer.assumingMemoryBound(to: Float.self).update(repeating: 0, count: 15)
    let ptr = input.dataPointer.assumingMemoryBound(to: Float.self)
    for v in 0..<side {
      for u in 0..<side {
        let p = region.source(u, v)
        for c in 0..<3 { ptr[c * count + v * side + u] = sample(raster, p, c) }
      }
    }
    let features = try MLDictionaryFeatureProvider(dictionary: ["input": input, "rois": roi])
    guard
      let out = try model.prediction(from: features).featureValue(for: "output")?.multiArrayValue,
      out.shape.map(\.intValue) == [1, 14, side, side], out.dataType == .float32
    else {
      throw Failure.invalidOutput
    }
    var classes = [UInt8](repeating: 0, count: count)
    out.withUnsafeBytes { bytes in
      let values = bytes.bindMemory(to: Float.self)
      let strides = out.strides.map(\.intValue)
      for i in 0..<count {
        let base = i / side * strides[2] + i % side * strides[3]
        var best = values[base]
        for c in 1..<14 {
          let score = values[base + c * strides[1]]
          if score > best {
            classes[i] = UInt8(c)
            best = score
          }
        }
      }
    }
    return classes
  }

  // TeethMask::createMask, arm64 0x106d070. The thresholds at
  // 0x1ad4830 and 0x1ad4840 are in degrees and percent. This port
  // samples preview sRGB. The reference samples a separate RAW render.
  static func teethWeight(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> UInt8 {
    let r = Double(red)
    let g = Double(green)
    let b = Double(blue)
    let high = max(r, g, b)
    let delta = high - min(r, g, b)
    guard high > 0 else { return 0 }
    let saturation = Float(delta / high * 100)
    let value = Float(high / 255 * 100)
    var hue: Float = 0
    if delta != 0 {
      if high == r {
        hue = Float((g - b) / delta * 60)
      } else if high == g {
        hue = Float(((b - r) / delta + 2) * 60)
      } else {
        hue = Float(((r - g) / delta + 4) * 60)
      }
      if hue < 0 { hue += 360 }
    }
    func ramp(_ distance: Float, _ margin: Float) -> Float {
      let t = 1 - max(0, min(distance / margin, 1))
      return t * t * (3 - 2 * t)
    }
    let distance = min(max(36 - hue, hue - 72), 360 - hue + 36)
    let chromatic = ramp(distance, 21) * ramp(saturation - 64, 19)
    let neutral: Float = saturation < 12.5 ? 1 - powf(saturation / 12.5, 3) : 0
    return UInt8(max(0, min(248, max(neutral, chromatic) * ramp(30 - value, 10) * 248)))
  }

  /// Approximation for the separate IrisMask stage. Estimate the valley
  /// between the darker iris and the white of each eye independently.
  static func irisThreshold(_ histogram: [Int]) -> Int {
    let count = histogram.reduce(0, +)
    let total = histogram.enumerated().reduce(0) { $0 + $1.offset * $1.element }
    var n = 0
    var sum = 0
    var threshold = 255
    var best = 0.0
    for (shade, samples) in histogram.enumerated() where samples > 0 {
      n += samples
      sum += shade * samples
      if n == count { break }
      let diff = Double(sum) / Double(n) - Double(total - sum) / Double(count - n)
      let score = Double(n) * Double(count - n) * diff * diff
      if score > best {
        threshold = shade
        best = score
      }
    }
    return threshold
  }

  package static func regions(in image: CGImage, faces: [CGRect]) throws -> [PortraitRegions] {
    guard !faces.isEmpty else { return [] }
    let raster = try PortraitDetector.Raster(image)
    let predictor = try model.get()
    return try faces.map { face in
      try autoreleasepool {
        guard !face.isEmpty, CGRect(x: 0, y: 0, width: 1, height: 1).contains(face),
          raster.width <= 1600, raster.height <= 1600
        else { throw Failure.invalidRegion }
        let region = Region(face, width: raster.width, height: raster.height)
        let labels = try parse(raster, region: region, model: predictor)
        return try restore(labels, raster: raster, region: region, face: face)
      }
    }
  }

  static func restore(
    _ classes: [UInt8], raster: PortraitDetector.Raster, region: Region, face: CGRect
  ) throws -> PortraitRegions {
    let rect = face.applying(
      CGAffineTransform(scaleX: CGFloat(raster.width), y: CGFloat(raster.height)))
    let x0 = Int(rect.minX)
    let y0 = Int(rect.minY)
    let width = min(raster.width, Int(ceil(rect.maxX))) - x0
    let chin = min(raster.height, Int(ceil(rect.maxY)))
    let height = min(raster.height, chin + Int(rect.height * 0.4)) - y0
    var labels = [UInt8](repeating: 0, count: width * height)
    var eyeHistograms = Array(repeating: [Int](repeating: 0, count: 256), count: 2)
    var eyes: [(index: Int, shade: Int)] = []
    var lowerLids = [Int](repeating: -1, count: width)
    // SimpleFacePart bit table at 0x1ad34d4: 0x42 = skin and nose,
    // 0x10/0x20 = the two eyes, 0x100 = mouth interior. Neither lip
    // belongs to the teeth mask, even for an extremely pale lip.
    for row in 0..<height {
      let y = y0 + row
      for col in 0..<width {
        let x = x0 + col
        let i = row * width + col
        guard let p = region.index(x, y) else { continue }
        if y >= chin {
          if classes[p] == 12 && abs(CGFloat(x) - rect.midX) < 0.36 * rect.width { labels[i] = 2 }
          continue
        }
        let rgb = 4 * (y * raster.width + x)
        switch classes[p] {
        case 1, 6: labels[i] = 1
        case 4, 5:
          let shade =
            (Int(raster.pixels[rgb]) * 77 + Int(raster.pixels[rgb + 1]) * 150 + Int(
              raster.pixels[rgb + 2]) * 29) >> 8
          labels[i] = classes[p]
          eyeHistograms[Int(classes[p]) - 4][shade] += 1
          eyes.append((i, shade))
          lowerLids[col] = row
        case 8:
          let weight = teethWeight(
            raster.pixels[rgb], raster.pixels[rgb + 1], raster.pixels[rgb + 2])
          if weight > 0 { labels[i] = weight + 7 }
        default: break
        }
      }
    }
    let thresholds = eyeHistograms.map(irisThreshold)
    for (i, shade) in eyes where shade > thresholds[Int(labels[i]) - 4] { labels[i] += 2 }
    // Restrict the under-eye estimate to skin below the segmented lids.
    let depth = max(1, Int(rect.height * 0.07))
    for (col, lid) in lowerLids.enumerated() where lid >= 0 {
      for y in (lid + 1)..<min(height, lid + 1 + depth) where labels[y * width + col] == 1 {
        labels[y * width + col] = 3
      }
    }
    guard let result = PortraitRegions(x: x0, y: y0, width: width, height: height, labels: labels)
    else { throw Failure.encoding }
    return result
  }
}
