import Foundation
import AppKit
import DataCore
import ImageCore
import ImageIO

/// Reconstructed central coordinator for image ingestion (CORE-007).
/// Based on disassembly of POImporter.
public class POImporter: ObservableObject {
    
    public enum ImportStatus {
        case idle
        case scanning
        case importing(progress: Float)
        case completed(importedCount: Int)
        case cancelled(importedCount: Int)
        case failed(error: Error)
    }
    
    @Published public private(set) var status: ImportStatus = .idle
    @Published public var discoveredURLs: [URL] = []
    @Published public private(set) var sourceURL: URL?
    @Published public var selectedURL: URL?
    
    // The completion may arrive on any queue; state is committed on the main queue.
    typealias SourceScan = (URL, ImportSettings, @escaping ([URL]) -> Void) -> Void
    private let scan: SourceScan
    private var scanGeneration = UUID()
    @Published public var settings = ImportSettings()
    public let pickedState = ImporterPickedState()
    private let cancellationLock = NSLock()
    private var cancellationRequested = false
    
    public init() {
        let scanner = ImportSourceScanner()
        scan = { url, settings, completion in
            DispatchQueue.global(qos: .userInitiated).async {
                completion(scanner.scan(url: url, includeSubfolders: settings.includeSubfolders, settings: settings))
            }
        }
    }

    init(scan: @escaping SourceScan) {
        self.scan = scan
    }

    public enum LaunchConfigurationError: LocalizedError {
        case invalidDirectory(URL)
        case importInProgress

        public var errorDescription: String? {
            switch self {
            case .invalidDirectory(let url):
                return "The import folder must be an existing local directory: \(url.path)"
            case .importInProgress:
                return "The import launch configuration cannot change while an import is in progress."
            }
        }
    }

    /// Applies contextual folders to this importer only, without starting ingestion
    /// or persisting preferences. Omitted folders leave their current configuration intact.
    public func configureLaunch(sourceURL: URL? = nil, destinationURL: URL? = nil) throws {
        guard Thread.isMainThread else {
            return try DispatchQueue.main.sync {
                try self.configureLaunch(sourceURL: sourceURL, destinationURL: destinationURL)
            }
        }
        guard !isImporting else { throw LaunchConfigurationError.importInProgress }

        // Validate the whole request before publishing settings or launching discovery.
        for url in [sourceURL, destinationURL].compactMap({ $0 }) {
            var isDirectory: ObjCBool = false
            guard url.isFileURL,
                  FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                throw LaunchConfigurationError.invalidDirectory(url)
            }
        }

