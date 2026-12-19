import Darwin
import Foundation

/// Descriptor-bound copying for private catalog staging. Never opens a source for writing.
enum CatalogExportFileIO {
    struct Identity {
        let url: URL
        let information: stat

        func verify() throws {
            let descriptor = try CatalogExportFileIO.openSource(url)
            defer { close(descriptor) }
            guard CatalogExportFileIO.matches(information, try CatalogExportFileIO.information(descriptor)) else {
                throw CatalogExportFileIO.failure("An export source changed while the catalog was being prepared: \(url.path)")
            }
        }
    }

    static func inspect(_ url: URL) throws -> Identity {
        let descriptor = try openSource(url)
        defer { close(descriptor) }
        return Identity(url: url, information: try information(descriptor))
    }

    static func copy(_ source: URL, to destination: URL, cancelled: () -> Bool,
                     transform: ((Data) throws -> Data)? = nil) throws -> Identity {
        try checkCancellation(cancelled)
        let input = try openSource(source)
        defer { close(input) }
        let before = try information(input)
        let output = open(destination.path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard output >= 0 else { throw posix("Cannot reserve an exported file", destination) }
        defer { close(output) }
        var buffer = [UInt8](repeating: 0, count: 1024 * 1024)
        var total: Int64 = 0
        while true {
            try checkCancellation(cancelled)
            let count = buffer.withUnsafeMutableBytes { Darwin.read(input, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                throw posix("Cannot read an export source", source)
            }
            if count == 0 { break }
            total += Int64(count)
            try buffer.withUnsafeBytes { bytes in
                var offset = 0
                while offset < count {
                    let written = Darwin.write(output, bytes.baseAddress!.advanced(by: offset), count - offset)
                    if written < 0 {
                        if errno == EINTR { continue }
                        throw posix("Cannot write an exported file", destination)
                    }
                    guard written > 0 else { throw failure("An exported file could not be written.") }
                    offset += written
                }
            }
        }
        guard total == before.st_size, matches(before, try information(input)) else {
            throw failure("An export source changed during copying: \(source.path)")
        }
        if let transform {
            // Keep the owned destination descriptor open while decoding/rewriting. No
            // pathname reopen can follow a replaced staged file, and read-only source
            // permissions are applied only AFTER the derived mask has been written.
            guard lseek(output, 0, SEEK_SET) == 0 else { throw posix("Cannot read the copied mask", destination) }
            var data = Data()
            while true {
                try checkCancellation(cancelled)
                let count = buffer.withUnsafeMutableBytes { Darwin.read(output, $0.baseAddress, $0.count) }
                if count < 0 {
                    if errno == EINTR { continue }
                    throw posix("Cannot read the copied mask", destination)
                }
                if count == 0 { break }
                data.append(contentsOf: buffer.prefix(count))
            }
            guard Int64(data.count) == total else { throw failure("A copied mask changed before native cloning.") }
            let transformed = try transform(data)
            try checkCancellation(cancelled)
            guard lseek(output, 0, SEEK_SET) == 0, ftruncate(output, 0) == 0 else {
                throw posix("Cannot prepare the cloned mask", destination)
            }
            try transformed.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    try checkCancellation(cancelled)
                    let count = Darwin.write(output, bytes.baseAddress!.advanced(by: offset), min(bytes.count - offset, buffer.count))
                    if count < 0 {
                        if errno == EINTR { continue }
                        throw posix("Cannot write the cloned mask", destination)
                    }
                    guard count > 0 else { throw failure("A cloned mask could not be written.") }
                    offset += count
                }
            }
        }
        // Native NSFileManager copy retains extended metadata too (ICC/resource forks,
        // Finder information and ACLs). Never hard-link originals or auxiliaries.
        guard fcopyfile(input, output, nil, copyfile_flags_t(COPYFILE_XATTR | COPYFILE_ACL)) == 0 else {
            throw posix("Cannot preserve exported file metadata", destination)
        }
        guard fchmod(output, before.st_mode & 0o777) == 0 else { throw posix("Cannot preserve exported permissions", destination) }
        var dates = [before.st_atimespec, before.st_mtimespec]
        guard futimens(output, &dates) == 0, fsync(output) == 0 else {
            throw posix("Cannot finish an exported file", destination)
        }
        let identity = Identity(url: source, information: before)
        try identity.verify()
        return identity
    }

    static func checkCancellation(_ cancelled: () -> Bool) throws {
        if cancelled() { throw CancellationError() }
    }

