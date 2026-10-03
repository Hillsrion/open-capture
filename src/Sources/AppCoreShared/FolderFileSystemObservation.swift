import Darwin
import Foundation

/// Mirrors MOFolderCollection's kernel vnode event, with coalesced sync on the model/UI queue.
final class FolderFileSystemObservation {
    private var source: DispatchSourceFileSystemObject?
    private var pendingSync: DispatchWorkItem?
    private var generation = UUID()
    private let onChange: () -> Void
    var isActive: Bool { source != nil }

    init(url: URL, onChange: @escaping () -> Void) throws {
        self.onChange = onChange
        guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw POSIXError(.ENOTDIR)
        }
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .delete, .rename, .attrib, .link, .revoke], queue: .main
        )
        source.setEventHandler { [weak self] in self?.handleEvent() }
        source.setCancelHandler { close(descriptor) }
        self.source = source
        source.resume()
    }

    deinit { stop() }

    func stop() {
        generation = UUID()
        pendingSync?.cancel()
        pendingSync = nil
        source?.cancel()
        source = nil
    }

    private func handleEvent() {
        guard let source else { return }
        if !source.data.intersection([.delete, .rename, .revoke]).isEmpty {
            stop()
            onChange()
            return
        }
        pendingSync?.cancel()
        generation = UUID()
        let expectedGeneration = generation
        let sync = DispatchWorkItem { [weak self] in
            guard let self, self.source != nil, self.generation == expectedGeneration else { return }
            self.pendingSync = nil
            self.onChange()
        }
        pendingSync = sync
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: sync)
    }
}