        // Native ImporterWindowController packages "path" / "destinationPath"
        // in modalImportFromPath: / modalImportToPath: (0x1010b10e4 / 0x1010b11c8).
        // Measured: the native's setImportDestinationCustomPath: is a bare ret
        // (MODocumentContent 0x1409fc - a @dynamic Core Data attribute), so the
        // custom path set by Main's import launch (the call site at 0x1010b0f60,
        // followed by runModal: and resetImporterWindowController) persists with
        // the document on the next save; MOSession carries the same attribute as
        // a session column (importDestinationCustomPath 0x16774). This contextual
        // launch deliberately diverges: the override stays in memory for the one
        // import run and does not rewrite the document's remembered import path.
        if let destinationURL {
            var launchSettings = settings
            launchSettings.destinationFolderType = .customFolder
            launchSettings.destinationCustomPath = destinationURL.path
            settings = launchSettings
        }
        if let sourceURL {
            scanSource(url: sourceURL)
        }
    }

    private var isImporting: Bool {
        if case .importing = status { return true }
        return false
    }
    
    /// Scans a source URL for supportable images.
    public func scanSource(url: URL) {
        guard Thread.isMainThread else {
            DispatchQueue.main.sync { self.scanSource(url: url) }
            return
        }
        guard !isImporting else { return }
        let generation = UUID()
        scanGeneration = generation
        let scanSettings = settings
        if sourceURL.map(normalized) != normalized(url) {
            // A new scope must not leave the previous source's picks importable while
            // discovery is pending. Same-source rescans retain the current selection.
            discoveredURLs = []
            pickedState.clear()
            selectedURL = nil
        }
        status = .scanning
        sourceURL = url

        scan(url, scanSettings) { [weak self] urls in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.scanGeneration == generation, !self.isImporting else { return }
                self.discoveredURLs = urls
                self.pickedState.selectAll(urls)
                self.restoreSelection(from: urls)
                self.status = .idle
            }
        }
    }

    public func rescanSource() {
        guard Thread.isMainThread else {
            DispatchQueue.main.sync { self.rescanSource() }
            return
        }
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
        guard Thread.isMainThread else {
            DispatchQueue.main.sync { self.startImport() }
            return
        }
        guard !isImporting else { return }
        let itemsToImport = pickedState.pickedURLs.sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
        guard !itemsToImport.isEmpty else { return }
        let importSettings = settings
        let importSourceURL = sourceURL
        let database = DataCoreManager.shared
        let generation = database.databaseGeneration
        // A pending discovery must not replace picks or status during/after ingestion.
        scanGeneration = UUID()
        let hasDocument = database.db != nil
        let smartReference = COSmartAdjustmentManager.shared.reference
        let managedDestination: URL?
        do {
            managedDestination = importSettings.destinationFolderType == .insideCatalog
                ? try database.importDestinationURL() : nil
        } catch {
            status = .failed(error: error)
            return
        }
        setCancellationRequested(false)
        status = .importing(progress: 0.0)
        
        DispatchQueue.global(qos: .utility).async {
            var importedCount = 0
            var processedCount = 0
            var firstError: Error?
            let total = Float(itemsToImport.count)
            
            let evaluator = TokenEvaluator()
            var sequence = 1
            
            for url in itemsToImport {
                guard !self.isCancellationRequested, database.matchesDocumentGeneration(generation) else { break }

                // Reconstructed EIP Ingest (CORE-006)
                let isEIP = url.pathExtension.lowercased() == "eip"
                
                var createdDestinationURLs: [URL] = []
                var extractionDirectory: URL?
                do {
                    if PhotoshopImageDocument.matchesExtension(url), !PhotoshopImageDocument.hasComposite(at: url) {
                        throw NSError(
                            domain: "POImporter",
                            code: 4,
                            userInfo: [NSLocalizedDescriptionKey: "\(url.lastPathComponent) has no supported Photoshop composite."]
                        )
                    }
                    if isEIP, !EIPManager.shared.isEIP(at: url) {
                        throw NSError(
                            domain: "POImporter",
                            code: 3,
                            userInfo: [NSLocalizedDescriptionKey: "\(url.lastPathComponent) is not a valid EIP archive."]
                        )
                    }
                    var materialSourceURL = url
                    if isEIP {
                        let directory = FileManager.default.temporaryDirectory
                            .appendingPathComponent("capture-one-eip-\(UUID().uuidString)", isDirectory: true)
                        extractionDirectory = directory
                        materialSourceURL = try EIPManager.shared.unpackEIP(
                            at: url,
                            destinationFolder: directory
                        )
                    }
                    let nativeSettings = try? NativeImageSettings.read(for: url)
                    let capture = self.extractImageProperties(from: materialSourceURL)
                    let context = TokenEvaluator.Context(
                        imageName: url.deletingPathExtension().lastPathComponent,
                        date: capture.captureDate ?? Date(), sequence: sequence,
                        jobName: importSettings.metadata.jobName, camera: capture.camera
                    )
                    let subfolderPath = evaluator.evaluate(format: importSettings.destinationSubfolderTokens, context: context)
                    let newFileName = evaluator.evaluate(format: importSettings.namingFormat, context: context)

                    let shouldPackAsEIP = importSettings.alwaysPackAsEIP
                        && EIPManager.rawExtensions.contains(url.pathExtension.lowercased())
                    let retainsEIP = isEIP && !importSettings.alwaysUnpackEIP
                    let finalExtension = (shouldPackAsEIP || retainsEIP)
                        ? "eip"
                        : materialSourceURL.pathExtension
                    let fullFileName = "\(newFileName).\(finalExtension)"
                    var destinationURL = try self.destinationURL(
                        for: url,
                        fileName: fullFileName,
                        subfolderPath: subfolderPath,
                        managedDestination: managedDestination,
                        settings: importSettings
                    )
                    // POImporter configures POFileManager to include sidecars
                    // (0x21c3c4). The copy checks sidecar names when making
                    // the image path unique (0x1d7fcc–0x1d7fdc).
                    let xmp = XMPManager.shared
                    let sourceXMP = xmp.xmpURL(for: url.path).standardizedFileURL
                    let includesXMP = (try? sourceXMP.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true

                    if FileManager.default.fileExists(atPath: destinationURL.path) {
                        switch importSettings.duplicateHandling {
                        case .skip:
                            print("[POImporter] Skipping duplicate \(destinationURL.lastPathComponent)")
                            sequence += 1
                            processedCount += 1
                            let progress = Float(processedCount) / total
                            DispatchQueue.main.async {
                                self.status = .importing(progress: progress)
                            }
                            if let extractionDirectory {
                                try? FileManager.default.removeItem(at: extractionDirectory)
                            }
                            continue
                        case .rename, .`import`:
                            // Importing a duplicate creates another physical original instead of
                            // overwriting an existing file, matching Capture One's non-destructive model.
                            destinationURL = self.uniqueURL(for: destinationURL, includesXMP: includesXMP)
                        }
                    } else if includesXMP, xmp.nativeSidecarURL(for: destinationURL).standardizedFileURL != sourceXMP {
                        destinationURL = self.uniqueURL(for: destinationURL, includesXMP: true)
                    }

                    // A run which only skips duplicates never needs a database.
                    guard hasDocument else {
                        throw NSError(domain: "POImporter", code: 5,
                                      userInfo: [NSLocalizedDescriptionKey: "Open a catalog or session before importing."])
                    }
                    guard database.matchesDocumentGeneration(generation) else { throw CancellationError() }
                    let directory = destinationURL.deletingLastPathComponent()
                    if !FileManager.default.fileExists(atPath: directory.path) {
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    }

                    if shouldPackAsEIP {
                        try EIPManager.shared.packSource(at: url, outputURL: destinationURL)
                        createdDestinationURLs.append(destinationURL)
                    } else {
                        let copySourceURL = retainsEIP ? url : materialSourceURL
                        if destinationURL.standardizedFileURL != copySourceURL.standardizedFileURL {
                            try FileManager.default.copyItem(at: copySourceURL, to: destinationURL)
                            createdDestinationURLs.append(destinationURL)
                        }
                    }
                    let destinationXMP = xmp.nativeSidecarURL(for: destinationURL).standardizedFileURL
                    if includesXMP, destinationXMP != sourceXMP {
                        try FileManager.default.copyItem(at: sourceXMP, to: destinationXMP)
                        createdDestinationURLs.append(destinationXMP)
                    }

                    if isEIP, importSettings.alwaysUnpackEIP, let extractionDirectory {
                        let auxiliaryFiles = try FileManager.default.contentsOfDirectory(
                            at: extractionDirectory,
                            includingPropertiesForKeys: [.isRegularFileKey],
                            options: [.skipsHiddenFiles]
                        ).filter {
                            $0.standardizedFileURL != materialSourceURL.standardizedFileURL
                                && $0.lastPathComponent.caseInsensitiveCompare("Manifest.xml") != .orderedSame
                        }
                        for auxiliaryURL in auxiliaryFiles {
                            let auxiliaryDestination = self.unpackedAuxiliaryDestination(auxiliaryURL, original: destinationURL)
                            try FileManager.default.createDirectory(
                                at: auxiliaryDestination.deletingLastPathComponent(), withIntermediateDirectories: true
                            )
                            try FileManager.default.copyItem(at: auxiliaryURL, to: auxiliaryDestination)
                            createdDestinationURLs.append(auxiliaryDestination)
                        }
                    }
                    if !isEIP, !shouldPackAsEIP, nativeSettings != nil,
                       destinationURL.standardizedFileURL != url.standardizedFileURL {
                        let inventory = try CatalogExportAuxiliaries.inventory(
                            originalURL: url, source: .session(hasDocument: false),
                            settingsFolderName: NativeImageSettings.settingsFolder(for: url),
                            options: [.settings, .masks, .lccs, .iccs]
                        )
                        for auxiliary in inventory.files {
                            let folder = destinationURL.deletingLastPathComponent().appendingPathComponent("CaptureOne")
                                .appendingPathComponent(inventory.settingsFolderURL.lastPathComponent)
                            let oldName = auxiliary.sourceURL.lastPathComponent
                            let name = destinationURL.lastPathComponent + oldName.dropFirst(url.lastPathComponent.count)
                            let auxiliaryDestination = folder.appendingPathComponent(name)
                            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                            try FileManager.default.copyItem(at: auxiliary.sourceURL, to: auxiliaryDestination)
                            createdDestinationURLs.append(auxiliaryDestination)
                        }
                    }

                    if let backupURL = self.backupURL(
                        fileName: destinationURL.lastPathComponent,
                        subfolderPath: subfolderPath,
                        settings: importSettings
                    ) {
                        let backupDirectory = backupURL.deletingLastPathComponent()
                        if !FileManager.default.fileExists(atPath: backupDirectory.path) {
                            try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
                        }
                        if FileManager.default.fileExists(atPath: backupURL.path) {
                            let uniqueBackup = self.uniqueURL(for: backupURL)
                            try FileManager.default.copyItem(at: destinationURL, to: uniqueBackup)
                        } else {
                            try FileManager.default.copyItem(at: destinationURL, to: backupURL)
                        }
                    }

                    let imageUUID = UUID().uuidString
                    let (imageProperties, originalMetadata) = self.imageMetadata(from: materialSourceURL)
                    // Face analysis decodes the original. Do it once per file,
                    // outside the SQLite lock, even when restoring many variants.
                    let deltas = try self.importDeltas(for: materialSourceURL, reference: smartReference,
                                                       settings: importSettings)
                    let variantUUID = try database.performImportTransaction(in: generation) { writer, reader, handle in
                        let imagePK = try writer.registerImportedImage(
                            uuid: imageUUID,
                            path: destinationURL.path,
                            fileName: destinationURL.lastPathComponent,
                            copyIntoCatalog: importSettings.destinationFolderType == .insideCatalog,
                            imageProperties: imageProperties
                        )
                        guard imagePK > 0 else {
                            throw NSError(
                                domain: "POImporter",
                                code: 2,
                                userInfo: [NSLocalizedDescriptionKey: "The imported image did not receive a database identifier."]
                            )
                        }
                        let restored = try NativeImageSettings.createVariants(
                            from: nativeSettings, imagePK: imagePK, writer: writer, reader: reader,
                            original: materialSourceURL, metadata: originalMetadata
                        )
                        try MetadataSynchronizer(database: handle).initializeOriginalMetadata(
                            imageUUID: imageUUID, original: originalMetadata, originalURL: destinationURL,
                            sidecarURL: xmp.xmpURL(for: destinationURL.path), preferSidecar: xmp.prefersSidecarMetadata,
                            containedOriginalDate: xmp.containedOriginalModificationDate(at: destinationURL)
                        )

                        let metadata = self.importMetadataOverrides(from: importSettings.metadata)
                        for variant in restored {
                            if let source = variant.source, !source.metadata.isEmpty {
                                try writer.applyVariantMetadataOverrides(variantUUID: variant.uuid, metadata: source.metadata)
                            }
                            try self.applyImportAdjustments(writer: writer, variant: variant,
                                                            deltas: deltas, settings: importSettings)
                            if !metadata.isEmpty {
                                try writer.applyVariantMetadataOverrides(variantUUID: variant.uuid, metadata: metadata)
                            }
                        }
                        return restored[0].uuid
                    }

                    print("[POImporter] Imported and Registered \(destinationURL.lastPathComponent)")
                    importedCount += 1
                    let importedAsset = ImportedAsset(
                        imageUUID: imageUUID,
                        variantUUID: variantUUID,
                        fileURL: destinationURL,
                        imageProperties: imageProperties
                    )
                    // Finish UI publication before starting another asset. The
                    // transaction and its locks have been released at this point.
                    DispatchQueue.main.sync {
                        guard database.matchesDocumentGeneration(generation) else { return }
                        NotificationCenter.default.post(
                            name: .POImporterDidImportAsset,
                            object: importedAsset,
                            userInfo: ["databaseGeneration": generation]
                        )
                    }
                    if let extractionDirectory {
                        try? FileManager.default.removeItem(at: extractionDirectory)
                    }
                } catch {
                    firstError = firstError ?? error
                    for destination in createdDestinationURLs {
                        try? FileManager.default.removeItem(at: destination)
                    }
                    if let extractionDirectory {
                        try? FileManager.default.removeItem(at: extractionDirectory)
                    }
                    print("[POImporter] Failed to import \(url.lastPathComponent): \(error)")
                }
                
                sequence += 1
                processedCount += 1
                let progress = Float(processedCount) / total
                
                DispatchQueue.main.async {
                    self.status = .importing(progress: progress)
                }
            }

            if importedCount > 0,
               importSettings.ejectSourceOnCompletion,
               database.matchesDocumentGeneration(generation),
               !self.isCancellationRequested,
               let sourceURL = importSourceURL {
                do {
                    try self.ejectSourceVolume(containing: sourceURL)
                } catch {
                    print("[POImporter] Imported successfully but could not eject source: \(error.localizedDescription)")
                }
            }
            
            DispatchQueue.main.async {
                let cancelled = self.isCancellationRequested || !database.matchesDocumentGeneration(generation)
                if cancelled {
                    self.status = .cancelled(importedCount: importedCount)
                } else if importedCount == 0, let firstError {
                    self.status = .failed(error: firstError)
                } else {
                    self.status = .completed(importedCount: importedCount)
                }
                if importedCount > 0, !cancelled {
                    NotificationCenter.default.post(
                        name: .POImporterDidComplete,
                        object: self,
                        userInfo: ["openCullView": importSettings.openCullViewOnCompletion,
                                   "databaseGeneration": generation]
                    )
                }
            }
        }
    }

    public func cancelImport() {
        setCancellationRequested(true)
    }

    private func imageMetadata(from url: URL) -> ([String: Any], MetadataSynchronizer.OriginalMetadata?) {
        // Measured BLOCKED(original parity): ImageCore's direct MakerNote reader is
        // the compiled CTagDirectory family (CTagDirectory::GetMakerNoteDirectory,
        // with the MakerNote/MakerNoteSafety/NewMakerNote tag entries), used for RAW
        // codecs that do not expose proprietary tags through ImageIO; the CGImageSource
        // path stays the port's fallback until that reader is measurable.
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            return ([:], nil)
        }
        let original = XMPManager.shared.readOriginalMetadata(source: source, properties: properties)
        let imageProperties = SequenceManager.shared.databaseMetadata(from: properties)
            .merging(original.imageProperties) { _, measured in measured }
        return (imageProperties, original)
    }

    private func setCancellationRequested(_ requested: Bool) {
        cancellationLock.lock()
        cancellationRequested = requested
        cancellationLock.unlock()
    }

    private var isCancellationRequested: Bool {
        cancellationLock.lock()
        defer { cancellationLock.unlock() }
        return cancellationRequested
    }

    private func extractImageProperties(from url: URL) -> (camera: String, captureDate: Date?) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            return ("Unknown Camera", nil)
        }

        var camera = "Unknown Camera"
        var captureDate: Date?
        if let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any],
           let model = tiff[kCGImagePropertyTIFFModel as String] as? String {
            camera = model
        }
        if let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
           let value = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String {
            captureDate = Self.exifDateFormatter.date(from: value)
        }
        return (camera, captureDate)
    }

    private static let exifDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }()

    private func ejectSourceVolume(containing sourceURL: URL) throws {
        let values = try sourceURL.resourceValues(forKeys: [.volumeURLKey, .volumeIsRemovableKey])
        guard values.volumeIsRemovable == true, let volumeURL = values.volume else { return }
        try NSWorkspace.shared.unmountAndEjectDevice(at: volumeURL)
    }

    private func uniqueURL(for destinationURL: URL, includesXMP: Bool = false) -> URL {
        let directory = destinationURL.deletingLastPathComponent()
        let baseName = destinationURL.deletingPathExtension().lastPathComponent
        let ext = destinationURL.pathExtension
        var counter = 1
        var candidate = destinationURL

        let files = FileManager.default
        let xmp = XMPManager.shared
        while files.fileExists(atPath: candidate.path)
            || (includesXMP && xmp.candidateURLs(for: candidate).contains { files.fileExists(atPath: $0.path) }) {
            let suffix = " \(counter)"
            let fileName = ext.isEmpty ? "\(baseName)\(suffix)" : "\(baseName)\(suffix).\(ext)"
            candidate = directory.appendingPathComponent(fileName)
            counter += 1
        }

        return candidate
    }

    private func destinationURL(
        for sourceURL: URL,
        fileName: String,
        subfolderPath: String,
        managedDestination: URL?,
        settings: ImportSettings
    ) throws -> URL {
        let root: URL
        switch settings.destinationFolderType {
        case .insideCatalog:
            guard let managedDestination else { throw CancellationError() }
            root = managedDestination
        case .currentLocation:
            root = sourceURL.deletingLastPathComponent()
        case .customFolder:
            guard !settings.destinationCustomPath.isEmpty else {
                throw NSError(
                    domain: "POImporter",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Choose an import destination folder."]
                )
            }
            root = URL(fileURLWithPath: settings.destinationCustomPath, isDirectory: true)
        }

        let destinationDirectory = subfolderPath.isEmpty
            ? root
            : root.appendingPathComponent(subfolderPath, isDirectory: true)
        return destinationDirectory.appendingPathComponent(fileName)
    }

    private func backupURL(
        fileName: String,
        subfolderPath: String,
        settings: ImportSettings
    ) -> URL? {
        guard settings.backupType == .customPath, !settings.backupCustomPath.isEmpty else {
            return nil
        }
        var root = URL(fileURLWithPath: settings.backupCustomPath, isDirectory: true)
        if !subfolderPath.isEmpty {
            root.appendPathComponent(subfolderPath, isDirectory: true)
        }
        return root.appendingPathComponent(fileName)
    }

    private func unpackedAuxiliaryDestination(_ auxiliary: URL, original: URL) -> URL {
        let directory = original.deletingLastPathComponent()
        let settings = directory.appendingPathComponent(EIPPackageLayout.settingsDirectory)
        let filename = original.lastPathComponent
        let ext = auxiliary.pathExtension.lowercased()
        switch ext {
        case "cos", "comask":
            return settings.appendingPathComponent("\(filename).\(ext)")
        case "lcc", "icc", "icm":
            return settings.appendingPathComponent("\(filename).\(auxiliary.lastPathComponent)")
        default:
            return uniqueURL(for: directory.appendingPathComponent(auxiliary.lastPathComponent))
        }
    }

    private func importMetadataOverrides(from metadata: ImportMetadata) -> [String: Any] {
        var overrides: [String: Any] = [:]
        if !metadata.jobName.isEmpty { overrides["ZSTATUS_JOBIDENTIFIER"] = metadata.jobName }
        if !metadata.description.isEmpty { overrides["ZCONTENT_DESCRIPTION"] = metadata.description }
        if !metadata.caption.isEmpty { overrides["ZCONTENT_HEADLINE"] = metadata.caption }
        if !metadata.copyright.isEmpty { overrides["ZSTATUS_COPYRIGHTNOTICE"] = metadata.copyright }
        return overrides
    }

    private func applyImportAdjustments(
        writer: DatabaseWriter, variant: NativeImageSettings.ImportedVariant,
        deltas: COFaceExposureNormalizer.FaceAdjustmentDeltas?, settings: ImportSettings
    ) throws {
        func styles() throws {
            try applyImportStyles(writer: writer, variantUUID: variant.uuid, settings: settings,
                                  toRestoredVariant: variant.source != nil)
        }
        func smartAdjustments() throws {
            guard let deltas else { return }
            try applyImportSmartAdjustments(writer: writer, variantUUID: variant.uuid, deltas: deltas,
                                            settings: settings, toRestoredVariant: variant.source != nil)
        }
        switch settings.adjustmentsStackingOrder {
        case .stylesThenSmartAdjustments:
            try styles()
            try smartAdjustments()
        case .smartAdjustmentsThenStyles:
            try smartAdjustments()
            try styles()
        case .stylesOnly:
            try styles()
        case .smartAdjustmentsOnly:
            try smartAdjustments()
        }
    }

    private func applyImportStyles(
        writer: DatabaseWriter,
        variantUUID: String,
        settings: ImportSettings,
        toRestoredVariant: Bool
    ) throws {
        guard !settings.styleUUIDs.isEmpty else { return }
        let styleManager = COStyleManager.shared
        var appliedCount = 0
        for styleID in settings.styleUUIDs {
            guard let style = styleManager.style(withID: styleID) else {
                print("[POImporter] Missing style \(styleID) for variant \(variantUUID)")
                continue
            }
            let adjustmentValues = normalizedStyleAdjustments(style.adjustments.mapValues { $0.value })
            let (layerAdjustments, metadataAdjustments) = splitAdjustments(adjustmentValues)
            var adjustedLayer = applyOpacity(layerAdjustments, opacity: settings.adjustmentsOpacity)
            adjustedLayer["ZOPACITY"] = max(0.0, min(1.0, settings.adjustmentsOpacity / 100.0))
            adjustedLayer["ZSTYLEUUID"] = style.id
            adjustedLayer["ZSTYLESOURCE"] = style.source ?? style.name
            adjustedLayer["ZSTYLEMODIFIED"] = false
            try writer.applyStyleAdjustments(variantUUID: variantUUID, adjustments: adjustedLayer, toRestoredVariant: toRestoredVariant)
            let scopedMetadata = filterMetadataScope(metadataAdjustments, scope: settings.adjustmentsMetadataScope)
            if !scopedMetadata.isEmpty {
                try writer.applyVariantMetadataOverrides(variantUUID: variantUUID, metadata: scopedMetadata)
            }
            appliedCount += 1
        }
        if appliedCount > 0 {
            print("[POImporter] Applied \(appliedCount) styles to variant \(variantUUID)")
        }
        // TODO: Capture One can retain a true multi-style stack. The observed schema exposes one
        // provenance tuple on the flattened default layer, so earlier style IDs are not preserved.
    }

    private func importDeltas(
        for imageURL: URL, reference: COFaceExposureNormalizer.FaceReference?, settings: ImportSettings
    ) throws -> COFaceExposureNormalizer.FaceAdjustmentDeltas? {
        guard settings.smartAdjustmentsEnabled, settings.adjustmentsStackingOrder != .stylesOnly else { return nil }
        guard let referenceID = settings.smartReferenceVariantUUID else {
            print("[POImporter] Smart Adjustments enabled but no reference set.")
            return nil
        }
        guard let reference else {
            print("[POImporter] Smart Adjustments reference \(referenceID) missing analysis data.")
            return nil
        }
        let targetFace = try COSmartAdjustmentManager.shared.analyzeImage(at: imageURL)
        return COFaceExposureNormalizer().calculateDeltas(reference: reference, target: targetFace)
    }

    private func applyImportSmartAdjustments(
        writer: DatabaseWriter, variantUUID: String, deltas: COFaceExposureNormalizer.FaceAdjustmentDeltas,
        settings: ImportSettings, toRestoredVariant: Bool
    ) throws {
        let opacityFactor = max(0.0, min(1.0, settings.adjustmentsOpacity / 100.0))

        let exposureDelta = settings.smartExposureEnabled ? deltas.exposure * opacityFactor : nil
        let kelvinDelta = settings.smartWhiteBalanceEnabled ? deltas.kelvin * opacityFactor : nil
        let tintDelta = settings.smartWhiteBalanceEnabled ? deltas.tint * opacityFactor : nil

        try writer.applySmartAdjustmentDeltas(
            variantUUID: variantUUID,
            exposureDelta: exposureDelta,
            kelvinDelta: kelvinDelta,
            tintDelta: tintDelta,
            toRestoredVariant: toRestoredVariant
        )
        print("[POImporter] Applied Smart Adjustments to \(variantUUID)")
    }

    private func splitAdjustments(_ adjustments: [String: Any]) -> (layer: [String: Any], metadata: [String: Any]) {
        let metadataKeys: Set<String> = [
            "ZBASIC_RATING",
            "ZCOLOR_TAG_INDEX",
            "ZCONTENT_KEYWORDS",
            "ZCONTENT_DESCRIPTION",
            "ZCONTENT_HEADLINE",
            "ZSTATUS_COPYRIGHTNOTICE",
            "ZSTATUS_JOBIDENTIFIER",
            "ZIMAGE_LOCATION",
            "ZIMAGE_CITY",
            "ZIMAGE_STATE",
            "ZIMAGE_COUNTRY"
        ]

        var layer: [String: Any] = [:]
        var metadata: [String: Any] = [:]
        for (key, value) in adjustments {
            if metadataKeys.contains(key) {
                metadata[key] = value
            } else {
                layer[key] = value
            }
        }
        return (layer, metadata)
    }

    private func normalizedStyleAdjustments(_ adjustments: [String: Any]) -> [String: Any] {
        var normalized = adjustments
        guard let kelvin = numericValue(normalized.removeValue(forKey: "ZKELVIN")) else {
            normalized.removeValue(forKey: "ZTINT")
            return normalized
        }

        let tint = numericValue(normalized.removeValue(forKey: "ZTINT")) ?? 0
        let rgb = WhiteBalanceKernels.kelvinToRGB(
            kelvin: min(max(kelvin, 1_000), 40_000),
            tint: min(max(tint, -150), 150)
        )
        let green = max(rgb.g, 0.01)
        let gains = [
            min(max(green / max(rgb.r, 0.01), 0.05), 8.0),
            1.0,
            min(max(green / max(rgb.b, 0.01), 0.05), 8.0)
        ]
        normalized["ZWHITEBALANCE"] = String(
            format: "%.6f;%.6f;%.6f",
            gains[0], gains[1], gains[2]
        )
        return normalized
    }

    private func numericValue(_ value: Any?) -> Double? {
        switch value {
        case let value as Double: return value
        case let value as Float: return Double(value)
        case let value as Int: return Double(value)
        default: return nil
        }
    }

    private func applyOpacity(_ adjustments: [String: Any], opacity: Double) -> [String: Any] {
        guard opacity < 100 else { return adjustments }
        let factor = max(0.0, min(1.0, opacity / 100.0))

        let scalableKeys: Set<String> = [
            "ZEXPOSURE",
            "ZCONTRAST",
            "ZSATURATION",
            "ZBRIGHTNESS",
            "ZCLARITY",
            "ZCLARITYSTRUCTURE",
            "ZHIGHLIGHTRECOVERY",
            "ZSHADOWRECOVERY",
            "ZWHITERECOVERY",
            "ZBLACKRECOVERY",
            "ZDEHAZEAMOUNT",
            "ZUSMAMOUNT",
            "ZNOISEREDUCTIONAMOUNT",
            "ZNOISEDETAILSAMOUNT",
            "ZCNRAMOUNT",
            "ZFILMGRAINAMOUNT",
            "ZFINEGRAINAMOUNT",
            "ZMOIRE",
            "ZLENSPURPLEFRINGINGAMOUNT"
        ]

        var scaled = adjustments
        for (key, value) in adjustments {
            if scalableKeys.contains(key) {
                if let doubleValue = value as? Double {
                    scaled[key] = doubleValue * factor
                } else if let floatValue = value as? Float {
                    scaled[key] = Float(Double(floatValue) * factor)
                } else if let intValue = value as? Int {
                    scaled[key] = Int((Double(intValue) * factor).rounded())
                }
            } else if key.hasPrefix("ZGRADATIONCURVE"), let curve = value as? String {
                scaled[key] = scaledCurve(curve, factor: factor)
            } else if [
                "ZCOLORBALANCE", "ZCOLORBALANCESHADOW", "ZCOLORBALANCEMIDTONE",
                "ZCOLORBALANCEHIGHLIGHT", "ZWHITEBALANCE"
            ].contains(key), let tuple = value as? String {
                scaled[key] = scaledNeutralTuple(tuple, factor: factor)
            }
        }
        return scaled
    }

    private func scaledCurve(_ curve: String, factor: Double) -> String {
        curve.split(separator: ";").map { point in
            let components = point.split(separator: ",", omittingEmptySubsequences: false)
            guard components.count == 2,
                  let x = Double(components[0]),
                  let y = Double(components[1]) else {
                return String(point)
            }
            return String(format: "%.15g,%.15g", x, x + ((y - x) * factor))
        }.joined(separator: ";")
    }

    private func scaledNeutralTuple(_ tuple: String, factor: Double) -> String {
        let components = tuple.split(separator: ";", omittingEmptySubsequences: false)
        guard !components.isEmpty, components.allSatisfy({ Double($0) != nil }) else {
            return tuple
        }
        return components.map { component in
            let value = Double(component) ?? 1
            return String(format: "%.15g", 1 + ((value - 1) * factor))
        }.joined(separator: ";")
    }

    private func filterMetadataScope(_ metadata: [String: Any], scope: ImportSettings.AdjustmentMetadataScope) -> [String: Any] {
        var filtered = metadata

        if !scope.includeRatings {
            filtered.removeValue(forKey: "ZBASIC_RATING")
        }
        if !scope.includeColorTags {
            filtered.removeValue(forKey: "ZCOLOR_TAG_INDEX")
        }
        if !scope.includeKeywords {
            filtered.removeValue(forKey: "ZCONTENT_KEYWORDS")
        }
        if !scope.includeCaption {
            filtered.removeValue(forKey: "ZCONTENT_DESCRIPTION")
            filtered.removeValue(forKey: "ZCONTENT_HEADLINE")
        }
        if !scope.includeCopyright {
            filtered.removeValue(forKey: "ZSTATUS_COPYRIGHTNOTICE")
        }
        if !scope.includeLocation {
            filtered.removeValue(forKey: "ZIMAGE_LOCATION")
            filtered.removeValue(forKey: "ZIMAGE_CITY")
            filtered.removeValue(forKey: "ZIMAGE_STATE")
            filtered.removeValue(forKey: "ZIMAGE_COUNTRY")
        }
        return filtered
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