    static func readProfile(_ url: URL, limit: Int) throws -> Data {
        let descriptor = try openSource(url)
        defer { close(descriptor) }
        let before = try information(descriptor)
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        let bytes = try PersistedMaskLoader.read(handle, limit: limit)
        guard bytes.count == before.st_size, matches(before, try information(descriptor)) else {
            throw failure("A profile was modified during the read.")
        }
        return bytes
    }

    private static func openSource(_ url: URL) throws -> Int32 {
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.contains("\0") else {
            throw failure("An export source must be an absolute local file.")
        }
        // Permit intentional ancestor aliases such as macOS /var, but never follow the file
        // itself. Walking the resolved directory with openat binds each component before use.
        let parent = try canonicalDirectory(url.deletingLastPathComponent())
        var directory = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard directory >= 0 else { throw posix("Cannot inspect an export source", url) }
        for component in parent.pathComponents.dropFirst() {
            let next = openat(directory, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(directory)
            guard next >= 0 else { throw posix("Cannot inspect an export source directory", url) }
            directory = next
        }
        let descriptor = openat(directory, url.lastPathComponent, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        close(directory)
        guard descriptor >= 0 else { throw posix("Cannot open an export source", url) }
        do {
            let info = try information(descriptor)
            guard info.st_mode & S_IFMT == S_IFREG else { throw failure("An export source is not a regular file: \(url.path)") }
        } catch {
            close(descriptor)
            throw error
        }
        return descriptor
    }

    private static func information(_ descriptor: Int32) throws -> stat {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw posix("Cannot inspect an open export source", nil) }
        return info
    }

    private static func matches(_ left: stat, _ right: stat) -> Bool {
        left.st_dev == right.st_dev && left.st_ino == right.st_ino && left.st_size == right.st_size
            && left.st_mtimespec.tv_sec == right.st_mtimespec.tv_sec
            && left.st_mtimespec.tv_nsec == right.st_mtimespec.tv_nsec
            && left.st_ctimespec.tv_sec == right.st_ctimespec.tv_sec
            && left.st_ctimespec.tv_nsec == right.st_ctimespec.tv_nsec
    }

    static func failure(_ message: String) -> NSError {
        NSError(domain: "CatalogExportPackage", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    static func canonicalDirectory(_ url: URL) throws -> URL {
        // Foundation deliberately contracts /private/var back to /var on macOS. realpath
        // retains the physical spelling required for an O_NOFOLLOW directory walk.
        guard let path = realpath(url.path, nil) else { throw posix("Cannot resolve an export directory", url) }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    /// Cleanup stays anchored to the originally opened destination, even if its path moves.
    /// Never delete a replacement workspace or follow symlinked entries during cleanup.
    static func removeWorkspace(name: String, parent: Int32, owned: stat) {
        let descriptor = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        guard let current = try? information(descriptor), current.st_dev == owned.st_dev,
              current.st_ino == owned.st_ino else { return }
        removeContents(descriptor)
        var bound = stat()
        if fstatat(parent, name, &bound, AT_SYMLINK_NOFOLLOW) == 0,
           bound.st_dev == owned.st_dev, bound.st_ino == owned.st_ino {
            unlinkat(parent, name, AT_REMOVEDIR)
        }
    }

    private static func removeContents(_ descriptor: Int32) {
        let iterator = dup(descriptor)
        guard iterator >= 0 else { return }
        guard let directory = fdopendir(iterator) else { close(iterator); return }
        defer { closedir(directory) }
        while let pointer = readdir(directory) {
            var entry = pointer.pointee
            let capacity = MemoryLayout.size(ofValue: entry.d_name)
            let name = withUnsafePointer(to: &entry.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: capacity) { String(cString: $0) }
            }
            guard name != ".", name != ".." else { continue }
            var info = stat()
            guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            if info.st_mode & S_IFMT == S_IFDIR {
                let child = openat(descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard child >= 0 else { continue }
                if let current = try? information(child), current.st_dev == info.st_dev, current.st_ino == info.st_ino {
                    removeContents(child)
                    var after = stat()
                    if fstatat(descriptor, name, &after, AT_SYMLINK_NOFOLLOW) == 0,
                       after.st_dev == info.st_dev, after.st_ino == info.st_ino { unlinkat(descriptor, name, AT_REMOVEDIR) }
                }
                close(child)
            } else { unlinkat(descriptor, name, 0) }
        }
    }

    static func posix(_ message: String, _ url: URL?) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [
            NSLocalizedDescriptionKey: message + (url.map { ": \($0.path)" } ?? "")
        ])
    }
}
