import Foundation
import ImageCore
import XCTest
@testable import AppCoreShared

final class GradientMaskGeometryTests: XCTestCase {
    private typealias Parameters = NativeMaskArchive.ProceduralParameters
    private typealias Dimensions = GradientMaskGeometry.Dimensions

    func testOriginalGradientFixturesHydrateAndRoundTripRawParametersAndFrozenPixelsExactly() throws {
        let id = try XCTUnwrap(UUID(uuidString: NativeParametricDocumentFixture.id))
        for golden in NativeParametricDocumentFixture.goldens.prefix(2) {
            let archive = try NativeMaskArchive(data: golden.archive)
            let parameters = try XCTUnwrap(archive.proceduralParameters(for: id))
            let size = Dimensions(width: golden.width, height: golden.height)
            let layer = LayerBase(uuid: golden.name, name: golden.name, context: nil)
            layer.setMask(golden.samples, width: golden.width, height: golden.height)
            try GradientMaskGeometry.hydrate(layer, parameters: parameters)

            XCTAssertEqual(layer.nativeProceduralParameters, parameters, golden.name)
            XCTAssertEqual(parameters.randomSeed, 7, golden.name)
            XCTAssertEqual(try GradientMaskGeometry.parameters(for: layer, dimensions: size), parameters, golden.name)
            if parameters.kind == .linear {
                XCTAssertNil(layer.radialGradient)
                let geometry = try XCTUnwrap(layer.linearGradient)
                XCTAssertEqual(try GradientMaskGeometry.parameters(linear: geometry, dimensions: size,
                                                                  previous: parameters), parameters)
            } else {
                XCTAssertNil(layer.linearGradient)
                let geometry = try XCTUnwrap(layer.radialGradient)
                XCTAssertTrue(geometry.isInverted)
                XCTAssertEqual(try GradientMaskGeometry.parameters(radial: geometry, dimensions: size,
                                                                  previous: parameters), parameters)
            }
            XCTAssertEqual(try parameters.raster(width: golden.width, height: golden.height).pixels, golden.pixels)
            let decoded = try JSONDecoder().decode(Parameters.self, from: JSONEncoder().encode(parameters))
            XCTAssertEqual(decoded, parameters)
            XCTAssertEqual(decoded.data, parameters.data)
            XCTAssertEqual(archive.serialized(), golden.archive)
        }
    }

    func testLinearNoOpRetainsSignedZerosUnclampedMidpointBitsAndEverySeed() throws {
        let size = Dimensions(width: 601, height: 137)
        for midpoint: Float in [-2, 0, 0.005, 0.5, 0.995, 1, 3] {
            for seed: UInt32 in [0, 1, 7, 0x80000000, .max] {
                let parameters = Parameters(kind: .linear,
                    data: floats([-0.0, -19.125, 602.375, 150.25, midpoint]), randomSeed: seed)
                let geometry = try GradientMaskGeometry.linear(parameters, dimensions: size)
                let result = try GradientMaskGeometry.parameters(linear: geometry, dimensions: size, previous: parameters)
                XCTAssertEqual(result, parameters)
                XCTAssertEqual(result.data, parameters.data)
                XCTAssertEqual(result.randomSeed, seed)
            }
        }
    }

    func testRadialNoOpRetainsNonorthogonalAndSwappedAxesRawInversionWordAndSeed() throws {
        let size = Dimensions(width: 601, height: 137)
        let axes: [[Float]] = [[7.25, 1.5, -0.8, 4.75], [-0.8, 4.75, 7.25, 1.5], [-7.25, -1.5, 0.8, -4.75]]
        for axis in axes {
            for flag: UInt32 in [0, 1, 7, 0x80000000, .max] {
                for seed: UInt32 in [0, 7, .max] {
                    let parameters = Parameters(kind: .radial,
                        data: floats([-0.0, 13.125] + axis + [0.375]) + words([flag]), randomSeed: seed)
                    let geometry = try GradientMaskGeometry.radial(parameters, dimensions: size)
                    XCTAssertEqual(geometry.isInverted, flag != 0)
                    let result = try GradientMaskGeometry.parameters(radial: geometry, dimensions: size, previous: parameters)
                    XCTAssertEqual(result, parameters)
                    XCTAssertEqual(result.data, parameters.data)
                }
            }
        }
    }

