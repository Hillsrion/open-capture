import Combine
import Foundation
import XCTest
@testable import AppCoreShared

final class ImportLaunchConfigurationTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("import-launch-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: temporaryDirectory)
    }

    @MainActor
    func testNewSourceClearsOldPicksBeforeDiscoveryCompletes() throws {
        let scan = ControlledScan()
        let importer = POImporter(scan: scan.enqueue)
        let oldSource = try makeDirectory("old")
        let newSource = try makeDirectory("new")
        let oldImage = try writeFile("old.ARW", in: oldSource)
        let newImage = try writeFile("new.ARW", in: newSource)
        importer.scanSource(url: oldSource)
        scan.finish(0, with: [oldImage])
        drainMainQueue()
        XCTAssertEqual(importer.pickedState.count, 1)
        try importer.configureLaunch(sourceURL: newSource)
        XCTAssertTrue(importer.discoveredURLs.isEmpty)
        XCTAssertEqual(importer.pickedState.count, 0)
        XCTAssertNil(importer.selectedURL)
        importer.startImport()
        guard case .scanning = importer.status else { return XCTFail("Old picks must not start ingestion") }
        scan.finish(1, with: [newImage])
        drainMainQueue()
        assertContext(importer, source: newSource, images: [newImage], selected: newImage)
    }

    @MainActor
    func testEmptyLaunchPreservesExistingContextAndAllOptions() throws {
        let scan = ControlledScan()
        let importer = POImporter(scan: scan.enqueue)
        let source = try makeDirectory("source")
        let image = try writeFile("image.ARW", in: source)
        importer.settings = nondefaultSettings()
        importer.scanSource(url: source)
        scan.finish(0, with: [image])
        drainMainQueue()
        let options = importer.settings

        try importer.configureLaunch()

        XCTAssertEqual(scan.requests.count, 1)
        assertSettings(importer.settings, equalTo: options)
        assertContext(importer, source: source, images: [image], selected: image)
    }

    @MainActor
    func testDestinationOnlyLaunchPreservesSourceSelectionAndUnrelatedOptions() throws {
        let scan = ControlledScan()
        let importer = POImporter(scan: scan.enqueue)
        let source = try makeDirectory("source")
        let destination = try makeDirectory("destination")
        let image = try writeFile("image.ARW", in: source)
        importer.settings = nondefaultSettings()
        importer.scanSource(url: source)
        scan.finish(0, with: [image])
        drainMainQueue()
        var expected = importer.settings
        expected.destinationFolderType = .customFolder
        expected.destinationCustomPath = destination.path

        try importer.configureLaunch(destinationURL: destination)

        assertSettings(importer.settings, equalTo: expected)
        assertContext(importer, source: source, images: [image], selected: image)
        XCTAssertEqual(scan.requests.count, 1, "A destination-only launch must not scan")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])
    }

    @MainActor
    func testSourceOnlyLaunchRespectsRecursionAndAllFileTypeFilters() throws {
        let scan = ControlledScan()
        let importer = POImporter(scan: scan.enqueue)
        let source = try makeDirectory("source")
        let nested = try makeDirectory("source/nested")
        let raw = try writeFile("image.ARW", in: source)
        let eip = try writeFile("image.eip", in: source)
        let video = try writeFile("video.mov", in: source)
        _ = try writeFile("image.jpg", in: source)
        _ = try writeFile("image.tiff", in: source)
        _ = try writeFile("notes.txt", in: source)
        let nestedRaw = try writeFile("nested.NEF", in: nested)
        importer.settings = nondefaultSettings()
        let expected = importer.settings

        try importer.configureLaunch(sourceURL: source)
        XCTAssertEqual(scan.requests.count, 1)
        assertSettings(scan.requests[0].settings, equalTo: expected)
        scan.finish(0)
        drainMainQueue()

        assertSettings(importer.settings, equalTo: expected)
        XCTAssertEqual(Set(importer.discoveredURLs.map(normalized)), Set([raw, eip, video].map(normalized)))
        XCTAssertEqual(importer.pickedState.pickedURLs, Set([raw, eip, video].map(normalized)))

        importer.settings.includeSubfolders = true
        importer.rescanSource()
        scan.finish(1)
        drainMainQueue()
        XCTAssertTrue(importer.discoveredURLs.map(normalized).contains(normalized(nestedRaw)))
    }

    @MainActor
    func testCombinedLaunchOnlyDiscoversWithoutWritingFilesOrPreferences() throws {
        let source = try makeDirectory("source")
        let destination = try makeDirectory("destination")
        let image = try writeFile("image.jpg", in: source)
        let originalContents = try Data(contentsOf: image)
        let originalPaths = try FileManager.default.subpathsOfDirectory(atPath: temporaryDirectory.path)
        let defaults = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier ?? "CaptureOneReconstructedPackageTests"
        let preferences = NSDictionary(dictionary: defaults.persistentDomain(forName: domain) ?? [:])
        let importer = POImporter()
        importer.settings = nondefaultSettings()
        importer.settings.includeJPEG = true
        var expected = importer.settings
        expected.destinationFolderType = .customFolder
        expected.destinationCustomPath = destination.path
        let finished = expectation(description: "Contextual source discovery completed")
        var ingestionEvents = 0
        let imported = NotificationCenter.default.publisher(for: .POImporterDidImportAsset)
            .sink { _ in ingestionEvents += 1 }
        let completed = NotificationCenter.default.publisher(for: .POImporterDidComplete)
            .sink { _ in ingestionEvents += 1 }
        let scanned = importer.$status.dropFirst().sink { status in
            if case .idle = status { finished.fulfill() }
        }
        defer {
            imported.cancel()
            completed.cancel()
            scanned.cancel()
        }

        try importer.configureLaunch(sourceURL: source, destinationURL: destination)
        wait(for: [finished], timeout: 5)

        assertSettings(importer.settings, equalTo: expected)
        assertContext(importer, source: source, images: [image], selected: image)
        XCTAssertEqual(ingestionEvents, 0)
        XCTAssertEqual(try Data(contentsOf: image), originalContents)
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: temporaryDirectory.path), originalPaths)
        XCTAssertEqual(NSDictionary(dictionary: defaults.persistentDomain(forName: domain) ?? [:]), preferences)
    }

    @MainActor
    func testInvalidDestinationDoesNotMutateOptionsOrInvalidatePendingSourceScan() throws {
        let scan = ControlledScan()
        let importer = POImporter(scan: scan.enqueue)
        let originalSource = try makeDirectory("original")
        let newSource = try makeDirectory("new-source")
        let image = try writeFile("image.ARW", in: originalSource)
        let missing = temporaryDirectory.appendingPathComponent("missing-destination", isDirectory: true)
        importer.settings = nondefaultSettings()
        let options = importer.settings
        importer.scanSource(url: originalSource)

        assertInvalidDirectory(missing) {
            try importer.configureLaunch(sourceURL: newSource, destinationURL: missing)
        }

        assertSettings(importer.settings, equalTo: options)
        XCTAssertEqual(importer.sourceURL, originalSource)
        XCTAssertEqual(scan.requests.count, 1)
        guard case .scanning = importer.status else { return XCTFail("The original scan must remain active") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
        scan.finish(0, with: [image])
        drainMainQueue()
        assertContext(importer, source: originalSource, images: [image], selected: image)
    }

    @MainActor
    func testInvalidSourceDoesNotMutateValidDestinationOrExistingSelection() throws {
        let scan = ControlledScan()
        let importer = POImporter(scan: scan.enqueue)
        let originalSource = try makeDirectory("original")
        let destination = try makeDirectory("destination")
        let image = try writeFile("image.ARW", in: originalSource)
        let missing = temporaryDirectory.appendingPathComponent("missing-source", isDirectory: true)
        importer.settings = nondefaultSettings()
        importer.scanSource(url: originalSource)
        scan.finish(0, with: [image])
        drainMainQueue()
        let options = importer.settings

        assertInvalidDirectory(missing) {
            try importer.configureLaunch(sourceURL: missing, destinationURL: destination)
        }

        assertSettings(importer.settings, equalTo: options)
        assertContext(importer, source: originalSource, images: [image], selected: image)
        XCTAssertEqual(scan.requests.count, 1)
    }

    @MainActor
    func testRegularFilesAndNonFileURLsAreRejectedForBothRoles() throws {
        let scan = ControlledScan()
        let importer = POImporter(scan: scan.enqueue)
        let validDirectory = try makeDirectory("directory")
        let file = try writeFile("image.jpg", in: validDirectory)
        let remote = try XCTUnwrap(URL(string: "https://example.invalid\(validDirectory.path)"))
        importer.settings = nondefaultSettings()
        let options = importer.settings

        for invalid in [file, remote] {
            assertInvalidDirectory(invalid) {
                try importer.configureLaunch(sourceURL: invalid, destinationURL: validDirectory)
            }
            assertInvalidDirectory(invalid) {
                try importer.configureLaunch(sourceURL: validDirectory, destinationURL: invalid)
            }
            assertSettings(importer.settings, equalTo: options)
            XCTAssertNil(importer.sourceURL)
            XCTAssertTrue(importer.discoveredURLs.isEmpty)
            XCTAssertNil(importer.selectedURL)
            XCTAssertEqual(importer.pickedState.count, 0)
            XCTAssertEqual(scan.requests.count, 0)
            guard case .idle = importer.status else { return XCTFail("Validation must not change status") }
        }
    }

    @MainActor
    func testOlderScanCompletingLastCannotOverwriteNewerLaunchOrUserSelection() throws {
        let scan = ControlledScan()
        let importer = POImporter(scan: scan.enqueue)
        let oldSource = try makeDirectory("old-source")
        let newSource = try makeDirectory("new-source")
        let destination = try makeDirectory("destination")
        let oldImage = try writeFile("old.ARW", in: oldSource)
        let first = try writeFile("first.ARW", in: newSource)
        let second = try writeFile("second.ARW", in: newSource)
        try importer.configureLaunch(sourceURL: oldSource)
        try importer.configureLaunch(sourceURL: newSource, destinationURL: destination)

        scan.finish(1, with: [first, second])
        drainMainQueue()
        importer.select(second)
        importer.pickedState.setPicked(false, for: first)
        scan.finish(0, with: [oldImage])
        drainMainQueue()

        XCTAssertEqual(importer.sourceURL, newSource)
        XCTAssertEqual(importer.discoveredURLs, [first, second])
        XCTAssertEqual(importer.selectedURL, normalized(second))
        XCTAssertEqual(importer.pickedState.pickedURLs, [normalized(second)])
        XCTAssertEqual(importer.settings.destinationCustomPath, destination.path)
        guard case .idle = importer.status else { return XCTFail("Latest discovery must remain idle") }
    }

    @MainActor
    func testOlderScanCompletingFirstCannotEndNewerScan() throws {
        let scan = ControlledScan()
        let importer = POImporter(scan: scan.enqueue)
        let oldSource = try makeDirectory("old-source")
        let newSource = try makeDirectory("new-source")
        let oldImage = try writeFile("old.ARW", in: oldSource)
        let newImage = try writeFile("new.ARW", in: newSource)
        importer.scanSource(url: oldSource)
        try importer.configureLaunch(sourceURL: newSource)

        scan.finish(0, with: [oldImage])
        drainMainQueue()

        XCTAssertEqual(importer.sourceURL, newSource)
        XCTAssertTrue(importer.discoveredURLs.isEmpty)
        XCTAssertEqual(importer.pickedState.count, 0)
        XCTAssertNil(importer.selectedURL)
        guard case .scanning = importer.status else { return XCTFail("Latest scan must remain active") }
        scan.finish(1, with: [newImage])
        drainMainQueue()
        assertContext(importer, source: newSource, images: [newImage], selected: newImage)
    }

    @MainActor
    func testSameSourceRescanUsesLaunchTimeSettingsAndRejectsOlderResults() throws {
        let scan = ControlledScan()
        let importer = POImporter(scan: scan.enqueue)
        let source = try makeDirectory("source")
        let raw = try writeFile("image.ARW", in: source)
        let jpeg = try writeFile("image.jpg", in: source)
        importer.settings.includeRAW = true
        importer.settings.includeJPEG = false
        importer.scanSource(url: source)
        importer.settings.includeRAW = false
        importer.settings.includeJPEG = true
        importer.rescanSource()
        // A settings edit after scheduling must not leak into either worker's snapshot.
        importer.settings.includeRAW = true
        importer.settings.includeJPEG = false

        XCTAssertTrue(scan.requests[0].settings.includeRAW)
        XCTAssertFalse(scan.requests[0].settings.includeJPEG)
        XCTAssertFalse(scan.requests[1].settings.includeRAW)
        XCTAssertTrue(scan.requests[1].settings.includeJPEG)
        scan.finish(1)
        drainMainQueue()
        scan.finish(0, with: [raw])
        drainMainQueue()

        assertContext(importer, source: source, images: [jpeg], selected: jpeg)
    }

    @MainActor
    func testDestinationOnlyConfigurationDoesNotDiscardPendingSourceDiscovery() throws {
        let scan = ControlledScan()
        let importer = POImporter(scan: scan.enqueue)
        let source = try makeDirectory("source")
        let destination = try makeDirectory("destination")
        let image = try writeFile("image.ARW", in: source)
        importer.scanSource(url: source)

        try importer.configureLaunch(destinationURL: destination)
        scan.finish(0, with: [image])
        drainMainQueue()

        assertContext(importer, source: source, images: [image], selected: image)
        XCTAssertEqual(scan.requests.count, 1)
        XCTAssertEqual(importer.settings.destinationFolderType, .customFolder)
        XCTAssertEqual(importer.settings.destinationCustomPath, destination.path)
    }

    @MainActor
    func testBackgroundLaunchSerializesConfigurationAndDiscoveryOnMainQueue() throws {
        let scan = ControlledScan()
        let importer = POImporter(scan: scan.enqueue)
        let source = try makeDirectory("source")
        let destination = try makeDirectory("destination")
        let image = try writeFile("image.ARW", in: source)
        let configured = expectation(description: "Background launch configured")
        let observation = importer.$status.dropFirst().sink { _ in
            XCTAssertTrue(Thread.isMainThread)
        }
        defer { observation.cancel() }

        let launch = DispatchWorkItem {
            do {
                try importer.configureLaunch(sourceURL: source, destinationURL: destination)
            } catch {
                XCTFail("Background launch failed: \(error)")
            }
            configured.fulfill()
        }
        DispatchQueue.global(qos: .userInitiated).async(execute: launch)
        wait(for: [configured], timeout: 5)

        XCTAssertEqual(scan.requests.count, 1)
        XCTAssertEqual(scan.requests[0].settings.destinationFolderType, .customFolder)
        XCTAssertEqual(scan.requests[0].settings.destinationCustomPath, destination.path)
        scan.finish(0, with: [image])
        drainMainQueue()
        assertContext(importer, source: source, images: [image], selected: image)
    }

    @MainActor
    func testActiveImportRejectsReconfigurationAndScansAndInvalidatesPendingCallbacks() throws {
        let scan = ControlledScan()
        let importer = POImporter(scan: scan.enqueue)
        let source = try makeDirectory("source")
        let destination = try makeDirectory("destination")
        let replacement = try makeDirectory("replacement")
        let image = try writeFile("image.jpg", in: source)
        // Duplicate skipping keeps this guard test independent of database ingestion.
        _ = try writeFile("image.jpg", in: destination)
        try importer.configureLaunch(sourceURL: source, destinationURL: destination)
        importer.pickedState.setPicked(true, for: image)
        importer.select(image)
        let options = importer.settings
        let finished = expectation(description: "Duplicate-only import completed")
        var invalidStatusTransitions = 0
        var starts = 0
        let observation = importer.$status.dropFirst().sink { status in
            switch status {
            case .idle, .scanning:
                invalidStatusTransitions += 1
            case .importing(let progress):
                if progress == 0 { starts += 1 }
            case .completed(let count):
                XCTAssertEqual(count, 0)
                finished.fulfill()
            default:
                XCTFail("Unexpected import status: \(status)")
                finished.fulfill()
            }
        }
        defer { observation.cancel() }
        // Queue an old callback before starting ingestion, but do not run it yet.
        scan.finish(0, with: [])
        importer.startImport()

        XCTAssertThrowsError(try importer.configureLaunch(sourceURL: replacement, destinationURL: replacement)) {
            guard case POImporter.LaunchConfigurationError.importInProgress = $0 else {
                return XCTFail("Expected import-in-progress error, got \($0)")
            }
        }
        importer.scanSource(url: replacement)
        importer.rescanSource()
        importer.startImport()
        assertSettings(importer.settings, equalTo: options)
        XCTAssertEqual(importer.sourceURL, source)
        XCTAssertEqual(importer.selectedURL, normalized(image))
        XCTAssertEqual(importer.pickedState.pickedURLs, [normalized(image)])
        XCTAssertEqual(scan.requests.count, 1)
        guard case .importing = importer.status else { return XCTFail("Import must remain active") }
        wait(for: [finished], timeout: 5)

        // A callback arriving after completion must also remain stale.
        scan.finish(0, with: [])
        drainMainQueue()
        XCTAssertEqual(invalidStatusTransitions, 0)
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(importer.pickedState.pickedURLs, [normalized(image)])
        guard case .completed = importer.status else { return XCTFail("Completed status must survive stale discovery") }
        observation.cancel()
        try importer.configureLaunch(sourceURL: replacement)
        XCTAssertEqual(scan.requests.count, 2, "Configuration is allowed again after completion")
        scan.finish(1, with: [])
        drainMainQueue()
    }

    private func makeDirectory(_ name: String) throws -> URL {
        let url = temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeFile(_ name: String, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data("fixture".utf8).write(to: url)
        return url
    }

    private func normalized(_ url: URL) -> URL {
        url.resolvingSymlinksInPath().standardizedFileURL
    }

    private func drainMainQueue() {
        let drained = expectation(description: "Previously enqueued discovery callbacks delivered")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }

    private func assertContext(_ importer: POImporter, source: URL, images: [URL], selected: URL) {
        XCTAssertEqual(importer.sourceURL, source)
        XCTAssertEqual(importer.discoveredURLs.map(normalized), images.map(normalized))
        XCTAssertEqual(importer.selectedURL, normalized(selected))
        XCTAssertEqual(importer.pickedState.pickedURLs, Set(images.map(normalized)))
        guard case .idle = importer.status else { return XCTFail("Expected idle discovery status") }
    }

    private func assertSettings(_ actual: ImportSettings, equalTo expected: ImportSettings) {
        // Include every nested option without requiring production Equatable conformance.
        XCTAssertEqual(String(reflecting: actual), String(reflecting: expected))
    }

    private func assertInvalidDirectory(_ url: URL, operation: () throws -> Void) {
        XCTAssertThrowsError(try operation()) {
            guard case POImporter.LaunchConfigurationError.invalidDirectory(let rejectedURL) = $0 else {
                return XCTFail("Expected invalid-directory error, got \($0)")
            }
            XCTAssertEqual(rejectedURL, url)
        }
    }

    private func nondefaultSettings() -> ImportSettings {
        var settings = ImportSettings()
        settings.destinationFolderType = .currentLocation
        settings.destinationCustomPath = "/previous-destination"
        settings.destinationSubfolderTokens = "[Job Name]/[Image Name]"
        settings.backupType = .customPath
        settings.backupCustomPath = "/previous-backup"
        settings.namingFormat = "Context_[Image Name]"
        settings.includeSubfolders = false
        settings.duplicateHandling = .rename
        settings.includeRAW = true
        settings.includeJPEG = false
        settings.includeTIFF = false
        settings.includeVideo = true
        settings.styleUUIDs = ["style-a", "style-b"]
        settings.smartAdjustmentsEnabled = true
        settings.smartExposureEnabled = false
        settings.smartWhiteBalanceEnabled = false
        settings.smartStyleUUID = "smart-style"
        settings.smartReferenceVariantUUID = "reference-variant"
        settings.adjustmentsStackingOrder = .smartAdjustmentsThenStyles
        settings.adjustmentsOpacity = 37
        settings.adjustmentsMetadataScope.includeRatings = false
        settings.adjustmentsMetadataScope.includeColorTags = false
        settings.adjustmentsMetadataScope.includeKeywords = false
        settings.adjustmentsMetadataScope.includeCaption = false
        settings.adjustmentsMetadataScope.includeCopyright = false
        settings.adjustmentsMetadataScope.includeLocation = true
        settings.alwaysUnpackEIP = true
        settings.alwaysPackAsEIP = true
        settings.ejectSourceOnCompletion = true
        settings.openCullViewOnCompletion = true
        settings.metadata.jobName = "Job"
        settings.metadata.description = "Description"
        settings.metadata.copyright = "Copyright"
        settings.metadata.caption = "Caption"
        return settings
    }

    private final class ControlledScan {
        struct Request {
            let url: URL
            let settings: ImportSettings
            let completion: ([URL]) -> Void
        }

        private(set) var requests: [Request] = []

        func enqueue(url: URL, settings: ImportSettings, completion: @escaping ([URL]) -> Void) {
            requests.append(Request(url: url, settings: settings, completion: completion))
        }

        func finish(_ index: Int, with urls: [URL]? = nil) {
            let request = requests[index]
            let results = urls ?? ImportSourceScanner().scan(
                url: request.url,
                includeSubfolders: request.settings.includeSubfolders,
                settings: request.settings
            )
            request.completion(results)
        }
    }
}
