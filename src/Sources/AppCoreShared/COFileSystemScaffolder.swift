import Darwin
import DataCore
import Foundation

/// Prepare a complete session on the target volume before making its name visible.
public final class COFileSystemScaffolder {
    public init() {}

    public struct Folders {
        public var capture = "Capture"
        public var selects = "Selects"
        public var output = "Output"
        public var trash = "Trash"

        public init() {}

        var paths: [String] { [capture, selects, output, trash] }
    }

    @discardableResult
    public func createSessionScaffold(at rootURL: URL, sessionName: String, subfolders: [String],
                                      roles: Folders = Folders(), autoFavorite: Bool = false) throws -> URL {
        let files = FileManager.default
        guard rootURL.isFileURL, Self.validName(sessionName) else {
            throw Self.invalid("Choose a session name without a slash and a local destination.")
        }
        let paths = Set(roles.paths + subfolders)
        for path in paths {
            guard !(path as NSString).isAbsolutePath,
                  path.components(separatedBy: "/").allSatisfy(Self.validName) else {
                throw Self.invalid("Use relative folder names without empty components, . or ..")
            }
        }
        let parent = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        let destination = parent.appendingPathComponent(sessionName, isDirectory: true)
        let wrapperName = sessionName + ".cosession"
        let staging = parent.appendingPathComponent(".OpenC1-\(UUID())", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        var published = false
        defer { if !published { try? files.removeItem(at: staging) } }

        for path in paths.sorted() {
            try files.createDirectory(at: staging.appendingPathComponent(path, isDirectory: true),
                                      withIntermediateDirectories: true)
        }
        // Reject colliding roles using the actual destination volume's name semantics.
        let identifiers = try roles.paths.map { path in
            try files.attributesOfItem(atPath: staging.appendingPathComponent(path).path)[.systemFileNumber] as? NSNumber
        }
        guard !identifiers.contains(nil), Set(identifiers).count == 4 else {
            throw Self.invalid("Choose four different session folders.")
        }
        let database = staging.appendingPathComponent(sessionName + ".cosessiondb")
        try DataCoreManager.initializeSession(at: database, capture: roles.capture, selects: roles.selects,
                                              output: roles.output, trash: roles.trash, autoFavorite: autoFavorite)
        try Data("Capture One Session: \(sessionName)".utf8)
            .write(to: staging.appendingPathComponent(wrapperName), options: .withoutOverwriting)
        guard renamex_np(staging.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            let code = errno
            if code == EEXIST || code == ENOTEMPTY {
                throw Self.invalid("A file or folder named “\(sessionName)” already exists. Choose a different name.")
            }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        published = true
        return destination.appendingPathComponent(wrapperName)
    }

    private static func validName(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            name != "." && name != ".." && !name.contains("/") && !name.utf8.contains(0)
    }

    private static func invalid(_ message: String) -> NSError {
        NSError(domain: "OpenC1.SessionCreation", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
