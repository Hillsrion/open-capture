import Foundation

/// Native CompressTile 0x12699cc: seed, <=64-byte literal runs, and >=3 repeats
/// of the PREVIOUS pixel. Raw encoding is the native method-0 representation.
enum NativeMaskTileEncoder {
    static func encode(_ pixels: [UInt8]) throws -> Data {
        guard pixels.count == 4096 else { throw NativeMaskArchive.RasterError.malformedRaster }
        var output = Data([1, pixels[0]])
        var position = 1, literalStart = 1, literalCount = 0
        func flush() {
            guard literalCount > 0 else { return }
            output.append(UInt8(literalCount - 1))
            output.append(contentsOf: pixels[literalStart..<(literalStart + literalCount)])
            literalCount = 0
        }
        while position < pixels.count {
            var repeats = 0
            while repeats < 64, position + repeats < pixels.count,
                  pixels[position + repeats] == pixels[position - 1] { repeats += 1 }
            if repeats >= 3 {
                flush()
                output.append(UInt8(63 + repeats))
                position += repeats
                literalStart = position
            } else {
                if literalCount == 0 { literalStart = position }
                literalCount += 1
                position += 1
                if literalCount == 64 { flush(); literalStart = position }
            }
        }
        flush()
        // TODO(native parity): the native save's method-2 Delta candidate
        // (Compress64x64Delta + FindRunSequence + PackBits) and its RLE-vs-
        // Delta selection law are decoded in NATIVE_TILE_COMPRESSION_NOTES.md;
        // port the Delta encoder to reach save byte parity. RLE is native,
        // but not always the engine's smallest candidate.
        return output.count < 4097 ? output : Data([0] + pixels)
    }
}
