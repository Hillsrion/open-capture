import CryptoKit
import RawSensorBridge
import XCTest
@testable import ImageCore

final class FocusMaskGenerationTests: XCTestCase {
    private let width = 96, height = 48

    // SHA-256 of the arm64 output followed by the independent cjpeg -quality 80
    // and djpeg -grayscale raster. The ISO pair straddles the 3x3 filter switch.
    private let cases = [
        (2, 100, 1, "90cd8f065b851caf452511be38fc1d7d2cafaf44eb33c72ac5152a5fb236a7bc",
         "07035f774964e56f59d08ef75aec1752816bb5907cc206273f063bbdc457c11f"),
        (4, 1600, 2, "a2f74fa428313b5d0a8279b250b8cd0fdba9dac5a63b011a679e8986ac9afeab",
         "3643b4e6afcd279ee9c5c38520bd38929b114566f74a07a22aff6b99c592979a"),
        (8, 799, 0, "50ec53e25da12e26acd5244f273b71a9dbcf647adf315def4b772da89251fa2b",
         "435e4a0b2a8abca6f6a6b24f05e5a9794f47830170570b0ab7f0b8fac43eb6ba"),
        (8, 800, 0, "a44996461cdc269e9151e05784c6cd38010053be4b39b8bbfdbd2a8dbfa04f10",
         "ca1a10d41e9399b8a5687882a491fd27906e5747f4f4fe389f221578b7cc4e2f")
    ]

    private func green(step: Int) -> [UInt16] {
        var plane = [UInt16]()
        for y in 0..<(height + 80 / step) {
            for x in 0..<(width + 80) {
                let pattern = (x * 379 + y * 71 + x * y * 3) % 60000
                plane.append(UInt16(x > 74 ? pattern : 4000 + (x * 231 + y * 1297) % 300))
            }
        }
        return plane
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func testResponseAndDecodedGrayscaleAgainstGoldenValues() throws {
        for (step, iso, shift, before, after) in cases {
            let input = green(step: step)
            var output = [UInt16](repeating: 0, count: width * height)
            XCTAssertTrue(OpenC1FocusResponse(input, input.count, Int32(width), Int32(height),
                                              Int32(step), Int32(shift), Int32(iso), &output, width * height))
            XCTAssertEqual(digest(output.withUnsafeBytes { Data($0) }), before)
            let pixels = Data(output.map { UInt8(clamping: $0) })
            let mask = try XCTUnwrap(FocusMaskSignal.encodedSignal(pixels, width: width,
                                                                  height: height, orientation: 8))
            XCTAssertEqual(digest(mask.bytes), after)
            XCTAssertEqual(mask.orientation, 8)
            XCTAssertFalse(mask.fromProxy)
        }
    }

    func testRejectsWrongHaloAndInvalidBuffers() {
        let input = green(step: 8)
        var sample: UInt16 = 123
        XCTAssertFalse(OpenC1FocusResponse(input, input.count, 1, 1, 8, 0, 100, &sample, 1))
        XCTAssertFalse(OpenC1FocusResponse(input, input.count, 1, 1, 0, 0, 100, &sample, 1))
        XCTAssertEqual(sample, 123)
        XCTAssertNil(FocusMaskSignal.encodedSignal(Data([0]), width: 10, height: 10, orientation: 1))
    }

    func testTileJoinsAndReflectedLastScanline() {
        var response = [UInt16](repeating: 0, count: 6720 * 560)
        for y in 0..<560 {
            for x in 0..<6720 { response[y * 6720 + x] = UInt16((x * 3 + y * 29) % 164) }
        }
        var grid = [UInt8](repeating: 0, count: 667000)
        XCTAssertTrue(OpenC1ReduceEOSRFocus(response, response.count, &grid, 667000))
        for (x, y, value) in [(0, 0, 11), (63, 63, 79), (64, 64, 46), (127, 127, 137),
                              (128, 128, 114), (192, 320, 15), (576, 512, 143), (945, 639, 75),
                              (960, 640, 13), (999, 666, 113)] {
            XCTAssertEqual(Int(grid[y * 1000 + x]), value)
        }
    }

    func testOriginalGreenOperationInSeparateProcess() throws {
        let env = ProcessInfo.processInfo.environment
        guard let tool = env["CAPTURE_NATIVE_FOCUS_REFERENCE"] else {
            throw XCTSkip("Set CAPTURE_NATIVE_FOCUS_REFERENCE to run the arm64 operation")
        }
        let library = try XCTUnwrap(env["CAPTURE_NATIVE_IMAGECORE"])
        for (step, iso, shift, before, _) in cases {
            let rgb: [UInt16] = green(step: step).flatMap { [UInt16.max, $0, UInt16.zero] }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: url) }
            try rgb.withUnsafeBytes { try Data($0).write(to: url) }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = [library, String(width), String(height), String(step),
                                 String(1 << shift), String(iso)]
            process.standardInput = file
            process.standardOutput = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            XCTAssertEqual(digest(data), before)
        }
    }

    func testEOSRCopiesWithoutAndWithOriginalProxies() async throws {
        guard let folder = ProcessInfo.processInfo.environment["CAPTURE_FOCUS_TEST_PAIRS"] else {
            throw XCTSkip("Set CAPTURE_FOCUS_TEST_PAIRS to a disposable EOS R Capture folder")
        }
        let dir = URL(fileURLWithPath: folder, isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "cr3" }
        XCTAssertFalse(files.isEmpty)
        let store = FocusMaskStore()
        for file in files {
            let cache = dir.appendingPathComponent("CaptureOne/Cache/Proxies")
                .appendingPathComponent(file.lastPathComponent).appendingPathExtension("cof")
            let original = try Data(contentsOf: cache)
            let start = DispatchTime.now().uptimeNanoseconds
            let raw = await store.signal(original: file, mask: nil, preview: nil)
            let cold = DispatchTime.now().uptimeNanoseconds - start
            let generated = try XCTUnwrap(raw)
            XCTAssertFalse(generated.fromProxy)
            let cached = await store.signal(original: file, mask: cache, preview: nil)
            let reference = try XCTUnwrap(cached)
            XCTAssertTrue(reference.fromProxy)
            XCTAssertEqual(generated.width, 1000)
            XCTAssertEqual(generated.height, 667)
            XCTAssertEqual(generated.orientation, reference.orientation)
            XCTAssertEqual(generated.bytes, reference.bytes)
            let active = [40, 50, 100].map { cutoff in generated.bytes.lazy.filter { $0 > cutoff }.count }
            print("EOS R focus", generated.orientation, active, cold / 1_000_000, "ms")
            let warm = await store.signal(original: file, mask: nil, preview: nil)
            XCTAssertEqual(warm?.bytes, generated.bytes)
            XCTAssertEqual(try Data(contentsOf: cache), original)
        }
    }
}
