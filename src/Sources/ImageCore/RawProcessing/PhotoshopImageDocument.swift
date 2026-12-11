import CoreGraphics
import CoreImage
import Darwin
import Foundation
import ImageIO

/// Checks the flattened Photoshop image without loading the layer records or pixel raster.
package enum PhotoshopImageDocument {
    package static let filenameExtensions: Set<String> = ["psd", "psb"]

    package static func matchesExtension(_ url: URL) -> Bool {
        filenameExtensions.contains(url.pathExtension.lowercased())
    }

    package static func canEdit(_ size: CGSize) -> Bool {
        let shortEdge = min(size.width, size.height)
        let longEdge = max(size.width, size.height)
        return shortEdge >= 256 && longEdge <= 65_000 && size.width * size.height <= 715_000_000
    }

    package static func hasComposite(at url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let layout = try? Layout(file) else { return false }
        return (try? layout.hasComposite(in: file)) ?? false
    }

    /// ImageIO treats the first extra channel as opacity, even when it is a named selection.
    static func imageSource(at url: URL, options: CFDictionary?) -> CGImageSource? {
        guard let file = try? FileHandle(forReadingFrom: url),
              let layout = try? Layout(file), layout.channels > 3,
              (try? layout.hasNamedChannels(in: file)) == true,
              (try? layout.hasMergedTransparency(in: file)) == false,
              let provider = try? layout.rgbProvider(file) else {
            return CGImageSourceCreateWithURL(url as CFURL, options)
        }
        return CGImageSourceCreateWithDataProvider(provider, options)
    }

    static func detailImage(at url: URL, applyOrientation: Bool) -> CIImage? {
        guard let file = try? FileHandle(forReadingFrom: url),
              let layout = try? Layout(file),
              let provider = try? TileProvider(file: file, layout: layout) else { return nil }
        let profile = (try? layout.resource(1039, in: file)).flatMap { range -> CGColorSpace? in
            // Embedded ICC profiles are metadata, separate from the composite planes.
            guard range.count <= 4 * 1024 * 1024,
                  let bytes = file.read(at: range.lowerBound, count: range.count) else { return nil }
            return CGColorSpace(iccData: bytes as CFData)
        }
        let color = profile ?? CGColorSpace(name: layout.depth == 32 ? CGColorSpace.extendedSRGB : CGColorSpace.sRGB)
        let image = CIImage(imageProvider: provider, size: Int(layout.width), Int(layout.height),
                            format: provider.format, colorSpace: color, options: [.providerTileSize: 512])
        guard applyOrientation, let source = imageSource(at: url, options: nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let orientation = properties[kCGImagePropertyOrientation] as? NSNumber,
              (2...8).contains(orientation.intValue) else { return image }
        return image.oriented(forExifOrientation: orientation.int32Value)
    }

    private struct Layout {
        let header: Data
        let fileSize: UInt64
        let resources: Range<UInt64>
        let layers: Range<UInt64>
        let layerField: UInt64
        let compression: UInt16
        let pixelOffset: UInt64
        let channels: UInt64
        let width: UInt64
        let height: UInt64
        let depth: UInt64
        let large: Bool
        var layerLengthWidth: Int { large ? 8 : 4 }
        var rowLengthWidth: Int { large ? 4 : 2 }
        var planeSize: UInt64 { width * height * (depth / 8) }

        init?(_ file: FileHandle) throws {
            let size = try file.seekToEnd()
            try file.seek(toOffset: 0)
            guard let header = try file.read(upToCount: 26), header.count == 26,
                  header.prefix(4).elementsEqual("8BPS".utf8) else { return nil }
            let version = header.integer(UInt16.self, at: 4)
            guard version == 1 || version == 2, header.integer(UInt16.self, at: 24) == 3 else { return nil } // RGB
            let channels = UInt64(header.integer(UInt16.self, at: 12))
            let height = UInt64(header.integer(UInt32.self, at: 14))
            let width = UInt64(header.integer(UInt32.self, at: 18))
            let depth = UInt64(header.integer(UInt16.self, at: 22))
            let maximum: UInt64 = version == 1 ? 30_000 : 300_000
            guard (3...56).contains(channels), (16...maximum).contains(width), (16...maximum).contains(height),
                  depth == 8 || depth == 16 || depth == 32 else { return nil }
            func section(lengthWidth: Int) throws -> Range<UInt64>? {
                guard let length = try file.length(width: lengthWidth) else { return nil }
                let offset = try file.offset()
                guard offset <= size, length <= size - offset else { return nil }
                try file.seek(toOffset: offset + length)
                return offset..<(offset + length)
            }
            guard try section(lengthWidth: 4) != nil, let resources = try section(lengthWidth: 4) else { return nil }
            let layerField = try file.offset()
            guard let layers = try section(lengthWidth: version == 1 ? 4 : 8),
                  let compression = try file.read(upToCount: 2), compression.count == 2 else { return nil }
            let pixelOffset = try file.offset()
            guard pixelOffset <= size else { return nil }
            self.header = header
            fileSize = size
            self.resources = resources
            self.layers = layers
            self.layerField = layerField
            self.compression = compression.integer(UInt16.self, at: 0)
            self.pixelOffset = pixelOffset
            self.channels = channels
            self.width = width
            self.height = height
            self.depth = depth
            large = version == 2
        }

        func hasComposite(in file: FileHandle) throws -> Bool {
            let remaining = fileSize - pixelOffset
            switch compression {
            case 0: return remaining >= planeSize * channels
            case 1:
                try file.seek(toOffset: pixelOffset)
                return try containsPackBitsRows(file, rows: height * channels, lengthWidth: rowLengthWidth,
                                                availableBytes: remaining)
            // Both the native Photoshop reader and ImageIO fail to decode ZIP composites.
            default: return false
            }
        }

        func hasNamedChannels(in file: FileHandle) throws -> Bool {
            try resource(1006, in: file) != nil || resource(1045, in: file) != nil
        }

        func resource(_ wanted: UInt16, in file: FileHandle) throws -> Range<UInt64>? {
            var resource = resources.lowerBound
            while resources.upperBound - resource >= 12 {
                try file.seek(toOffset: resource)
                guard let prefix = try file.read(upToCount: 7), prefix.count == 7 else { return nil }
                let id = prefix.integer(UInt16.self, at: 4)
                let nameFieldWidth = (UInt64(prefix[6]) + 2) & ~1
                let lengthField = resource + 6 + nameFieldWidth
                guard lengthField + 4 <= resources.upperBound else { return nil }
                try file.seek(toOffset: lengthField)
                guard let length = try file.length(width: 4) else { return nil }
                let payload = lengthField + 4
                let next = payload + length + length % 2
                guard next <= resources.upperBound else { return nil }
                if id == wanted, length > 0 { return payload..<(payload + length) }
                resource = next
            }
            return nil
        }

        func hasMergedTransparency(in file: FileHandle) throws -> Bool {
            guard !layers.isEmpty else { return false }
            try file.seek(toOffset: layers.lowerBound)
            guard let primaryLength = try file.length(width: layerLengthWidth) else { return false }
            let primary = try file.offset()
            guard primary <= layers.upperBound, primaryLength <= layers.upperBound - primary else { return false }
            if primaryLength >= 2, try file.hasNegativeLayerCount() { return true }
            try file.seek(toOffset: primary + primaryLength)
            guard let globalMask = try file.length(width: 4) else { return false }
            let mask = try file.offset()
            guard mask <= layers.upperBound, globalMask <= layers.upperBound - mask else { return false }
            var info = mask + globalMask
            while layers.upperBound - info >= 12 {
                try file.seek(toOffset: info)
                guard let signature = try file.read(upToCount: 8), signature.count == 8 else { return false }
                let key = String(decoding: signature[4..<8], as: UTF8.self)
                if ["Mtrn", "Mt16", "Mt32"].contains(key) { return true }
                let wideKeys = ["LMsk", "Lr16", "Lr32", "Layr", "Alph", "FMsk", "lnk2", "FEid", "FXid", "PxSD"]
                let lengthWidth = large && (signature.prefix(4).elementsEqual("8B64".utf8) || wideKeys.contains(key)) ? 8 : 4
                guard let length = try file.length(width: lengthWidth) else { return false }
                let payload = try file.offset()
                guard payload <= layers.upperBound, length <= layers.upperBound - payload else { return false }
                if ["Layr", "Lr16", "Lr32"].contains(key), length >= 2, try file.hasNegativeLayerCount() { return true }
                info = min(layers.upperBound, payload + ((length + 3) & ~3))
            }
            return false
        }

        func rgbProvider(_ file: FileHandle) throws -> CGDataProvider? {
            var rgbHeader = header
            rgbHeader[13] = 3
            var parts: [CompositeProvider.Part] = [
                .bytes(rgbHeader),
                .file(26..<layerField),
                .bytes(Data(count: layerLengthWidth)),
                .file(layers.upperBound..<pixelOffset)
            ]
            switch compression {
            case 0:
                parts.append(.file(pixelOffset..<min(fileSize, pixelOffset + 3 * planeSize)))
            case 1:
                let rgbTable = pixelOffset + height * 3 * UInt64(rowLengthWidth)
                let pixels = pixelOffset + height * channels * UInt64(rowLengthWidth)
                guard pixels < fileSize else { return nil }
                parts.append(.file(pixelOffset..<rgbTable))
                parts.append(.file(pixels..<fileSize))
            default:
                return nil
            }
            return CompositeProvider(file: file, parts: parts).makeProvider()
        }
    }

    private final class TileProvider: NSObject {
        let file: FileHandle
        let layout: Layout
        let format: CIFormat
        private let includesOpacity: Bool
        private let rowOffsets: [UInt64]

        init?(file: FileHandle, layout: Layout) throws {
            guard layout.compression == 0 || layout.compression == 1 else { return nil }
            let opacity = try layout.channels > 3 &&
                (!layout.hasNamedChannels(in: file) || layout.hasMergedTransparency(in: file))
            if layout.compression == 0 {
                guard try layout.hasComposite(in: file) else { return nil }
                rowOffsets = []
            } else {
                let rowCount = Int(layout.height) * (opacity ? 4 : 3)
                let lengthWidth = layout.rowLengthWidth
                var pixel = layout.pixelOffset + layout.height * layout.channels * UInt64(lengthWidth)
                guard pixel < layout.fileSize else { return nil }
                var offsets = [pixel]
                try file.seek(toOffset: layout.pixelOffset)
                while offsets.count <= rowCount {
                    let rows = min(4096, rowCount - offsets.count + 1)
                    let size = rows * lengthWidth
                    guard let block = try file.read(upToCount: size), block.count == size else { return nil }
                    for index in stride(from: 0, to: size, by: lengthWidth) {
                        let length = lengthWidth == 4 ? UInt64(block.integer(UInt32.self, at: index))
                            : UInt64(block.integer(UInt16.self, at: index))
                        guard length >= 2, length <= layout.fileSize - pixel else { return nil }
                        pixel += length
                        offsets.append(pixel)
                    }
                }
                rowOffsets = offsets
            }
            self.file = file
            self.layout = layout
            includesOpacity = opacity
            switch layout.depth {
            case 16: format = .RGBA16
            case 32: format = .RGBAf
            default: format = .RGBA8
            }
        }

        override func provideImageData(
            _ data: UnsafeMutableRawPointer, bytesPerRow rowBytes: Int, origin x: Int, _ y: Int,
            size width: Int, _ height: Int, userInfo: Any?
        ) {
            let sampleSize = Int(layout.depth / 8)
            let channelCount = includesOpacity ? 4 : 3
            for row in 0..<height {
                let target = data.advanced(by: row * rowBytes)
                var samples: [Data] = []
                for channel in 0..<channelCount {
                    guard let channel = readRow(channel: channel, row: y + row, x: x, width: width,
                                                sampleSize: sampleSize) else { break }
                    samples.append(channel)
                }
                guard samples.count == channelCount else {
                    target.initializeMemory(as: UInt8.self, repeating: 0, count: width * sampleSize * 4)
                    continue
                }
                for column in 0..<width {
                    let source = column * sampleSize
                    let pixel = target.advanced(by: source * 4)
                    switch sampleSize {
                    case 1:
                        let alpha = includesOpacity ? UInt16(samples[3][source]) : 255
                        for channel in 0..<3 {
                            let value = UInt16(samples[channel][source])
                            pixel.storeBytes(of: UInt8((value * alpha + 127) / 255), toByteOffset: channel, as: UInt8.self)
                        }
                        pixel.storeBytes(of: UInt8(alpha), toByteOffset: 3, as: UInt8.self)
                    case 2:
                        let alpha = includesOpacity ? UInt32(samples[3].integer(UInt16.self, at: source)) : 65_535
                        for channel in 0..<3 {
                            let value = UInt32(samples[channel].integer(UInt16.self, at: source))
                            pixel.storeBytes(of: UInt16((value * alpha + 32_767) / 65_535),
                                             toByteOffset: channel * 2, as: UInt16.self)
                        }
                        pixel.storeBytes(of: UInt16(alpha), toByteOffset: 6, as: UInt16.self)
                    default:
                        let alpha = includesOpacity ? Float(bitPattern: samples[3].integer(UInt32.self, at: source)) : 1
                        for channel in 0..<3 {
                            let value = Float(bitPattern: samples[channel].integer(UInt32.self, at: source))
                            pixel.storeBytes(of: value * alpha, toByteOffset: channel * 4, as: Float.self)
                        }
                        pixel.storeBytes(of: alpha, toByteOffset: 12, as: Float.self)
                    }
                }
            }
        }

        private func readRow(channel: Int, row: Int, x: Int, width: Int, sampleSize: Int) -> Data? {
            guard row >= 0, row < Int(layout.height), x >= 0, x + width <= Int(layout.width) else { return nil }
            let start = x * sampleSize
            let count = width * sampleSize
            let rowSize = Int(layout.width) * sampleSize
            if rowOffsets.isEmpty {
                let offset = layout.pixelOffset + layout.planeSize * UInt64(channel) + UInt64(row * rowSize + start)
                return file.read(at: offset, count: count)
            }
            let index = channel * Int(layout.height) + row
            let offset = rowOffsets[index]
            let length = Int(rowOffsets[index + 1] - offset)
            guard length <= rowSize * 2 + 2, let packed = file.read(at: offset, count: length) else { return nil }
            return Self.unpack(packed, requested: start..<(start + count))
        }

        private static func unpack(_ data: Data, requested: Range<Int>) -> Data? {
            var input = 0
            var position = 0
            var result = Data(capacity: requested.count)
            while position < requested.upperBound, input < data.count {
                let code = Int(Int8(bitPattern: data[input]))
                input += 1
                if code == -128 { continue }
                let run = code >= 0 ? code + 1 : 1 - code
                let consumed = code >= 0 ? run : 1
                guard consumed <= data.count - input else { return nil }
                let first = max(requested.lowerBound, position)
                let end = min(requested.upperBound, position + run)
                if end > first {
                    if code >= 0 {
                        result.append(data[(input + first - position)..<(input + end - position)])
                    } else {
                        result.append(Data(repeating: data[input], count: end - first))
                    }
                }
                position += run
                input += consumed
            }
            return result.count == requested.count ? result : nil
        }
    }

    private static func containsPackBitsRows(
        _ file: FileHandle, rows: UInt64, lengthWidth: Int, availableBytes: UInt64
    ) throws -> Bool {
        let tableSize = rows * UInt64(lengthWidth)
        guard tableSize < availableBytes else { return false }
        let payloadSize = availableBytes - tableSize
        var scanned: UInt64 = 0
        var total: UInt64 = 0
        while scanned < rows {
            let count = Int(min(rows - scanned, 4096)) * lengthWidth
            guard let table = try file.read(upToCount: count), table.count == count else { return false }
            for offset in stride(from: 0, to: count, by: lengthWidth) {
                let length = lengthWidth == 2 ? UInt64(table.integer(UInt16.self, at: offset))
                    : UInt64(table.integer(UInt32.self, at: offset))
                guard length >= 2, length <= payloadSize - total else { return false }
                total += length
            }
            scanned += UInt64(count / lengthWidth)
        }
        return true
    }
}

/// A read-only view over the original file with the composite's channel count adjusted for ImageIO.
private final class CompositeProvider {
    enum Part {
        case bytes(Data)
        case file(Range<UInt64>)

        var size: Int64 {
            switch self {
            case .bytes(let data): return Int64(data.count)
            case .file(let range): return Int64(range.upperBound - range.lowerBound)
            }
        }
    }

    let file: FileHandle
    let parts: [Part]

    init(file: FileHandle, parts: [Part]) {
        self.file = file
        self.parts = parts
    }

    func makeProvider() -> CGDataProvider? {
        let retained = Unmanaged.passRetained(self)
        var callbacks = CGDataProviderDirectCallbacks(
            version: 0, getBytePointer: nil, releaseBytePointer: nil,
            getBytesAtPosition: { info, buffer, position, count in
                guard let info, position >= 0 else { return 0 }
                return Unmanaged<CompositeProvider>.fromOpaque(info).takeUnretainedValue()
                    .read(into: buffer, offset: position, count: count)
            },
            releaseInfo: { info in
                guard let info else { return }
                Unmanaged<CompositeProvider>.fromOpaque(info).release()
            }
        )
        let size = parts.reduce(0) { $0 + $1.size }
        guard let provider = CGDataProvider(directInfo: retained.toOpaque(), size: size, callbacks: &callbacks) else {
            retained.release()
            return nil
        }
        return provider
    }

    private func read(into buffer: UnsafeMutableRawPointer, offset: Int64, count: Int) -> Int {
        var position = offset
        var copied = 0
        for part in parts {
            if position >= part.size {
                position -= part.size
                continue
            }
            let length = min(count - copied, Int(part.size - position))
            guard length > 0 else { break }
            let destination = buffer.advanced(by: copied)
            switch part {
            case .bytes(let data):
                data.copyBytes(to: destination.assumingMemoryBound(to: UInt8.self),
                               from: Int(position)..<(Int(position) + length))
                copied += length
            case .file(let range):
                let read = pread(file.fileDescriptor, destination, length, Int64(range.lowerBound) + position)
                guard read > 0 else { return copied }
                copied += read
                if read < length { return copied }
            }
            position = 0
        }
        return copied
    }
}

private extension FileHandle {
    func read(at offset: UInt64, count: Int) -> Data? {
        var data = Data(count: count)
        let bytes = data.withUnsafeMutableBytes { buffer in
            pread(fileDescriptor, buffer.baseAddress, count, Int64(offset))
        }
        return bytes == count ? data : nil
    }

    func length(width: Int) throws -> UInt64? {
        guard let value = try read(upToCount: width), value.count == width else { return nil }
        return width == 4 ? UInt64(value.integer(UInt32.self, at: 0)) : value.integer(UInt64.self, at: 0)
    }

    func hasNegativeLayerCount() throws -> Bool {
        guard let count = try read(upToCount: 2), count.count == 2 else { return false }
        return count.integer(Int16.self, at: 0) < 0
    }
}

private extension Data {
    func integer<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T {
        withUnsafeBytes { T(bigEndian: $0.loadUnaligned(fromByteOffset: offset, as: type)) }
    }
}
