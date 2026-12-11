import Foundation

/// Reconstructed Data Model for Import Metadata (CORE-007).
public struct ImportMetadata {
    public var jobName: String = ""
    public var description: String = ""
    public var copyright: String = ""
    public var caption: String = ""
    
    public init() {}
}

/// Identity and physical location of an asset committed by the importer.
public struct ImportedAsset {
    public let imageUUID: String
    public let variantUUID: String
    public let fileURL: URL
    public let imageProperties: [String: Any]

    public init(
        imageUUID: String,
        variantUUID: String,
        fileURL: URL,
        imageProperties: [String: Any] = [:]
    ) {
        self.imageUUID = imageUUID
        self.variantUUID = variantUUID
        self.fileURL = fileURL
        self.imageProperties = imageProperties
    }
}

/// Reconstructed Data Model for Import Settings.
public struct ImportSettings {
    public enum DestinationFolderType: Int {
        case currentLocation = 0
        case insideCatalog = 1
        case customFolder = 2
    }

    public enum DuplicateHandling: Int, CaseIterable, Identifiable {
        case skip = 0
        case `import` = 1
        case rename = 2

        public var id: Int { rawValue }

        public var displayName: String {
            switch self {
            case .skip: return "Skip"
            case .import: return "Import"
            case .rename: return "Rename"
            }
        }
    }
    
    public enum BackupType: Int {
        case none = 0
        case customPath = 1
    }
    
    public var destinationFolderType: DestinationFolderType = .insideCatalog
    public var destinationCustomPath: String = ""
    public var destinationSubfolderTokens: String = ""
    
    public var backupType: BackupType = .none
    public var backupCustomPath: String = ""
    
    public var namingFormat: String = "[Image Name]"
    public var includeSubfolders: Bool = true
    public var duplicateHandling: DuplicateHandling = .skip

    public var includeRAW: Bool = true
    public var includeJPEG: Bool = true
    public var includeTIFF: Bool = true
    public var includePhotoshop: Bool = true
    public var includeVideo: Bool = false
    
    public var styleUUIDs: [String] = []
    
    // Smart Adjustments (AI-002)
    public var smartAdjustmentsEnabled: Bool = false
    public var smartExposureEnabled: Bool = true
    public var smartWhiteBalanceEnabled: Bool = true
    public var smartStyleUUID: String? = nil
    public var smartReferenceVariantUUID: String? = nil

    // Import Adjustments (UI-Import)
    public enum AdjustmentsStackingOrder: Int, CaseIterable, Identifiable {
        case stylesThenSmartAdjustments = 0
        case smartAdjustmentsThenStyles = 1
        case stylesOnly = 2
        case smartAdjustmentsOnly = 3

        public var id: Int { rawValue }

        public var displayName: String {
            switch self {
            case .stylesThenSmartAdjustments: return "Styles then Smart Adjustments"
            case .smartAdjustmentsThenStyles: return "Smart Adjustments then Styles"
            case .stylesOnly: return "Styles Only"
            case .smartAdjustmentsOnly: return "Smart Adjustments Only"
            }
        }
    }

    public struct AdjustmentMetadataScope {
        public var includeRatings: Bool = true
        public var includeColorTags: Bool = true
        public var includeKeywords: Bool = true
        public var includeCaption: Bool = true
        public var includeCopyright: Bool = true
        public var includeLocation: Bool = false

        public init() {}
    }

    public var adjustmentsStackingOrder: AdjustmentsStackingOrder = .stylesThenSmartAdjustments
    public var adjustmentsOpacity: Double = 100.0
    public var adjustmentsMetadataScope: AdjustmentMetadataScope = AdjustmentMetadataScope()
    
    // EIP Settings (CORE-006)
    public var alwaysUnpackEIP: Bool = false
    public var alwaysPackAsEIP: Bool = false

    // After Import
    public var ejectSourceOnCompletion: Bool = false
    public var openCullViewOnCompletion: Bool = false
    
    public var metadata: ImportMetadata = ImportMetadata()
    
    public init() {}

    public var excludeDuplicates: Bool {
        get { duplicateHandling == .skip }
        set { duplicateHandling = newValue ? .skip : .`import` }
    }
}

extension Notification.Name {
    public static let POImporterDidImportAsset = Notification.Name("POImporterDidImportAssetNotification")
    public static let POImporterDidComplete = Notification.Name("POImporterDidCompleteNotification")
}

/// Reconstructed state tracker for items selected for import.
/// Based on ImporterPickedState metadata in AppCoreShared.
public class ImporterPickedState: ObservableObject {
    @Published public var pickedURLs: Set<URL> = []
    
    public init() {}
    
    public func isPicked(_ url: URL) -> Bool {
        return pickedURLs.contains(normalized(url))
    }
    
    public func setPicked(_ picked: Bool, for url: URL) {
        let normalizedURL = normalized(url)
        if picked {
            pickedURLs.insert(normalizedURL)
        } else {
            pickedURLs.remove(normalizedURL)
        }
    }
    
    public func togglePicked(for url: URL) {
        setPicked(!isPicked(url), for: url)
    }
    
    public func clear() {
        pickedURLs.removeAll()
    }

    public func selectAll(_ urls: [URL]) {
        pickedURLs = Set(urls.map(normalized))
    }
    
    public var count: Int {
        return pickedURLs.count
    }

    private func normalized(_ url: URL) -> URL {
        url.resolvingSymlinksInPath().standardizedFileURL
    }
}
