import Darwin
import Foundation

/// A snapshot of a descriptor-bound publication. Only the application's private
/// recovery store supplies these records. Documents never supply recovery paths.
package struct AdjustmentPublication: Codable {
    struct Identity: Codable, Equatable {
        let device: dev_t
        let inode: ino_t

        init(_ value: stat) {
            device = value.st_dev
            inode = value.st_ino
        }
    }

    private struct Version: Codable, Equatable {
        let identity: Identity
        let size: off_t
        let seconds: Int
        let nanoseconds: Int

        init(_ value: stat) {
            identity = Identity(value)
            size = value.st_size
            seconds = value.st_mtimespec.tv_sec
            nanoseconds = value.st_mtimespec.tv_nsec
        }
    }

    private let folder: String
    private let parent: Identity
    private let target: String
    private let stage: String
    private let old: Version?
    private let new: Version

    package init(directory: Int32, name: String, stage: String, original: stat?, replacement: stat) throws {
        var info = stat()
        guard fstat(directory, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            throw adjustmentRecoveryError("Cannot identify the adjustment directory.")
        }
        folder = try Self.path(directory)
        parent = Identity(info)
        target = name
        self.stage = stage
        old = original.map(Version.init)
        new = Version(replacement)
        guard old?.identity != new.identity, Self.valid(name), Self.valid(stage),
              name != stage, stage.hasPrefix(".mask-"), stage.hasSuffix(".stage") else {
            throw adjustmentRecoveryError("Invalid adjustment publication.")
        }
        // A durable journal must not point at a stage that exists only in memory.
        guard fsync(directory) == 0 else { throw adjustmentRecoveryError("Cannot synchronize staged adjustments.") }
    }

    static func path(_ descriptor: Int32) throws -> String {
        var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &bytes) == 0, let path = String(validatingUTF8: bytes),
              path.hasPrefix("/") else { throw adjustmentRecoveryError("Cannot locate an adjustment file.") }
        return path
    }

    private static func valid(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.utf8.contains(0)
    }

    private func version(_ name: String, in directory: Int32) throws -> Version? {
        var info = stat()
        guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return nil }
            throw adjustmentRecoveryError("Cannot inspect the adjustment file \(name).")
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw adjustmentRecoveryError("Unsafe adjustment file \(name).") }
        return Version(info)
    }

    /// Check every file in the transaction before changing any. Check again
    /// immediately before a rename. A second crash can leave a completed
    /// rollback with its stage still present, or a completed cleanup.
    func recover(committed: Bool, checkOnly: Bool) throws {
        guard Self.valid(target), Self.valid(stage), target != stage,
              stage.hasPrefix(".mask-"), stage.hasSuffix(".stage") else { throw adjustmentRecoveryError("Invalid stage.") }
        let directory = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard directory >= 0 else { throw adjustmentRecoveryError("The adjustment directory is unavailable at \(folder).") }
        defer { close(directory) }
        var info = stat()
        guard fstat(directory, &info) == 0, Identity(info) == parent else {
            throw adjustmentRecoveryError("The adjustment directory was replaced at \(folder).")
        }
        let current = try version(target, in: directory)
        let backup = try version(stage, in: directory)
        let conflict = adjustmentRecoveryError("The adjustment or its backup was changed outside OpenC1. Keep both files in \(folder) for recovery of \(target).")
        if committed {
            guard current == new, backup == nil || backup == old else { throw conflict }
        } else if current == old {
            guard backup == new || backup == nil else { throw conflict }
        } else {
            guard current == new, backup == old else { throw conflict }
            if checkOnly { return }
            if old != nil {
                guard renameatx_np(directory, stage, directory, target, UInt32(RENAME_SWAP)) == 0,
                      try version(target, in: directory) == old, try version(stage, in: directory) == new else {
                    throw conflict
                }
            } else {
                guard unlinkat(directory, target, 0) == 0 else { throw conflict }
            }
        }
        if checkOnly { return }
        if let leftover = try version(stage, in: directory) {
            guard leftover == (committed ? old : new), unlinkat(directory, stage, 0) == 0 else { throw conflict }
        }
        guard fsync(directory) == 0 else { throw adjustmentRecoveryError("Cannot synchronize recovered adjustments.") }
    }
}

func adjustmentRecoveryError(_ description: String) -> NSError {
    NSError(domain: "AdjustmentRecovery", code: 1, userInfo: [NSLocalizedDescriptionKey: description])
}
