import CoreGraphics
import CoreML
import Foundation

/// RetinaFace input and priors for the bundled 16.7 face models.
package enum PortraitDetector {
    struct Raster {
        let width: Int
        let height: Int
        let pixels: [UInt8]

        init(_ image: CGImage) throws {
            let w = image.width, h = image.height
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  w > 0, h > 0, w <= 100_000, h <= 100_000, w * h <= 100_000_000 else { throw Failure.raster }
            var buffer = [UInt8](repeating: 0, count: w * h * 4)
            try buffer.withUnsafeMutableBytes { bytes in
                guard let context = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                              bytesPerRow: w * 4, space: space,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                    throw Failure.raster
                }
                context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            width = w
            height = h
            pixels = buffer
        }
    }

    enum Failure: Error { case raster, shape }

    // OpenCV's 8-bit INTER_LINEAR path uses 11-bit coefficients on each axis.
    struct Tap {
        let low: Int
        let high: Int
        let a: Int
        let b: Int

        init(_ index: Int, source: Int, destination: Int) {
            let position = Float((Double(index) + 0.5) * (Double(source) / Double(destination)) - 0.5)
            let start = Int(floor(position))
            low = min(source - 1, max(0, start))
            high = min(source - 1, max(0, start + 1))
            b = Int(((position - Float(start)) * 2048).rounded(.toNearestOrEven))
            a = 2048 - b
        }
    }

    static func input(_ raster: Raster, edge: Int) throws -> (MLMultiArray, Int, Int) {
        let scale = min(1, Float(edge) / Float(max(raster.width, raster.height)))
        let width = Int((Float(raster.width) * scale).rounded())
        let height = Int((Float(raster.height) * scale).rounded())
        guard width > 0, height > 0 else { throw Failure.raster }
        let array = try MLMultiArray(shape: [1, 3, NSNumber(value: edge), NSNumber(value: edge)], dataType: .float32)
        let data = array.dataPointer.assumingMemoryBound(to: Float.self)
        let taps = (0..<width).map { Tap($0, source: raster.width, destination: width) }
        let means: [Float] = [0.485, 0.456, 0.406]
        let deviations: [Float] = [0.229, 0.224, 0.225]
        for c in 0..<3 {
            let lookup = (0..<256).map { (Float($0) * (1 / Float(255)) - means[c]) / deviations[c] }
            let plane = data + c * edge * edge
            plane.update(repeating: lookup[0], count: edge * edge)
            for y in 0..<height {
                let t = Tap(y, source: raster.height, destination: height)
                let row0 = t.low * raster.width * 4 + c
                let row1 = t.high * raster.width * 4 + c
                for x in 0..<width {
                    let s = taps[x]
                    let p = Int(raster.pixels[row0 + s.low * 4]) * s.a + Int(raster.pixels[row0 + s.high * 4]) * s.b
                    let q = Int(raster.pixels[row1 + s.low * 4]) * s.a + Int(raster.pixels[row1 + s.high * 4]) * s.b
                    let sample = ((((p >> 4) * t.a) >> 16) + (((q >> 4) * t.b) >> 16) + 2) >> 2
                    plane[y * edge + x] = lookup[sample]
                }
            }
        }
        return (array, width, height)
    }

    typealias Point = SIMD2<Float>

    package struct Face: Equatable, Sendable {
        package let rect: CGRect
        package let eye1: CGPoint
        package let eye2: CGPoint
        package let nose: CGPoint
        package let mouthLeft: CGPoint
        package let mouthRight: CGPoint
        package let head: CGPoint
        package let confidence: Float
        package let sizeRatio: Float
        package var importance: Float { 1 }
    }

    struct Box {
        let start: Point
        let end: Point

        var area: Float { (end.x - start.x + 1) * (end.y - start.y + 1) }

        func suppresses(_ other: Box) -> Bool {
            let width = min(end.x, other.end.x) - max(start.x, other.start.x) + 1
            let height = min(end.y, other.end.y) - max(start.y, other.start.y) + 1
            let overlap = max(0, width) * max(0, height)
            return overlap / (area + other.area - overlap) > 0.3
        }
    }

    struct Prior {
        let center: Point
        let size: Float

        init(_ index: Int, edge: Int) {
            var cell = index / 2
            var stride = 8
            while stride < 32 {
                let count = (edge + stride - 1) / stride
                if cell < count * count { break }
                cell -= count * count
                stride *= 2
            }
            let columns = (edge + stride - 1) / stride
            let grid = Point(Float(cell % columns), Float(cell / columns))
            center = (grid + 0.5) * Float(stride) / Float(edge)
            size = Float(stride * stride / (index.isMultiple(of: 2) ? 4 : 2)) / Float(edge)
        }

        func position(_ offset: Point) -> Point {
            center + (offset * 0.1) * size
        }

        func box(_ values: MLMultiArray, at index: Int, edge: Float) -> Box {
            let mid = position(Point(values[index * 4].floatValue, values[index * 4 + 1].floatValue))
            let width = expf(values[index * 4 + 2].floatValue * 0.2) * size
            let height = expf(values[index * 4 + 3].floatValue * 0.2) * size
            let extent = Point(width, height)
            let origin = mid - extent * 0.5
            return Box(start: origin * edge, end: (origin + extent) * edge)
        }
    }

    // ImageCore 0x101bac0. Reflect the nose across the axis joining the
    // eye and mouth midpoints and apply that displacement to the eye center.
    static func head(eyes: Point, mouth: Point, nose: Point) -> Point {
        let delta = SIMD2<Double>(eyes) - SIMD2<Double>(mouth)
        let length = sqrt((delta * delta).sum())
        var normal = SIMD2<Double>(-1, 0)
        if length > Double(Float(0.0001)) {
            normal = SIMD2<Double>(Point(SIMD2(-delta.y, delta.x) / length))
        }
        let displacement = SIMD2<Double>(eyes) - SIMD2<Double>(nose)
        let denominator = Float(delta.y * normal.x - delta.x * normal.y)
        guard abs(denominator) >= 0.0001 else { return eyes }
        let offset = Float(displacement.x * delta.y - displacement.y * delta.x) / denominator
        let intersection = SIMD2<Double>(nose) + normal * Double(offset)
        return Point(SIMD2<Double>(eyes) + (intersection - SIMD2<Double>(nose)) * 2)
    }

    static func decode(box: Box, points: [Point], score: Float, dimensions: Point) -> Face {
        let eyes = (points[0] + points[1]) * 0.5
        let mouth = (points[3] + points[4]) * 0.5
        let headCenter = head(eyes: eyes, mouth: mouth, nose: points[2])
        func distance(_ a: Point, _ b: Point) -> Double {
            let difference = SIMD2<Double>(a) - SIMD2<Double>(b)
            return sqrt((difference * difference).sum())
        }
        let width = distance(points[0], points[1]) * (1 / 0.46)
        let left = distance(points[0], mouth) * (1 / 0.54)
        let right = distance(points[1], mouth) * (1 / 0.54)
        let ratio = Float(max(width, left, right) / Double(max(dimensions.x, dimensions.y)))
        func normalized(_ p: Point) -> CGPoint {
            let value = p / dimensions
            return CGPoint(x: CGFloat(value.x), y: CGFloat(value.y))
        }
        let extent = (box.end - box.start) / dimensions
        let size = CGSize(width: CGFloat(extent.x), height: CGFloat(extent.y))
        return Face(rect: CGRect(origin: normalized(box.start), size: size),
                    eye1: normalized(points[0]), eye2: normalized(points[1]), nose: normalized(points[2]),
                    mouthLeft: normalized(points[3]), mouthRight: normalized(points[4]), head: normalized(headCenter),
                    confidence: score, sizeRatio: ratio)
    }

    static func faces(_ raster: Raster, edge: Int, model: MLModel) throws -> [Face] {
        let (tensor, width, height) = try input(raster, edge: edge)
        let provider = try MLDictionaryFeatureProvider(dictionary: ["input": tensor])
        let output = try model.prediction(from: provider)
        let count = edge == 640 ? 16_800 : 48_010
        func array(_ name: String, _ components: Int) throws -> MLMultiArray {
            guard let array = output.featureValue(for: name)?.multiArrayValue,
                  array.dataType == .float32, array.shape.map(\.intValue) == [1, count, components] else {
                throw Failure.shape
            }
            return array
        }
        let confidence = try array("confidence", 2)
        let boxes = try array("bbox", 4)
        let marks = try array("landmark", 10)
        var candidates: [(slot: Int, score: Float)] = []
        confidence.withUnsafeBytes { bytes in
            let scores = bytes.bindMemory(to: Float.self)
            let stride = confidence.strides[1].intValue
            let channel = confidence.strides[2].intValue
            for i in 0..<count where scores[i * stride + channel] > 0.2 {
                candidates.append((i, scores[i * stride + channel]))
            }
        }
        // The native pipeline sorts twice. Equal scores retain the smaller
        // anchor index in NMS, observable even on two subjects in one photo.
        candidates.sort { $0.score == $1.score ? $0.slot < $1.slot : $0.score > $1.score }
        let dimensions = Point(Float(width), Float(height))
        var accepted: [Box] = []
        var result: [Face] = []
        for (index, score) in candidates.prefix(6_000) {
            let prior = Prior(index, edge: edge)
            let box = prior.box(boxes, at: index, edge: Float(edge))
            if accepted.contains(where: { $0.suppresses(box) }) { continue }
            accepted.append(box)
            let points = (0..<5).map { j -> Point in
                let base = index * 10 + j * 2
                let offset = Point(marks[base].floatValue, marks[base + 1].floatValue)
                return prior.position(offset) * Float(edge)
            }
            result.append(decode(box: box, points: points, score: score, dimensions: dimensions))
        }
        return result
    }

    private static func load(_ edge: Int) throws -> MLModel {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        return try FaceDetectionFP16(variant: String(edge), configuration: config).model
    }

    private static let small = Result { try load(640) }
    private static let large = Result { try load(1080) }

    private static let predictionLock = NSLock()

    package static func detect(_ image: CGImage) throws -> [Face] {
        predictionLock.lock()
        defer { predictionLock.unlock() }
        let raster = try Raster(image)
        let initial = try faces(raster, edge: 640, model: small.get())
        // 0x101a23c tests the original bitmap dimensions, before resizing.
        if max(raster.width, raster.height) <= 640 || initial.contains(where: {
            Float($0.rect.width) * Float(raster.width) > 200 || Float($0.rect.height) * Float(raster.height) > 200
        }) { return initial }
        return try faces(raster, edge: 1080, model: large.get())
    }
}
