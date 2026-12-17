import Foundation
import ImageCore
import ImageIO

extension RetouchSelectorCheck {
    /// Compare binary32 values in native order. The private reference
    /// stream is removed by run.sh and no face data appears in the log.
    static func compareDetector(_ files: [String], reference: String) throws {
        let bytes = try Data(contentsOf: URL(fileURLWithPath: reference))
        var cursor = 0
        func word() throws -> UInt32 {
            guard cursor + 4 <= bytes.count else { throw CheckFailed("Incomplete detector reference") }
            defer { cursor += 4 }
            return bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: cursor, as: UInt32.self) }
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600,
            kCGImageSourceShouldCacheImmediately: true
        ]
        var total = 0
        var mismatches = 0
        var worst = Float.zero
        for path in files {
            try autoreleasepool {
                let start = ProcessInfo.processInfo.systemUptime
                let url = URL(fileURLWithPath: path)
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                    throw CheckFailed("Unreadable fixture")
                }
                let ready = ProcessInfo.processInfo.systemUptime
                let faces = try PortraitDetector.detect(image)
                let end = ProcessInfo.processInfo.systemUptime
                print("Swift", url.lastPathComponent, "count", faces.count, "detect", (end - ready) * 1000,
                      "total", (end - start) * 1000, "ms")
                guard try Int(word()) == faces.count else { throw CheckFailed("Face count differs for " + url.lastPathComponent) }
                for face in faces {
                    let box = face.rect
                    var values = [Float(box.minX), Float(box.minY), Float(box.width), Float(box.height)]
                    for point in [face.eye1, face.eye2, face.nose, face.mouthLeft, face.mouthRight, face.head] {
                        values += [Float(point.x), Float(point.y)]
                    }
                    values += [face.confidence, face.importance, face.sizeRatio]
                    total += 1
                    for (field, actual) in values.enumerated() {
                        let expected = try word()
                        if expected != actual.bitPattern {
                            if mismatches < 10 { print("Mismatch", url.lastPathComponent, "field", field) }
                            mismatches += 1
                            worst = max(worst, abs(Float(bitPattern: expected) - actual))
                        }
                    }
                }
            }
        }
        print("Images", files.count, "faces", total, "fields", total * 19, "differences", mismatches, "max", worst)
        guard cursor == bytes.count, total > 0, mismatches == 0 else { throw CheckFailed("Detector parity not established") }
    }
}
