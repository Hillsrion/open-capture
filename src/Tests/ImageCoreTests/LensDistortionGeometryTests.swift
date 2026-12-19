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
        var clipped = false
        var maxClipped = 0.0, maxClippedSize = 0.0
        var frame: NativeRawCanvasGeometry?
        for line in lines {
            let columns = line.split(separator: " ")
            if columns.first == "case" {
                guard columns.count == 9 else { return XCTFail("Missing header fields") }
                clipped = columns[1] == "2"
                let profile: LensDistortionProfile = columns[2] == "0" ? .rf35Macro : .rf85Macro
                let rotation = try XCTUnwrap(Float(columns[3]))
                let amount = try XCTUnwrap(Float(columns[4]))
                let next = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 6720, rawHeight: 4480,
                    rotation: rotation, profile: profile, distortion: amount, hideDistortedAreas: clipped))
                let width = try XCTUnwrap(Float(columns[5]))
                let height = try XCTUnwrap(Float(columns[6]))
                if clipped {
                    maxClippedSize = max(maxClippedSize, abs(Double(next.canvasSize.width) - Double(width)),
                                         abs(Double(next.canvasSize.height) - Double(height)))
                } else {
                    XCTAssertEqual(Float(next.canvasSize.width), width)
                    XCTAssertEqual(Float(next.canvasSize.height), height)
                }
                let reset = next.lens?.resetSize ?? size
                let transpose = abs(rotation) == 90
                let resetWidth = Double(try XCTUnwrap(Float(columns[7])))
                let resetHeight = Double(try XCTUnwrap(Float(columns[8])))
                maxCrop = max(maxCrop, abs(Double(transpose ? reset.height : reset.width) - resetWidth),
                              abs(Double(transpose ? reset.width : reset.height) - resetHeight))
                frame = next
                frames += 1
            } else {
                guard columns.count == 8 else { return XCTFail("Missing point fields") }
                let current = try XCTUnwrap(frame)
                let v = try columns.map { Double(try XCTUnwrap(Float($0))) }
                let f = try XCTUnwrap(current.canvasPoint(fromRawPoint: CGPoint(x: v[0], y: v[1])))
                let r = try XCTUnwrap(current.rawPoint(fromCanvasPoint: CGPoint(x: v[4], y: v[5])))
                let forward = max(abs(Double(f.x) - v[2]), abs(Double(f.y) - v[3]))
                let backward = max(abs(Double(r.x) - v[6]), abs(Double(r.y) - v[7]))
                if clipped {
                    maxClipped = max(maxClipped, forward, backward)
                } else {
                    maxForward = max(maxForward, forward)
                    maxBackward = max(maxBackward, backward)
                }
                pairs += 1
            }
        }
        print("Lens reference", frames, pairs, "forward", maxForward, "inverse", maxBackward,
              "reset", maxCrop, "clipped size", maxClippedSize, "clipped coordinate", maxClipped)
        XCTAssertEqual(frames, 80)
        XCTAssertEqual(pairs, 74_000)
        XCTAssertLessThan(maxClippedSize, 0.01)
        XCTAssertLessThan(maxClipped, 0.005)
        XCTAssertLessThan(maxForward, 0.000002)
        XCTAssertLessThan(maxBackward, 0.000002)
        XCTAssertLessThan(maxCrop, 0.01)
    }
}
