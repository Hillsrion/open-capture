import CoreGraphics
import CoreImage
import Foundation

/// Large Document format. Lengths, rows and planar data are written incrementally.
enum PSBWriter {
    static let maximumDimension = 300_000
    private typealias Overlay = (CGRect) throws -> ExportAnnotations.Raster?

    enum Error: LocalizedError {
        case invalidDimensions
        case tooManyChannels

        var errorDescription: String? {
            switch self {
            case .invalidDimensions: return "PSB dimensions must be between 1 and 300,000 pixels."
            case .tooManyChannels: return "A PSB document can contain up to 56 channels."
            }
        }
    }

    static func write(
        image: CIImage, context: CIContext, colorSpace: CGColorSpace, depth: Int, to url: URL,
        xmp: Data?, resolution: Double, annotations: ExportAnnotations.Drawing?,
        separateLayer: Bool, masks: [ExportMaskRasterizer.Plane]
    ) throws {
        let width = Int(image.extent.width)
        let height = Int(image.extent.height)
        let count = 3 + masks.count
        guard (1...maximumDimension).contains(width), (1...maximumDimension).contains(height) else {
            throw Error.invalidDimensions
        }
        guard count <= 56 else { throw Error.tooManyChannels }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let format: CIFormat = depth == 16 ? .RGBA16 : .RGBA8
        let photo = Raster(bounds: bounds) { tile in
            let extent = CGRect(x: tile.minX, y: CGFloat(height) - tile.maxY, width: tile.width, height: tile.height)
            guard let rendered = context.createCGImage(image, from: extent, format: format, colorSpace: colorSpace) else {
                throw PSDWriter.Error.renderFailed
            }
            return rendered
        }
        let overlay = try annotations.map { drawing -> Overlay in
            // Reuse a single Quartz raster when it fits the budget so tile clipping cannot change edge coverage.
            if drawing.bounds.width <= 16_384, drawing.bounds.height <= 16_384,
               drawing.bounds.width * drawing.bounds.height <= 2_097_152,
               let raster = try drawing.raster(in: drawing.bounds) {
                return raster.cropped(to:)
            }
            return drawing.raster(in:)
        }

        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }

        var header = Data("8BPS".utf8)
        header.appendBigEndian(UInt16(2))
        header.append(Data(repeating: 0, count: 6))
        header.appendBigEndian(UInt16(count))
        header.appendBigEndian(UInt32(height))
        header.appendBigEndian(UInt32(width))
        header.appendBigEndian(UInt16(depth))
        header.appendBigEndian(UInt16(3)) // RGB.
        header.appendBigEndian(UInt32(0)) // No color mode data.
        let profile = colorSpace.model == .rgb ? colorSpace.copyICCData() as Data? : nil
        let resources = PSDWriter.imageResources(xmp: xmp, profile: profile, resolution: resolution, maskNames: masks.map(\.name))
        header.appendBigEndian(UInt32(resources.count))
        header.append(resources)
        try file.write(contentsOf: header)

