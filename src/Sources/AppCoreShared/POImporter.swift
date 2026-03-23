import Foundation
import DataCore
import ImageIO

/// Reconstructed central coordinator for image ingestion (CORE-007).
/// Based on disassembly of POImporter.
public class POImporter: ObservableObject {
    
    public enum ImportStatus {
        case idle
        case scanning
        case importing(progress: Float)
        case completed(importedCount: Int)
        case failed(error: Error)
    }
    
    @Published public private(set) var status: ImportStatus = .idle
    @Published public var discoveredURLs: [URL] = []
    @Published public private(set) var sourceURL: URL?
    @Published public var selectedURL: URL?
    
    private let scanner = ImportSourceScanner()
    @Published public var settings = ImportSettings()
    public let pickedState = ImporterPickedState()
    
    public init() {}
    
    /// Scans a source URL for supportable images.
    public func scanSource(url: URL) {
        status = .scanning
        sourceURL = url
        
        // In original, this is done on a background queue.
        DispatchQueue.global(qos: .userInitiated).async {
            let urls = self.scanner.scan(url: url, includeSubfolders: self.settings.includeSubfolders, settings: self.settings)
            
            DispatchQueue.main.async {
                self.discoveredURLs = urls
                self.pickedState.selectAll(urls)
                self.restoreSelection(from: urls)
                self.status = .idle
            }
        }
    }

    public func rescanSource() {
        guard let url = sourceURL else { return }
        scanSource(url: url)
    }

    public func select(_ url: URL?) {
        guard let url else {
            selectedURL = nil
            return
        }
        selectedURL = normalized(url)
    }
    
