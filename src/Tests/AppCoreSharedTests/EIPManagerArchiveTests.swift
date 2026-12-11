import XCTest
import ImageCore
@testable import AppCoreShared

final class EIPManagerArchiveTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("eip-manager-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
        try super.tearDownWithError()
    }

    func testPackCreatesZIPContainingRawSidecarsAndManifest() throws {
        let rawURL = try writeFile(named: "capture.CR3", contents: "raw-payload")
        let settingsURL = try writeFile(named: "capture.cos", contents: "settings-v1")
        let iccURL = try writeFile(named: "camera.icc", contents: "icc-payload")
        let lccURL = try writeFile(named: "studio.lcc", contents: "lcc-payload")
        let maskURL = try writeFile(named: "capture.comask", contents: "mask-payload")
        let originalDate = Date(timeIntervalSince1970: 946_080_000)
        try FileManager.default.setAttributes([.modificationDate: originalDate], ofItemAtPath: rawURL.path)
        let eipURL = temporaryDirectory.appendingPathComponent("capture.eip")

        try EIPManager.shared.packToEIP(
            rawURL: rawURL,
            settingsURL: settingsURL,
            iccURL: iccURL,
            maskURL: maskURL,
            lccURLs: [lccURL],
            outputURL: eipURL
        )

        XCTAssertTrue(EIPManager.shared.isEIP(at: eipURL))
        XCTAssertEqual(try EIPManager.shared.originalModificationDate(at: eipURL), originalDate)
        let membersByPath = Dictionary(uniqueKeysWithValues: try EIPZIPDirectory(url: eipURL).entries.map { ($0.path, $0) })
        XCTAssertEqual(membersByPath["0.CR3"]?.isStored, true)
        XCTAssertEqual(membersByPath["CaptureOne/Settings1674/0.CR3.comask"]?.isStored, true)

        let unpackURL = temporaryDirectory.appendingPathComponent("unpacked", isDirectory: true)
        let extractedRawURL = try EIPManager.shared.unpackEIP(at: eipURL, destinationFolder: unpackURL)

        XCTAssertEqual(extractedRawURL.lastPathComponent, "capture.CR3")
        XCTAssertEqual(try contents(of: extractedRawURL), "raw-payload")
        XCTAssertEqual(try contents(of: unpackURL.appendingPathComponent("capture.cos")), "settings-v1")
        XCTAssertEqual(try contents(of: unpackURL.appendingPathComponent("camera.icc")), "icc-payload")
        XCTAssertEqual(try contents(of: unpackURL.appendingPathComponent("studio.lcc")), "lcc-payload")
        XCTAssertEqual(try contents(of: unpackURL.appendingPathComponent("capture.comask")), "mask-payload")

        let members = temporaryDirectory.appendingPathComponent("members")
        try run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-x", "-k", eipURL.path, members.path],
                currentDirectoryURL: temporaryDirectory)
        let manifest = try contents(of: members.appendingPathComponent("manifest.xml"))
        let active = try contents(of: members.appendingPathComponent("manifest1674.xml"))
        XCTAssertTrue(manifest.contains("<RawPath>0.CR3</RawPath>"))
        XCTAssertTrue(manifest.contains("<MinorVersion>3</MinorVersion>"))
        XCTAssertTrue(active.contains("<SettingsPath>CaptureOne/Settings1674/0.CR3.cos</SettingsPath>"))
        XCTAssertTrue(active.contains("<ICCPath IccID=\"camera.icc\">"))
        XCTAssertTrue(active.contains("<CoMaskPath>CaptureOne/Settings1674/0.CR3.comask</CoMaskPath>"))
    }

    func testUpdateSettingsInsertsThenReplacesCosPayloadWithoutChangingRaw() throws {
        let rawURL = try writeFile(named: "capture.nef", contents: "immutable-raw")
        let rawDate = Date(timeIntervalSince1970: 946_080_000)
        try FileManager.default.setAttributes([.modificationDate: rawDate], ofItemAtPath: rawURL.path)
        let eipURL = temporaryDirectory.appendingPathComponent("capture.eip")
        try EIPManager.shared.packToEIP(
            rawURL: rawURL,
            settingsURL: nil,
            iccURL: nil,
            outputURL: eipURL
        )

        let initialSettingsURL = try writeFile(named: "new-settings.cos", contents: "settings-v1")
        try EIPManager.shared.updateSettings(in: eipURL, newSettingsURL: initialSettingsURL)

        let replacementSettingsURL = try writeFile(named: "replacement.cos", contents: "settings-v2")
        try EIPManager.shared.updateSettings(in: eipURL, newSettingsURL: replacementSettingsURL)
        XCTAssertEqual(try EIPManager.shared.originalModificationDate(at: eipURL), rawDate)

        let unpackURL = temporaryDirectory.appendingPathComponent("updated", isDirectory: true)
        let extractedRawURL = try EIPManager.shared.unpackEIP(at: eipURL, destinationFolder: unpackURL)

        XCTAssertEqual(try contents(of: extractedRawURL), "immutable-raw")
        XCTAssertEqual(try contents(of: unpackURL.appendingPathComponent("capture.cos")), "settings-v2")
        XCTAssertFalse(FileManager.default.fileExists(atPath: unpackURL.appendingPathComponent("replacement.cos").path))

        let cosFiles = try FileManager.default.contentsOfDirectory(at: unpackURL, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "cos" }
        XCTAssertEqual(cosFiles.count, 1)
    }

    func testUnpackRejectsNonZIPEIP() throws {
        let invalidEIPURL = try writeFile(named: "invalid.eip", contents: "not-a-zip")
        let destinationURL = temporaryDirectory.appendingPathComponent("invalid-output", isDirectory: true)

        XCTAssertFalse(EIPManager.shared.isEIP(at: invalidEIPURL))
        XCTAssertThrowsError(
            try EIPManager.shared.unpackEIP(at: invalidEIPURL, destinationFolder: destinationURL)
        ) { error in
            XCTAssertTrue(error is EIPError)
            XCTAssertTrue(error.localizedDescription.contains("not an .eip ZIP archive"))
        }
    }

    func testUnpackRejectsPathTraversalBeforeWritingDestination() throws {
        let zipURL = URL(fileURLWithPath: "/usr/bin/zip")
        guard FileManager.default.isExecutableFile(atPath: zipURL.path) else {
            throw XCTSkip("The macOS zip tool is unavailable")
        }

        let archiveSourceURL = temporaryDirectory.appendingPathComponent("archive-source", isDirectory: true)
        let childURL = archiveSourceURL.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: childURL, withIntermediateDirectories: true)
        try Data("malicious-raw".utf8).write(to: archiveSourceURL.appendingPathComponent("escape.cr3"))

        let eipURL = temporaryDirectory.appendingPathComponent("traversal.eip")
        try run(
            zipURL,
            arguments: [eipURL.path, "../escape.cr3"],
            currentDirectoryURL: childURL
        )

        let destinationParentURL = temporaryDirectory.appendingPathComponent("destination-parent", isDirectory: true)
        let destinationURL = destinationParentURL.appendingPathComponent("destination", isDirectory: true)
        XCTAssertThrowsError(
            try EIPManager.shared.unpackEIP(at: eipURL, destinationFolder: destinationURL)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("Unsafe EIP archive entry"))
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: destinationParentURL.appendingPathComponent("escape.cr3").path)
        )
    }

    private func writeFile(named name: String, contents: String) throws -> URL {
        let url = temporaryDirectory.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    private func contents(of url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    private func run(_ executableURL: URL, arguments: [String], currentDirectoryURL: URL) throws {
        let process = Process()
        let outputPipe = Pipe()
        process.executableURL = executableURL
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectoryURL
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        try process.run()
        let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            throw NSError(
                domain: "EIPManagerArchiveTests",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: String(data: output, encoding: .utf8) ?? "zip failed"]
            )
        }
    }
}