    func testLinearNativeZeroAndFullEndpointsHaveCorrectOrientationAndCoverage() throws {
        let size = Dimensions(width: 16, height: 8)
        let geometry = LinearGradientMask(start: CGPoint(x: 0.75, y: 0.5), end: CGPoint(x: 0.25, y: 0.5))
        let parameters = try GradientMaskGeometry.parameters(linear: geometry, dimensions: size)
        XCTAssertEqual(parameters.kind, .linear)
        XCTAssertEqual(parameters.data, floats([4, 4, 12, 4, 0.5]))
        XCTAssertEqual(parameters.randomSeed, 1)
        XCTAssertEqual(try GradientMaskGeometry.linear(parameters, dimensions: size), geometry)
        let undithered = Parameters(kind: .linear, data: parameters.data, randomSeed: 0)
        let raster = try undithered.raster(width: 16, height: 8)
        for y in 0..<8 {
            XCTAssertEqual(raster.pixels[y * 16], 0)
            XCTAssertEqual(raster.pixels[y * 16 + 15], 255)
        }
        let reversed = try GradientMaskGeometry.parameters(
            linear: LinearGradientMask(start: geometry.end, end: geometry.start), dimensions: size,
            previous: undithered)
        let reverseRaster = try reversed.raster(width: 16, height: 8)
        XCTAssertEqual(reverseRaster.pixels[0], 255)
        XCTAssertEqual(reverseRaster.pixels[15], 0)
        XCTAssertEqual(reversed.randomSeed, 0)
    }

    func testLinearMiddleProjectionUsesPixelAspectNotNormalizedSquareAndDoesNotClamp() throws {
        let geometry = LinearGradientMask(start: CGPoint(x: 1, y: 1), end: .zero,
                                          middle: CGPoint(x: 1, y: 0))
        let cases: [(Int, Int, Float)] = [(200, 100, 0.8), (100, 200, 0.2)]
        for (width, height, midpoint) in cases {
            let size = Dimensions(width: width, height: height)
            let parameters = try GradientMaskGeometry.parameters(linear: geometry, dimensions: size)
            XCTAssertEqual(parameters.data, floats([0, 0, Float(width), Float(height), midpoint]))
            let hydrated = try GradientMaskGeometry.linear(parameters, dimensions: size)
            assertPoint(hydrated.middle, CGPoint(x: CGFloat(midpoint), y: CGFloat(midpoint)))
            XCTAssertTrue(hydrated.isAsymmetrical)
        }
        let outside = LinearGradientMask(start: CGPoint(x: 1.5, y: -0.5), end: CGPoint(x: -0.5, y: 0.5),
                                         middle: CGPoint(x: 3.5, y: -1.5))
        let parameters = try GradientMaskGeometry.parameters(linear: outside, dimensions: .init(width: 200, height: 100))
        XCTAssertEqual(parameters.data, floats([-100, 50, 300, -50, 2]))
    }

    func testCoincidentLinearEndpointsUseFiniteHalfMidpointAndKeepPreviousSeed() throws {
        let previous = Parameters(kind: .linear, data: floats([0, 0, 1, 1, 0.25]), randomSeed: .max)
        let geometry = LinearGradientMask(start: CGPoint(x: 0.25, y: 0.75), end: CGPoint(x: 0.25, y: 0.75),
                                          middle: CGPoint(x: -10, y: 10))
        let parameters = try GradientMaskGeometry.parameters(linear: geometry, dimensions: .init(width: 200, height: 100),
                                                             previous: previous)
        XCTAssertEqual(parameters.data, floats([50, 75, 50, 75, 0.5]))
        XCTAssertEqual(parameters.randomSeed, .max)
    }

    func testLinearTranslationKeepsUntouchedOutOfRangeRawMidpointInsteadOfDisplayedClamp() throws {
        let size = Dimensions(width: 200, height: 100)
        let original = Parameters(kind: .linear, data: floats([20, 10, 160, 80, 2]), randomSeed: 0xdeadbeef)
        let initial = try GradientMaskGeometry.linear(original, dimensions: size)
        var translated = initial
        translated.start.x += 0.125
        translated.start.y -= 0.25
        translated.end.x += 0.125
        translated.end.y -= 0.25
        translated.middle.x += 0.125
        translated.middle.y -= 0.25
        let result = try GradientMaskGeometry.parameters(linear: translated, dimensions: size, previous: original)
        XCTAssertEqual(result.data, floats([45, -15, 185, 55, 2]))
        XCTAssertEqual(result.data.suffix(4), original.data.suffix(4))
        XCTAssertEqual(result.randomSeed, original.randomSeed)
        let hydrated = try GradientMaskGeometry.linear(result, dimensions: size)
        assertPoint(hydrated.start, translated.start)
        assertPoint(hydrated.end, translated.end)
        assertPoint(hydrated.middle, translated.middle)
        XCTAssertEqual(hydrated.isAsymmetrical, initial.isAsymmetrical)
    }

