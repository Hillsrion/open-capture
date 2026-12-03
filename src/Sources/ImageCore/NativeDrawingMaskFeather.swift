import Foundation

/// Independent Gray8 reconstruction of IC_MaskFeather -> CDrawBuf::Feather.
/// The original framework is used only by the optional out-of-process test oracle.
// Measured BLOCKED(original parity): IC_MaskFeather is 0x11d750c with CDrawBuf::Feather's
// validation surface logged (bad radius, path in progress, unable to feather itself,
// unsupported pixel type) and a CDrawBuf::FeatherFast variant that accepts only 8-bit
// masks - confirming this Gray8 API. The 512x512 bounded-rectangle scheduling,
// constant-tile shortcuts and SIMD/parallel execution live inside the compiled
// CDrawBuf code; the reconstruction keeps its rounding unchanged.
public enum NativeDrawingMaskFeather {
    public enum Failure: Error {
        case invalidRaster
        case invalidRadius
        case kernelLimitExceeded
    }

    public static func feather(_ raster: NativeMaskArchive.Raster, radius: Float) throws -> NativeMaskArchive.Raster {
        let size = raster.width.multipliedReportingOverflow(by: raster.height)
        guard raster.width > 0, raster.height > 0, !size.overflow,
              size.partialValue == raster.pixels.count, raster.pixels.count <= 64 * 1024 * 1024 else {
            throw Failure.invalidRaster
        }
        guard radius.isFinite, radius >= 0 else { throw Failure.invalidRadius }
        // CDrawBuf::Feather 0x1258da0: very small radii copy the source.
        guard radius > Float(bitPattern: 0x3db851ec) else { return raster }
        let weights = try kernel(radius: radius)
        let half = weights.count / 2
        let width = raster.width, height = raster.height
        let xIndices = (-half..<(width + half)).map { reflected($0, length: width) }
        let yIndices = (-half..<(height + half)).map { reflected($0, length: height) }
        var rows = [UInt16](repeating: 0, count: raster.pixels.count)

        // Gray8 -> Gray16 is byte replication (0x1583ffc), not a shift. Each
        // convolution separately rounds nearest-even to UInt16 (0x660388/0x66074c).
        for y in 0..<height {
            let row = y * width
            for x in 0..<width {
                var sum: Float = 0
                for index in weights.indices {
                    let sourceX = xIndices[x + index]
                    if sourceX >= 0 {
                        let product = Float(UInt16(raster.pixels[row + sourceX]) * 257) * weights[index]
                        sum += product
                    }
                }
                rows[row + x] = gray16(sum)
            }
        }

        var output = [UInt8](repeating: 0, count: raster.pixels.count)
        for y in 0..<height {
            let row = y * width
            for x in 0..<width {
                var sum: Float = 0
                for index in weights.indices {
                    let sourceY = yIndices[y + index]
                    if sourceY >= 0 {
                        let product = Float(rows[sourceY * width + x]) * weights[index]
                        sum += product
                    }
                }
                // Native Gray16 -> Gray8 converter 0x158437c, including its bias.
                output[row + x] = UInt8((UInt32(gray16(sum)) * 255 + 0x807f) >> 16)
            }
        }
        return .init(width: width, height: height, pixels: output)
    }

    private static func kernel(radius: Float) throws -> [Float] {
        // CDrawBuf::Feather 0x1258dac..0x1258ea4: preserve Float operations and
        // the two branches rather than substituting sigma == UI radius.
        let sigma: Float
        if radius < 0.5 {
            sigma = (radius - Float(bitPattern: 0x3db851ec)).squareRoot() * Float(bitPattern: 0x3f7851ec)
        } else {
            let product = radius * Float(bitPattern: 0x3f333333)
            sigma = product + Float(bitPattern: 0x3e99999a)
        }
        let scaled = sigma * 5
        let requested = scaled + 2.5
        // Bound hostile public API inputs before Float -> Int conversion/allocation;
        // the application's 0...100 dialog is well within this native kernel subset.
        guard requested.isFinite, requested < 4097 else { throw Failure.kernelLimitExceeded }
        let count = max(3, Int(requested) | 1)
        let center = Float(count - 1) * 0.5
        let spread = Double(sigma) * Double(bitPattern: 0x3ff6a09e667f3bcd)
        var weights: [Float] = []
        weights.reserveCapacity(count)
        var total: Float = 0
        for index in 0..<count {
            let position = Double(Float(index) - center)
            let integral = gaussianIntegral(position - 0.5, position + 0.5, spread: spread)
            weights.append(Float(integral))
            // 0x1258f74 adds each Double integral to the preceding Float sum.
            total = Float(integral + Double(total))
        }
        return weights.reversed().map { $0 / total }
    }

