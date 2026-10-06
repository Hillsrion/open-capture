import Darwin
import Foundation

/// One reversible, descriptor-bound mask publication. The database owns the commit
/// boundary; copy-on-write roots keep old SQL bindings valid even across a crash.
final class NativeMaskFileUpdate {
    let originalBytes: Data?
    private let directory: Int32
    private let name: String
    private let temporaryName = ".mask-\(UUID().uuidString).stage"
    private var original: stat?
    private var temporary: stat?
    private var published = false
    private var committed = false

    init(location: PersistedMaskLoader.Location) throws {
        let parts = location.relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, !location.relativePath.contains("\0"),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              location.rootURL.isFileURL, location.rootURL.path.hasPrefix("/") else {
            throw Self.failure("Invalid native mask destination.")
        }
        // Resolve intentional root aliases (/var on macOS), then bind all newly
        // created/native child directories with NOFOLLOW rather than following links.
        guard let canonical = realpath(location.rootURL.path, nil) else { throw Self.posix("Cannot resolve mask root") }
        defer { free(canonical) }
        var folder = open(canonical, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { throw Self.posix("Cannot open mask root") }
        do {
            for part in parts.dropLast() {
                if mkdirat(folder, part, 0o755) != 0 && errno != EEXIST { throw Self.posix("Cannot create mask directory") }
                let next = openat(folder, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { throw Self.posix("Unsafe or inaccessible mask directory") }
                close(folder); folder = next
            }
            name = parts.last!
            let descriptor = openat(folder, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
            if descriptor < 0 {
                guard errno == ENOENT else { throw Self.posix("Cannot read native mask") }
                original = nil; originalBytes = nil
            } else {
                defer { close(descriptor) }
                let before = try Self.info(descriptor)
                guard before.st_mode & S_IFMT == S_IFREG, before.st_size >= 0, before.st_size <= 64 * 1024 * 1024 else {
                    throw Self.failure("Native mask is not a bounded regular file.")
                }
                var bytes = Data(), buffer = [UInt8](repeating: 0, count: 1024 * 1024)
                while true {
                    let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
                    if count < 0 { if errno == EINTR { continue }; throw Self.posix("Cannot read native mask") }
                    if count == 0 { break }
                    guard bytes.count + count <= 64 * 1024 * 1024 else { throw Self.failure("Native mask exceeds the read limit.") }
                    bytes.append(contentsOf: buffer.prefix(count))
                }
                guard Self.same(before, try Self.info(descriptor)), bytes.count == before.st_size else {
                    throw Self.failure("Native mask changed while it was read.")
                }
                original = before; originalBytes = bytes
            }
            directory = folder
        } catch { close(folder); throw error }
    }

    deinit {
        if !published || committed { removeTemporaryIfOwned() }
        close(directory)
    }

    func stage(_ bytes: Data) throws {
        guard temporary == nil, !published else { throw Self.failure("Mask update was already staged.") }
        guard bytes.count <= 64 * 1024 * 1024 else {
            throw Self.failure("Native mask exceeds the application's archive read limit.")
        }
        if let original, original.st_mode & 0o222 == 0 { throw Self.failure("Native mask is read-only.") }
        let descriptor = openat(directory, temporaryName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw Self.posix("Cannot reserve mask staging file") }
        defer { temporary = try? Self.info(descriptor); close(descriptor) }
        temporary = try Self.info(descriptor)
        try bytes.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if count < 0 { if errno == EINTR { continue }; throw Self.posix("Cannot write native mask") }
                guard count > 0 else { throw Self.failure("Native mask write made no progress.") }
                offset += count
            }
        }
        if let original {
            let source = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard source >= 0 else { throw Self.posix("Cannot preserve native mask metadata") }
            defer { close(source) }
            guard Self.same(original, try Self.info(source)),
                  fcopyfile(source, descriptor, nil, copyfile_flags_t(COPYFILE_XATTR | COPYFILE_ACL)) == 0,
                  fchmod(descriptor, original.st_mode & 0o777) == 0 else {
                throw Self.failure("Native mask changed or its metadata could not be preserved.")
            }
        }
        guard fsync(descriptor) == 0 else { throw Self.posix("Cannot finish native mask staging") }
        temporary = try Self.info(descriptor)
    }

    func publish() throws {
        guard let staged = temporary, !published else { throw Self.failure("Native mask was not staged.") }
        guard Self.same(staged, try at(temporaryName)) else { throw Self.failure("Mask staging file changed.") }
        if let original {
            guard Self.same(original, try at(name)) else { throw Self.failure("Native mask changed before publication.") }
            guard renameatx_np(directory, temporaryName, directory, name, UInt32(RENAME_SWAP)) == 0 else {
                throw Self.posix("Cannot replace native mask")
            }
            published = true
            let displaced = try at(temporaryName)
            // A concurrent replacement between preflight and SWAP must be restored,
            // not overwritten/deleted. Renaming can change ctime, hence inode/mtime here.
            if !Self.sameContentIdentity(original, displaced) {
                self.original = displaced
                try rollback()
                throw Self.failure("Native mask changed during publication.")
            }
            self.original = displaced
        } else {
            guard renameatx_np(directory, temporaryName, directory, name, UInt32(RENAME_EXCL)) == 0 else {
                throw Self.posix("Cannot publish new native mask")
            }
            published = true
        }
        temporary = try at(name)
        guard fsync(directory) == 0 else { throw Self.posix("Cannot sync native mask directory") }
    }

    func rollback() throws {
        guard published, !committed, let expected = temporary else { return }
        guard Self.sameContentIdentity(expected, try at(name)) else {
            throw Self.failure("Cannot roll back an externally changed native mask; retained old file requires recovery.")
        }
        if let original {
            guard Self.sameContentIdentity(original, try at(temporaryName)) else {
                throw Self.failure("Cannot roll back an externally changed mask backup.")
            }
            guard renameatx_np(directory, temporaryName, directory, name, UInt32(RENAME_SWAP)) == 0 else {
                throw Self.posix("Cannot restore original native mask")
            }
        } else {
            guard unlinkat(directory, name, 0) == 0 else { throw Self.posix("Cannot remove uncommitted native mask") }
        }
        published = false
        removeTemporaryIfOwned()
        guard fsync(directory) == 0 else { throw Self.posix("Cannot sync restored mask directory") }
    }

    func finish() {
        committed = true
        // A failed backup cleanup is harmless to committed SQL/coverage. Never undo
        // an already committed database because cleanup could not remove a file.
        removeTemporaryIfOwned()
        _ = fsync(directory)
    }

    private func removeTemporaryIfOwned() {
        let expected = published && committed ? original : temporary
        guard let expected, let actual = try? at(temporaryName), Self.sameContentIdentity(expected, actual) else { return }
        _ = unlinkat(directory, temporaryName, 0)
    }

    private func at(_ component: String) throws -> stat {
        let descriptor = openat(directory, component, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw Self.posix("Cannot inspect mask file") }
        defer { close(descriptor) }
        return try Self.info(descriptor)
    }

    private static func info(_ descriptor: Int32) throws -> stat {
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw Self.failure("Mask file is not a regular file.")
        }
        return info
    }

    private static func sameContentIdentity(_ left: stat, _ right: stat) -> Bool {
        left.st_dev == right.st_dev && left.st_ino == right.st_ino && left.st_size == right.st_size
            && left.st_mtimespec.tv_sec == right.st_mtimespec.tv_sec && left.st_mtimespec.tv_nsec == right.st_mtimespec.tv_nsec
    }
    private static func same(_ left: stat, _ right: stat) -> Bool {
        sameContentIdentity(left, right) && left.st_ctimespec.tv_sec == right.st_ctimespec.tv_sec
            && left.st_ctimespec.tv_nsec == right.st_ctimespec.tv_nsec
    }
    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NativeMaskPersistence", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    private static func posix(_ message: String) -> NSError {
        let code = errno
        return NSError(domain: "NativeMaskPersistence", code: Int(code),
                       userInfo: [NSLocalizedDescriptionKey: "\(message): \(String(cString: strerror(code)))"])
    }
}
