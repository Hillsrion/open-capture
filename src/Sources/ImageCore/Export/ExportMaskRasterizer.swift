import CoreGraphics
import Foundation

/// Projects committed source-grid mask coverage into the final image pixel grid.
package enum ExportMaskRasterizer {
    package struct Slot {
        let name: String
        let coveredDrawing: NativeMaskArchive.Raster?

        package init(name: String, coveredDrawing: NativeMaskArchive.Raster?) {
            self.name = name
            self.coveredDrawing = coveredDrawing
        }
    }

    struct Plane {
        let name: String
        let rows: (Range<Int>) -> Data
    }

    static func channels(
        slots: [Slot], settings: IC_ProcessSettings, sourceSize: CGSize,
        width: Int, height: Int, bitsPerChannel: Int32
    ) throws -> [PSDWriter.AlphaChannel] {
        let planes = planes(slots: slots, settings: settings, sourceSize: sourceSize, width: width, height: height)
        guard !planes.isEmpty else { return [] }
        guard (1...30_000).contains(width), (1...30_000).contains(height) else { throw PSDWriter.Error.invalidDimensions }
        let bytesPerSample = bitsPerChannel > 8 ? 2 : 1
        guard width * height * bytesPerSample * (3 + planes.count) <= Int(Int32.max) else {
            throw PSDWriter.Error.documentTooLarge
        }
        return planes.map { PSDWriter.AlphaChannel(name: $0.name, coverage: $0.rows(0..<height)) }
    }

    static func planes(
        slots: [Slot], settings: IC_ProcessSettings, sourceSize: CGSize, width: Int, height: Int
    ) -> [Plane] {
        let masks = zip(slots, settings.localAdjustments).compactMap { slot, layer -> (String, Mask)? in
            guard layer.isVisible else { return nil }
            if let raster = slot.coveredDrawing {
                return (slot.name, Mask(samples: .gray8(raster.pixels), width: raster.width, height: raster.height))
            }
            guard let samples = layer.maskData, layer.maskWidth > 0, layer.maskHeight > 0,
                  samples.count / layer.maskWidth == layer.maskHeight,
                  samples.count % layer.maskWidth == 0 else { return nil }
            return (slot.name, Mask(samples: .normalized(samples), width: layer.maskWidth, height: layer.maskHeight))
        }
        guard !masks.isEmpty else { return [] }
        let geometry = ICGeometryMapping(sourceSize: sourceSize, settings: settings)
        let rasterSize = CGSize(width: width, height: height)
        let axes = geometry.mapsPixelAxes ? Axes(geometry: geometry) : nil
        return masks.map { name, mask in
            if let axes {
                return Plane(name: name, rows: axes.sampler(mask, width: width, height: height))
            }
            return Plane(name: name) { rows in
                warpedRaster(mask, geometry: geometry, width: width, rows: rows, size: rasterSize)
            }
        }
    }

    private struct Mask {
        enum Samples {
            case gray8([UInt8])
            case normalized([Float])
        }

        let samples: Samples
        let width: Int
        let height: Int

        subscript(_ x: Int, _ y: Int) -> Double {
            let index = y * width + x
            switch samples {
            case .gray8(let bytes): return Double(bytes[index]) / 255
            case .normalized(let values):
                let value = values[index]
                return value.isFinite ? Double(min(1, max(0, value))) : 0
            }
        }

        func interpolate(_ point: CGPoint) -> Double {
            guard (0...1).contains(point.x), (0...1).contains(point.y) else { return 0 }
            let x = min(CGFloat(width - 1), max(0, point.x * CGFloat(width) - 0.5))
            let y = min(CGFloat(height - 1), max(0, point.y * CGFloat(height) - 0.5))
            let x0 = Int(x), y0 = Int(y)
            let x1 = min(width - 1, x0 + 1), y1 = min(height - 1, y0 + 1)
            let dx = x - CGFloat(x0), dy = y - CGFloat(y0)
            let first = self[x0, y0] * (1 - dx) + self[x1, y0] * dx
            let second = self[x0, y1] * (1 - dx) + self[x1, y1] * dx
            return first * (1 - dy) + second * dy
        }
    }

    private struct Footprint {
        let lower: Double
        let upper: Double
        let indices: Range<Int>
        var span: Double { upper - lower }

        init(from first: Double, to end: Double, length: Int) {
            var low = min(first, end) * Double(length)
            var high = max(first, end) * Double(length)
            // Below one source pixel, the unit footprint interpolates its neighbours.
            if high - low < 1 {
                let center = (low + high) / 2
                if (0...Double(length)).contains(center) {
                    low = min(Double(length - 1), max(0, center - 0.5))
                    high = low + 1
                }
            }
            lower = low
            upper = high
            let start = Int(max(0, min(Double(length), low.rounded(.down))))
            let stop = Int(max(0, min(Double(length), high.rounded(.up))))
            indices = start..<stop
        }

        func weight(_ index: Int) -> Double {
            min(upper, Double(index + 1)) - max(lower, Double(index))
        }
    }

    private struct Axes {
        let origin: CGPoint
        let opposite: CGPoint
        let transposed: Bool

        init?(geometry: ICGeometryMapping) {
            guard let start = geometry.unclippedSourceNormalizedPoint(fromOutputNormalizedPoint: .zero),
                  let right = geometry.unclippedSourceNormalizedPoint(fromOutputNormalizedPoint: CGPoint(x: 1, y: 0)),
                  let end = geometry.unclippedSourceNormalizedPoint(fromOutputNormalizedPoint: CGPoint(x: 1, y: 1))
            else { return nil }
            origin = start
            opposite = end
            transposed = abs(right.y - start.y) > abs(right.x - start.x)
        }

        func sampler(_ mask: Mask, width: Int, height: Int) -> (Range<Int>) -> Data {
            let xs = windows(count: transposed ? height : width, from: origin.x, to: opposite.x, sourceLength: mask.width)
            let ys = windows(count: transposed ? width : height, from: origin.y, to: opposite.y, sourceLength: mask.height)
            return { rows in
                var coverage = Data(count: width * rows.count)
                coverage.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
                    for row in rows {
                        for col in 0..<width {
                            let x = xs[transposed ? row : col]
                            let y = ys[transposed ? col : row]
                            var sum = 0.0
                            for j in y.indices {
                                let weight = y.weight(j)
                                for i in x.indices { sum += mask[i, j] * weight * x.weight(i) }
                            }
                            bytes[(row - rows.lowerBound) * width + col] = quantize(sum / (x.span * y.span))
                        }
                    }
                }
                return coverage
            }
        }

        private func windows(count: Int, from first: CGFloat, to end: CGFloat, sourceLength: Int) -> [Footprint] {
            let step = Double(end - first) / Double(count)
            return (0..<count).map { index in
                let low = Double(first) + step * Double(index)
                return Footprint(from: low, to: low + step, length: sourceLength)
            }
        }
    }

    private static func warpedRaster(
        _ mask: Mask, geometry: ICGeometryMapping, width: Int, rows outputRows: Range<Int>, size: CGSize
    ) -> Data {
        // Integrate in output space for rotations and projective transforms.
        let columns = max(1, min(16, Int(ceil(geometry.outputSize.width / size.width))))
        let rows = max(1, min(16, Int(ceil(geometry.outputSize.height / size.height))))
        let denominator = Double(columns * rows)
        var coverage = Data(count: width * outputRows.count)
        coverage.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            for y in outputRows {
                for x in 0..<width {
                    var sum = 0.0
                    for row in 0..<rows {
                        for column in 0..<columns {
                            let output = CGPoint(x: (CGFloat(x) + (CGFloat(column) + 0.5) / CGFloat(columns)) / size.width,
                                                 y: (CGFloat(y) + (CGFloat(row) + 0.5) / CGFloat(rows)) / size.height)
                            if let input = geometry.unclippedSourceNormalizedPoint(fromOutputNormalizedPoint: output) {
                                sum += mask.interpolate(input)
                            }
                        }
                    }
                    bytes[(y - outputRows.lowerBound) * width + x] = quantize(sum / denominator)
                }
            }
        }
        return coverage
    }

    private static func quantize(_ value: Double) -> UInt8 {
        guard value.isFinite else { return 0 }
        return UInt8((255 * min(1, max(0, value))).rounded())
    }
}
