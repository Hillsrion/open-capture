import Foundation

/// Independent Gray8 CDrawBuf::FeatherFast (0x12596a0), used by Luma Range.
/// Two quantized 2-D boxes are NOT ordinary Feather's Gaussian/Gray16 passes.
public enum NativeDrawingMaskFeatherFast {
    public enum Failure: Error, Equatable {
        case invalidRaster
        case invalidRadius
    }

    public static func feather(_ raster: NativeMaskArchive.Raster, radius: Float) throws -> NativeMaskArchive.Raster {
        let count = raster.width.multipliedReportingOverflow(by: raster.height)
        guard raster.width > 0, raster.height > 0,
              raster.width <= Int(Int32.max), raster.height <= Int(Int32.max), !count.overflow,
              count.partialValue == raster.pixels.count, count.partialValue <= 64 * 1024 * 1024 else {
            throw Failure.invalidRaster
        }
        // Native Luma Radius is 0...300; its zero-sensitivity second pass uses
        // radius*1.25, so supporting only 300 would truncate a real native path.
        let halo = try halo(radius: radius)
        guard halo > 0 else { return raster }
        let firstRadius = halo / 2, secondRadius = halo - firstRadius
        var pixels = [UInt8](repeating: 0, count: raster.pixels.count)
        for originY in stride(from: 0, to: raster.height, by: 512) {
            for originX in stride(from: 0, to: raster.width, by: 512) {
                let width = min(512, raster.width - originX), height = min(512, raster.height - originY)
                let stride = width + 2 * halo, rows = height + 2 * halo
                var patch = [UInt8](repeating: 0, count: stride * rows)
                let indices = (0..<stride).map { reflectedOnce(originX + $0 - halo, length: raster.width) }
                for y in 0..<rows {
                    let sourceY = reflectedOnce(originY + y - halo, length: raster.height)
                    guard (0..<raster.height).contains(sourceY) else { continue }
                    for x in 0..<stride where (0..<raster.width).contains(indices[x]) {
                        patch[y * stride + x] = raster.pixels[sourceY * raster.width + indices[x]]
                    }
                }
                // Reflection is applied ONCE to the original extended source,
                // never again between passes. Quantize after each 2-D box, not
                // after each axis of a separable implementation.
                let first = box(patch, width: stride, height: rows, radius: firstRadius)
                let tile = box(first, width: stride - 2 * firstRadius, height: rows - 2 * firstRadius, radius: secondRadius)
                for y in 0..<height {
                    let destination = (originY + y) * raster.width + originX
                    pixels.replaceSubrange(destination..<(destination + width), with: tile[(y * width)..<((y + 1) * width)])
                }
            }
        }
        // Native workers process full 512x512 padded edge tiles. Integer sums
        // are local, so cropping their final output with the same source halo
        // preserves in-document pixels. TODO(original storage/performance):
        // retain native partial-block padding, allocation and sparse BoundRect
        // scheduling when publishing a native cache, rather than inventing them.
        return .init(width: raster.width, height: raster.height, pixels: pixels)
    }

    static func halo(radius: Float) throws -> Int {
        guard radius.isFinite, (0...375).contains(radius) else { throw Failure.invalidRadius }
        let sigma: Float
        if radius <= Float(bitPattern: 0x3db851ec) { sigma = 0 }
        else if radius < 0.5 {
            sigma = (radius - Float(bitPattern: 0x3db851ec)).squareRoot() * Float(bitPattern: 0x3f7851ec)
        } else {
            let product = radius * Float(bitPattern: 0x3f333333)
            sigma = product + Float(bitPattern: 0x3e99999a)
        }
        return Int((sigma * Float(bitPattern: 0x401cc471)).rounded(.toNearestOrAwayFromZero))
    }

    private static func reflectedOnce(_ coordinate: Int, length: Int) -> Int {
        coordinate < 0 ? -coordinate : coordinate >= length ? 2 * length - 2 - coordinate : coordinate
    }

    private static func box(_ pixels: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        guard radius > 0 else { return pixels }
        let outputWidth = width - 2 * radius, outputHeight = height - 2 * radius
        let diameter = 2 * radius + 1
        let reciprocal: Float = 1 / Float(diameter * diameter)
        // Exact summed-area integers avoid intermediate-axis quantization. The
        // original optimized FilterBox_BASE uses Float32 reciprocal then FCVTZS,
        // not nearest-even nor an integer division (0x63abfc / 0x63ae10).
        let stride = width + 1
        var integral = [Int](repeating: 0, count: stride * (height + 1))
        for y in 0..<height {
            var row = 0
            for x in 0..<width {
                row += Int(pixels[y * width + x])
                integral[(y + 1) * stride + x + 1] = integral[y * stride + x + 1] + row
            }
        }
        var output = [UInt8](repeating: 0, count: outputWidth * outputHeight)
        for y in 0..<outputHeight {
            for x in 0..<outputWidth {
                let topLeft = y * stride + x, topRight = topLeft + diameter
                let bottomLeft = (y + diameter) * stride + x, bottomRight = bottomLeft + diameter
                let sum = integral[bottomRight] + integral[topLeft] - integral[topRight] - integral[bottomLeft]
                output[y * outputWidth + x] = UInt8(Float(sum) * reciprocal)
            }
        }
        return output
    }
}
