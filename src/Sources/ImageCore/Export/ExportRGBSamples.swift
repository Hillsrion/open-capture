import CoreGraphics
import Foundation

/// Shared RGB rasterization for the two file writers that serialize their own pixels.
enum ExportRGBSamples {
    enum Layout {
        case planarBigEndian
        case interleavedLittleEndian
    }

    static func pack(
        _ image: CGImage, width: Int, height: Int, bits: Int, into layout: Layout,
        colorSpace: CGColorSpace? = nil, includeStraightAlpha: Bool = false
    ) throws -> Data {
        let space = colorSpace ?? image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpaceCreateDeviceRGB()
        let bytesPerSample = bits / 8
        let pixels = width * height
        let bytesPerRow = width * 4 * bytesPerSample
        var bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        if bits == 16 { bitmapInfo |= CGBitmapInfo.byteOrder16Little.rawValue }

        var rgba = Data(count: height * bytesPerRow)
        try rgba.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            guard let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: bits,
                bytesPerRow: bytesPerRow, space: space, bitmapInfo: bitmapInfo
            ) else { throw CocoaError(.fileWriteUnknown) }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        let channels = includeStraightAlpha ? 4 : 3
        let maximum = bits == 16 ? 65_535 : 255
        var rgb = Data(count: pixels * channels * bytesPerSample)
        rgba.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
            rgb.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
                for channel in 0..<channels {
                    for pixel in 0..<pixels {
                        let source = (pixel * 4 + channel) * bytesPerSample
                        let index = layout == .planarBigEndian ? channel * pixels + pixel : pixel * channels + channel
                        let target = index * bytesPerSample
                        if includeStraightAlpha, channel < 3 {
                            let alphaOffset = (pixel * 4 + 3) * bytesPerSample
                            let alpha = sample(input, at: alphaOffset, bits: bits)
                            let color = sample(input, at: source, bits: bits)
                            let straight = alpha == 0 ? 0 : min(maximum, (color * maximum + alpha / 2) / alpha)
                            if bits == 16 {
                                let bigEndian = layout == .planarBigEndian
                                output[target + (bigEndian ? 1 : 0)] = UInt8(truncatingIfNeeded: straight)
                                output[target + (bigEndian ? 0 : 1)] = UInt8(straight >> 8)
                            } else {
                                output[target] = UInt8(straight)
                            }
                        } else if bits == 16, layout == .planarBigEndian {
                            output[target] = input[source + 1]
                            output[target + 1] = input[source]
                        } else {
                            output[target] = input[source]
                            if bits == 16 { output[target + 1] = input[source + 1] }
                        }
                    }
                }
            }
        }
        return rgb
    }

    private static func sample(_ input: UnsafeRawBufferPointer, at offset: Int, bits: Int) -> Int {
        bits == 16 ? Int(input[offset]) | Int(input[offset + 1]) << 8 : Int(input[offset])
    }
}
