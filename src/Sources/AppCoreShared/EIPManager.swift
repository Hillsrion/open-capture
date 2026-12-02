import Foundation

/// Creates and extracts Capture One Enhanced Image Packages using the ZIP tools built into macOS.
public final class EIPManager {
    public static let shared = EIPManager()

    private static let dittoURL = URL(fileURLWithPath: "/usr/bin/ditto")
    private static let zipInfoURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
    private static let rawExtensions: Set<String> = [
        "arw", "cr2", "cr3", "dng", "nef", "nrw", "orf", "pef", "raf", "rw2"
    ]

    private let fileManager = FileManager.default

    private init() {}

    /// Checks both the EIP extension and the ZIP file signature.
    public func isEIP(at url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "eip",
              fileManager.isRegularFile(at: url),
              let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }

        guard let signature = try? handle.read(upToCount: 4), signature.count == 4 else {
            return false
        }
        return Self.zipSignatures.contains(signature)
    }

    /// Packs a RAW image and optional Capture One settings/profile files into a flat EIP ZIP archive.
    ///
    /// The payload taxonomy stays PARKED on real packages: the native framework's
    /// surface is measured (EIP_Create 0x12298, EIP_Extract 0x127d0, EIP_Update
    /// 0x12d0c, EIP_RemoveEntry 0x14210, EIP_IsEip 0x13cdc, EIP_GetPackageInfo
    /// 0x13244, and EIP_GetLensCastCalibInfo 0x1377c - the LCC calibration reader),
    /// but the entry names and layouts live in the compiled framework, so the
    /// reconstruction preserves RAW, `.cos`, ICC and the minimal manifest its own
    /// reader requires until a real package with those entries is available.
    public func packToEIP(rawURL: URL, settingsURL: URL?, iccURL: URL?, outputURL: URL) throws {
        try validateInputFile(rawURL, expectedExtensions: Self.rawExtensions, role: "RAW")
        if let settingsURL {
            try validateInputFile(settingsURL, expectedExtensions: ["cos"], role: "settings")
        }
        if let iccURL {
            try validateInputFile(iccURL, expectedExtensions: ["icc"], role: "ICC profile")
        }
        guard outputURL.pathExtension.lowercased() == "eip" else {
            throw EIPError.invalidInput("EIP output must use the .eip extension: \(outputURL.path)")
        }

        let stagingURL = try makeTemporaryDirectory(prefix: "eip-pack")
        defer { try? fileManager.removeItem(at: stagingURL) }

        let packagedRawURL = stagingURL.appendingPathComponent(rawURL.lastPathComponent)
        try copyInput(rawURL, to: packagedRawURL, role: "RAW")

        var settingsName: String?
        if let settingsURL {
            settingsName = settingsURL.lastPathComponent
            try copyInput(
                settingsURL,
                to: stagingURL.appendingPathComponent(settingsURL.lastPathComponent),
                role: "settings"
            )
        }

        var iccNames: [String] = []
        if let iccURL {
            iccNames = [iccURL.lastPathComponent]
            try copyInput(
                iccURL,
                to: stagingURL.appendingPathComponent(iccURL.lastPathComponent),
                role: "ICC profile"
            )
        }

        try writeManifest(
            rawPath: rawURL.lastPathComponent,
            settingsPath: settingsName,
            iccPaths: iccNames,
            in: stagingURL
        )
        try archiveDirectory(stagingURL, replacing: outputURL)
    }

    /// Validates and extracts an EIP, returning the single RAW file written to the destination.
    public func unpackEIP(at url: URL, destinationFolder: URL) throws -> URL {
        let stagingURL = try extractValidatedArchiveToTemporaryDirectory(url)
        defer { try? fileManager.removeItem(at: stagingURL) }

        let rawFiles = try files(in: stagingURL, matchingExtensions: Self.rawExtensions)
        guard rawFiles.count == 1, let stagedRawURL = rawFiles.first else {
            throw EIPError.invalidArchive(
                rawFiles.isEmpty
                    ? "Archive does not contain a supported RAW file"
                    : "Archive contains more than one RAW file"
            )
        }

        do {
            try fileManager.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
            for itemURL in try fileManager.contentsOfDirectory(
                at: stagingURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) {
                let destinationURL = destinationFolder.appendingPathComponent(itemURL.lastPathComponent)
                if fileManager.fileExists(atPath: destinationURL.path) {
                    try fileManager.removeItem(at: destinationURL)
                }
                try fileManager.copyItem(at: itemURL, to: destinationURL)
            }
        } catch {
            throw EIPError.fileOperation("Unable to copy extracted EIP contents: \(error.localizedDescription)")
        }

        let relativeRawPath = relativePath(of: stagedRawURL, within: stagingURL)
        return destinationFolder.appendingPathComponent(relativeRawPath)
    }

    /// Replaces the existing .cos payload, or inserts one if the EIP did not contain settings.
    ///
    /// Measured: the native EIP framework updates an archive entry in place -
    /// EIP_Update (0x12d0c in the EIP.framework arm64 slice) reaches the internal
    /// _UpdateFileInZip (0x32280) over an embedded zlib (deflate/adler32/crc32 are
    /// exported from the framework itself). This safe reconstruction rewrites the
    /// complete ZIP because Foundation exposes no equivalent API; the observable
    /// package contents are identical.
    public func updateSettings(in eipURL: URL, newSettingsURL: URL) throws {
        try validateInputFile(newSettingsURL, expectedExtensions: ["cos"], role: "settings")

        let stagingURL = try extractValidatedArchiveToTemporaryDirectory(eipURL)
        defer { try? fileManager.removeItem(at: stagingURL) }

        let rawFiles = try files(in: stagingURL, matchingExtensions: Self.rawExtensions)
        guard rawFiles.count == 1, let rawURL = rawFiles.first else {
            throw EIPError.invalidArchive(
                rawFiles.isEmpty
                    ? "Archive does not contain a supported RAW file"
                    : "Archive contains more than one RAW file"
            )
        }

        let settingsFiles = try files(in: stagingURL, matchingExtensions: ["cos"])
        guard settingsFiles.count <= 1 else {
            throw EIPError.invalidArchive("Archive contains multiple .cos settings files")
        }

        let packagedSettingsURL = settingsFiles.first
            ?? stagingURL.appendingPathComponent(newSettingsURL.lastPathComponent)
        do {
            if fileManager.fileExists(atPath: packagedSettingsURL.path) {
                try fileManager.removeItem(at: packagedSettingsURL)
            }
            try fileManager.createDirectory(
                at: packagedSettingsURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try fileManager.copyItem(at: newSettingsURL, to: packagedSettingsURL)
        } catch {
            throw EIPError.fileOperation("Unable to update EIP settings: \(error.localizedDescription)")
        }

        let iccFiles = try files(in: stagingURL, matchingExtensions: ["icc"])
        try writeManifest(
            rawPath: relativePath(of: rawURL, within: stagingURL),
            settingsPath: relativePath(of: packagedSettingsURL, within: stagingURL),
            iccPaths: iccFiles.map { relativePath(of: $0, within: stagingURL) }.sorted(),
            in: stagingURL
        )
        try archiveDirectory(stagingURL, replacing: eipURL)
    }

    private func extractValidatedArchiveToTemporaryDirectory(_ archiveURL: URL) throws -> URL {
        guard isEIP(at: archiveURL) else {
            throw EIPError.invalidArchive("File is not an .eip ZIP archive: \(archiveURL.path)")
        }

        let entries = try archiveEntries(at: archiveURL)
        guard !entries.isEmpty else {
            throw EIPError.invalidArchive("Archive is empty")
        }
        try entries.forEach(validateArchiveEntry)
        try rejectSymbolicLinks(in: archiveURL)

        let stagingURL = try makeTemporaryDirectory(prefix: "eip-unpack")
        do {
            try runTool(Self.dittoURL, arguments: ["-x", "-k", archiveURL.path, stagingURL.path])
            try validateExtractedTree(at: stagingURL)
            return stagingURL
        } catch {
            try? fileManager.removeItem(at: stagingURL)
            throw error
        }
    }

    private func archiveEntries(at archiveURL: URL) throws -> [String] {
        let output = try runTool(Self.zipInfoURL, arguments: ["-1", archiveURL.path])
        return output
            .split(whereSeparator: \Character.isNewline)
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    private func rejectSymbolicLinks(in archiveURL: URL) throws {
        let output = try runTool(Self.zipInfoURL, arguments: ["-l", archiveURL.path])
        let containsSymbolicLink = output
            .split(whereSeparator: \Character.isNewline)
            .contains { $0.first == "l" }
        if containsSymbolicLink {
            throw EIPError.invalidArchive("Archive contains a symbolic link")
        }
    }

    private func validateArchiveEntry(_ entry: String) throws {
        let path = entry.replacingOccurrences(of: "\\", with: "/")
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        let hasWindowsDrivePrefix = components.first.map { $0.count >= 2 && $0.dropFirst().first == ":" } ?? false

        guard !path.hasPrefix("/"),
              !hasWindowsDrivePrefix,
              !components.contains(where: { $0 == ".." || $0 == "." }) else {
            throw EIPError.unsafeArchiveEntry(entry)
        }
    }

    private func validateExtractedTree(at rootURL: URL) throws {
        let rootPath = rootURL.standardizedFileURL.path + "/"
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else {
            throw EIPError.invalidArchive("Unable to inspect extracted archive")
        }

        for case let itemURL as URL in enumerator {
            let values = try itemURL.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard values.isSymbolicLink != true else {
                throw EIPError.invalidArchive("Extracted archive contains a symbolic link")
            }
            guard itemURL.standardizedFileURL.path.hasPrefix(rootPath) else {
                throw EIPError.unsafeArchiveEntry(itemURL.path)
            }
        }
    }

    private func archiveDirectory(_ directoryURL: URL, replacing outputURL: URL) throws {
        guard fileManager.isExecutableFile(atPath: Self.dittoURL.path) else {
            throw EIPError.toolUnavailable(Self.dittoURL.path)
        }

        let outputDirectory = outputURL.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        } catch {
            throw EIPError.fileOperation("Unable to create EIP output directory: \(error.localizedDescription)")
        }

        let temporaryArchiveURL = outputDirectory
            .appendingPathComponent(".\(outputURL.lastPathComponent).\(UUID().uuidString).tmp")
        defer { try? fileManager.removeItem(at: temporaryArchiveURL) }

        try runTool(
            Self.dittoURL,
            arguments: ["-c", "-k", "--noextattr", "--norsrc", directoryURL.path, temporaryArchiveURL.path]
        )
        guard hasZIPSignature(at: temporaryArchiveURL) else {
            throw EIPError.invalidArchive("ditto did not produce a valid ZIP archive")
        }

        do {
            if fileManager.fileExists(atPath: outputURL.path) {
                _ = try fileManager.replaceItemAt(outputURL, withItemAt: temporaryArchiveURL)
            } else {
                try fileManager.moveItem(at: temporaryArchiveURL, to: outputURL)
            }
        } catch {
            throw EIPError.fileOperation("Unable to install EIP archive: \(error.localizedDescription)")
        }
    }

    private func writeManifest(
        rawPath: String,
        settingsPath: String?,
        iccPaths: [String],
        in directoryURL: URL
    ) throws {
        var lines = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<eipPackage version=\"1\">",
            "  <originalRaw file=\"\(xmlEscaped(rawPath))\" />"
        ]
        if let settingsPath {
            lines.append("  <settings file=\"\(xmlEscaped(settingsPath))\" />")
        }
        for iccPath in iccPaths {
            lines.append("  <iccProfile file=\"\(xmlEscaped(iccPath))\" />")
        }
        lines.append("</eipPackage>")

        do {
            try (lines.joined(separator: "\n") + "\n").write(
                to: directoryURL.appendingPathComponent("Manifest.xml"),
                atomically: true,
                encoding: .utf8
            )
        } catch {
            throw EIPError.fileOperation("Unable to write EIP manifest: \(error.localizedDescription)")
        }
    }

    private func files(in rootURL: URL, matchingExtensions extensions: Set<String>) throws -> [URL] {
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw EIPError.fileOperation("Unable to enumerate EIP contents")
        }

        var matches: [URL] = []
        for case let fileURL as URL in enumerator
        where extensions.contains(fileURL.pathExtension.lowercased()) {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
            if values.isRegularFile == true {
                matches.append(fileURL)
            }
        }
        return matches
    }

    private func validateInputFile(_ url: URL, expectedExtensions: Set<String>, role: String) throws {
        guard fileManager.isRegularFile(at: url) else {
            throw EIPError.invalidInput("\(role) file does not exist or is not regular: \(url.path)")
        }
        guard expectedExtensions.contains(url.pathExtension.lowercased()) else {
            throw EIPError.invalidInput("Unsupported \(role) extension: .\(url.pathExtension)")
        }
    }

    private func copyInput(_ sourceURL: URL, to destinationURL: URL, role: String) throws {
        do {
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
        } catch {
            throw EIPError.fileOperation("Unable to package \(role): \(error.localizedDescription)")
        }
    }

    @discardableResult
    private func runTool(_ executableURL: URL, arguments: [String]) throws -> String {
        guard fileManager.isExecutableFile(atPath: executableURL.path) else {
            throw EIPError.toolUnavailable(executableURL.path)
        }

        let process = Process()
        let outputPipe = Pipe()
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardOutput = outputPipe
        process.standardError = outputPipe

        do {
            try process.run()
        } catch {
            throw EIPError.toolLaunchFailed(executableURL.path, error.localizedDescription)
        }

        let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(data: outputData, encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            throw EIPError.commandFailed(
                executableURL.lastPathComponent,
                process.terminationStatus,
                output.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return output
    }

    private func makeTemporaryDirectory(prefix: String) throws -> URL {
        let url = fileManager.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: false)
            return url
        } catch {
            throw EIPError.fileOperation("Unable to create temporary EIP directory: \(error.localizedDescription)")
        }
    }

    private func relativePath(of url: URL, within rootURL: URL) -> String {
        let rootPath = rootURL.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(rootPath) else { return url.lastPathComponent }
        return String(path.dropFirst(rootPath.count))
    }

    private func hasZIPSignature(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let signature = try? handle.read(upToCount: 4), signature.count == 4 else { return false }
        return Self.zipSignatures.contains(signature)
    }

    private func xmlEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static let zipSignatures: Set<Data> = [
        Data([0x50, 0x4B, 0x03, 0x04]),
        Data([0x50, 0x4B, 0x05, 0x06]),
        Data([0x50, 0x4B, 0x07, 0x08])
    ]
}

