import CoreGraphics
import Foundation
import XCTest
@testable import ImageCore

final class NativeRawCanvasGeometryTests: XCTestCase {
    private struct Record: Decodable {
        let `case`: String?
        let edge: Int?
        let rawSize: [Int]?
        let canvasSize: [Float]?
        let rotation: Float?
        let flip: Int?
        let raw: [Float]?
        let canvas: [Float]?
        let roundTrip: [Float]?
        let canvasInput: [Float]?
        let rawOutput: [Float]?
        let viewerInput: [Float]?
        let rawShouldFlipFalse: [Float]?
    }

    func testOriginalFrozenRawCanvasAndViewerBridge() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tools/NativeMaskReference/geometry-golden.ndjson")
        let records = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
            try JSONDecoder().decode(Record.self, from: Data($0.utf8))
        }
        var maps: [String: NativeRawCanvasGeometry] = [:]
        var sizes = 0, samples = 0, bridges = 0
        for record in records {
            guard let name = record.case, let edge = record.edge else { continue }
            let key = "\(edge):\(name)"
            if let size = record.rawSize, size.count == 2 {
                let flip = try XCTUnwrap(NativeRawCanvasGeometry.Flip(rawValue: XCTUnwrap(record.flip)))
                let map = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: size[0], rawHeight: size[1],
                                                               rotation: XCTUnwrap(record.rotation), flip: flip))
                XCTAssertEqual([Float(map.canvasSize.width), Float(map.canvasSize.height)], record.canvasSize, key)
                maps[key] = map; sizes += 1
            } else if let raw = record.raw, let expected = record.canvas, let roundTrip = record.roundTrip,
                      let inverseInput = record.canvasInput, let inverseExpected = record.rawOutput {
                let map = try XCTUnwrap(maps[key])
                let output = try XCTUnwrap(map.canvasPoint(fromRawPoint: point(raw)))
                XCTAssertEqual([Float(output.x).bitPattern, Float(output.y).bitPattern], expected.map(\.bitPattern), key)
                let inverse = try XCTUnwrap(map.rawPoint(fromCanvasPoint: point(inverseInput)))
                XCTAssertEqual([Float(inverse.x).bitPattern, Float(inverse.y).bitPattern], inverseExpected.map(\.bitPattern), key)
                let back = try XCTUnwrap(map.rawPoint(fromCanvasPoint: output))
                XCTAssertEqual([Float(back.x).bitPattern, Float(back.y).bitPattern], roundTrip.map(\.bitPattern), key)
                let rendered = point(raw).applying(map.rawToCanvasTransform)
                XCTAssertEqual(rendered.x, output.x, accuracy: 0.00005, key)
                XCTAssertEqual(rendered.y, output.y, accuracy: 0.00005, key)
                samples += 1
            } else if let viewer = record.viewerInput, let expected = record.rawShouldFlipFalse {
                let map = try XCTUnwrap(maps[key])
                // The sidecar's bridge input and subtraction are Float32;
                // original UI points are Double and widen the Float canvas size.
                let nativeCanvas = CGPoint(x: CGFloat(viewer[0]), y: CGFloat(Float(map.canvasSize.height) - viewer[1]))
                let raw = try XCTUnwrap(map.rawPoint(fromCanvasPoint: nativeCanvas))
                XCTAssertEqual(raw.x, CGFloat(expected[0]), accuracy: 1e-12, key)
                XCTAssertEqual(raw.y, CGFloat(expected[1]), accuracy: 1e-12, key)
                bridges += 1
            }
        }
        XCTAssertEqual(sizes, 32); XCTAssertEqual(samples, 288); XCTAssertEqual(bridges, 32)
    }

    func testUnflippedRawCoordinatesAndFiniteInputGuards() throws {
        XCTAssertNil(NativeRawCanvasGeometry(rawWidth: 0, rawHeight: 2))
        XCTAssertNil(NativeRawCanvasGeometry(rawWidth: Int.max, rawHeight: 2))
        XCTAssertNil(NativeRawCanvasGeometry(rawWidth: 3, rawHeight: 2, rotation: .nan))
        let map = try XCTUnwrap(NativeRawCanvasGeometry(rawWidth: 640, rawHeight: 480))
        XCTAssertEqual(map.rawPoint(fromTopLeftCanvasPoint: CGPoint(x: 128, y: 144)), CGPoint(x: 128, y: 336))
        XCTAssertEqual(map.topLeftCanvasPoint(fromRawPoint: CGPoint(x: 128, y: 336)), CGPoint(x: 128, y: 144))
        XCTAssertEqual(map.rawPoint(fromCanvasPoint: CGPoint(x: -1, y: 482)), CGPoint(x: -1, y: 482))
        XCTAssertNil(map.canvasPoint(fromRawPoint: CGPoint(x: CGFloat.infinity, y: 0)))
        XCTAssertNil(map.rawPoint(fromCanvasPoint: CGPoint(x: CGFloat.greatestFiniteMagnitude, y: 0)))
    }

    private func point(_ pair: [Float]) -> CGPoint { CGPoint(x: CGFloat(pair[0]), y: CGFloat(pair[1])) }
}
