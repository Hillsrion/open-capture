import Darwin
import Foundation
import ImageCore

/// Creates and extracts Capture One Enhanced Image Packages using the ZIP tools built into macOS.
public final class EIPManager {
    public static let shared = EIPManager()

    private static let dittoURL = URL(fileURLWithPath: "/usr/bin/ditto")
    private static let zipURL = URL(fileURLWithPath: "/usr/bin/zip")
    private static let zipInfoURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
    static let rawExtensions = EIPZIPDirectory.rawExtensions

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

    /// Creates a native manifest package with an unmodified RAW and its adjustment files.
    public func packToEIP(
        rawURL: URL, settingsURL: URL?, iccURL: URL?,
        maskURL: URL? = nil, lccURLs: [URL] = [], additionalICCURLs: [URL] = [], outputURL: URL
    ) throws {
        try validateInputFile(rawURL, expectedExtensions: Self.rawExtensions, role: "RAW")
        guard outputURL.pathExtension.lowercased() == "eip" else {
            throw EIPError.invalidInput("EIP output must use the .eip extension: \(outputURL.path)")
        }

        let staging = try makeTemporaryDirectory(prefix: "eip-pack")
        defer { try? fileManager.removeItem(at: staging) }
        let rawPath = "0.\(rawURL.pathExtension)"
        let settingsDirectory = EIPPackageLayout.settingsDirectory
        let stem = "\(settingsDirectory)/\(rawPath)"
        try fileManager.createDirectory(at: staging.appendingPathComponent(settingsDirectory), withIntermediateDirectories: true)
        try copyInput(rawURL, to: staging.appendingPathComponent(rawPath), role: "RAW")

        func store(_ input: URL?, as path: String, extensions: Set<String>, role: String) throws -> String? {
            guard let input else { return nil }
            try validateInputFile(input, expectedExtensions: extensions, role: role)
            try copyInput(input, to: staging.appendingPathComponent(path), role: role)
            return path
        }

        let settings = try store(settingsURL, as: "\(stem).cos", extensions: ["cos"], role: "settings")
        let mask = try store(maskURL, as: "\(stem).comask", extensions: ["comask"], role: "mask")
        let prefix = rawURL.lastPathComponent + "."
        let lccs = try lccURLs.map { url in
            var id = url.deletingPathExtension().lastPathComponent
            if id.hasPrefix(prefix) { id = String(id.dropFirst(prefix.count)) }
            try validateMemberName(id)
            let path = "\(stem).\(id).lcc"
            _ = try store(url, as: path, extensions: ["lcc"], role: "LCC")
            return EIPPackageLayout.Profile(id: id, path: path)
        }
        var profiles = Set<String>()
        let iccs = try ([iccURL].compactMap { $0 } + additionalICCURLs).compactMap { url -> EIPPackageLayout.Profile? in
            var id = url.lastPathComponent
            if id.hasPrefix(prefix) { id = String(id.dropFirst(prefix.count)) }
            try validateMemberName(id)
            // An explicitly selected profile takes priority over an adjacent
            // file with the same profile identifier.
            guard profiles.insert(id.lowercased()).inserted else { return nil }
            let path = "\(stem).\(id)"
            _ = try store(url, as: path, extensions: ["icc", "icm"], role: "ICC profile")
            return EIPPackageLayout.Profile(id: id, path: path)
        }

        try EIPPackageLayout(rawPath: rawPath, settingsPath: settings, maskPath: mask, lccs: lccs, iccs: iccs)
            .writeManifests(to: staging)
        try archiveDirectory(staging, replacing: outputURL)
    }

    /// The package modification timestamp belongs to the RAW entry, not to the ZIP file.
    public func originalModificationDate(at url: URL) throws -> Date? {
        let directory = try EIPZIPDirectory(url: url)
        return try directory.original().date
    }

    func adjustmentData(at url: URL, kind: AdjustmentKind) throws -> Data? {
        try adjustmentData(in: EIPZIPDirectory(url: url), kind: kind)
    }

    func adjustmentData(in directory: EIPZIPDirectory, kind: AdjustmentKind) throws -> Data? {
        let layout = try EIPPackageLayout.read { try manifestRoot($0, in: directory) }
        return try adjustmentEntry(kind, layout: layout, in: directory).map {
            try directory.contents(of: $0, maximumSize: kind.maximumSize)
        }
    }

