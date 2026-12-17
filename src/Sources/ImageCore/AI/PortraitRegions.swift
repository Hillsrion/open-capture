import Compression
import Foundation

/// A cropped, upright label map at preview resolution. The companion carries
/// these bytes across undo and reopen, independently of any installed model.
/// Each byte describes a region or a quantized tooth weight, never a color.
package struct PortraitRegions: Equatable, Codable, Sendable {
  package enum Part {
    case skin, neck, underEyes, teeth, leftIris, rightIris, leftSclera, rightSclera
    case bothIrises, bothSclerae

    func coverage(_ label: UInt8) -> Float {
      switch self {
      case .skin: return label == 1 || label == 3 ? 1 : 0
      case .neck: return label == 2 ? 1 : 0
      case .underEyes: return label == 3 ? 1 : 0
      case .leftIris: return label == 4 ? 1 : 0
      case .rightIris: return label == 5 ? 1 : 0
      case .leftSclera: return label == 6 ? 1 : 0
      case .rightSclera: return label == 7 ? 1 : 0
      case .bothIrises: return label == 4 || label == 5 ? 1 : 0
      case .bothSclerae: return label == 6 || label == 7 ? 1 : 0
      case .teeth: return label >= 8 ? Float(label - 7) / 248 : 0
      }
    }
  }

  private let x: Int
  private let y: Int
  private let width: Int
  private let height: Int
  private let payload: Data
  private static let byteLimit = 24 * 1024

  init?(x: Int, y: Int, width: Int, height: Int, labels: [UInt8]) {
    guard width > 0, height > 0, width <= 1600, height <= 1600, labels.count == width * height
    else { return nil }
    var encoded = [UInt8](repeating: 0, count: Self.byteLimit)
    let size = labels.withUnsafeBufferPointer {
      compression_encode_buffer(
        &encoded, Self.byteLimit, $0.baseAddress!, $0.count, nil, COMPRESSION_LZFSE)
    }
    guard size > 0 else { return nil }
    self.x = x
    self.y = y
    self.width = width
    self.height = height
    payload = Data(encoded.prefix(size))
  }

  package struct Decoded {
    let map: PortraitRegions
    let imageWidth: Int
    let imageHeight: Int
    let labels: [UInt8]

    package var frame: CGRect {
      CGRect(x: map.x, y: map.y, width: map.width, height: map.height)
    }

    package func mask(_ part: Part, face: CGRect) -> ICMaskResult? {
      guard labels.contains(where: { part.coverage($0) > 0 }) else { return nil }
      var samples = labels.map(part.coverage)
      guard part == .skin else {
        return ICMaskResult(samples: samples, width: map.width, height: map.height)
      }
      // The classifier can follow skin all the way to a crop boundary.
      // Keep a narrow guard inside that boundary for the bilinear and
      // Lanczos footprints, then feather inward. Small faces keep a core.
      let rect = face.applying(CGAffineTransform(scaleX: CGFloat(imageWidth), y: CGFloat(imageHeight)))
      let margin = min(6, min(rect.width, rect.height) * 0.08)
      guard margin > 0 else { return nil }
      for row in 0..<map.height {
        let y = CGFloat(map.y + row) + 0.5
        let vertical = min(y - rect.minY, rect.maxY - y)
        for column in 0..<map.width {
          let i = row * map.width + column
          if samples[i] == 0 { continue }
          let x = CGFloat(map.x + column) + 0.5
          let distance = min(vertical, x - rect.minX, rect.maxX - x)
          let t = Float(max(0, min(1, (distance - margin) / margin)))
          samples[i] *= t * t * (3 - 2 * t)
        }
      }
      guard samples.contains(where: { $0 > 0 }) else { return nil }
      return ICMaskResult(samples: samples, width: map.width, height: map.height)
    }
  }

  package func decoded(for size: CGSize) -> Decoded? {
    guard (1...1600).contains(size.width), (1...1600).contains(size.height),
      size.width.rounded() == size.width, size.height.rounded() == size.height,
      x >= 0, y >= 0, width > 0, height > 0, x <= Int(size.width) - width,
      y <= Int(size.height) - height, !payload.isEmpty, payload.count <= Self.byteLimit
    else { return nil }
    let count = width * height
    // One sentinel byte detects oversized payloads even when the decoder
    // would otherwise stop silently at the end of the destination.
    var bytes = [UInt8](repeating: 0, count: count + 1)
    let result = payload.withUnsafeBytes { source in
      compression_decode_buffer(
        &bytes, count + 1, source.bindMemory(to: UInt8.self).baseAddress!,
        source.count, nil, COMPRESSION_LZFSE)
    }
    guard result == count else { return nil }
    bytes.removeLast()
    return Decoded(
      map: self, imageWidth: Int(size.width), imageHeight: Int(size.height), labels: bytes)
  }
}
