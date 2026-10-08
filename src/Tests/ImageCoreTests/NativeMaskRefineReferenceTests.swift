import CryptoKit
import Foundation
import XCTest

/// Reference characterization, NOT a claim that the application implements Refine.
/// These original-engine hashes freeze evidence for the independent Swift kernel.
final class NativeMaskRefineReferenceTests: XCTestCase {
    private struct Golden {
        let width: Int
        let height: Int
        let kind: String
        let radius: Float
        let sha256: String
    }

    private let goldens: [Golden] = [
        .init(width: 9, height: 9, kind: "box", radius: 0, sha256: "a2cb4b9280b6747f8cec623a13d53a67dbbaab8d252564559c1bb0b216383527"),
        .init(width: 9, height: 9, kind: "box", radius: 0.49, sha256: "a2cb4b9280b6747f8cec623a13d53a67dbbaab8d252564559c1bb0b216383527"),
        .init(width: 9, height: 9, kind: "box", radius: 0.5, sha256: "e5a41694e33542cd043d959cd678bec13e42e9bf8d2c4dc922bca0adcab8e212"),
        .init(width: 9, height: 9, kind: "box", radius: 1.49, sha256: "e5a41694e33542cd043d959cd678bec13e42e9bf8d2c4dc922bca0adcab8e212"),
        .init(width: 9, height: 9, kind: "box", radius: 1.5, sha256: "dd986a48acb05ef744149df5fcf2aa12837a2a320577aba44491df4171d6b8f2"),
        .init(width: 9, height: 9, kind: "box", radius: 3, sha256: "98cca6bfc009e8b3a920566f3a6f2a984b80c6da2e40e300b794cd4ad97d5489"),
        .init(width: 9, height: 9, kind: "box", radius: 7.49, sha256: "4fa59adf4b01496ab1a9bd46b3c4cc78c26d7d465c805b0772f11b3e0eddddc4"),
        .init(width: 9, height: 9, kind: "box", radius: 7.5, sha256: "9a9216ea2aa967f23179f56426b58e3193cb0c19c12ed09d4d6cbcdc11fb38dd"),
        .init(width: 9, height: 9, kind: "box", radius: 15.49, sha256: "4f6da38ce4414073d54c933a839c408b3135ad8c8bb1109ab818b01b0462c74e"),
        .init(width: 9, height: 9, kind: "box", radius: 15.5, sha256: "6778c7c7b6b6c1c273e668169a7652a681da86ad62d03f7c5aa120405069feb2"),
        .init(width: 9, height: 9, kind: "box", radius: 31.49, sha256: "6778c7c7b6b6c1c273e668169a7652a681da86ad62d03f7c5aa120405069feb2"),
        .init(width: 9, height: 9, kind: "box", radius: 31.5, sha256: "f20198b8f6757e405c89889c1f4cbbb6804868c29e552ee4f6adad9235db4b4f"),
        .init(width: 9, height: 9, kind: "box", radius: 100, sha256: "1e919a59edecd5af56f57a8392ee1ddea965bb84af48fe46a00acf284336731b"),
        .init(width: 9, height: 9, kind: "box", radius: 300, sha256: "6778c7c7b6b6c1c273e668169a7652a681da86ad62d03f7c5aa120405069feb2"),
        .init(width: 17, height: 11, kind: "color-edge", radius: 1, sha256: "fadc9842bd10cd3a38f6745719ede7fa163a93782265f4e1e92cc5a2124e8527"),
        .init(width: 17, height: 11, kind: "color-edge", radius: 3, sha256: "b5546245bbb592a413c3aca5bac1000a051ae68efed21db76a263082e1b12da6"),
        .init(width: 17, height: 11, kind: "color-edge", radius: 8, sha256: "341673dbbe04a68592c58bc88110165d8725fa4c59522f88f974665c59b9c4a1"),
        .init(width: 17, height: 11, kind: "color-edge", radius: 16, sha256: "a7fcfab6199eed43bef9991155e4ddb8768593557a3809ee056661087a36a10f"),
        .init(width: 17, height: 11, kind: "color-edge", radius: 32, sha256: "2171c6a6bd0d8ace8c77b207031a95ed0e8a5481a5ad0113763f72ee8e48ef33"),
        .init(width: 65, height: 70, kind: "pattern", radius: 1, sha256: "86aa7d2d19a5d566082f567f58491872e16ef187cfc01fea5b7be75b192d1f81"),
        .init(width: 65, height: 70, kind: "pattern", radius: 3, sha256: "60df3015b40b994ff17807ed1b1cc44b3205a0b28abb224598fad523eae0df7a"),
        .init(width: 65, height: 70, kind: "pattern", radius: 8, sha256: "f880413e2c96bf79c5384f9c3351588ca2f672f044242bfa8452a8de0af1e081"),
        .init(width: 65, height: 70, kind: "pattern", radius: 16, sha256: "9d4f7b91cf1d9a0ce2e2e137f084a45bbc726f9b2deed862d7c613103270ce03"),
        .init(width: 65, height: 70, kind: "pattern", radius: 32, sha256: "c1bf6c806548536bef252c7c99ce588bb5c583987bad223eb8a5b8bd15073c80")
    ]