    private static func gaussianIntegral(_ lower: Double, _ upper: Double, spread: Double) -> Double {
        // 0x12cbe34..0x12cbe50 reflects negative intervals before evaluation.
        let a = lower / spread, b = upper / spread
        let low = b > 0 ? a : -b, high = b > 0 ? b : -a
        let lowErf = nativeErf(low), highErf = nativeErf(high)
        let difference: Double
        if low <= 0, abs(low) <= 0.1 {
            difference = highErf - lowErf
        } else {
            let lowErfc = nativeErfc(low), highErfc = nativeErfc(high)
            // 0x12cc088..0x12cc0b4 selects the subtraction with less cancellation.
            difference = abs(lowErf) + abs(highErf) < abs(lowErfc) + abs(highErfc)
                ? highErf - lowErf : lowErfc - highErfc
        }
        // CNumUtil::gaussi (0x12cbe0c) uses an integrated Gaussian, not samples
        // at pixel centers, and keeps its small-|x| fifth-order erf branch.
        return difference * spread * Double(bitPattern: 0x3fec5bf891b4ef7d)
    }

    private static func nativeErf(_ value: Double) -> Double {
        let absolute = abs(value)
        guard absolute <= 0.1 else {
            let result = 1 - nativeErfc(absolute)
            return value < 0 ? -result : result
        }
        let square = value * value
        let cube = square * absolute
        let fifth = square * cube
        let partial = absolute + cube / -3
        let result = (partial + fifth / 10) * Double(bitPattern: 0x3ff20dd750429b61)
        return value < 0 ? -result : result
    }

    private static func nativeErfc(_ value: Double) -> Double {
        let result = exp(-value * value) * nativeErfcx(abs(value))
        return value < 0 ? 2 - result : result
    }

    private static func nativeErfcx(_ value: Double) -> Double {
        // CNumUtil::erfcx 0x12cbc68 is its own approximation. Substituting libc
        // erf/erfc changes Float kernel weights and occasionally final Gray8 pixels.
        if value < 3 {
            let product = value * Double(bitPattern: 0x3fd4f740a93d7b8c)
            let t = 1 / (product + 1)
            let square = t * t
            let cube = t * square
            let fourth = square * square
            let fifth = square * cube
            var result = t * Double(bitPattern: 0x3fd04f20c6ec5a7e)
            result += square * Double(bitPattern: 0xbfd23531cc3c1469)
            result += cube * Double(bitPattern: 0x3ff6be1c55bae157)
            result += fourth * Double(bitPattern: 0xbff7401c57014c39)
            return fifth * Double(bitPattern: 0x3ff0fb844255a12d) + result
        }
        let first = value * Double(bitPattern: 0x3fec22cecc814d72)
        let second = value * Double(bitPattern: 0x3ff20dd72367e415)
        let third = value * Double(bitPattern: 0x3ffc5bf891b4ef7d)
        let inner = 1 / first
        let middle = 1 / (second + inner)
        return 1 / (third + middle)
    }

    private static func reflected(_ index: Int, length: Int) -> Int {
        // GetReflectRecipe (0x124d044) reflects once without duplicating the edge.
        // Beyond that reflection GetRect reads empty coverage; do NOT wrap repeatedly
        // or clamp. This matters for single-row/column masks and large radii.
        let reflected = index < 0 ? -index : (index >= length ? 2 * (length - 1) - index : index)
        return (0..<length).contains(reflected) ? reflected : -1
    }

    private static func gray16(_ value: Float) -> UInt16 {
        UInt16(min(65535, max(0, value.rounded(.toNearestOrEven))))
    }
}