public enum EIPError: LocalizedError {
    case invalidInput(String)
    case invalidArchive(String)
    case unsafeArchiveEntry(String)
    case toolUnavailable(String)
    case toolLaunchFailed(String, String)
    case commandFailed(String, Int32, String)
    case fileOperation(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidInput(reason):
            return "Invalid EIP input: \(reason)"
        case let .invalidArchive(reason):
            return "Invalid EIP archive: \(reason)"
        case let .unsafeArchiveEntry(entry):
            return "Unsafe EIP archive entry: \(entry)"
        case let .toolUnavailable(path):
            return "Required macOS ZIP tool is unavailable: \(path)"
        case let .toolLaunchFailed(path, reason):
            return "Unable to launch ZIP tool \(path): \(reason)"
        case let .commandFailed(command, status, output):
            let detail = output.isEmpty ? "no diagnostic output" : output
            return "ZIP command \(command) failed with status \(status): \(detail)"
        case let .fileOperation(reason):
            return "EIP file operation failed: \(reason)"
        }
    }
}

/// Metadata about an EIP package.
public struct EIPPackageInfo {
    public let version: Int
    public let originalRawName: String
    public let hasSettings: Bool
    public let hasLCC: Bool
    public let hasICC: Bool
}

/// Compatibility facade for the archive-style API used by the first reconstruction passes.
/// New import code should use `EIPManager` directly so validation and updates remain explicit.
public struct EIPArchive {
    public struct PackageInfo: Equatable {
        public let originalExtension: String
        public let contents: [String]
    }