    func testSubpixelRadialRotationUsesEffectiveEllipseSoHydratedAngleMatchesRequested45Degrees() throws {
        let size = Dimensions(width: 17, height: 13)
        let original = Parameters(kind: .radial,
            data: floats([8.25, 6.5, 0.1, 0, 0, 0.05, 0.25]) + words([7]), randomSeed: 0xdeadbeef)
        let initial = try GradientMaskGeometry.radial(original, dimensions: size)
        XCTAssertEqual(initial.rotation, 0)
        XCTAssertEqual(initial.radius.width, 2.0 / 17, accuracy: 0.000001)
        var rotated = initial
        rotated.rotation = 45
        let result = try GradientMaskGeometry.parameters(radial: rotated, dimensions: size, previous: original)
        let hydrated = try GradientMaskGeometry.radial(result, dimensions: size)
        XCTAssertEqual(hydrated.rotation, rotated.rotation, accuracy: 0.00001)
        XCTAssertEqual(hydrated.radius.width, initial.radius.width, accuracy: 0.000001)
        XCTAssertEqual(hydrated.radius.height, initial.radius.height, accuracy: 0.000001)
        assertPoint(hydrated.center, initial.center)
        XCTAssertEqual(hydrated.feather, initial.feather)
        XCTAssertTrue(hydrated.isInverted)
        XCTAssertNotEqual(result.data.subdata(in: 8..<24), original.data.subdata(in: 8..<24))
        XCTAssertEqual(result.data.suffix(4), original.data.suffix(4))
        XCTAssertEqual(result.randomSeed, original.randomSeed)
    }

    func testRadialNormalizedDiametersBecomePixelSemiaxesBeforeRotation() throws {
        let size = Dimensions(width: 400, height: 200)
        for degrees in [0.0, 90, -30, 180] {
            let geometry = RadialGradientMask(center: CGPoint(x: 0.25, y: 0.75),
                radius: CGSize(width: 0.5, height: 0.4), rotation: degrees, feather: 0.375, isInverted: true)
            let parameters = try GradientMaskGeometry.parameters(radial: geometry, dimensions: size)
            let radians = degrees * .pi / 180
            let expected: [Float] = [100, 150, Float(100 * cos(radians)), Float(100 * sin(radians)),
                                     Float(-40 * sin(radians)), Float(40 * cos(radians)), 0.625]
            XCTAssertEqual(parameters.data, floats(expected) + words([1]))
            XCTAssertEqual(parameters.randomSeed, 1)
            let hydrated = try GradientMaskGeometry.radial(parameters, dimensions: size)
            assertPoint(hydrated.center, geometry.center)
            XCTAssertEqual(hydrated.radius.width, geometry.radius.width, accuracy: 0.000001)
            XCTAssertEqual(hydrated.radius.height, geometry.radius.height, accuracy: 0.000001)
            XCTAssertEqual(hydrated.rotation, degrees, accuracy: 0.00001)
            XCTAssertEqual(hydrated.feather, geometry.feather)
            XCTAssertTrue(hydrated.isInverted)
        }
    }