    private func entry(named path: String, in directory: EIPZIPDirectory) throws -> EIPZIPDirectory.Entry? {
        let matches = directory.entries.filter { $0.path == path }
        guard matches.count <= 1 else { throw EIPError.invalidArchive("Duplicate EIP member: \(path)") }
        return matches.first
    }

    private func manifestRoot(_ name: String, in directory: EIPZIPDirectory) throws -> XMLElement? {
        guard let member = try entry(named: name, in: directory) else { return nil }
        let data = try directory.contents(of: member, maximumSize: 1_048_576)
        return try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]).rootElement()
    }

    private func adjustmentEntry(_ kind: AdjustmentKind, layout: EIPPackageLayout?, in directory: EIPZIPDirectory)
        throws -> EIPZIPDirectory.Entry? {
        if let layout {
            guard let path = (kind == .settings ? layout.settingsPath : layout.maskPath) else { return nil }
            guard let declared = try entry(named: path, in: directory) else {
                throw EIPError.invalidArchive("Missing declared EIP member: \(path)")
            }
            return declared
        }
        let matches = directory.entries.filter { ($0.path as NSString).pathExtension.lowercased() == kind.rawValue }
        guard matches.count <= 1 else { throw EIPError.invalidArchive("Archive contains multiple .\(kind.rawValue) files") }
        return matches.first
    }

    func lccData(id: String, in directory: EIPZIPDirectory) throws -> Data {
        let layout = try EIPPackageLayout.read { try manifestRoot($0, in: directory) }
        let profiles = layout?.lccs.filter { $0.id == id } ?? []
        guard profiles.count == 1, let profile = profiles.first,
              (profile.path as NSString).pathExtension.lowercased() == "lcc",
              let item = try entry(named: profile.path, in: directory) else {
            throw EIPError.invalidArchive("Missing or ambiguous EIP LCC profile")
        }
        return try directory.contents(of: item, maximumSize: LCCAdjustment.maximumSize)
    }

    /// Writes a replacement EIP to a private, already reserved publication file.
    /// ZIP updates only the selected members and preserves the other local payloads.
    func stageSessionAdjustments(mask: Data?, settings: Data?, lcc: LCCAdjustment? = nil,
                                 from source: FileHandle, into destination: FileHandle) throws {
        var replacements: [AdjustmentKind: Data] = [:]
        replacements[.mask] = mask
        replacements[.settings] = settings
        try stageAdjustments(replacements, lcc: lcc, from: source, into: destination)
    }

    private func stageAdjustments(_ replacements: [AdjustmentKind: Data], lcc: LCCAdjustment? = nil,
                                  from source: FileHandle, into destination: FileHandle) throws {
        let directory = try EIPZIPDirectory(file: source)
        let raw = try directory.original()
        let layout = try EIPPackageLayout.read { try manifestRoot($0, in: directory) }
        let rawName = (raw.path as NSString).lastPathComponent
        let temporary = try makeTemporaryDirectory(prefix: "eip-adjustments")
        defer { try? fileManager.removeItem(at: temporary) }
        let updates = temporary.appendingPathComponent("members", isDirectory: true)
        var members: [String] = []
        var declarations: [AdjustmentKind: String] = [:]
        for kind in [AdjustmentKind.settings, .mask] {
            guard let data = replacements[kind] else { continue }
            let existing = try adjustmentEntry(kind, layout: layout, in: directory)
            let name = "\(rawName).\(kind.rawValue)"
            let path = existing?.path ?? (layout == nil ? name : "\(EIPPackageLayout.settingsDirectory)/\(name)")
            try validateArchiveEntry(path)
            guard !path.contains("\\"), (path as NSString).pathExtension.lowercased() == kind.rawValue,
                  !path.split(separator: "/", omittingEmptySubsequences: false).contains("") else {
                throw EIPError.unsafeArchiveEntry(path)
            }
            let file = updates.appendingPathComponent(path)
            try fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
            members.append(path)
            if existing == nil { declarations[kind] = path }
        }
        var newProfile: EIPPackageLayout.Profile?
        if let lcc {
            guard let layout, layout.rawPath == raw.path else { throw EIPError.invalidArchive("Missing EIP RAW manifest") }
            if layout.lccs.contains(where: { $0.id == lcc.id }) {
                guard try lccData(id: lcc.id, in: directory) == lcc.data else {
                    throw EIPError.invalidArchive("The embedded LCC profile has changed")
                }
            } else {
                let path = "\(EIPPackageLayout.settingsDirectory)/\(rawName).\(lcc.id).lcc"
                try validateArchiveEntry(path)
                guard !path.contains("\\"), !directory.entries.contains(where: { $0.path.lowercased() == path.lowercased() }),
                      !layout.lccs.contains(where: { $0.path == path }) else {
                    throw EIPError.invalidArchive("LCC profile path is already in use")
                }
                let file = updates.appendingPathComponent(path)
                try fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try lcc.data.write(to: file, options: .withoutOverwriting)
                newProfile = .init(id: lcc.id, path: path)
                members.append(path)
            }
        }
        if !declarations.isEmpty || newProfile != nil, let layout {
            let name = EIPPackageLayout.currentManifestName
            let root = try manifestRoot(name, in: directory)
            try layout.adjustmentManifest(settingsPath: declarations[.settings], maskPath: declarations[.mask],
                                          currentRoot: root, lcc: newProfile)
                .write(to: updates.appendingPathComponent(name))
            members.append(name)
        }

        let archive = temporary.appendingPathComponent("staged.eip")
        guard fileManager.createFile(atPath: archive.path, contents: nil) else {
            throw EIPError.fileOperation("Unable to reserve EIP staging file")
        }
        let copy = try FileHandle(forWritingTo: archive)
        defer { try? copy.close() }
        try copyData(from: source, into: copy)
        try runTool(Self.zipURL, arguments: ["-q", "-0", "-X", "-D", "-nw", archive.path, "--"] + members,
                    directory: updates)

        let rewritten = try EIPZIPDirectory(url: archive)
        guard try rewritten.original().describesSamePayload(as: raw) else {
            throw EIPError.invalidArchive("The staged EIP changed its original RAW")
        }
        for (kind, data) in replacements where try adjustmentData(in: rewritten, kind: kind) != data {
            throw EIPError.invalidArchive("The staged EIP did not retain its new .\(kind.rawValue) bytes")
        }
        if let lcc, try lccData(id: lcc.id, in: rewritten) != lcc.data {
            throw EIPError.invalidArchive("The staged EIP lost its LCC profile")
        }
        let updated = try FileHandle(forReadingFrom: archive)
        defer { try? updated.close() }
        try copyData(from: updated, into: destination)
    }

    private func copyData(from source: FileHandle, into destination: FileHandle) throws {
        try source.seek(toOffset: 0)
        guard fcopyfile(source.fileDescriptor, destination.fileDescriptor, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 else {
            throw EIPError.fileOperation("Unable to copy EIP data: \(String(cString: strerror(errno)))")
        }
    }

    enum AdjustmentKind: String {
        case settings = "cos"
        case mask = "comask"

        var maximumSize: Int { (self == .settings ? 16 : 64) * 1024 * 1024 }
    }

    /// Validates and extracts the RAW and the selected version of its adjustments.
    public func unpackEIP(at url: URL, destinationFolder: URL) throws -> URL {
        let staging = try extractValidatedArchiveToTemporaryDirectory(url)
        defer { try? fileManager.removeItem(at: staging) }

        let layout = try EIPPackageLayout.read(from: staging)
        let raw = try original(in: staging, layout: layout)
        let outputName = raw.deletingPathExtension().lastPathComponent == "0" && layout != nil
            ? url.deletingPathExtension().appendingPathExtension(raw.pathExtension).lastPathComponent
            : raw.lastPathComponent
        let output = destinationFolder.appendingPathComponent(outputName)
        var copies: [(source: URL, destination: URL)] = []
        if let layout {
            copies.append((raw, output))
            let baseName = output.deletingPathExtension().lastPathComponent
            if let settings = layout.settingsPath {
                copies.append((try member(settings, in: staging), destinationFolder.appendingPathComponent("\(baseName).cos")))
            }
            if let mask = layout.maskPath {
                copies.append((try member(mask, in: staging), destinationFolder.appendingPathComponent("\(baseName).comask")))
            }
            for lcc in layout.lccs {
                try validateMemberName(lcc.id)
                let name = lcc.id.lowercased().hasSuffix(".lcc") ? lcc.id : "\(lcc.id).lcc"
                copies.append((try member(lcc.path, in: staging), destinationFolder.appendingPathComponent(name)))
            }
            for icc in layout.iccs {
                try validateMemberName(icc.id)
                copies.append((try member(icc.path, in: staging), destinationFolder.appendingPathComponent(icc.id)))
            }
        } else {
            // Previous OpenC1 packages exposed their extraction tree directly.
            copies = try fileManager.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                .map { ($0, destinationFolder.appendingPathComponent($0.lastPathComponent)) }
        }

        var destinations = Set<String>()
        for copy in copies {
            let path = copy.destination.path
            guard destinations.insert(path.lowercased()).inserted,
                  !fileManager.fileExists(atPath: path) else {
                throw EIPError.fileOperation("An extracted file already exists at \(path)")
            }
        }
        var written: [URL] = []
        do {
            try fileManager.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
            for copy in copies {
                try fileManager.copyItem(at: copy.source, to: copy.destination)
                written.append(copy.destination)
            }
        } catch {
            for file in written.reversed() { try? fileManager.removeItem(at: file) }
            throw EIPError.fileOperation("Unable to copy extracted EIP contents: \(error.localizedDescription)")
        }
        return layout == nil ? destinationFolder.appendingPathComponent(relativePath(of: raw, within: staging)) : output
    }

    /// Updates the active settings manifest while preserving the original and the other package members.
    public func updateSettings(in eipURL: URL, newSettingsURL: URL) throws {
        try validateInputFile(newSettingsURL, expectedExtensions: ["cos"], role: "settings")
        let staging = try extractValidatedArchiveToTemporaryDirectory(eipURL)
        defer { try? fileManager.removeItem(at: staging) }
        let layout = try EIPPackageLayout.read(from: staging)
        let raw = try original(in: staging, layout: layout)

        if let layout {
            let currentManifest = staging.appendingPathComponent(EIPPackageLayout.currentManifestName)
            let path: String
            let target: URL
            if fileManager.fileExists(atPath: currentManifest.path), let existing = layout.settingsPath {
                path = existing
                target = try member(path, in: staging)
            } else {
                path = EIPPackageLayout.settingsPath(for: layout.rawPath)
                target = staging.appendingPathComponent(path)
            }
            try writeSettings(newSettingsURL, at: target)
            try EIPPackageLayout(
                rawPath: layout.rawPath, settingsPath: path, maskPath: layout.maskPath,
                lccs: layout.lccs, iccs: layout.iccs
            ).writeSettingsManifest(to: staging)
        } else {
            let settings = try files(in: staging, matchingExtensions: ["cos"])
            guard settings.count <= 1 else { throw EIPError.invalidArchive("Archive contains multiple .cos settings files") }
            let target = settings.first ?? staging.appendingPathComponent(newSettingsURL.lastPathComponent)
            try writeSettings(newSettingsURL, at: target)
            let iccs = try files(in: staging, matchingExtensions: ["icc", "icm"])
            try writeLegacyManifest(
                rawPath: relativePath(of: raw, within: staging),
                settingsPath: relativePath(of: target, within: staging),
                iccPaths: iccs.map { relativePath(of: $0, within: staging) }.sorted(), in: staging
            )
        }
        try archiveDirectory(staging, replacing: eipURL)
    }

    private func writeSettings(_ source: URL, at target: URL) throws {
        try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
        try copyInput(source, to: target, role: "settings")
    }

    private func original(in directory: URL, layout: EIPPackageLayout?) throws -> URL {
        if let layout {
            let raw = try member(layout.rawPath, in: directory)
            guard Self.rawExtensions.contains(raw.pathExtension.lowercased()) else {
                throw EIPError.invalidArchive("EIP manifest does not describe a supported RAW file")
            }
            return raw
        }
        let files = try files(in: directory, matchingExtensions: Self.rawExtensions)
        guard files.count == 1, let raw = files.first else {
            throw EIPError.invalidArchive(files.isEmpty
                ? "Archive does not contain a supported RAW file" : "Archive contains more than one RAW file")
        }
        return raw
    }

    private func member(_ path: String, in directory: URL) throws -> URL {
        try validateArchiveEntry(path)
        guard !path.contains("\\") else { throw EIPError.unsafeArchiveEntry(path) }
        let url = directory.appendingPathComponent(path)
        guard fileManager.isRegularFile(at: url) else { throw EIPError.invalidArchive("Missing package member \(path)") }
        return url
    }

    private func validateMemberName(_ name: String) throws {
        try validateArchiveEntry(name)
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.contains("\0") else {
            throw EIPError.unsafeArchiveEntry(name)
        }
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
            try removeNativePadding(in: stagingURL, archiveURL: archiveURL)
            return stagingURL
        } catch {
            try? fileManager.removeItem(at: stagingURL)
            throw error
        }
    }

    private func removeNativePadding(in directory: URL, archiveURL: URL) throws {
        let entries = try EIPZIPDirectory(url: archiveURL).entries
        let padded = entries.filter { $0.logicalSize != nil }
        // The native writer includes length metadata for the baseline manifest.
        // Standard ZIP extra fields on legacy packages have no such meaning.
        guard padded.contains(where: { $0.path == "manifest.xml" }) else { return }
        for entry in padded {
            let ext = (entry.path as NSString).pathExtension.lowercased()
            let isManifest = !entry.path.contains("/") && entry.path.hasPrefix("manifest") && ext == "xml"
            guard isManifest || ext == "cos" || ext == "comask", let size = entry.logicalSize else { continue }
            let target = try member(entry.path, in: directory)
            let file = try FileHandle(forWritingTo: target)
            defer { try? file.close() }
            guard try file.seekToEnd() >= size else {
                throw EIPError.invalidArchive("Invalid logical length for package member \(entry.path)")
            }
            try file.truncate(atOffset: size)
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
        try writeArchive(replacing: outputURL) { archive in
            // The native mask loader reads the archive at the member's file
            // offset. Stored entries keep that range equal to the mask bytes.
            try runTool(Self.zipURL, arguments: ["-q", "-0", "-X", "-r", "-D", archive.path, "."], directory: directoryURL)
        }
    }

    func copyPackage(at source: URL, to outputURL: URL) throws {
        guard isEIP(at: source) else { throw EIPError.invalidArchive("File is not an .eip ZIP archive: \(source.path)") }
        guard source.standardizedFileURL != outputURL.standardizedFileURL else { return }
        try writeArchive(replacing: outputURL) { archive in
            try copyInput(source, to: archive, role: "EIP")
        }
    }

    func exportPackage(at source: URL, to outputURL: URL, settings: Data, mask: Data?, lcc: LCCAdjustment? = nil) throws {
        guard source.standardizedFileURL != outputURL.standardizedFileURL else {
            throw EIPError.invalidInput("The exported EIP must use a separate path from its source")
        }
        var replacements: [AdjustmentKind: Data] = [.settings: settings]
        replacements[.mask] = mask
        try writeArchive(replacing: outputURL) { archive in
            guard fileManager.createFile(atPath: archive.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw EIPError.fileOperation("Unable to reserve the exported EIP")
            }
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: archive)
            defer { try? output.close() }
            try stageAdjustments(replacements, lcc: lcc, from: input, into: output)
            try output.synchronize()
        }
    }

    private func writeArchive(replacing outputURL: URL, create: (URL) throws -> Void) throws {
        let outputDirectory = outputURL.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        } catch {
            throw EIPError.fileOperation("Unable to create EIP output directory: \(error.localizedDescription)")
        }

        let temporaryArchiveURL = outputDirectory
            .appendingPathComponent(".\(outputURL.lastPathComponent).\(UUID().uuidString).tmp")
        defer { try? fileManager.removeItem(at: temporaryArchiveURL) }

        try create(temporaryArchiveURL)
        guard hasZIPSignature(at: temporaryArchiveURL) else {
            throw EIPError.invalidArchive("The resulting file is not a ZIP archive")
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

    private func writeLegacyManifest(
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
    private func runTool(_ executableURL: URL, arguments: [String], directory: URL? = nil) throws -> String {
        guard fileManager.isExecutableFile(atPath: executableURL.path) else {
            throw EIPError.toolUnavailable(executableURL.path)
        }

        let process = Process()
        let outputPipe = Pipe()
        process.executableURL = executableURL
        process.arguments = arguments
        process.currentDirectoryURL = directory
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
            try fileManager.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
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
        let profileFiles = sidecars.filter { ["icc", "icm"].contains($0.pathExtension.lowercased()) }
        let masks = sidecars.filter { $0.pathExtension.lowercased() == "comask" }
        let lccs = sidecars.filter { $0.pathExtension.lowercased() == "lcc" }
        guard settingsFiles.count <= 1, profileFiles.count <= 1, masks.count <= 1 else {
            throw EIPError.invalidInput("Provide one settings file, camera profile and mask archive per original")
        }
        let unsupported = sidecars.filter {
            !["cos", "icc", "icm", "comask", "lcc"].contains($0.pathExtension.lowercased())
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
            maskURL: masks.first,
            lccURLs: lccs,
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
