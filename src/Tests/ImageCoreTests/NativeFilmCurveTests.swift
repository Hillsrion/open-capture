import CoreImage
import XCTest
@testable import ImageCore

final class NativeFilmCurveTests: XCTestCase {
    func testNativeCurveDecodesBothByteOrdersAndAppliesTheMasterSpline() throws {
        for littleEndian in [true, false] {
            let data = fixture(littleEndian: littleEndian)
            let curve = try XCTUnwrap(NativeFilmCurve(data: data))
            XCTAssertEqual(curve.name, "Test Film")
            XCTAssertEqual(curve.gain, 1.25)
            XCTAssertEqual(curve.master.count, 3)
            XCTAssertEqual(curve.ccd.count, 2)
            XCTAssertEqual(curve.contrast.count, 2)
            XCTAssertNil(NativeFilmCurve(data: data.dropLast()))

            let rgba: [Float] = [0.125, 0.25, 0.75, 1]
            let input = CIImage(bitmapData: rgba.withUnsafeBufferPointer { Data(buffer: $0) },
                                bytesPerRow: 16, size: CGSize(width: 1, height: 1), format: .RGBAf, colorSpace: nil)
            let output = try XCTUnwrap(curve.applyMaster(to: input))
            var sample = [Float](repeating: 0, count: rgba.count)
            sample.withUnsafeMutableBytes {
                CIContext(options: [.workingColorSpace: NSNull()]).render(output, toBitmap: $0.baseAddress!, rowBytes: 16,
                                                                          bounds: output.extent, format: .RGBAf, colorSpace: nil)
            }
            // Natural cubic through (0,0), (0.25,0.5), (1,1).
            XCTAssertEqual(sample[0], 0.265625, accuracy: 3e-5)
            XCTAssertEqual(sample[1], 0.5, accuracy: 3e-5)
            XCTAssertEqual(sample[2], 0.9444444, accuracy: 3e-5)
            XCTAssertEqual(sample[3], 1, accuracy: 1e-6)
        }
    }

    private func fixture(littleEndian: Bool) -> Data {
        var data = Data(repeating: littleEndian ? 0x49 : 0x4d, count: 2)
        func word(_ word: UInt32) {
            var encoded = littleEndian ? word.littleEndian : word.bigEndian
            data.append(withUnsafeBytes(of: &encoded) { Data($0) })
        }
        func text(_ text: String) {
            word(UInt32(text.utf8.count))
            data.append(contentsOf: text.utf8)
        }
        func points(_ points: [(Double, Double)]) {
            word(UInt32(points.count))
            for (x, y) in points {
                word(UInt32((x * Double(UInt32.max)).rounded()))
                word(UInt32((y * Double(UInt32.max)).rounded()))
            }
        }
        word(6)
        points([(0, 0), (0.25, 0.5), (1, 1)])
        word(1)
        text("Test curve")
        text("Test Film")
        word(0x23)
        word(Float(1.25).bitPattern)
        word(7)
        word(84)
        word(1)
        points([(0, 0), (1, 1)])
        points([(0, 0), (1, 1)])
        return data
    }
}
