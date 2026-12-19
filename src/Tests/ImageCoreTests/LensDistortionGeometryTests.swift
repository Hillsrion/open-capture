import XCTest
@testable import ImageCore

final class LensDistortionGeometryTests: XCTestCase {
    private let size = CGSize(width: 6720, height: 4480)

    func testNeutralAndUnknownProfile() throws {
        XCTAssertNil(NativeRawCanvasGeometry(rawWidth: 6720, rawHeight: 4480, distortion: 40))
        for amount: Float in [-1, .nan, .infinity, 101] {
            XCTAssertNil(NativeRawCanvasGeometry(rawWidth: 6720, rawHeight: 4480,
                                                 profile: .rf35Macro, distortion: amount))
        }
        for profile in LensDistortionProfile.allCases {
            let frame = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 6720, rawHeight: 4480, profile: profile))
            XCTAssertEqual(frame.canvasSize, size)
            XCTAssertEqual(frame.rawPoint(fromCanvasPoint: .zero), .zero)
        }
    }

    func testNativeCornerAndEdgeAreDistinctExtrema() throws {
        let barrel = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 6720, rawHeight: 4480,
                                                          profile: .rf35Macro, distortion: 100))
        let pincushion = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 6720, rawHeight: 4480,
                                                              profile: .rf85Macro, distortion: 100))
        XCTAssertEqual(barrel.canvasSize.width, 6879.12061, accuracy: 0.00001)
        XCTAssertEqual(pincushion.canvasSize.height, 4442.37061, accuracy: 0.00001)
        let edge = try XCTUnwrap(barrel.canvasPoint(fromRawPoint: CGPoint(x: 0, y: 2240)))
        XCTAssertEqual(edge.x, 19.9772739, accuracy: 0.00001)
        let corner = try XCTUnwrap(pincushion.canvasPoint(fromRawPoint: .zero))
        XCTAssertEqual(corner.x, 13.9427004, accuracy: 0.00001)
        XCTAssertEqual(corner.y, 27.4574966, accuracy: 0.00001)
        let raw = try XCTUnwrap(pincushion.rawPoint(fromCanvasPoint: .zero))
        XCTAssertEqual(raw.x, -14.6422033, accuracy: 0.00001)
        XCTAssertEqual(raw.y, -28.3091564, accuracy: 0.00001)
    }

    func testProxyUsesSameSensorArea() throws {
        for profile in LensDistortionProfile.allCases {
            let full = try XCTUnwrap(LensDistortionGeometry(profile: profile, amount: 75, sourceSize: size))
            let small = try XCTUnwrap(LensDistortionGeometry(profile: profile, amount: 75,
                                                             sourceSize: CGSize(width: 1200, height: 800)))
            let p = CGPoint(x: 391, y: 226)
            let a = full.correctedPoint(CGPoint(x: p.x * 5.6, y: p.y * 5.6))
            let b = small.correctedPoint(p)
            XCTAssertEqual(a.x, b.x * 5.6, accuracy: 0.000001)
            XCTAssertEqual(a.y, b.y * 5.6, accuracy: 0.000001)
        }
    }

    func testReferenceGridWhenProvided() throws {
        guard let file = ProcessInfo.processInfo.environment["CAPTURE_LENS_COORDINATES"] else {
            throw XCTSkip("Set CAPTURE_LENS_COORDINATES to the output of NativeLensReference/coordinates.c")
        }
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n")
        var frames = 0, pairs = 0
        var maxForward = 0.0, maxBackward = 0.0, maxCrop = 0.0
        var frame: NativeRawCanvasGeometry?
        for line in lines {
            let columns = line.split(separator: " ")
            guard columns.count == 8 else { return XCTFail("Missing fields") }
            if columns[0] == "case" {
                let profile: LensDistortionProfile = columns[1] == "0" ? .rf35Macro : .rf85Macro
                let rotation = try XCTUnwrap(Float(columns[2]))
                let amount = try XCTUnwrap(Float(columns[3]))
                let next = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 6720, rawHeight: 4480,
                    rotation: rotation, profile: profile, distortion: amount))
                XCTAssertEqual(Float(next.canvasSize.width), Float(columns[4]))
                XCTAssertEqual(Float(next.canvasSize.height), Float(columns[5]))
                let reset = next.lens?.resetSize ?? size
                let transpose = abs(rotation) == 90
                maxCrop = max(maxCrop, abs(Double(transpose ? reset.height : reset.width) - Double(try XCTUnwrap(Float(columns[6])))),
                              abs(Double(transpose ? reset.width : reset.height) - Double(try XCTUnwrap(Float(columns[7])))))
                frame = next
                frames += 1
            } else {
                let current = try XCTUnwrap(frame)
                let v = try columns.map { Double(try XCTUnwrap(Float($0))) }
                let f = try XCTUnwrap(current.canvasPoint(fromRawPoint: CGPoint(x: v[0], y: v[1])))
                let r = try XCTUnwrap(current.rawPoint(fromCanvasPoint: CGPoint(x: v[4], y: v[5])))
                maxForward = max(maxForward, abs(Double(f.x) - v[2]), abs(Double(f.y) - v[3]))
                maxBackward = max(maxBackward, abs(Double(r.x) - v[6]), abs(Double(r.y) - v[7]))
                pairs += 1
            }
        }
        print("Lens reference", frames, pairs, "forward", maxForward, "inverse", maxBackward, "reset", maxCrop)
        XCTAssertEqual(frames, 40)
        XCTAssertEqual(pairs, 37_000)
        XCTAssertLessThan(maxForward, 0.000002)
        XCTAssertLessThan(maxBackward, 0.000002)
        XCTAssertLessThan(maxCrop, 0.01)
    }
}
