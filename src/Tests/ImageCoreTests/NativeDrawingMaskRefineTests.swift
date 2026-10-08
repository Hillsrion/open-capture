import CryptoKit
import Foundation
import XCTest
@testable import ImageCore

final class NativeDrawingMaskRefineTests: XCTestCase {
    func testIndependentRasterMatchesEveryOriginalGoldenPixelAcrossAllScales() throws {
        let goldens: [(Int, Int, String, Float, String)] = [
            (9, 9, "box", 0, "a2cb4b9280b6747f8cec623a13d53a67dbbaab8d252564559c1bb0b216383527"),
            (9, 9, "box", 0.49, "a2cb4b9280b6747f8cec623a13d53a67dbbaab8d252564559c1bb0b216383527"),
            (9, 9, "box", 0.5, "e5a41694e33542cd043d959cd678bec13e42e9bf8d2c4dc922bca0adcab8e212"),
            (9, 9, "box", 1.49, "e5a41694e33542cd043d959cd678bec13e42e9bf8d2c4dc922bca0adcab8e212"),
            (9, 9, "box", 1.5, "dd986a48acb05ef744149df5fcf2aa12837a2a320577aba44491df4171d6b8f2"),
            (9, 9, "box", 3, "98cca6bfc009e8b3a920566f3a6f2a984b80c6da2e40e300b794cd4ad97d5489"),
            (9, 9, "box", 7.49, "4fa59adf4b01496ab1a9bd46b3c4cc78c26d7d465c805b0772f11b3e0eddddc4"),
            (9, 9, "box", 7.5, "9a9216ea2aa967f23179f56426b58e3193cb0c19c12ed09d4d6cbcdc11fb38dd"),
            (9, 9, "box", 15.49, "4f6da38ce4414073d54c933a839c408b3135ad8c8bb1109ab818b01b0462c74e"),
            (9, 9, "box", 15.5, "6778c7c7b6b6c1c273e668169a7652a681da86ad62d03f7c5aa120405069feb2"),
            (9, 9, "box", 31.49, "6778c7c7b6b6c1c273e668169a7652a681da86ad62d03f7c5aa120405069feb2"),
            (9, 9, "box", 31.5, "f20198b8f6757e405c89889c1f4cbbb6804868c29e552ee4f6adad9235db4b4f"),
            (9, 9, "box", 100, "1e919a59edecd5af56f57a8392ee1ddea965bb84af48fe46a00acf284336731b"),
            (9, 9, "box", 300, "6778c7c7b6b6c1c273e668169a7652a681da86ad62d03f7c5aa120405069feb2"),
            (17, 11, "color-edge", 1, "fadc9842bd10cd3a38f6745719ede7fa163a93782265f4e1e92cc5a2124e8527"),
            (17, 11, "color-edge", 3, "b5546245bbb592a413c3aca5bac1000a051ae68efed21db76a263082e1b12da6"),
            (17, 11, "color-edge", 8, "341673dbbe04a68592c58bc88110165d8725fa4c59522f88f974665c59b9c4a1"),
            (17, 11, "color-edge", 16, "a7fcfab6199eed43bef9991155e4ddb8768593557a3809ee056661087a36a10f"),
            (17, 11, "color-edge", 32, "2171c6a6bd0d8ace8c77b207031a95ed0e8a5481a5ad0113763f72ee8e48ef33"),
            (65, 70, "pattern", 1, "86aa7d2d19a5d566082f567f58491872e16ef187cfc01fea5b7be75b192d1f81"),
            (65, 70, "pattern", 3, "60df3015b40b994ff17807ed1b1cc44b3205a0b28abb224598fad523eae0df7a"),
            (65, 70, "pattern", 8, "f880413e2c96bf79c5384f9c3351588ca2f672f044242bfa8452a8de0af1e081"),
            (65, 70, "pattern", 16, "9d4f7b91cf1d9a0ce2e2e137f084a45bbc726f9b2deed862d7c613103270ce03"),
            (65, 70, "pattern", 32, "c1bf6c806548536bef252c7c99ce588bb5c583987bad223eb8a5b8bd15073c80")
        ]
        for (width, height, kind, radius, digest) in goldens {
            let (raster, guide) = fixture(width: width, height: height, kind: kind)
            let actual = try NativeDrawingMaskRefine.refine(raster, guideRGB16: guide, radius: radius)
            XCTAssertEqual(SHA256.hash(data: Data(actual.pixels)).map { String(format: "%02x", $0) }.joined(),
                           digest, "\(kind), radius=\(radius)")
        }
    }

