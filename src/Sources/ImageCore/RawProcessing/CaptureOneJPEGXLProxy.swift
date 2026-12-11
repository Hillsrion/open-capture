import CLibJXL

/// Decodes the linear camera-RGB frame from Capture One's JPEG XL container.
enum CaptureOneJPEGXLProxy {
    typealias RGB16Plane = NativeAutoSourceSearch.RGB16Plane

    static func hasSignature(_ bytes: UnsafeRawBufferPointer) -> Bool {
        JxlSignatureCheck(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count) == JXL_SIG_CONTAINER
    }

    static func decode(_ bytes: UnsafeRawBufferPointer, width: Int?, height: Int?) -> RGB16Plane? {
        guard hasProxyVersion(bytes), let decoder = JxlDecoderCreate(nil) else { return nil }
        defer { JxlDecoderDestroy(decoder) }
        let events = JXL_DEC_BASIC_INFO.rawValue | JXL_DEC_FRAME.rawValue | JXL_DEC_FULL_IMAGE.rawValue
        guard JxlDecoderSubscribeEvents(decoder, Int32(events)) == JXL_DEC_SUCCESS,
              JxlDecoderSetCoalescing(decoder, 0) == JXL_DEC_SUCCESS,
              JxlDecoderSetKeepOrientation(decoder, 1) == JXL_DEC_SUCCESS,
              JxlDecoderSetInput(decoder, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count) == JXL_DEC_SUCCESS
        else { return nil }
        JxlDecoderCloseInput(decoder)

        guard JxlDecoderProcessInput(decoder) == JXL_DEC_BASIC_INFO else { return nil }
        var info = JxlBasicInfo()
        guard JxlDecoderGetBasicInfo(decoder, &info) == JXL_DEC_SUCCESS,
              info.num_color_channels == 3, info.num_extra_channels == 0, info.have_animation != 0,
              (32...8192).contains(info.xsize), (32...8192).contains(info.ysize),
              width.map({ $0 == Int(info.xsize) }) ?? true, height.map({ $0 == Int(info.ysize) }) ?? true
        else { return nil }
        let frameWidth = Int(info.xsize)
        let frameHeight = Int(info.ysize)
        var isProxyFrame = false
        while true {
            switch JxlDecoderProcessInput(decoder) {
            case JXL_DEC_FRAME:
                var frame = JxlFrameHeader()
                guard JxlDecoderGetFrameHeader(decoder, &frame) == JXL_DEC_SUCCESS else { return nil }
                isProxyFrame = false
                if frame.name_length == 5 {
                    var name = [CChar](repeating: 0, count: 6)
                    guard JxlDecoderGetFrameName(decoder, &name, name.count) == JXL_DEC_SUCCESS else { return nil }
                    isProxyFrame = String(cString: name) == "proxy"
                }
                if isProxyFrame {
                    guard frame.layer_info.xsize == info.xsize, frame.layer_info.ysize == info.ysize,
                          frame.layer_info.crop_x0 == 0, frame.layer_info.crop_y0 == 0 else { return nil }
                }
            case JXL_DEC_NEED_IMAGE_OUT_BUFFER:
                if isProxyFrame { return readFrame(decoder, width: frameWidth, height: frameHeight) }
                guard JxlDecoderSkipCurrentFrame(decoder) == JXL_DEC_SUCCESS else { return nil }
            default:
                return nil
            }
        }
    }

    private static func hasProxyVersion(_ bytes: UnsafeRawBufferPointer) -> Bool {
        var offset = 0
        while offset <= bytes.count - 8 {
            let size = Int(UInt32(bigEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
            guard size >= 8, size <= bytes.count - offset else { return false }
            let type = UInt32(bigEndian: bytes.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self))
            if type == 0x43317076 { // C1pv
                return size == 12 && UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset + 8, as: UInt32.self)) == 31
            }
            offset += size
        }
        return false
    }

    private struct Output {
        let pixels: UnsafeMutableBufferPointer<UInt16>
        let width: Int
    }

    private static func readFrame(_ decoder: OpaquePointer, width: Int, height: Int) -> RGB16Plane? {
        var pixels = [UInt16](repeating: 0, count: width * height * 3)
        let decoded = pixels.withUnsafeMutableBufferPointer { output in
            var context = Output(pixels: output, width: width)
            var format = JxlPixelFormat(num_channels: 3, data_type: JXL_TYPE_FLOAT, endianness: JXL_NATIVE_ENDIAN, align: 0)
            return withUnsafeMutablePointer(to: &context) { pointer in
                guard JxlDecoderSetImageOutCallback(decoder, &format, writeScanline, pointer) == JXL_DEC_SUCCESS
                else { return false }
                return JxlDecoderProcessInput(decoder) == JXL_DEC_FULL_IMAGE
            }
        }
        return decoded ? RGB16Plane(data: pixels, width: width, height: height) : nil
    }

    private static let writeScanline: JxlImageOutCallback = { opaque, x, y, count, input in
        guard let context = opaque?.assumingMemoryBound(to: Output.self).pointee,
              let samples = input?.assumingMemoryBound(to: Float.self) else { return }
        let first = (y * context.width + x) * 3
        for i in 0..<(count * 3) {
            let index = first + i
            // Capture One dithers the float-to-UInt16 conversion with a
            // deterministic hash of the interleaved sample index.
            var hash = UInt32(index)
            hash = (hash ^ (hash >> 4)) &* 0x27d4eb2d
            hash ^= hash >> 15
            let noise = Float(hash & 0xffff) / 65_536
            let value = samples[i] * 65_535 + noise
            context.pixels[index] = value > 0 ? UInt16(min(value, 65_535)) : 0
        }
    }
}