    public let path: URL

    public init(path: URL) {
        self.path = path
    }

    public static func create(at outputURL: URL, rawURL: URL, sidecars: [URL]) throws {
        let settingsFiles = sidecars.filter { $0.pathExtension.lowercased() == "cos" }
        let profileFiles = sidecars.filter { $0.pathExtension.lowercased() == "icc" }
        guard settingsFiles.count <= 1, profileFiles.count <= 1 else {
            throw EIPError.invalidInput("An EIP supports at most one .cos and one .icc through this API")
        }
        let unsupported = sidecars.filter {
            !["cos", "icc"].contains($0.pathExtension.lowercased())
        }
        guard unsupported.isEmpty else {
            throw EIPError.invalidInput(
                "Unsupported EIP sidecar extension: .\(unsupported[0].pathExtension)"
            )
        }
        try EIPManager.shared.packToEIP(
            rawURL: rawURL,
            settingsURL: settingsFiles.first,
            iccURL: profileFiles.first,
            outputURL: outputURL
        )
    }

    public func extract(to destinationURL: URL) throws {
        _ = try EIPManager.shared.unpackEIP(at: path, destinationFolder: destinationURL)
    }

    public func getPackageInfo() throws -> PackageInfo {
        let inspectionURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("eip-info-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: inspectionURL) }

        let rawURL = try EIPManager.shared.unpackEIP(at: path, destinationFolder: inspectionURL)
        guard let enumerator = FileManager.default.enumerator(
            at: inspectionURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw EIPError.fileOperation("Unable to inspect extracted EIP contents")
        }

        var contents: [String] = []
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
            if values.isRegularFile == true {
                contents.append(fileURL.lastPathComponent)
            }
        }
        return PackageInfo(
            originalExtension: rawURL.pathExtension.lowercased(),
            contents: contents.sorted()
        )
    }
}

private extension FileManager {
    func isRegularFile(at url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]) else { return false }
        return values.isRegularFile == true
    }
}
