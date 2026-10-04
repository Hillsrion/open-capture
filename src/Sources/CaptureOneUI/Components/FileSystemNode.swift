import SwiftUI
import AppCoreShared
import DataCore
import Foundation

/// Reconstructed hierarchical file system node for System Folders.
public class FileSystemNode: ObservableObject, Identifiable {
    public let id: String
    @Published public private(set) var path: String
    @Published public private(set) var name: String
    
    @Published public var children: [FileSystemNode]? = nil
    @Published public var isExpanded: Bool = false {
        didSet {
            guard isExpanded != oldValue else { return }
            if isExpanded {
                // Reopening a collapsed node must see changes made while its watch was off.
                reloadChildren()
                startMonitoring()
            } else {
                children?.forEach { $0.suspendMonitoring() }
                if !monitorsCollapsedChildren { stopMonitoring() }
            }
        }
    }
    
    public var isLoaded: Bool { children != nil }
    public var isExpandable: Bool { children?.isEmpty != true }
    
    private var fileDescriptor: CInt = -1
    private var source: DispatchSourceFileSystemObject?
    private var scanGeneration = UUID()
    private var monitorsCollapsedChildren = false
    
    public init(path: String) {
        self.id = path
        self.path = path
        self.name = (path as NSString).lastPathComponent
    }
    
    deinit {
        stopMonitoring()
    }
    
    public func loadChildren() {
        guard !isLoaded else { return }
        reloadChildren()
    }

    /// The native directory index observes visible rows even when collapsed: an empty
    /// directory must acquire its disclosure arrow when another process creates a child.
    public func observeChildren() {
        monitorsCollapsedChildren = true
        reloadChildren()
        startMonitoring()
    }

    /// Hidden descendants retain expansion/identity, but do not keep directory watches alive.
    public func suspendMonitoring() {
        stopMonitoring()
        children?.forEach { $0.suspendMonitoring() }
    }

    public func resumeMonitoring() {
        guard isExpanded || monitorsCollapsedChildren else { return }
        reloadChildren()
        startMonitoring()
        if isExpanded { children?.forEach { $0.resumeMonitoring() } }
    }

    public func relocateFolderPaths(_ relocation: FolderPathRelocation) {
        if let updated = relocation.relocate(URL(fileURLWithPath: path)), updated.path != path {
            let wasMonitoring = source != nil
            stopMonitoring()
            path = updated.path
            name = updated.lastPathComponent
            if wasMonitoring { startMonitoring() }
        }
        children?.forEach { $0.relocateFolderPaths(relocation) }
    }

    public func revealCreatedFolder(_ folder: URL) {
        let prefix = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        let components = folder.standardizedFileURL.pathComponents
        guard components.starts(with: prefix), components.count > prefix.count else { return }
        isExpanded = true
        let childPath = URL(fileURLWithPath: path).appendingPathComponent(components[prefix.count]).path
        let child = children?.first { $0.path == childPath } ?? FileSystemNode(path: childPath)
        if !(children?.contains { $0 === child } ?? false) {
            children = ((children ?? []) + [child]).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        if components.count > prefix.count + 1 { child.revealCreatedFolder(folder) }
        reloadChildren()
    }
    
    private func reloadChildren() {
        let scannedPath = path
        let generation = UUID()
        scanGeneration = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let fileManager = FileManager.default
                let contents = try fileManager.contentsOfDirectory(atPath: scannedPath)
                
                var newPaths = Set<String>()
                for item in contents {
                    let fullPath = (scannedPath as NSString).appendingPathComponent(item)
                    var isDir: ObjCBool = false
                    if fileManager.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue {
                        // Ignore hidden folders
                        if !item.hasPrefix(".") {
                            newPaths.insert(fullPath)
                        }
                    }
                }
                
                DispatchQueue.main.async {
                    guard self.path == scannedPath, self.scanGeneration == generation else { return }
                    var currentChildren = self.children ?? []
                    
                    // Remove children that no longer exist
                    currentChildren.removeAll { !newPaths.contains($0.path) }
                    
                    // Find children that need to be added
                    let existingPaths = Set(currentChildren.map { $0.path })
                    let pathsToAdd = newPaths.subtracting(existingPaths)
                    
                    for pathToAdd in pathsToAdd {
                        currentChildren.append(FileSystemNode(path: pathToAdd))
                    }
                    
                    // Sort children
                    currentChildren.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                    
                    self.children = currentChildren
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.path == scannedPath, self.scanGeneration == generation else { return }
                    if self.children == nil {
                        self.children = []
                    }
                }
            }
        }
    }
    
    private func startMonitoring() {
        guard source == nil else { return }
        
        fileDescriptor = open(path, O_EVTONLY)
        guard fileDescriptor != -1 else { return }
        
        let descriptor = fileDescriptor
        let queue = DispatchQueue.main
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fileDescriptor, eventMask: .write, queue: queue)
        
        source?.setEventHandler { [weak self] in
            self?.reloadChildren()
        }
        
        source?.setCancelHandler {
            close(descriptor)
        }
        
        source?.resume()
    }
    
    private func stopMonitoring() {
        source?.cancel()
        source = nil
        fileDescriptor = -1
    }
}
