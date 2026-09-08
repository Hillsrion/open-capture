import Combine
import CoreGraphics
import ImageIO
import XCTest
@testable import AppCoreShared

final class ImageGroupingAITests: XCTestCase {
    func testClustersOnlyWhenEveryMemberMeetsThreshold() {
        let first = URL(fileURLWithPath: "/first.jpg")
        let second = URL(fileURLWithPath: "/second.jpg")
        let third = URL(fileURLWithPath: "/third.jpg")
        let similarities: [Set<URL>: Double] = [
            Set([first, second]): 0.92,
            Set([second, third]): 0.91,
            Set([first, third]): 0.60
        ]

        let result = COImageGroupingAI.clusteredURLs(
            urls: [first, second, third],
            captureDates: [:],
            threshold: 0.8
        ) { similarities[Set([$0, $1])] }

        XCTAssertEqual(result, [[first, second], [third]])
    }

    func testCaptureTimeCanConfirmAVisuallyBorderlineBurst() {
        let first = URL(fileURLWithPath: "/first.jpg")
        let second = URL(fileURLWithPath: "/second.jpg")
        let start = Date(timeIntervalSince1970: 1_000)

        let closeResult = COImageGroupingAI.clusteredURLs(
            urls: [first, second],
            captureDates: [first: start, second: start.addingTimeInterval(1)],
            threshold: 0.8,
            visualSimilarity: { _, _ in 0.79 }
        )
        let distantResult = COImageGroupingAI.clusteredURLs(
            urls: [first, second],
            captureDates: [first: start, second: start.addingTimeInterval(600)],
            threshold: 0.8,
            visualSimilarity: { _, _ in 0.79 }
        )

        XCTAssertEqual(closeResult, [[first, second]])
        XCTAssertEqual(distantResult, [[first], [second]])
    }

    func testUnavailableDescriptorsRemainSeparate() {
        let first = URL(fileURLWithPath: "/unsupported.raw")
        let second = URL(fileURLWithPath: "/missing.jpg")

        let result = COImageGroupingAI.clusteredURLs(
            urls: [first, second],
            captureDates: [:],
            threshold: 0,
            visualSimilarity: { _, _ in nil }
        )

        XCTAssertEqual(result, [[first], [second]])
    }

    func testInputOrderIsPreservedWithinAndAcrossGroups() {
        let urls = ["C", "A", "B"].map { URL(fileURLWithPath: "/\($0).jpg") }

        let result = COImageGroupingAI.clusteredURLs(
            urls: urls,
            captureDates: [:],
            threshold: 0.5,
            visualSimilarity: { first, second in
                first.lastPathComponent == "B.jpg" || second.lastPathComponent == "B.jpg" ? 0.1 : 0.9
            }
        )

        XCTAssertEqual(result, [[urls[0], urls[1]], [urls[2]]])
    }

    func testPerformsRealFeatureExtractionForIdenticalImages() throws {
        let first = try makePatternImage()
        let second = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("png")
        try FileManager.default.copyItem(at: first, to: second)
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }

        let grouping = COImageGroupingAI()
        grouping.similarityThreshold = 0.99
        let completed = expectation(description: "Vision grouping completed")
        var cancellable: AnyCancellable?
        cancellable = grouping.$groups.dropFirst().sink { groups in
            guard !groups.isEmpty else { return }
            completed.fulfill()
        }

        grouping.performGrouping(urls: [first, second])
        wait(for: [completed], timeout: 5)

        XCTAssertEqual(grouping.groups.count, 1)
        XCTAssertEqual(grouping.groups.first?.urls, [first, second])
        cancellable?.cancel()
    }

    private func makePatternImage() throws -> URL {
        let width = 64
        let height = 64
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                pixels[offset] = UInt8(x * 4)
                pixels[offset + 1] = UInt8(y * 4)
                pixels[offset + 2] = UInt8((x + y) * 2)
                pixels[offset + 3] = 255
            }
        }

        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let image = try XCTUnwrap(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(
                rawValue: CGBitmapInfo.byteOrder32Big.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue
            ),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("png")
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }
}