    func testRadialTranslationAndFeatherPreserveAuthoritativeSkewAxesAndNonBooleanFlag() throws {
        let size = Dimensions(width: 17, height: 13)
        let original = Parameters(kind: .radial,
            data: floats([8.25, 6.5, 7.25, 1.5, -0.8, 4.75, 0.25]) + words([0x80000007]), randomSeed: 0xdeadbeef)
        var geometry = try GradientMaskGeometry.radial(original, dimensions: size)
        geometry.center.x += 0.25
        geometry.center.y -= 0.125
        geometry.feather = 0.625
        let translated = try GradientMaskGeometry.parameters(radial: geometry, dimensions: size, previous: original)
        XCTAssertEqual(translated.data, floats([12.5, 4.875, 7.25, 1.5, -0.8, 4.75, 0.375]) + words([0x80000007]))
        XCTAssertEqual(translated.data.subdata(in: 8..<24), original.data.subdata(in: 8..<24))
        XCTAssertEqual(translated.randomSeed, original.randomSeed)
        geometry.isInverted = false
        let uninverted = try GradientMaskGeometry.parameters(radial: geometry, dimensions: size, previous: translated)
        XCTAssertEqual(uninverted.data.prefix(28), translated.data.prefix(28))
        XCTAssertEqual(uninverted.data.suffix(4), words([0]))
        XCTAssertEqual(uninverted.randomSeed, original.randomSeed)
        geometry.isInverted = true
        let inverted = try GradientMaskGeometry.parameters(radial: geometry, dimensions: size, previous: uninverted)
        XCTAssertEqual(inverted.data.prefix(28), translated.data.prefix(28))
        XCTAssertEqual(inverted.data.suffix(4), words([1]))
    }

    func testRadialRotationRotatesBothRawSkewVectorsAndRetainsSignedZeroTinyRatioAndFlag() throws {
        let size = Dimensions(width: 17, height: 13)
        let axes: [[Float]] = [[7.25, 1.5, -0.8, 4.75], [-0.8, 4.75, 7.25, 1.5]]
        for axis in axes {
            let original = Parameters(kind: .radial,
                data: floats([-0.0, -0.0] + axis + [Float(bitPattern: 1)]) + words([0x80000007]), randomSeed: .max)
            let initial = try GradientMaskGeometry.radial(original, dimensions: size)
            XCTAssertEqual(initial.feather, 1)
            for delta in [-90.0, 37, 180] {
                var geometry = initial
                geometry.rotation += delta
                let result = try GradientMaskGeometry.parameters(radial: geometry, dimensions: size, previous: original)
                let radians = (geometry.rotation - initial.rotation) * .pi / 180
                var rotated: [Float] = []
                for index in [0, 2] {
                    let x = Double(axis[index]), y = Double(axis[index + 1])
                    rotated.append(Float(x * cos(radians) - y * sin(radians)))
                    rotated.append(Float(x * sin(radians) + y * cos(radians)))
                }
                XCTAssertEqual(result.data.subdata(in: 8..<24), floats(rotated))
                XCTAssertEqual(result.data.prefix(8), original.data.prefix(8))
                XCTAssertEqual(result.data.suffix(8), original.data.suffix(8))
                XCTAssertEqual(result.randomSeed, original.randomSeed)
                XCTAssertNotEqual(result.data, original.data)
                let hydrated = try GradientMaskGeometry.radial(result, dimensions: size)
                XCTAssertEqual(hydrated.radius.width, initial.radius.width, accuracy: 0.000001)
                XCTAssertEqual(hydrated.radius.height, initial.radius.height, accuracy: 0.000001)
                XCTAssertEqual(try GradientMaskGeometry.parameters(radial: hydrated, dimensions: size, previous: result), result)
            }
        }
    }

    func testRadialSingleCoordinateTranslationAndFeatherEditKeepUntouchedRawFieldsExactly() throws {
        let size = Dimensions(width: 17, height: 13)
        let original = Parameters(kind: .radial,
            data: floats([-0.0, 6.5, 7.25, 1.5, -0.8, 4.75, Float(bitPattern: 1)]) + words([.max]), randomSeed: 0)
        let initial = try GradientMaskGeometry.radial(original, dimensions: size)
        var translated = initial
        translated.center.y += 0.25
        let result = try GradientMaskGeometry.parameters(radial: translated, dimensions: size, previous: original)
        XCTAssertEqual(result.data.prefix(4), original.data.prefix(4))
        XCTAssertEqual(result.data.subdata(in: 4..<8), floats([9.75]))
        XCTAssertEqual(result.data.suffix(24), original.data.suffix(24))
        XCTAssertEqual(result.randomSeed, 0)
        var feathered = initial
        feathered.feather = 0.625
        let featherResult = try GradientMaskGeometry.parameters(radial: feathered, dimensions: size, previous: original)
        XCTAssertEqual(featherResult.data.prefix(24), original.data.prefix(24))
        XCTAssertEqual(featherResult.data.subdata(in: 24..<28), floats([0.375]))
        XCTAssertEqual(featherResult.data.suffix(4), original.data.suffix(4))
        XCTAssertEqual(featherResult.randomSeed, 0)
    }