    /// Starts the import process for picked items.
    public func startImport() {
        let itemsToImport = pickedState.pickedURLs
        guard !itemsToImport.isEmpty else { return }
        
        status = .importing(progress: 0.0)
        
        DispatchQueue.global(qos: .utility).async {
            var importedCount = 0
            var processedCount = 0
            let total = Float(itemsToImport.count)
            
            let evaluator = TokenEvaluator()
            var sequence = 1
            
            for url in itemsToImport {
                // Reconstructed EIP Ingest (CORE-006)
                let isEIP = url.pathExtension.lowercased() == "eip"
                
                // Task 3: Implement file copying logic with token-based renaming and subfolders
                let baseName = url.deletingPathExtension().lastPathComponent
                let camera = self.extractCameraModel(from: url)
                
                let context = TokenEvaluator.Context(
                    imageName: baseName,
                    date: Date(),
                    sequence: sequence,
                    jobName: self.settings.metadata.jobName,
                    camera: camera
                )
                
                let subfolderPath = evaluator.evaluate(format: self.settings.destinationSubfolderTokens, context: context)
                let newFileName = evaluator.evaluate(format: self.settings.namingFormat, context: context)
                let finalExtension = isEIP ? "eip" : url.pathExtension
                let fullFileName = "\(newFileName).\(finalExtension)"
                
                var destinationURL: URL
                if self.settings.destinationFolderType == .insideCatalog {
                    // In real app, this resolves to the Catalog's "Adjustments" or "Originals" package folder
                    let catalogDir = FileManager.default.temporaryDirectory.appendingPathComponent("CaptureOne_Internal_Catalog")
                    destinationURL = catalogDir
                } else if self.settings.destinationFolderType == .currentLocation {
                    destinationURL = url.deletingLastPathComponent()
                } else {
                    destinationURL = URL(fileURLWithPath: self.settings.destinationCustomPath)
                }
                
                // Integrate subfolder
                if !subfolderPath.isEmpty {
                    destinationURL = destinationURL.appendingPathComponent(subfolderPath)
                }
                destinationURL = destinationURL.appendingPathComponent(fullFileName)
                
                var backupURL: URL?
                if self.settings.backupType == .customPath, !self.settings.backupCustomPath.isEmpty {
                    var backupRoot = URL(fileURLWithPath: self.settings.backupCustomPath)
                    if !subfolderPath.isEmpty {
                        backupRoot = backupRoot.appendingPathComponent(subfolderPath)
                    }
                    backupURL = backupRoot.appendingPathComponent(fullFileName)
                }
                
                do {
                    if FileManager.default.fileExists(atPath: destinationURL.path) {
                        switch self.settings.duplicateHandling {
                        case .skip:
                            print("[POImporter] Skipping duplicate \(destinationURL.lastPathComponent)")
                            sequence += 1
                            processedCount += 1
                            let progress = Float(processedCount) / total
                            DispatchQueue.main.async {
                                self.status = .importing(progress: progress)
                            }
                            continue
                        case .rename:
                            destinationURL = self.uniqueURL(for: destinationURL)
                        case .`import`:
                            break
                        }
                    }

                    if destinationURL != url {
                        let directory = destinationURL.deletingLastPathComponent()
                        if !FileManager.default.fileExists(atPath: directory.path) {
                            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                        }
                        try FileManager.default.copyItem(at: url, to: destinationURL)
                    }
                    
                    if let backupURL {
                        let backupDirectory = backupURL.deletingLastPathComponent()
                        if !FileManager.default.fileExists(atPath: backupDirectory.path) {
                            try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
                        }
                        if FileManager.default.fileExists(atPath: backupURL.path) {
                            if self.settings.duplicateHandling == .rename {
                                let uniqueBackup = self.uniqueURL(for: backupURL)
                                try FileManager.default.copyItem(at: url, to: uniqueBackup)
                            }
                        } else {
                            try FileManager.default.copyItem(at: url, to: backupURL)
                        }
                    }
                    
                    // Task 4: Integrate DataCore registration
                    let writer = DataCoreManager.shared.writer()
                    let uuid = UUID().uuidString
                    try writer.registerImportedImage(uuid: uuid, path: destinationURL.path, fileName: destinationURL.lastPathComponent)
                    
                    if !self.settings.styleUUIDs.isEmpty {
                        // TODO: Apply import-time styles once variant creation + style merge are wired.
                        print("[POImporter] Queued styles (\(self.settings.styleUUIDs.count)) for \(uuid)")
                    }
                    
                    // Task 5: Apply Smart Adjustments if enabled (AI-002)
                    if self.settings.smartAdjustmentsEnabled {
                        if let referenceID = self.settings.smartReferenceVariantUUID {
                            // TODO: Apply smart adjustments after variant creation using referenceID.
                            print("[POImporter] Queued Smart Adjustments (ref \(referenceID)) for \(uuid)")
                        } else {
                            print("[POImporter] Smart Adjustments enabled but no reference set.")
                        }
                    }
                    
                    // Reconstructed: Unpack EIP if requested (CORE-006)
                    if isEIP && self.settings.alwaysUnpackEIP {
                        _ = try EIPManager.shared.unpackEIP(at: destinationURL, destinationFolder: destinationURL.deletingLastPathComponent())
                        print("[POImporter] Unpacked EIP contents for \(destinationURL.lastPathComponent)")
                    }
                    
                    print("[POImporter] Imported and Registered \(destinationURL.lastPathComponent)")
                    
                } catch {
                    print("[POImporter] Failed to import \(url.lastPathComponent): \(error)")
                }
                
                sequence += 1
                importedCount += 1
                processedCount += 1
                let progress = Float(processedCount) / total
                
                DispatchQueue.main.async {
                    self.status = .importing(progress: progress)
                }
            }
            
            DispatchQueue.main.async {
                self.status = .completed(importedCount: importedCount)
            }
        }
    }
    
    private func extractCameraModel(from url: URL) -> String {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            return "Unknown Camera"
        }
        
        // Try TIFF model first
        if let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any],
           let model = tiff[kCGImagePropertyTIFFModel as String] as? String {
            return model
        }
        
        return "Unknown Camera"
    }

    private func uniqueURL(for destinationURL: URL) -> URL {
        let directory = destinationURL.deletingLastPathComponent()
        let baseName = destinationURL.deletingPathExtension().lastPathComponent
        let ext = destinationURL.pathExtension
        var counter = 1
        var candidate = destinationURL

        while FileManager.default.fileExists(atPath: candidate.path) {
            let suffix = " \(counter)"
            let fileName = ext.isEmpty ? "\(baseName)\(suffix)" : "\(baseName)\(suffix).\(ext)"
            candidate = directory.appendingPathComponent(fileName)
            counter += 1
        }

        return candidate
    }

    private func restoreSelection(from urls: [URL]) {
        if let selectedURL,
           let match = urls.first(where: { normalized($0) == selectedURL }) {
            self.selectedURL = normalized(match)
            return
        }
        self.selectedURL = urls.first.map(normalized)
    }

    private func normalized(_ url: URL) -> URL {
        url.resolvingSymlinksInPath().standardizedFileURL
    }
}
