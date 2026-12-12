import AppKit
import CoreImage
import XCTest
@testable import AppCoreShared

final class ThumbnailManagerTests: XCTestCase {
    private let size = CGSize(width: 512, height: 512)

    private func fixture() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".NEF")
        try Data("raw".utf8).write(to: path)
        addTeardownBlock { try FileManager.default.removeItem(at: path) }
        return path
    }

    private func thumbnail() throws -> NSImage {
        let image = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 6))
        return NSImage(cgImage: try XCTUnwrap(CIContext().createCGImage(image, from: image.extent)), size: .zero)
    }

    @MainActor
    func testBurstJoinsPrefetchAndServesSynchronousCacheHit() throws {
        let url = try fixture()
        var decodes: [ThumbnailManager.Completion] = []
        let manager = ThumbnailManager { _, _, done in decodes.append(done) }
        manager.prefetchThumbnails(for: [url.path], size: size)
        XCTAssertTrue(decodes.isEmpty)
        manager.activeDocumentID = "doc"
        manager.prefetchThumbnails(for: [url.path], size: size)
        let received = expectation(description: "All waiting consumers")
        received.expectedFulfillmentCount = 120
        var replies = Set<Int>()
        for index in 0..<120 {
            manager.requestThumbnail(for: url.path, size: size) { image in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(image?.size, CGSize(width: 8, height: 6))
                XCTAssertTrue(replies.insert(index).inserted)
                received.fulfill()
            }
        }
        XCTAssertEqual(decodes.count, 1)
        try XCTUnwrap(decodes.first)(thumbnail())
        wait(for: [received], timeout: 2)
        XCTAssertEqual(replies.count, 120)
        var cached: NSImage?
        manager.requestThumbnail(for: url.path, size: size) { cached = $0 }
        XCTAssertNotNil(cached)
        XCTAssertEqual(decodes.count, 1)
    }

    @MainActor
    func testReplacingFileRejectsLatePixelsAndSeparatesSizesAndVersions() throws {
        let url = try fixture()
        let pixels = try thumbnail()
        var decodes: [ThumbnailManager.Completion] = []
        let manager = ThumbnailManager { _, _, done in decodes.append(done) }
        let received = expectation(description: "Old and new versions")
        received.expectedFulfillmentCount = 3
        manager.requestThumbnail(for: url.path, size: size) { XCTAssertNil($0); received.fulfill() }
        try Data("new".utf8).write(to: url, options: .atomic)
        manager.requestThumbnail(for: url.path, size: size) { XCTAssertNotNil($0); received.fulfill() }
        manager.requestThumbnail(for: url.path, size: CGSize(width: 512.5, height: 512)) {
            XCTAssertNotNil($0)
            received.fulfill()
        }
        guard decodes.count == 3 else { return XCTFail("Distinct requests were merged") }
        decodes[1](pixels)
        decodes[0](pixels)
        decodes[2](pixels)
        wait(for: [received], timeout: 2)

        try Data("another version".utf8).write(to: url, options: .atomic)
        let refreshed = expectation(description: "No stale cache hit")
        manager.requestThumbnail(for: url.path, size: size) { XCTAssertNil($0); refreshed.fulfill() }
        XCTAssertEqual(decodes.count, 4)
        decodes.last?(nil)
        wait(for: [refreshed], timeout: 2)
    }

    @MainActor
    func testFailuresPermitRetryAndOldCallbackCannotStealAnotherRequest() throws {
        let url = try fixture()
        let pixels = try thumbnail()
        var decodes: [ThumbnailManager.Completion] = []
        let manager = ThumbnailManager { _, _, done in decodes.append(done) }
        let received = expectation(description: "Retry succeeds")
        received.expectedFulfillmentCount = 3
        manager.requestThumbnail(for: url.path, size: size) { result in
            XCTAssertNil(result)
            received.fulfill()
            manager.requestThumbnail(for: url.path, size: self.size) { image in
                XCTAssertNotNil(image)
                received.fulfill()
            }
            XCTAssertEqual(decodes.count, 2)
            decodes.first?(nil)
            decodes.last?(pixels)
        }
        manager.requestThumbnail(for: url.path, size: size) { XCTAssertNil($0); received.fulfill() }
        XCTAssertEqual(decodes.count, 1)
        decodes.first?(nil)
        wait(for: [received], timeout: 2)
    }

    @MainActor
    func testOffMainCallersShareARequestAndReceiveMainQueueDelivery() throws {
        let url = try fixture()
        let size = self.size
        let replies = expectation(description: "Background callers")
        replies.expectedFulfillmentCount = 24
        var decodes: [ThumbnailManager.Completion] = []
        let manager = ThumbnailManager { _, _, done in decodes.append(done) }
        DispatchQueue.concurrentPerform(iterations: 24) { _ in
            manager.requestThumbnail(for: url.path, size: size) { _ in
                XCTAssertTrue(Thread.isMainThread)
                replies.fulfill()
            }
        }
        DispatchQueue.main.async {
            XCTAssertEqual(decodes.count, 1)
            decodes.first?(nil)
        }
        wait(for: [replies], timeout: 2)
    }
}
