import Foundation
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
                    let imageUUID = UUID().uuidString
                    let imagePK = try writer.registerImportedImage(
                        uuid: imageUUID,
                        path: destinationURL.path,
                        fileName: destinationURL.lastPathComponent
                    )
                    
                    let variantUUID = UUID().uuidString
                    try writer.createVariant(uuid: variantUUID, imagePK: imagePK)
                    
                    switch self.settings.adjustmentsStackingOrder {
                    case .stylesThenSmartAdjustments:
                        try applyImportStyles(writer: writer, variantUUID: variantUUID)
                        try applyImportSmartAdjustments(writer: writer, variantUUID: variantUUID)
                    case .smartAdjustmentsThenStyles:
                        try applyImportSmartAdjustments(writer: writer, variantUUID: variantUUID)
                        try applyImportStyles(writer: writer, variantUUID: variantUUID)
                    case .stylesOnly:
                        try applyImportStyles(writer: writer, variantUUID: variantUUID)
                    case .smartAdjustmentsOnly:
                        try applyImportSmartAdjustments(writer: writer, variantUUID: variantUUID)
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

    private func applyImportStyles(writer: DatabaseWriter, variantUUID: String) throws {
        guard !settings.styleUUIDs.isEmpty else { return }
        let styleManager = COStyleManager.shared
        var appliedCount = 0
        for styleID in settings.styleUUIDs {
            guard let style = styleManager.style(withID: styleID) else {
                print("[POImporter] Missing style \(styleID) for variant \(variantUUID)")
                continue
            }
            let adjustmentValues = style.adjustments.mapValues { $0.value }
            let (layerAdjustments, metadataAdjustments) = splitAdjustments(adjustmentValues)
            let adjustedLayer = applyOpacity(layerAdjustments, opacity: settings.adjustmentsOpacity)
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
        // TODO: Capture One stores style stack metadata and per-style sources; implement once schema wiring is mapped.
    }

    private func applyImportSmartAdjustments(writer: DatabaseWriter, variantUUID: String) throws {
        guard settings.smartAdjustmentsEnabled else { return }
        guard let referenceID = settings.smartReferenceVariantUUID else {
            print("[POImporter] Smart Adjustments enabled but no reference set.")
            return
        }
        guard let reference = COSmartAdjustmentManager.shared.reference else {
            print("[POImporter] Smart Adjustments reference \(referenceID) missing analysis data.")
            return
        }

        guard let mockImage = CGImage.mock(),
              let targetFace = COFaceExposureNormalizer().analyzeFace(in: mockImage) else {
            print("[POImporter] Smart Adjustments failed to analyze target for \(variantUUID)")
            return
        }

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
            "ZUSMRADIUS",
            "ZUSMTHRESHOLD",
            "ZUSMHALOCONTROL",
            "ZNOISEREDUCTIONAMOUNT",
            "ZNOISEDETAILSAMOUNT",
            "ZCNRAMOUNT",
            "ZFILMGRAINAMOUNT",
            "ZFINEGRAINAMOUNT",
            "ZFILMGRAINDENSITY",
            "ZFILMGRAINGRANULARITY",
            "ZMOIRE",
            "ZLENSRADIALBLUR",
            "ZLENSSHIFT",
            "ZLENSSHIFTDIRECTION",
            "ZLENSSHIFTXY",
            "ZLENSTILT",
            "ZLENSTILTDIRECTION",
            "ZLENSPURPLEFRINGINGAMOUNT"
        ]

        var scaled = adjustments
        for (key, value) in adjustments {
            guard scalableKeys.contains(key) else { continue }
            if let doubleValue = value as? Double {
                scaled[key] = doubleValue * factor
            } else if let floatValue = value as? Float {
                scaled[key] = Float(Double(floatValue) * factor)
            } else if let intValue = value as? Int {
                scaled[key] = Int(Double(intValue) * factor)
            }
        }
        return scaled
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
