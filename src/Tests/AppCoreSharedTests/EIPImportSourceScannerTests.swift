import XCTest
@testable import AppCoreShared

final class EIPImportSourceScannerTests: XCTestCase {
    func testScannerIncludesEIPWhenRawImportIsEnabled() throws {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("eip-scanner-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let eipURL = directoryURL.appendingPathComponent("capture.EIP")
        try Data("PK mock".utf8).write(to: eipURL)

        var settings = ImportSettings()
        settings.includeRAW = true
        settings.includeJPEG = false
        settings.includeTIFF = false
        settings.includeVideo = false

        let results = ImportSourceScanner().scan(
            url: directoryURL,
            includeSubfolders: false,
            settings: settings
        )

        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.lastPathComponent, eipURL.lastPathComponent)
    }

    func testScannerExcludesEIPWhenRawImportIsDisabledAndIgnoresEIPDirectories() throws {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("eip-scanner-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        try Data("PK mock".utf8).write(to: directoryURL.appendingPathComponent("capture.eip"))
        try FileManager.default.createDirectory(
            at: directoryURL.appendingPathComponent("folder.eip", isDirectory: true),
            withIntermediateDirectories: false
        )

        var settings = ImportSettings()
        settings.includeRAW = false
        settings.includeJPEG = false
        settings.includeTIFF = false
        settings.includeVideo = false

        let results = ImportSourceScanner().scan(
            url: directoryURL,
            includeSubfolders: false,
            settings: settings
        )

        XCTAssertTrue(results.isEmpty)
    }
}