    func testCopyBranchDoesNotRequireGuideAndInputsAreValidated() throws {
        let mask = NativeMaskArchive.Raster(width: 2, height: 1, pixels: [13, 201])
        XCTAssertEqual(try NativeDrawingMaskRefine.refine(mask, guideRGB16: [], radius: 0.49), mask)
        XCTAssertThrowsError(try NativeDrawingMaskRefine.refine(mask, guideRGB16: [], radius: 1))
        XCTAssertThrowsError(try NativeDrawingMaskRefine.refine(mask, guideRGB16: [], radius: .nan))
        XCTAssertThrowsError(try NativeDrawingMaskRefine.refine(.init(width: Int.max, height: 2, pixels: []),
                                                               guideRGB16: [], radius: 1))
        let wide = NativeMaskArchive.Raster(width: 5000, height: 1, pixels: [UInt8](repeating: 19, count: 5000))
        XCTAssertEqual(try NativeDrawingMaskRefine.refine(wide, guideRGB16: [], radius: 0), wide)
        let constant = NativeMaskArchive.Raster(width: 9, height: 5, pixels: [UInt8](repeating: 113, count: 45))
        XCTAssertEqual(try NativeDrawingMaskRefine.refine(constant, guideRGB16: [UInt16](repeating: 7000, count: 135), radius: 3), constant)
    }

    func testIndependentRandomRGBRasterMatchesOriginalIncludingTileBoundaries() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let executable = environment["CAPTURE_NATIVE_REFINE_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_REFINE_REFERENCE for original RGB raster comparisons")
        }
        let library = try XCTUnwrap(environment["CAPTURE_NATIVE_IMAGECORE"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RefineRGB-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let radii: [Float] = [1, 3, 5, 7, 8, 9, 15, 16, 17, 31, 32, 33, 63, 100, 300]
        let cases = [(3, 5, radii), (7, 3, radii), (17, 11, radii), (37, 29, radii), (131, 137, radii)]
            + [(1, 17, [Float(1), 5, 100, 300]), (17, 1, [Float(1), 5, 100, 300]),
               (257, 9, [Float(8)]), (513, 5, [Float(16)]), (1025, 3, [Float(32)])]
        for (width, height, radii) in cases {
            var seed: UInt32 = 0x956fea31
            func random() -> UInt32 {
                seed = seed &* 1664525 &+ 1013904223
                return seed
            }
            let pixels = (0..<(width * height)).map { _ in UInt8(random() >> 24) }
            let guide = (0..<(width * height * 3)).map { _ in UInt16(random() >> 16) }
            let mask = NativeMaskArchive.Raster(width: width, height: height, pixels: pixels)
            let input = root.appendingPathComponent("\(width)-\(height).gray")
            let rgb = root.appendingPathComponent("\(width)-\(height).rgb16le")
            let maskBytes = Data(pixels)
            var rgbBytes = Data()
            for value in guide {
                var littleEndian = value.littleEndian
                withUnsafeBytes(of: &littleEndian) { rgbBytes.append(contentsOf: $0) }
            }
            try maskBytes.write(to: input)
            try rgbBytes.write(to: rgb)
            for radius in radii {
                let output = root.appendingPathComponent("\(width)-\(height)-\(radius).out")
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = [library, rgb.path, input.path, output.path, String(width), String(height), String(radius)]
                let log = Pipe()
                process.standardOutput = log
                process.standardError = log
                try process.run()
                process.waitUntilExit()
                let message = String(data: log.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                XCTAssertEqual(process.terminationStatus, 0, message)
                guard process.terminationStatus == 0 else { continue }
                XCTAssertEqual(try Data(contentsOf: input), maskBytes)
                XCTAssertEqual(try Data(contentsOf: rgb), rgbBytes)
                let expected = [UInt8](try Data(contentsOf: output))
                let actual = try NativeDrawingMaskRefine.refine(mask, guideRGB16: guide, radius: radius)
                let mismatches = zip(actual.pixels, expected).filter { $0 != $1 }.count
                XCTAssertEqual(mismatches, 0, "\(width)x\(height), radius=\(radius)")
            }
        }
    }

    private func fixture(width: Int, height: Int, kind: String) -> (NativeMaskArchive.Raster, [UInt16]) {
        var mask = [UInt8](), guide = [UInt16]()
        for y in 0..<height {
            for x in 0..<width {
                mask.append(kind == "box" ? ((3...5).contains(x) && (3...5).contains(y) ? 255 : 0)
                            : UInt8(truncatingIfNeeded: x * 17 + y * 29))
                switch kind {
                case "box": guide += [8192, 8192, 8192]
                case "color-edge": guide += x < width / 2 ? [65535, 0, 0] : [0, 32768, 0]
                default: guide += [UInt16(truncatingIfNeeded: x * 907), UInt16(truncatingIfNeeded: y * 631),
                                   UInt16(truncatingIfNeeded: (x + y) * 379)]
                }
            }
        }
        return (.init(width: width, height: height, pixels: mask), guide)
    }
}