        if let annotations, let overlay, separateLayer {
            let layer = Raster(bounds: annotations.bounds) { tile in
                guard let raster = try overlay(tile) else { throw PSDWriter.Error.renderFailed }
                return raster.image
            }
            try writeLayers(photo: photo, annotation: layer, depth: depth, colorSpace: colorSpace, file: file)
        } else {
            try file.writeInteger(UInt64(0))
        }
        try file.writeInteger(UInt16(0)) // Composite is raw, planar data.
        let first = try file.offset()
        let rowLength = width * depth / 8
        let planeLength = UInt64(rowLength) * UInt64(height)
        for rows in photo.bands {
            let band = try photo.pack(rows, depth: depth, colorSpace: colorSpace, overlay: overlay)
            let bandLength = rowLength * rows.count
            let rowOffset = UInt64(rows.lowerBound) * UInt64(rowLength)
            for channel in 0..<3 {
                try file.seek(toOffset: first + UInt64(channel) * planeLength + rowOffset)
                let start = channel * bandLength
                try file.write(contentsOf: band[start..<(start + bandLength)])
            }
        }
        for mask in masks {
            for rows in photo.bands {
                try file.write(contentsOf: PSDWriter.maskBytes(mask.rows(rows), depth: depth))
            }
        }
        try file.synchronize()
    }

    private struct Raster {
        let bounds: CGRect
        let read: (CGRect) throws -> CGImage
        var width: Int { Int(bounds.width) }
        var height: Int { Int(bounds.height) }
        private let tileLimit = 4096

        var bands: some Sequence<Range<Int>> {
            let rowsPerBand = min(tileLimit, max(1, 524_288 / width))
            return stride(from: 0, to: height, by: rowsPerBand).lazy.map { start in
                start..<min(height, start + rowsPerBand)
            }
        }

        func pack(
            _ rows: Range<Int>, depth: Int, colorSpace: CGColorSpace, alpha: Bool = false,
            overlay: Overlay? = nil
        ) throws -> Data {
            func packTile(x: Int, width: Int) throws -> Data {
                let area = CGRect(x: Int(bounds.minX) + x, y: Int(bounds.minY) + rows.lowerBound,
                                  width: width, height: rows.count)
                let photo = try read(area)
                let raster = try overlay?(area)
                let rendered = try raster?.composite(over: photo, at: area.origin) ?? photo
                return try ExportRGBSamples.pack(rendered, width: width, height: rows.count, bits: depth,
                                                  into: .planarBigEndian, colorSpace: colorSpace,
                                                  includeStraightAlpha: alpha)
            }
            if width <= tileLimit { return try packTile(x: 0, width: width) }

            let bytesPerSample = depth / 8
            let channels = alpha ? 4 : 3
            let rowLength = width * bytesPerSample
            var band = Data(count: channels * rows.count * rowLength)
            for x in stride(from: 0, to: width, by: tileLimit) {
                let tileWidth = min(tileLimit, width - x)
                let tile = try packTile(x: x, width: tileWidth)
                let tileRowLength = tileWidth * bytesPerSample
                tile.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
                    band.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) in
                        for row in 0..<(rows.count * channels) {
                            let start = row * rowLength + x * bytesPerSample
                            let offset = row * tileRowLength
                            let output = UnsafeMutableRawBufferPointer(rebasing: destination[start..<(start + tileRowLength)])
                            let input = UnsafeRawBufferPointer(rebasing: source[offset..<(offset + tileRowLength)])
                            output.copyMemory(from: input)
                        }
                    }
                }
            }
            return band
        }
    }

    private static func writeLayers(
        photo: Raster, annotation: Raster, depth: Int, colorSpace: CGColorSpace, file: FileHandle
    ) throws {
        try file.length64 {
            if depth == 16 {
                try file.writeInteger(UInt64(0))
                try file.writeInteger(UInt32(0))
                try file.write(contentsOf: Data("8B64Lr16".utf8))
            }
            try file.length64(padding: depth == 16 ? 4 : 2) {
                try file.writeInteger(Int16(2))
                let layers = [(photo, "Background", [Int16(0), 1, 2]),
                              (annotation, "Annotation (Capture One)", [Int16(0), 1, 2, -1])]
                let recordOffsets = try layers.map { layer, name, channels in
                    let offset = try file.offset()
                    try file.write(contentsOf: PSDWriter.layerRecord(
                        name: name, bounds: layer.bounds, channels: channels.map { ($0, 0) }, large: true
                    ))
                    return offset
                }
                for ((layer, _, channels), offset) in zip(layers, recordOffsets) {
                    for channel in channels.indices {
                        let start = try file.offset()
                        try writeLayerChannel(layer, channel: channel, alpha: channels.count == 4,
                                              depth: depth, colorSpace: colorSpace, file: file)
                        let end = try file.offset()
                        // The first length follows the rectangle, channel count and first channel ID.
                        try file.patch(end - start, at: offset + 20 + UInt64(channel) * 10, returningTo: end)
                    }
                }
            }
            if depth == 8 { try file.writeInteger(UInt32(0)) }
        }
    }

    private static func writeLayerChannel(
        _ layer: Raster, channel: Int, alpha: Bool, depth: Int, colorSpace: CGColorSpace, file: FileHandle
    ) throws {
        try file.writeInteger(UInt16(1)) // PackBits.
        let countsStart = try file.offset()
        let tableSize = layer.height * 4
        try file.write(contentsOf: Data(count: tableSize))
        let bytesPerRow = layer.width * depth / 8
        var counts = Data(capacity: tableSize)
        for rows in layer.bands {
            let pixels = try layer.pack(rows, depth: depth, colorSpace: colorSpace, alpha: alpha)
            var encoded = Data()
            pixels.withUnsafeBytes { bytes in
                for row in 0..<rows.count {
                    let before = encoded.count
                    let start = (channel * rows.count + row) * bytesPerRow
                    PSDWriter.appendPackBits(bytes, from: start, count: bytesPerRow, to: &encoded)
                    counts.appendBigEndian(UInt32(encoded.count - before))
                }
            }
            try file.write(contentsOf: encoded)
        }
        let end = try file.offset()
        try file.seek(toOffset: countsStart)
        try file.write(contentsOf: counts)
        try file.seek(toOffset: end)
    }
}

private extension FileHandle {
    func writeInteger<T: FixedWidthInteger>(_ value: T) throws {
        var bytes = Data()
        bytes.appendBigEndian(value)
        try write(contentsOf: bytes)
    }

    func length64(padding: UInt64 = 1, _ body: () throws -> Void) throws {
        let field = try offset()
        try writeInteger(UInt64(0))
        try body()
        let size = try offset() - field - 8
        let tail = (padding - size % padding) % padding
        if tail > 0 { try write(contentsOf: Data(count: Int(tail))) }
        try patch(size + tail, at: field, returningTo: offset())
    }

    func patch(_ value: UInt64, at field: UInt64, returningTo end: UInt64) throws {
        try seek(toOffset: field)
        try writeInteger(value)
        try seek(toOffset: end)
    }
}
