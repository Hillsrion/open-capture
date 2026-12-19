import CryptoKit
import Foundation

extension NativeLCCProfile {
    struct Metadata {
        let serial: String
        let timestamp: UInt64
        let aperture, focal, distance: UInt32
    }

    /// POBitmapImageRep::ComputeBitmapMD5 hashes each active scanline,
    /// then hashes those 16-byte digests in sensor order. Compatibility
    /// field only, separate from the registration digest of the .lcc file.
    static func bitmapHash(_ samples: [UInt16], width: Int, height: Int) throws -> Data {
        guard width > 0, height > 0, width <= 65536, height <= 65536,
              samples.count == width * height else { throw LCCColorCast.Failure.invalidProfile }
        var rows = Data(capacity: height * 16)
        samples.withUnsafeBytes { bytes in
            for y in 0..<height {
                let start = y * width * 2
                var hash = Insecure.MD5()
                hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: bytes[start..<(start + width * 2)]))
                rows.append(contentsOf: hash.finalize())
            }
        }
        return Data(Insecure.MD5.hash(data: rows))
    }

    static func encode(_ calibration: LCCCalibration, metadata: Metadata, hash: Data) throws -> Data {
        let color = calibration.color, light = calibration.light
        guard color.width == 6720, color.height == 4480, hash.count == 16,
              metadata.serial.utf8.count <= 64 else { throw LCCColorCast.Failure.invalidProfile }
        func little<T: FixedWidthInteger>(_ values: [T]) -> Data {
            values.map(\.littleEndian).withUnsafeBytes { Data($0) }
        }
        func reference(_ id: UInt8) -> Chunk { Chunk("REF", Data([id]), flags: 0xc0) }
        func table(_ id: UInt8, _ words: [UInt16]) -> Chunk {
            Chunk("DAT", Data([id]), flags: 0xc0, alignment: 0x20, children: [
                Chunk("BIN", little(words), flags: 0xc0, alignment: 0x22)
            ])
        }
        let camera = Chunk("Camera", children: [
            Chunk("Make", Data("Canon".utf8)), Chunk("Model", Data("Canon EOS R".utf8)),
            Chunk("S/N", Data(metadata.serial.utf8))
        ])
        let dimensions = little([UInt32(color.width), UInt32(color.height)]) + little([metadata.timestamp])
        let raw = Chunk("RAW", dimensions, alignment: 0x33, children: [Chunk("hash", hash)])
        let lens = Chunk("Lens", alignment: 0x22, children: [
            Chunk("Par", little([metadata.aperture, metadata.focal, metadata.distance]), alignment: 0x22)
        ])
        let rb: [UInt16] = [UInt16(color.columns), UInt16(color.rows), 188, 58, 128, 128]
        let chroma = Chunk("Chroma", flags: 1, alignment: 0x22, children: [
            reference(1), Chunk("Hdr", little(rb), alignment: 0x22),
            Chunk("RGBMean", little([color.means.x, color.means.y, color.means.z]), alignment: 0x22),
            Chunk("RBTable", flags: 1, alignment: 2, children: [reference(2)])
        ])
        let grid = [16, light.columns, light.rows, light.left, light.top, light.step, light.step, 1].map(UInt16.init)
        let falloff = Chunk("LightFalloff", flags: 1, alignment: 0x22, children: [
            reference(3), Chunk("Hdr", little(grid), alignment: 0x22),
            Chunk("Model", flags: 1, alignment: 2, children: [reference(4)])
        ])
        var models = [chroma, falloff]
        var tables = [table(2, color.gains), table(4, light.words)]
        if let dust = calibration.dust {
            let header: [UInt32] = [1, UInt32(dust.records.count / 8), UInt32(dust.codes.count)]
            models.append(Chunk("SpotRemoval", flags: 1, alignment: 0x22, children: [
                reference(5), Chunk("Hdr", little(header), alignment: 0x22),
                Chunk("SpotList", flags: 1, alignment: 2, children: [reference(6)]),
                Chunk("SpotData", flags: 1, alignment: 1, children: [reference(7)])
            ]))
            tables.append(table(6, dust.records))
            tables.append(Chunk("DAT", Data([7]), flags: 0xc0, alignment: 0x10, children: [
                Chunk("BIN", Data(dust.codes), flags: 0xc0, alignment: 0x11)
            ]))
        }
        return Chunk("XCon", Data([0xbe,0xba,0xfe,0xca,0,2]), flags: 0xc0, alignment: 0x42, children: [
            Chunk("TYPE", Data("CaptureOne LCC".utf8), flags: 0xc0), Chunk("VER", Data([6,0])),
            camera, raw, lens
        ] + models + tables).encoded()
    }

    private struct Chunk {
        let name: String
        let payload: Data
        let flags: UInt8
        let alignment: UInt8
        let children: [Chunk]

        init(_ name: String, _ payload: Data = Data(), flags: UInt8 = 0, alignment: UInt8 = 0, children: [Chunk] = []) {
            self.name = name
            self.payload = payload
            self.flags = flags
            self.alignment = alignment
            self.children = children
        }

        func encoded() -> Data {
            var data = number(name.utf8.count) + Data(name.utf8) + Data([flags, alignment])
            func align(_ power: UInt8, extra: Int = 0) {
                let n = (-(data.count + extra)) & ((1 << power) - 1)
                data.append(Data(repeating: 0xff, count: n))
            }
            if flags & 1 == 0 {
                let length = number(payload.count)
                if !payload.isEmpty { align(alignment & 15, extra: length.count) }
                data.append(length)
                data.append(payload)
            }
            for child in children {
                // Aliases start immediately after the previous chunk. Only
                // their inline children align relative to the alias start.
                if child.flags & 1 == 0 { align(child.alignment >> 4) }
                data.append(child.encoded())
            }
            data.append(0xfe)
            data.append(number(data.count))
            return data
        }

        private func number(_ n: Int) -> Data {
            var value = n
            var digits = [UInt8]()
            repeat {
                digits.append(UInt8(value & 63))
                value >>= 6
            } while value > 0
            if digits.count > 1 {
                digits[0] |= 64
                digits[digits.count - 1] |= 64
            }
            return Data(digits.reversed())
        }
    }
}