    func testRadialResizePreservesEveryNonzeroInversionWordAndSeedUntilExplicitToggle() throws {
        let size = Dimensions(width: 17, height: 13)
        for flag: UInt32 in [1, 7, 0x80000000, .max] {
            let original = Parameters(kind: .radial,
                data: floats([8.25, 6.5, 7.25, 1.5, -0.8, 4.75, 0.25]) + words([flag]), randomSeed: 0xdeadbeef)
            var resized = try GradientMaskGeometry.radial(original, dimensions: size)
            resized.radius.width *= 1.25
            resized.radius.height *= 0.75
            let result = try GradientMaskGeometry.parameters(radial: resized, dimensions: size, previous: original)
            XCTAssertEqual(result.data.suffix(4), words([flag]))
            XCTAssertEqual(result.randomSeed, original.randomSeed)
            XCTAssertNotEqual(result.data.subdata(in: 8..<24), original.data.subdata(in: 8..<24))
            resized.isInverted = false
            let toggled = try GradientMaskGeometry.parameters(radial: resized, dimensions: size, previous: original)
            XCTAssertEqual(toggled.data.prefix(28), result.data.prefix(28))
            XCTAssertEqual(toggled.data.suffix(4), words([0]))
            XCTAssertEqual(toggled.randomSeed, original.randomSeed)
        }
    }

    func testLegacyRadialCodableDefaultsMissingOrNullInversionAndRoundTripsBothValues() throws {
        let legacy = Data(#"{"center":[0.25,0.75],"radius":[0.5,0.4],"rotation":37,"feather":0.25}"#.utf8)
        let decoded = try JSONDecoder().decode(RadialGradientMask.self, from: legacy)
        XCTAssertEqual(decoded, RadialGradientMask(center: CGPoint(x: 0.25, y: 0.75),
            radius: CGSize(width: 0.5, height: 0.4), rotation: 37, feather: 0.25))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: legacy) as? [String: Any])
        object["isInverted"] = NSNull()
        XCTAssertFalse(try JSONDecoder().decode(RadialGradientMask.self,
            from: JSONSerialization.data(withJSONObject: object)).isInverted)
        for inverted in [false, true] {
            var geometry = decoded
            geometry.isInverted = inverted
            let data = try JSONEncoder().encode(geometry)
            XCTAssertEqual(try JSONDecoder().decode(RadialGradientMask.self, from: data), geometry)
            XCTAssertEqual((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["isInverted"] as? Bool, inverted)
        }
        object["isInverted"] = "true"
        XCTAssertThrowsError(try JSONDecoder().decode(RadialGradientMask.self,
            from: JSONSerialization.data(withJSONObject: object)))
        var linear = LinearGradientMask(start: .zero, end: CGPoint(x: 1, y: 1), middle: CGPoint(x: 0.2, y: 0.2))
        linear.isAsymmetrical = true
        XCTAssertEqual(try JSONDecoder().decode(LinearGradientMask.self, from: JSONEncoder().encode(linear)), linear)
    }

    func testSettingIdenticalPixelsReplacingOrClearingMaskRemovesAllProceduralState() throws {
        let id = try XCTUnwrap(UUID(uuidString: NativeParametricDocumentFixture.id))
        for golden in NativeParametricDocumentFixture.goldens.prefix(2) {
            let parameters = try XCTUnwrap(NativeMaskArchive(data: golden.archive).proceduralParameters(for: id))
            for operation in 0..<4 {
                let layer = LayerBase(uuid: golden.name, name: golden.name, context: nil)
                layer.setMask(golden.samples, width: golden.width, height: golden.height)
                layer.maskUUID = id.uuidString
                try GradientMaskGeometry.hydrate(layer, parameters: parameters)
                XCTAssertNotNil(layer.nativeProceduralParameters)
                switch operation {
                case 0: layer.setMask(golden.samples, width: golden.width, height: golden.height)
                case 1: layer.setMask([0, 1], width: 2, height: 1)
                case 2: layer.setMask(nil, width: 0, height: 0)
                default: layer.mask = golden.samples
                }
                XCTAssertNil(layer.nativeProceduralParameters)
                XCTAssertNil(layer.linearGradient)
                XCTAssertNil(layer.radialGradient)
                XCTAssertEqual(layer.maskUUID, id.uuidString)
                if operation == 2 {
                    XCTAssertNil(layer.mask)
                    XCTAssertNil(layer.maskSize)
                }
            }
        }
    }

