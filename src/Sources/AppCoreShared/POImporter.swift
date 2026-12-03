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
        // A pending discovery must not replace picks or status during/after ingestion.
        scanGeneration = UUID()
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
                guard !self.isCancellationRequested else { break }

                // Reconstructed EIP Ingest (CORE-006)
                let isEIP = url.pathExtension.lowercased() == "eip"
                
                // Task 3: Implement file copying logic with token-based renaming and subfolders
                let baseName = url.deletingPathExtension().lastPathComponent
                let imageProperties = self.extractImageProperties(from: url)
                
                let context = TokenEvaluator.Context(
                    imageName: baseName,
                    date: imageProperties.captureDate ?? Date(),
                    sequence: sequence,
                    jobName: importSettings.metadata.jobName,
                    camera: imageProperties.camera
                )
                
                let subfolderPath = evaluator.evaluate(format: importSettings.destinationSubfolderTokens, context: context)
                let newFileName = evaluator.evaluate(format: importSettings.namingFormat, context: context)
                var createdDestinationURLs: [URL] = []
                var extractionDirectory: URL?
                do {
                    if isEIP, !EIPManager.shared.isEIP(at: url) {
                        throw NSError(
                            domain: "POImporter",
                            code: 3,
                            userInfo: [NSLocalizedDescriptionKey: "\(url.lastPathComponent) is not a valid EIP archive."]
                        )
                    }
                    let shouldExtractEIP = isEIP
                        && (importSettings.alwaysUnpackEIP || importSettings.smartAdjustmentsEnabled)
                    var materialSourceURL = url
                    if shouldExtractEIP {
                        let directory = FileManager.default.temporaryDirectory
                            .appendingPathComponent("capture-one-eip-\(UUID().uuidString)", isDirectory: true)
                        extractionDirectory = directory
                        materialSourceURL = try EIPManager.shared.unpackEIP(
                            at: url,
                            destinationFolder: directory
                        )
                    }

                    let shouldPackAsEIP = importSettings.alwaysPackAsEIP
                        && ImportSourceScanner.rawExtensions.contains(url.pathExtension.lowercased())
                    let retainsEIP = isEIP && !importSettings.alwaysUnpackEIP
                    let finalExtension = (shouldPackAsEIP || retainsEIP)
                        ? "eip"
                        : materialSourceURL.pathExtension
                    let fullFileName = "\(newFileName).\(finalExtension)"
                    var destinationURL = try self.destinationURL(
                        for: url,
                        fileName: fullFileName,
                        subfolderPath: subfolderPath,
                        settings: importSettings
                    )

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
                        case .rename:
                            destinationURL = self.uniqueURL(for: destinationURL)
                        case .`import`:
                            // Importing a duplicate creates another physical original instead of
                            // overwriting an existing file, matching Capture One's non-destructive model.
                            destinationURL = self.uniqueURL(for: destinationURL)
                        }
                    }

                    let directory = destinationURL.deletingLastPathComponent()
                    if !FileManager.default.fileExists(atPath: directory.path) {
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    }

                    if shouldPackAsEIP {
                        try EIPManager.shared.packToEIP(
                            rawURL: url,
                            settingsURL: self.settingsSidecarURL(for: url),
                            iccURL: nil,
                            outputURL: destinationURL
                        )
                        createdDestinationURLs.append(destinationURL)
                    } else {
                        let copySourceURL = retainsEIP ? url : materialSourceURL
                        if destinationURL.standardizedFileURL != copySourceURL.standardizedFileURL {
                            try FileManager.default.copyItem(at: copySourceURL, to: destinationURL)
                            createdDestinationURLs.append(destinationURL)
                        }
                    }

                    if isEIP, importSettings.alwaysUnpackEIP, let extractionDirectory {
                        // Measured BLOCKED(original parity): the `.cos` payload reader is
                        // not statically recoverable (AppCoreShared's ImageSettingsParser
                        // exposes only dateFrom: to the runtime; the decode is compiled
                        // or Main-side) and no representative Capture One sidecar sample
                        // exists in the project or the app bundle. Until one is available
                        // the payload is preserved byte-for-byte beside the RAW.
                        let auxiliaryFiles = try FileManager.default.contentsOfDirectory(
                            at: extractionDirectory,
                            includingPropertiesForKeys: [.isRegularFileKey],
                            options: [.skipsHiddenFiles]
                        ).filter {
                            $0.standardizedFileURL != materialSourceURL.standardizedFileURL
                                && $0.lastPathComponent.caseInsensitiveCompare("Manifest.xml") != .orderedSame
                        }
                        for auxiliaryURL in auxiliaryFiles {
                            let auxiliaryDestination = self.uniqueURL(
                                for: directory.appendingPathComponent(auxiliaryURL.lastPathComponent)
                            )
                            try FileManager.default.copyItem(at: auxiliaryURL, to: auxiliaryDestination)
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

                    let writer = DataCoreManager.shared.writer()
                    let imageUUID = UUID().uuidString
                    let variantUUID = UUID().uuidString
                    let imageProperties = self.multiShotMetadata(from: materialSourceURL)
                    try writer.performTransaction {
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
                        try writer.createVariant(uuid: variantUUID, imagePK: imagePK)

                        switch importSettings.adjustmentsStackingOrder {
                        case .stylesThenSmartAdjustments:
                            try self.applyImportStyles(writer: writer, variantUUID: variantUUID, settings: importSettings)
                            try self.applyImportSmartAdjustments(writer: writer, variantUUID: variantUUID, imageURL: materialSourceURL, settings: importSettings)
                        case .smartAdjustmentsThenStyles:
                            try self.applyImportSmartAdjustments(writer: writer, variantUUID: variantUUID, imageURL: materialSourceURL, settings: importSettings)
                            try self.applyImportStyles(writer: writer, variantUUID: variantUUID, settings: importSettings)
                        case .stylesOnly:
                            try self.applyImportStyles(writer: writer, variantUUID: variantUUID, settings: importSettings)
                        case .smartAdjustmentsOnly:
                            try self.applyImportSmartAdjustments(writer: writer, variantUUID: variantUUID, imageURL: materialSourceURL, settings: importSettings)
                        }

                        let metadata = self.importMetadataOverrides(from: importSettings.metadata)
                        if !metadata.isEmpty {
                            try writer.applyVariantMetadataOverrides(variantUUID: variantUUID, metadata: metadata)
                        }
                    }

                    print("[POImporter] Imported and Registered \(destinationURL.lastPathComponent)")
                    importedCount += 1
                    let importedAsset = ImportedAsset(
                        imageUUID: imageUUID,
                        variantUUID: variantUUID,
                        fileURL: destinationURL,
                        imageProperties: imageProperties
                    )
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(
                            name: .POImporterDidImportAsset,
                            object: importedAsset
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
               !self.isCancellationRequested,
               let sourceURL = importSourceURL {
                do {
                    try self.ejectSourceVolume(containing: sourceURL)
                } catch {
                    print("[POImporter] Imported successfully but could not eject source: \(error.localizedDescription)")
                }
            }
            
            DispatchQueue.main.async {
                if self.isCancellationRequested {
                    self.status = .cancelled(importedCount: importedCount)
                } else if importedCount == 0, let firstError {
                    self.status = .failed(error: firstError)
                } else {
                    self.status = .completed(importedCount: importedCount)
                }
                if importedCount > 0, !self.isCancellationRequested {
                    NotificationCenter.default.post(
                        name: .POImporterDidComplete,
                        object: self,
                        userInfo: ["openCullView": importSettings.openCullViewOnCompletion]
                    )
                }
            }
        }
    }

    public func cancelImport() {
        setCancellationRequested(true)
    }

    private func multiShotMetadata(from url: URL) -> [String: Any] {
        // Measured BLOCKED(original parity): ImageCore's direct MakerNote reader is
        // the compiled CTagDirectory family (CTagDirectory::GetMakerNoteDirectory,
        // with the MakerNote/MakerNoteSafety/NewMakerNote tag entries), used for RAW
        // codecs that do not expose proprietary tags through ImageIO; the CGImageSource
        // path stays the port's fallback until that reader is measurable.
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            return [:]
        }
        return SequenceManager.shared.databaseMetadata(from: properties)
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

    private func destinationURL(
        for sourceURL: URL,
        fileName: String,
        subfolderPath: String,
        settings: ImportSettings
    ) throws -> URL {
        let root: URL
        switch settings.destinationFolderType {
        case .insideCatalog:
            root = try DataCoreManager.shared.importDestinationURL()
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

    private func settingsSidecarURL(for rawURL: URL) -> URL? {
        let candidates = [
            rawURL.deletingPathExtension().appendingPathExtension("cos"),
            URL(fileURLWithPath: rawURL.path + ".cos")
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func importMetadataOverrides(from metadata: ImportMetadata) -> [String: Any] {
        var overrides: [String: Any] = [:]
        if !metadata.jobName.isEmpty { overrides["ZSTATUS_JOBIDENTIFIER"] = metadata.jobName }
        if !metadata.description.isEmpty { overrides["ZCONTENT_DESCRIPTION"] = metadata.description }
        if !metadata.caption.isEmpty { overrides["ZCONTENT_HEADLINE"] = metadata.caption }
        if !metadata.copyright.isEmpty { overrides["ZSTATUS_COPYRIGHTNOTICE"] = metadata.copyright }
        return overrides
    }

    private func applyImportStyles(
        writer: DatabaseWriter,
        variantUUID: String,
        settings: ImportSettings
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
            try writer.applyStyleAdjustments(variantUUID: variantUUID, adjustments: adjustedLayer)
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

    private func applyImportSmartAdjustments(
        writer: DatabaseWriter,
        variantUUID: String,
        imageURL: URL,
        settings: ImportSettings
    ) throws {
        guard settings.smartAdjustmentsEnabled else { return }
        guard let referenceID = settings.smartReferenceVariantUUID else {
            print("[POImporter] Smart Adjustments enabled but no reference set.")
            return
        }
        guard let reference = COSmartAdjustmentManager.shared.reference else {
            print("[POImporter] Smart Adjustments reference \(referenceID) missing analysis data.")
            return
        }

        let targetFace = try COSmartAdjustmentManager.shared.analyzeImage(at: imageURL)

        let deltas = COFaceExposureNormalizer().calculateDeltas(reference: reference, target: targetFace)
        let opacityFactor = max(0.0, min(1.0, settings.adjustmentsOpacity / 100.0))

        let exposureDelta = settings.smartExposureEnabled ? deltas.exposure * opacityFactor : nil
        let kelvinDelta = settings.smartWhiteBalanceEnabled ? deltas.kelvin * opacityFactor : nil
        let tintDelta = settings.smartWhiteBalanceEnabled ? deltas.tint * opacityFactor : nil

        try writer.applySmartAdjustmentDeltas(
            variantUUID: variantUUID,
            exposureDelta: exposureDelta,
            kelvinDelta: kelvinDelta,
            tintDelta: tintDelta
        )
        print("[POImporter] Applied Smart Adjustments (ref \(referenceID)) to \(variantUUID)")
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