    func testOriginalRasterStageMatchesEveryGoldenPixelAndLeavesInputsUnchanged() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let executable = environment["CAPTURE_NATIVE_REFINE_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_REFINE_REFERENCE for original Refine characterization")
        }
        let library = try XCTUnwrap(environment["CAPTURE_NATIVE_IMAGECORE"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NativeRefine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        for (index, golden) in goldens.enumerated() {
            let (mask, guide) = fixture(golden)
            let input = root.appendingPathComponent("\(index).gray")
            let rgb = root.appendingPathComponent("\(index).rgb16le")
            let output = root.appendingPathComponent("\(index).result.gray")
            try mask.write(to: input)
            try guide.write(to: rgb)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = [library, rgb.path, input.path, output.path,
                                 String(golden.width), String(golden.height), String(golden.radius)]
            let log = Pipe()
            process.standardOutput = log
            process.standardError = log
            try process.run()
            process.waitUntilExit()
            let message = String(data: log.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            XCTAssertEqual(process.terminationStatus, 0, message)
            guard process.terminationStatus == 0 else { continue }
            XCTAssertEqual(try Data(contentsOf: input), mask)
            XCTAssertEqual(try Data(contentsOf: rgb), guide)
            let result = try Data(contentsOf: output)
            XCTAssertEqual(result.count, golden.width * golden.height)
            let digest = SHA256.hash(data: result).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(digest, golden.sha256, "\(golden.kind), radius=\(golden.radius)")
        }
    }

    private func fixture(_ golden: Golden) -> (Data, Data) {
        var mask = Data(), guide = Data()
        for index in 0..<(golden.width * golden.height) {
            let x = index % golden.width, y = index / golden.width
            mask.append(golden.kind == "box" ? ((3...5).contains(x) && (3...5).contains(y) ? 255 : 0)
                        : UInt8(truncatingIfNeeded: x * 17 + y * 29))
            let channels: [UInt16]
            switch golden.kind {
            case "box": channels = [8192, 8192, 8192]
            case "color-edge": channels = x < golden.width / 2 ? [65535, 0, 0] : [0, 32768, 0]
            default: channels = [UInt16(truncatingIfNeeded: x * 907), UInt16(truncatingIfNeeded: y * 631),
                                 UInt16(truncatingIfNeeded: (x + y) * 379)]
            }
            for value in channels {
                guide.append(UInt8(truncatingIfNeeded: value))
                guide.append(UInt8(truncatingIfNeeded: value >> 8))
            }
        }
        return (mask, guide)
    }
}