    func testDimensionsPreferExistingMaskAndMissingSourceDimensionsFailClosed() throws {
        let layer = LayerBase(uuid: "dimensions", name: "Dimensions", context: nil)
        XCTAssertThrowsError(try GradientMaskGeometry.dimensions(layer: layer, image: nil))
        layer.setMask(Array(repeating: 0, count: 221), width: 17, height: 13)
        let size = try GradientMaskGeometry.dimensions(layer: layer, image: nil)
        XCTAssertEqual(size.width, 17)
        XCTAssertEqual(size.height, 13)
        layer.linearGradient = LinearGradientMask(start: .zero, end: CGPoint(x: 1, y: 1))
        layer.radialGradient = RadialGradientMask(center: .zero, radius: CGSize(width: 1, height: 1), rotation: 0, feather: 0.5)
        XCTAssertThrowsError(try GradientMaskGeometry.parameters(for: layer, dimensions: size))
        try GradientMaskGeometry.hydrate(layer, parameters: nil)
        XCTAssertNil(layer.nativeProceduralParameters)
        XCTAssertNil(layer.linearGradient)
        XCTAssertNil(layer.radialGradient)
    }

    func testInvalidDimensionsKindsLengthsAndEveryNonfiniteNativeCoordinateAreRejected() throws {
        let linear = Parameters(kind: .linear, data: floats([1, 2, 14, 9, 0.5]))
        let radial = Parameters(kind: .radial, data: floats([8, 6, 7, 1, -1, 4, 0.25]) + words([.max]))
        let size = Dimensions(width: 17, height: 13)
        let linearGeometry = try GradientMaskGeometry.linear(linear, dimensions: size)
        let radialGeometry = try GradientMaskGeometry.radial(radial, dimensions: size)
        for invalid in [Dimensions(width: 0, height: 1), .init(width: 1, height: -1),
                        .init(width: Int(Int32.max) + 1, height: 1)] {
            XCTAssertThrowsError(try GradientMaskGeometry.linear(linear, dimensions: invalid))
            XCTAssertThrowsError(try GradientMaskGeometry.radial(radial, dimensions: invalid))
            XCTAssertThrowsError(try GradientMaskGeometry.parameters(linear: linearGeometry, dimensions: invalid))
            XCTAssertThrowsError(try GradientMaskGeometry.parameters(radial: radialGeometry, dimensions: invalid))
        }
        XCTAssertThrowsError(try GradientMaskGeometry.linear(radial, dimensions: size))
        XCTAssertThrowsError(try GradientMaskGeometry.radial(linear, dimensions: size))
        for parameters in [linear, radial] {
            for count in [0, parameters.data.count - 1, parameters.data.count + 1] {
                let bad = Parameters(kind: parameters.kind, data: Data(repeating: 0, count: count))
                if bad.kind == .linear { XCTAssertThrowsError(try GradientMaskGeometry.linear(bad, dimensions: size)) }
                else { XCTAssertThrowsError(try GradientMaskGeometry.radial(bad, dimensions: size)) }
            }
            let floatCount = parameters.kind == .linear ? 5 : 7
            for index in 0..<floatCount {
                for value in [Float.nan, .infinity, -.infinity] {
                    var data = parameters.data
                    data.replaceSubrange((index * 4)..<(index * 4 + 4), with: floats([value]))
                    let bad = Parameters(kind: parameters.kind, data: data)
                    if bad.kind == .linear { XCTAssertThrowsError(try GradientMaskGeometry.linear(bad, dimensions: size)) }
                    else { XCTAssertThrowsError(try GradientMaskGeometry.radial(bad, dimensions: size)) }
                }
            }
        }
    }

    private func assertPoint(_ actual: CGPoint, _ expected: CGPoint,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.x, expected.x, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: 0.000001, file: file, line: line)
    }

    private func floats(_ values: [Float]) -> Data { words(values.map(\.bitPattern)) }

    private func words(_ values: [UInt32]) -> Data {
        Data(values.flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } })
    }
}
