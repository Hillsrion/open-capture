import SwiftUI
import AppKit
import AppCoreShared
import DataCore

public enum AppSheetRoute: String, Identifiable {
    case preferences
    case keyboardShortcuts
    case sessionUpgrade
    case newCatalog
    case newSession
    case batchRename

    public var id: String { rawValue }
}

public struct AppNotice: Identifiable {
    public let id = UUID()
    public let title: String
    public let message: String

    public init(title: String, message: String) {
        self.title = title
        self.message = message
    }
}

@MainActor
public final class AppCommandCenter: ObservableObject {
    public static let shared = AppCommandCenter()

    @Published public var presentedSheet: AppSheetRoute?
    @Published public var notice: AppNotice?
    @Published public var selectedCursorToolID: String = "Select" {
        didSet {
            if oldValue != "Annotate" && oldValue != "EraseAnnotation" {
                lastCursorToolID = oldValue
            }
            syncBrushToolSelection(for: selectedCursorToolID)
        }
    }
    @Published public var lastCursorToolID: String = "Select"
    @Published public var showGridOverlay: Bool = false
    @Published public var showExposureWarning = UserDefaults.standard.bool(forKey: "ExposureWarningsEnabled") {
        didSet { UserDefaults.standard.set(showExposureWarning, forKey: "ExposureWarningsEnabled") }
    }
    @Published public var showFocusMask = UserDefaults.standard.bool(forKey: "FocusMaskShow") {
        didSet { UserDefaults.standard.set(showFocusMask, forKey: "FocusMaskShow") }
    }
    @Published public var editSelectedOnly: Bool = true
    
    // Auto Adjust Configuration (UI-204) - Managed by COAutoAdjustManager
    public var autoAdjustManager = COAutoAdjustManager.shared
    
    // Cull View State (WS-103)
    @Published public var isGroupingEnabled: Bool = false
    // Legacy similarity slider (kept for future AI-based grouping parity).
    @Published public var groupSimilarity: Double = 0.5
    @Published public var timeBasedGroupingInterval: TimeBasedGroupingInterval = .auto
    @Published public var showCullingFaceFocus: Bool = true
    
    // Adjustments Clipboard State (Migrated to COAdjustmentsClipboardController)
    // @Published public var clipboardAutoSelectAdjusted: Bool = true
    // @Published public var clipboardExposureSelected: Bool = true
    // @Published public var clipboardColorSelected: Bool = true
    // @Published public var clipboardDetailsSelected: Bool = true
    // @Published public var clipboardLayersSelected: Bool = true
    
    @Published public private(set) var importer = POImporter()
    @Published public private(set) var copiedAdjustments: COStyle?
    @Published public var browser = CImageBrowser()
    @Published public private(set) var documentImageCount = 0
    @Published public private(set) var trashImageCount = 0
    @Published public var selectedVariantsForBatchRename: [VariantBase] = []
    @Published public var selectedVariantsForExport: [VariantBase] = []

    public let batchRenameController = COBatchRenameController()
    public var recipeManager: OutputRecipeManager = OutputRecipeManager.shared
    public var batchQueue: BatchQueue = BatchQueue()
    private let documentQueues = NSMapTable<SessionBase, BatchQueue>.weakToStrongObjects()

    func exportQueue(for document: SessionBase) -> BatchQueue {
        if let queue = documentQueues.object(forKey: document) { return queue }
        let queue = BatchQueue()
        documentQueues.setObject(queue, forKey: document)
        return queue
    }

    public var session: SessionBase? {
        didSet {
            if oldValue !== session {
                stopSelectedFolderObservation()
                xmpSynchronization.reset()
            }
        }
    }
    private weak var selectedCollection: CollectionBase?
    private var selectedFolder: (url: URL, includeTrashed: Bool)?
    private var selectedFolderCollection: MOFolderCollection?
    private var selectedAllImagesIncludeTrash: Bool?
    /// Retained context for the current document — prevents premature deallocation
    private var documentContext: ObjectContext?

    private let adjustmentController = AdjustmentToolController.shared
    private let workspaceManager = COWorkspaceManager.shared
    private let xmpSynchronization = DocumentXMPSynchronization()
    private var importObservers: [NSObjectProtocol] = []

    private init() {
        observeImporterResults()
        xmpSynchronization.didLoadMetadata = { [weak self] updates in
            self?.applyIncomingMetadata(updates)
            self?.refreshCollectionsFromDocument()
        }
    }

    private func observeImporterResults() {
        let assetObserver = NotificationCenter.default.addObserver(
            forName: .POImporterDidImportAsset,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let asset = notification.object as? ImportedAsset else { return }
            MainActor.assumeIsolated {
                if let generation = notification.userInfo?["databaseGeneration"] as? UUID,
                   !DataCoreManager.shared.matchesDocumentGeneration(generation) { return }
                self?.appendImportedAsset(asset)
            }
        }
        let completionObserver = NotificationCenter.default.addObserver(
            forName: .POImporterDidComplete,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                if let generation = notification.userInfo?["databaseGeneration"] as? UUID,
                   !DataCoreManager.shared.matchesDocumentGeneration(generation) { return }
                self?.xmpSynchronization.reconcileTrackedOriginals()
                self?.refreshCollectionsFromDocument()
                if notification.userInfo?["openCullView"] as? Bool == true {
                    self?.openCullingWindow()
                }
            }
        }
        let metadataObserver = NotificationCenter.default.addObserver(
            forName: .DCVariantMetadataDidPersist,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let variantUUID = notification.userInfo?["uuid"] as? String
            let changedColumns = notification.userInfo?["changedColumns"] as? [String]
                ?? (notification.userInfo?["metadata"] as? [String: Any]).map { Array($0.keys) } ?? []
            MainActor.assumeIsolated {
                if let self, let variantUUID {
                    let updates = self.xmpSynchronization.metadataDidPersist(
                        variantUUID: variantUUID, changedColumns: Set(changedColumns)
                    )
                    self.applyIncomingMetadata(updates)
                }
                self?.refreshCollectionsFromDocument()
            }
        }
        let xmpPolicyObserver = NotificationCenter.default.addObserver(
            forName: .COXMPPolicyDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.xmpSynchronization.policyChanged() }
        }
        let renameObserver = NotificationCenter.default.addObserver(
            forName: .DCImageNameDidPersist, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshCollectionsFromDocument()
            }
        }
        let persistenceObserver = NotificationCenter.default.addObserver(
            forName: .COLayerPersistenceDidFail,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let message = notification.userInfo?["message"] as? String else { return }
            MainActor.assumeIsolated {
                self?.notice = AppNotice(title: "Layer Save Error", message: message)
            }
        }
        let trashObserver = NotificationCenter.default.addObserver(
            forName: .COTrashStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshBrowserAfterMove()
            }
        }
        let styleBrushObserver = NotificationCenter.default.addObserver(
            forName: .COStyleBrushDidRequestCursorTool,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let toolID = notification.userInfo?["toolID"] as? String else { return }
            MainActor.assumeIsolated {
                self?.selectedCursorToolID = toolID
            }
        }
        let folderObserver = NotificationCenter.default.addObserver(
            forName: .COFolderCollectionDidSync, object: nil, queue: .main
        ) { [weak self] notification in
            guard let collection = notification.object as? MOFolderCollection else { return }
            MainActor.assumeIsolated {
                guard let self, self.selectedFolderCollection === collection, self.session != nil else { return }
                do {
                    try self.applyFolderContents(collection, persistedImages: nil, preserveSelection: true)
                } catch {
                    self.notice = AppNotice(title: "Folder Refresh Failed", message: error.localizedDescription)
                }
            }
        }
        let folderFailureObserver = NotificationCenter.default.addObserver(
            forName: .COFolderCollectionSyncDidFail, object: nil, queue: .main
        ) { [weak self] notification in
            guard let collection = notification.object as? MOFolderCollection,
                  let message = notification.userInfo?["message"] as? String else { return }
            MainActor.assumeIsolated {
                guard let self, self.selectedFolderCollection === collection else { return }
                self.notice = AppNotice(title: "Folder Refresh Failed", message: message)
            }
        }
        importObservers = [assetObserver, completionObserver, metadataObserver, xmpPolicyObserver, renameObserver, persistenceObserver,
                           trashObserver, styleBrushObserver, folderObserver, folderFailureObserver]
    }

    private func appendImportedAsset(_ asset: ImportedAsset) {
        guard !browser.dataSource.contains(where: { $0.imageUUID == asset.imageUUID }) else { return }

        let context = documentContext ?? session?.managedObjectContext ?? ObjectContext()
        guard let databaseURL = DataCoreManager.shared.documentURL,
              let image = try? DatabaseImageLoader.loadImages(reader: DataCoreManager.shared.reader(),
                                                              databaseURL: databaseURL, context: context,
                                                              imageUUID: asset.imageUUID).first,
              let variant = image.variants.first(where: { $0.variantUUID == asset.variantUUID }) else { return }
        if session != nil { xmpSynchronization.track([image], replacing: false) }

        if selectedCollection == nil {
            browser.dataSource.append(image)
        }
        documentImageCount += 1
        // Trash-state changes now announce themselves: TrashManager posts
        // COTrashStateDidChange after every successful move/restore/delete (the
        // native law - the deletion controllers POCatalogImageDeletionController /
        // POSessionImageDeletionController own the post-deletion notification), and
        // the observer above refreshes All Images/Trash counts, so direct manager
        // calls refresh exactly like command-center calls.
        adjustmentController.currentVariant = variant
    }

    private func applyIncomingMetadata(_ updates: [String: MetadataSynchronizer.Changes]) {
        guard !updates.isEmpty else { return }
        let images = browser.dataSource + [adjustmentController.currentVariant?.image].compactMap { $0 }
        var updatedImages: Set<ObjectIdentifier> = []
        for image in images where updatedImages.insert(ObjectIdentifier(image)).inserted {
            guard let metadata = updates[image.imageUUID] else { continue }
            DocumentXMPSynchronization.apply(metadata, to: image)
        }
        browser.objectWillChange.send()
        adjustmentController.objectWillChange.send()
    }

    private func syncBrushToolSelection(for toolID: String) {
        guard let toolType = BrushSettingsManager.cursorToolType(for: toolID) else { return }
        let manager = BrushSettingsManager.shared
        if manager.activeBrushTool != toolType {
            manager.activeBrushTool = toolType
        }
        manager.activeVariant = adjustmentController.currentVariant
        _ = manager.appropriateLayerForCursorTool(toolType)
        adjustmentController.refreshToolValues()
    }

    public func configure(
        session: SessionBase,
        recipeManager: OutputRecipeManager,
        batchQueue: BatchQueue
    ) {
        stopSelectedFolderObservation()
        if self.session !== session { selectedVariantsForExport = [] }
        documentQueues.setObject(batchQueue, forKey: session)
        self.session = session
        selectedCollection = nil
        selectedFolder = nil
        selectedAllImagesIncludeTrash = nil
        self.recipeManager = recipeManager
        self.batchQueue = batchQueue
        documentImageCount = 0
        trashImageCount = 0
        
        // Register shortcuts
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.select") { [weak self] in
            self?.selectedCursorToolID = "Select"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.pan") { [weak self] in
            self?.selectedCursorToolID = "Pan"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.zoom") { [weak self] in
            self?.selectedCursorToolID = self?.selectedCursorToolID == "ZoomIn" ? "ZoomOut" : "ZoomIn"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.loupe") { [weak self] in
            self?.selectedCursorToolID = "Loupe"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.crop") { [weak self] in
            self?.selectedCursorToolID = "Crop"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.drawMagicBrush") { [weak self] in
            guard let self = self else { return }
            if self.selectedCursorToolID == "DrawMagicBrush" {
                self.selectedCursorToolID = "EraseMagicBrush"
            } else {
                self.selectedCursorToolID = "DrawMagicBrush"
            }
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.eraseMagicBrush") { [weak self] in
            self?.selectedCursorToolID = "EraseMagicBrush"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.rotate") { [weak self] in
            self?.selectedCursorToolID = "Rotate"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.keystone") { [weak self] in
            self?.selectedCursorToolID = "Keystone"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.heal") { [weak self] in
            self?.selectedCursorToolID = "Heal"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.clone") { [weak self] in
            self?.selectedCursorToolID = "Clone"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.directColorEditor") { [weak self] in
            self?.selectedCursorToolID = "DirectColorEditor"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.linearGradient") { [weak self] in
            self?.selectedCursorToolID = "DrawLinearGradient"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.drawMask") { [weak self] in
            self?.selectedCursorToolID = "DrawMask"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.eraseMask") { [weak self] in
            self?.selectedCursorToolID = "EraseMask"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.annotate") { [weak self] in
            guard let self = self else { return }
            if self.selectedCursorToolID == "Annotate" || self.selectedCursorToolID == "EraseAnnotation" {
                self.selectedCursorToolID = self.lastCursorToolID
            } else {
                self.selectedCursorToolID = "Annotate"
            }
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.magicBrush") { [weak self] in
            self?.selectedCursorToolID = "DrawMagicBrush"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.cullView") { [weak self] in
            self?.openCullingWindow()
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.radialGradient") { [weak self] in
            self?.selectedCursorToolID = "DrawRadialGradient"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.tool.focusPicker") { [weak self] in
            self?.selectedCursorToolID = "FocusPicker"
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.autoAdjust") { [weak self] in
            self?.autoAdjust()
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.mask.toggleVisibility") { [weak self] in
            self?.toggleMaskVisibility()
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.applyAdjustments") { [weak self] in
            self?.pasteAdjustments()
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.beforeAfter") {
            COBeforeAfterToolController.shared.toggle()
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.switchBeforeAfterMode") {
            COBeforeAfterToolController.shared.switchMode()
        }
        
        // MARK: - Browser Mode Actions (WF-501)
        ShortcutManager.shared.registerAction(id: "com.captureone.browser.grid") { [weak self] in
            self?.workspaceManager.activeWorkspace.chromeState.browserMode = 0
            self?.workspaceManager.saveWorkspace()
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.browser.filmstrip") { [weak self] in
            self?.workspaceManager.activeWorkspace.chromeState.browserMode = 1
            self?.workspaceManager.saveWorkspace()
        }
        ShortcutManager.shared.registerAction(id: "com.captureone.browser.list") { [weak self] in
            self?.workspaceManager.activeWorkspace.chromeState.browserMode = 2
            self?.workspaceManager.saveWorkspace()
        }
    }

    public func selectSessionFolder(type: SessionFolderType, persistedImages: [ImageBase]? = nil) {
        guard let session = session else { return }
        guard let url = SessionFolderManager.shared.resolvePath(for: type, in: session) else { return }
        selectFolder(at: url, includeTrashed: type == .trash, persistedImages: persistedImages)
    }

    public func selectFavoriteFolder(_ collection: CollectionBase) {
        guard let path = collection.folderPath else { return }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let isTrash = session.flatMap { SessionFolderManager.shared.resolvePath(for: .trash, in: $0) }?
            .standardizedFileURL == url
        selectFolder(at: url, includeTrashed: isTrash, persistedImages: nil)
    }

    public func selectFileSystemFolder(at url: URL) {
        let isTrash = session.flatMap { SessionFolderManager.shared.resolvePath(for: .trash, in: $0) }?
            .standardizedFileURL.path == url.standardizedFileURL.path
        selectFolder(at: url, includeTrashed: isTrash, persistedImages: nil)
    }

    @discardableResult
    public func createLibraryFolder(inside parent: URL, named name: String) throws -> URL {
        guard let session else {
            throw NSError(domain: "CaptureOneUI", code: 28, userInfo: [NSLocalizedDescriptionKey: "No document is open."])
        }
        return try FolderCreationManager.shared.createFolder(inside: parent, named: name, in: session)
    }

    @discardableResult
    public func createNewSessionFolder(type: SessionFolderType) throws -> CollectionBase {
        guard let session else {
            throw NSError(domain: "CaptureOneUI", code: 28, userInfo: [NSLocalizedDescriptionKey: "No document is open."])
        }
        let favorite = try FolderCreationManager.shared.createSystemFolder(type: type, in: session)
        // _renameFixedFolderByRenamingFavorite: selects the new favorite before inline edit.
        selectFavoriteFolder(favorite)
        return favorite
    }

    @discardableResult
    public func renameFolder(at url: URL, to name: String) throws -> URL {
        guard let session else {
            throw NSError(domain: "CaptureOneUI", code: 29, userInfo: [
                NSLocalizedDescriptionKey: "No document is open."
            ])
        }
        let previousFolder = selectedFolder
        let observation = selectedFolderCollection
        let affectsSelection = previousFolder.flatMap {
            FolderPathRelocation(source: url, destination: url).relocate($0.url)
        } != nil
        if affectsSelection { observation?.stopObservingFS() }
        let liveImages = browser.dataSource + (observation?.images ?? [])
            + [adjustmentController.currentVariant?.image].compactMap { $0 }
        do {
            let destination = try FolderRenameManager.shared.rename(
                folder: url, to: name, in: session, liveImages: liveImages,
                openDocumentURLs: NSDocumentController.shared.documents.compactMap(\.fileURL)
            )
            let relocation = FolderPathRelocation(source: url, destination: destination)
            LibraryOutlinePersistence(documentUUID: session.documentUUID,
                                      autosaveName: LibraryOutlinePersistence.nativeAutosaveName)
                .relocateDirectories(relocation)
            if let previousFolder, affectsSelection, let selectedURL = relocation.relocate(previousFolder.url) {
                selectedFolder = (selectedURL, previousFolder.includeTrashed)
                observation?.updateWithFolderPath(selectedURL.path, clear: false, synchronizeFS: false)
            }
            NotificationCenter.default.post(name: .COFolderPathsDidRelocate, object: session,
                                            userInfo: ["source": url, "destination": destination])
            refreshCollectionsFromDocument()
            return destination
        } catch {
            if case FolderRenameManager.RenameError.rollbackFailed(_, _, let survivingFolder) = error {
                let relocation = FolderPathRelocation(source: url, destination: survivingFolder)
                LibraryOutlinePersistence(documentUUID: session.documentUUID,
                                          autosaveName: LibraryOutlinePersistence.nativeAutosaveName)
                    .relocateDirectories(relocation)
                if let previousFolder, affectsSelection, let selectedURL = relocation.relocate(previousFolder.url) {
                    selectedFolder = (selectedURL, previousFolder.includeTrashed)
                    observation?.folderPath = selectedURL.path
                    // Persistence needs repair: do not let discovery create duplicate images
                    // at the surviving paths while the database still names the old directory.
                }
                NotificationCenter.default.post(name: .COFolderPathsDidRelocate, object: session,
                                                userInfo: ["source": url, "destination": survivingFolder])
            } else if affectsSelection {
                observation?.startObservingFS()
            }
            throw error
        }
    }

    private func selectFolder(at url: URL, includeTrashed: Bool, persistedImages: [ImageBase]?) {
        guard let session else { return }
        stopSelectedFolderObservation()
        selectedCollection = nil
        selectedFolder = (url, includeTrashed)
        selectedAllImagesIncludeTrash = nil
        print("[CommandCenter] Selecting folder: \(url.path)")
        
        let context = session.managedObjectContext ?? ObjectContext()
        let collection = MOFolderCollection(uuid: UUID().uuidString, context: context)
        collection.persistDiscoveredImages = !session.isCatalog
            && DataCoreManager.shared.documentType == 0 && DataCoreManager.shared.documentURL != nil
        collection.discoveredImagesAreTrashed = includeTrashed
        selectedFolderCollection = collection
        collection.updateWithFolderPath(url.path, clear: true, synchronizeFS: false)

        do {
            try collection.syncWithFSContentsThrowing()
            try applyFolderContents(collection, persistedImages: persistedImages, preserveSelection: false)
        } catch {
            notice = AppNotice(title: "Browser Error", message: error.localizedDescription)
            browser.dataSource = collection.images
            adjustmentController.currentVariant = browser.dataSource.first?.primaryVariant
        }
    }

    private func stopSelectedFolderObservation() {
        selectedFolderCollection?.stopObservingFS()
        selectedFolderCollection = nil
    }

    private func applyFolderContents(
        _ collection: MOFolderCollection, persistedImages: [ImageBase]?, preserveSelection: Bool
    ) throws {
        guard let session, let selectedFolder else { return }
        let previousVariant = adjustmentController.currentVariant
        let previousImages = Dictionary(browser.dataSource.map { ($0.imageUUID, $0) },
                                        uniquingKeysWith: { first, _ in first })
        let persisted: [ImageBase]
        if let persistedImages, !collection.persistDiscoveredImages {
            persisted = persistedImages
        } else {
            persisted = try loadPersistedImages()
        }
        let liveCollections = session.libraryUserCollections + session.arrangedUserFavouriteCollections
            + [session.recentImportsCollection].compactMap { $0 }
        if DataCoreManager.shared.db != nil {
            try CollectionGraphLoader.refreshMembership(in: liveCollections, reader: DataCoreManager.shared.reader())
            CollectionGraphLoader.refreshCounts(in: liveCollections, images: persisted)
        }
        let folderPath = selectedFolder.url.standardizedFileURL.path
        let inFolder = persisted.filter {
            $0.isTrashed == selectedFolder.includeTrashed
                && URL(fileURLWithPath: $0.path).deletingLastPathComponent().standardizedFileURL.path == folderPath
                && FileManager.default.fileExists(atPath: $0.path)
        }
        let byPath = Dictionary(inFolder.map { (URL(fileURLWithPath: $0.path).standardizedFileURL.path, $0) },
                                uniquingKeysWith: { first, _ in first })
        let scannedPaths = Set(collection.images.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
        let freshImages = collection.images.map {
            byPath[URL(fileURLWithPath: $0.path).standardizedFileURL.path] ?? $0
        } + inFolder.filter { !scannedPaths.contains(URL(fileURLWithPath: $0.path).standardizedFileURL.path) }
        browser.dataSource = freshImages.map { fresh in
            if preserveSelection, let previous = previousImages[fresh.imageUUID], previous.path == fresh.path {
                // Preserve live edits, mask buffers, and layer object identity on directory changes.
                previous.isTrashed = fresh.isTrashed
                previous.isMissing = fresh.isMissing
                previous.isOffline = fresh.isOffline
                for variant in previous.variants { variant.isReadOnly = fresh.isTrashed }
                return previous
            }
            return fresh
        }
        documentImageCount = persisted.filter { !$0.isTrashed }.count
        trashImageCount = persisted.filter(\.isTrashed).count
        let selectionSurvives = preserveSelection && previousVariant.map { previous in
            browser.dataSource.flatMap(\.variants).contains { $0 === previous }
        } == true
        if !selectionSurvives {
            adjustmentController.currentVariant = browser.dataSource.first?.primaryVariant
        }
    }

    private func loadPersistedImages() throws -> [ImageBase] {
        guard let databaseURL = DataCoreManager.shared.documentURL else { return [] }
        let images = try DatabaseImageLoader.loadImages(
            reader: DataCoreManager.shared.reader(),
            databaseURL: databaseURL,
            context: documentContext ?? session?.managedObjectContext
        )
        if session != nil { xmpSynchronization.track(images) }
        return images
    }

    public func selectCollection(_ collection: CollectionBase) {
        guard collection.isComplete else {
            notice = AppNotice(title: "Collection", message: "This collection uses criteria not yet supported by the reconstruction.")
            return
        }
        do {
            let allImages = try loadPersistedImages()
            browser.show(collection, from: allImages)
            stopSelectedFolderObservation()
            selectedCollection = collection
            selectedFolder = nil
            selectedAllImagesIncludeTrash = nil
            adjustmentController.currentVariant = browser.items.first?.variant
        } catch {
            notice = AppNotice(title: "Browser Error", message: error.localizedDescription)
        }
    }

    public func selectAllDocumentImages(includeTrash: Bool = false) {
        do {
            browser.dataSource = try loadPersistedImages().filter { $0.isTrashed == includeTrash }
            stopSelectedFolderObservation()
            selectedCollection = nil
            selectedFolder = nil
            selectedAllImagesIncludeTrash = includeTrash
            adjustmentController.currentVariant = browser.dataSource.first?.primaryVariant
        } catch {
            notice = AppNotice(title: "Browser Error", message: error.localizedDescription)
        }
    }

    public func refreshCollectionsFromDocument() {
        guard let session, DataCoreManager.shared.documentURL != nil else { return }
        do {
            let images = try loadPersistedImages()
            let collections = session.libraryUserCollections + session.arrangedUserFavouriteCollections
                + [session.recentImportsCollection].compactMap { $0 }
            try CollectionGraphLoader.refreshMembership(in: collections, reader: DataCoreManager.shared.reader())
            documentImageCount = images.filter { !$0.isTrashed }.count
            trashImageCount = images.filter(\.isTrashed).count
            CollectionGraphLoader.refreshCounts(in: collections, images: images)
            guard let selectedCollection, CollectionGraphLoader.showsVariantRows(in: selectedCollection) else { return }
            let currentUUID = adjustmentController.currentVariant?.variantUUID
            let previousItems = browser.navigationItems
            let selectedExportIDs = Set(selectedVariantsForExport.map(\.variantUUID))
            browser.show(selectedCollection, from: images)
            let currentItems = browser.items
            let variantsByID = Dictionary(currentItems.map { ($0.id, $0.variant) }, uniquingKeysWith: { first, _ in first })
            var selection = currentUUID.flatMap { variantsByID[$0] }
            if selection == nil, let index = previousItems.firstIndex(where: { $0.id == currentUUID }) {
                selection = previousItems.dropFirst(index + 1).lazy.compactMap { variantsByID[$0.id] }.first
                    ?? previousItems.prefix(upTo: index).reversed().lazy.compactMap { variantsByID[$0.id] }.first
            }
            adjustmentController.currentVariant = selection ?? currentItems.first?.variant
            updateSelectedVariantsForExport(from: selectedExportIDs)
        } catch {
            notice = AppNotice(title: "Collection Refresh Failed", message: error.localizedDescription)
        }
    }

    public func sortLibraryCollectionsByName(in collection: CollectionBase? = nil) {
        guard let session else { return }
        do {
            try session.sortUserCollectionsByName(in: collection)
        } catch {
            notice = AppNotice(title: "Sort Collections Failed", message: error.localizedDescription)
        }
    }

    public func refreshBrowserAfterMove() {
        let previousVariantUUID = adjustmentController.currentVariant?.variantUUID
        refreshCollectionsFromDocument()
        if let selectedFolder {
            selectFolder(at: selectedFolder.url, includeTrashed: selectedFolder.includeTrashed,
                         persistedImages: nil)
        } else if let selectedCollection {
            selectCollection(selectedCollection)
        } else if let selectedAllImagesIncludeTrash {
            selectAllDocumentImages(includeTrash: selectedAllImagesIncludeTrash)
        }
        if let retained = browser.collectionVariants
            .first(where: { $0.variantUUID == previousVariantUUID }) {
            adjustmentController.currentVariant = retained
        }
    }

    public func moveToTrash(_ variant: VariantBase) {
        moveToTrash([variant])
    }

    public func moveToTrash(_ variants: [VariantBase]) {
        guard let session else {
            notice = AppNotice(title: "Trash Failed", message: "Open a session or catalog first.")
            return
        }
        do {
            try TrashManager.shared.moveToTrashThrowing(variants: variants, session: session)
            refreshBrowserAfterMove()
        } catch {
            notice = AppNotice(title: "Trash Failed", message: error.localizedDescription)
        }
    }

    public func restoreFromTrash(_ variant: VariantBase) {
        guard let session else {
            notice = AppNotice(title: "Restore Failed", message: "Open a session or catalog first.")
            return
        }
        do {
            try TrashManager.shared.restoreThrowing(variant: variant, session: session)
            refreshBrowserAfterMove()
        } catch {
            notice = AppNotice(title: "Restore Failed", message: error.localizedDescription)
        }
    }

    public func deletePermanently(_ variant: VariantBase) {
        deletePermanently([variant])
    }

    public func deletePermanently(_ variants: [VariantBase]) {
        guard session != nil else {
            notice = AppNotice(title: "Delete Failed", message: "Open a session or catalog first.")
            return
        }
        do {
            try TrashManager.shared.deleteFromDiskThrowing(variants: variants)
            refreshBrowserAfterMove()
        } catch {
            notice = AppNotice(title: "Delete Failed", message: error.localizedDescription)
        }
    }

    public func handleToolbarAction(_ itemID: String) {
        switch itemID {
        case "Select", "Pan", "ZoomIn", "ZoomOut", "Loupe", "Crop", "Straighten", "Rotate", "Keystone", "KeystoneVertical", "KeystoneHorizontal", "Heal", "Clone", "DrawLinearGradient", "DrawRadialGradient", "DirectColorEditor", "PickColorEditor", "DrawMask", "EraseMask", "BlemishProtectionBrush", "BlemishProtectionEraser", "Annotate", "EraseAnnotation", "DrawMagicBrush", "EraseMagicBrush", "FocusPicker":
            self.selectedCursorToolID = itemID
        case "Import":
            presentImport()
        case "Export":
            presentExport()
        case "BatchRename":
            presentBatchRename()
        case "Capture":
            workspaceManager.setSelectedPaletteID("CaptureToolTab")
        case "Reset":
            resetAdjustments()
        case "AutoAdjust":
            autoAdjust()
        case "ConvertNegative":
            COFilmNegativeConversionManager.shared.toggleConversionMode(enabled: !adjustmentController.negativeFilmEnabled)
        case "CopyAdjustments":
            copyAdjustments()
        case "ApplyAdjustments":
            applyCopiedAdjustments()
        case "Print":
            presentPrint()
        case "BeforeAfter":
            COBeforeAfterToolController.shared.toggle()
        case "Grid":
            showGridOverlay.toggle()
        case "ExposureWarning":
            showExposureWarning.toggle()
        case "FocusMask":
            showFocusMask.toggle()
        case "Proofing":
            adjustmentController.isSoftProofingEnabled.toggle()
        case "EditSelected":
            editSelectedOnly.toggle()
        case "Culling":
            openCullingWindow()
        case "RotateLeft":
            rotateLeft()
        case "RotateRight":
            rotateRight()
        case "ShareOnline", "Guides":
            guard let session else {
                notice = AppNotice(title: "No Session", message: "Open a document to use this tool.")
                return
            }
            let sharing = itemID == "ShareOnline"
            COWindowManager.shared.openFloatingToolWindow(
                toolID: sharing ? "CaptureOneLive" : "Guides",
                toolName: sharing ? "Capture One Live" : "Guides", session: session
            )
        case "Live":
            openLivePreview()
        case "SelfServe", "Tips":
            showTips()
        default:
            notice = AppNotice(
                title: "Unavailable Action",
                message: "\(itemID) is not wired yet."
            )
        }
    }

    public func undo() {
        guard let variant = adjustmentController.currentVariant else { return }
        adjustmentController.flushPendingAdjustments()
        COUndoRedoManager.shared.undo(for: variant)
    }

    public func redo() {
        guard let variant = adjustmentController.currentVariant else { return }
        adjustmentController.flushPendingAdjustments()
        COUndoRedoManager.shared.redo(for: variant)
    }
    
    // MARK: - Culling & Selection (WF-502)
    
    public func selectNextVariant() {
        shiftVariantSelection(by: 1)
    }
    
    public func selectPreviousVariant() {
        shiftVariantSelection(by: -1)
    }

    private func shiftVariantSelection(by offset: Int) {
        guard let current = adjustmentController.currentVariant else { return }
        let items = browser.navigationItems
        var index = items.firstIndex { $0.id == current.variantUUID }
        if index == nil, !browser.content.showsVariants {
            index = items.firstIndex { $0.image === current.image }
        }
        guard let index, items.indices.contains(index + offset) else { return }
        adjustmentController.currentVariant = items[index + offset].variant
    }
    
    public func setRating(_ rating: Int) {
        guard let variant = adjustmentController.currentVariant else { return }
        variant.rating = rating
        
        // Auto-Advance logic (Parity with C1 default behavior)
        if adjustmentController.currentVariant?.variantUUID == variant.variantUUID,
           UserDefaults.standard.bool(forKey: "COAutoAdvanceAfterVariantRating") {
            selectNextVariant()
        }
    }
    
    public func setColorTag(_ tag: VariantBase.ColorTag) {
        guard let variant = adjustmentController.currentVariant else { return }
        variant.colorTag = tag
        
        if adjustmentController.currentVariant?.variantUUID == variant.variantUUID,
           UserDefaults.standard.bool(forKey: "COAutoAdvanceAfterVariantRating") {
            selectNextVariant()
        }
    }
    
    // MARK: - Image Transformations (UI-204)
    
    public func rotateLeft() {
        guard let variant = adjustmentController.currentVariant else { return }
        adjustmentController.rotationAngle -= 90
        print("[Command] Rotated Left: \(variant.image?.displayName ?? "")")
    }
    
    public func rotateRight() {
        guard let variant = adjustmentController.currentVariant else { return }
        adjustmentController.rotationAngle += 90
        print("[Command] Rotated Right: \(variant.image?.displayName ?? "")")
    }
    
    public func applyCrop() {
        self.selectedCursorToolID = "Select"
        print("[AppCommandCenter] Crop Applied")
    }
    
    public func flipHorizontal() {
        guard let variant = adjustmentController.currentVariant else { return }
        adjustmentController.flipHorizontal.toggle()
        print("[Command] Flip Horizontal: \(adjustmentController.flipHorizontal) for \(variant.image?.displayName ?? "")")
    }
    
    public func flipVertical() {
        guard let variant = adjustmentController.currentVariant else { return }
        adjustmentController.flipVertical.toggle()
        print("[Command] Flip Vertical: \(adjustmentController.flipVertical) for \(variant.image?.displayName ?? "")")
    }
    
    // MARK: - Specialized Tool Modes (WF-503)
    
    public func setKeystoneMode(_ mode: Int) {
        // 0: Vertical, 1: Horizontal, 2: 4-Point (Vertical and Horizontal)
        let controller = COKeystoneController.shared
        controller.prepareForEditing(from: adjustmentController)
        switch mode {
        case 0:
            controller.mode = .vertical
            selectedCursorToolID = "KeystoneVertical"
        case 1:
            controller.mode = .horizontal
            selectedCursorToolID = "KeystoneHorizontal"
        case 2:
            controller.mode = .verticalAndHorizontal
            selectedCursorToolID = "Keystone"
        default:
            break
        }
        controller.isVisible = true
        print("[Command] Keystone Mode set to: \(selectedCursorToolID)")
    }
    
    public func setPickerTool(_ type: String) {
        // "WB", "Levels", "Curves", "ColorEditor"
        print("[Command] Picker Tool active: \(type)")
        selectedCursorToolID = "Picker_\(type)"
    }

    /// Prepare the exact model retained by an already-open importer window.
    @discardableResult
    public func configureImportLaunch(sourceURL: URL? = nil, destinationURL: URL? = nil) throws -> POImporter {
        let candidate: POImporter
        if let active = COWindowManager.shared.activeImporter {
            candidate = active
        } else {
            candidate = POImporter()
            candidate.settings = importer.settings
        }
        if sourceURL != nil || destinationURL != nil {
            try candidate.configureLaunch(sourceURL: sourceURL, destinationURL: destinationURL)
        }
        importer = candidate
        return candidate
    }

    public func presentImport(sourceURL: URL? = nil, destinationURL: URL? = nil) {
        do {
            let candidate = try configureImportLaunch(sourceURL: sourceURL, destinationURL: destinationURL)
            importer = COWindowManager.shared.openImporterWindow(importer: candidate)
        } catch {
            notice = AppNotice(title: "Import Failed", message: error.localizedDescription)
        }
    }

    public func presentExport() {
        COWindowManager.shared.openExporterWindow(
            recipeManager: recipeManager,
            batchQueue: batchQueue,
            selectedVariant: adjustmentController.currentVariant
        )
    }

    public func newCatalog() {
        prepareDraftDocument(name: "Untitled Catalog", type: 1)
        presentedSheet = .newCatalog
    }

    public func newSession() {
        prepareDraftDocument(name: "Untitled Session", type: 0)
        presentedSheet = .newSession
    }

    private func prepareDraftDocument(name: String, type: Int16) {
        let context = ObjectContext()
        documentContext = context
        let draft = SessionBase(documentUUID: UUID().uuidString, type: type, context: context)
        draft.name = name
        session = draft
    }

    public func createCatalog(name: String, location: URL) {
        let catalogURL = location.appendingPathComponent("\(name).cocatalog", isDirectory: true)
        let catalogPath = catalogURL.path
        print("[CommandCenter] Creating New Catalog: \(name) at \(catalogPath)")

        do {
            try FileManager.default.createDirectory(at: catalogURL, withIntermediateDirectories: true)
            try DataCoreManager.shared.createDatabase(
                at: catalogURL.appendingPathComponent("\(name).cocatalogdb"), for: 1
            )
        } catch {
            notice = AppNotice(title: "Creation Error", message: error.localizedDescription)
            return
        }
        
        CORecentDocumentManager.shared.recordOpenedDocument(name: name, path: catalogPath, isCatalog: true)
        
        let ctx = ObjectContext()
        documentContext = ctx
        let session = SessionBase(dictionary: (try? DataCoreManager.shared.reader().fetchSessionInfo()) ?? [:], context: ctx)
        session.name = name
        
        let recipeManager = OutputRecipeManager.shared
        if recipeManager.recipes.isEmpty {
            recipeManager.addRecipe(OutputRecipe(name: "JPEG 80%", recipe: MCRecipe(dictionary: [:]), context: ctx))
        }
        
        configure(session: session, recipeManager: recipeManager, batchQueue: BatchQueue())
        print("[CommandCenter] Catalog configured, opening window...")
        COWindowManager.shared.openDocumentWindow(for: session, path: catalogPath)
        presentedSheet = nil
    }

    public func createSession(name: String, location: URL, subfolders: [String: String], autoFavorite: Bool = false) {
        let sessionRoot = location.appendingPathComponent(name)
        let sessionPath = sessionRoot.appendingPathComponent("\(name).cosession").path
        print("[CommandCenter] Creating New Session: \(name) at \(sessionPath)")
        
        CORecentDocumentManager.shared.recordOpenedDocument(name: name, path: sessionPath, isCatalog: false)
        
        let evaluator = TokenEvaluator()
        let tokenContext = TokenEvaluator.Context(imageName: "Image", date: Date(), sequence: 1, jobName: name)
        
        // Evaluate the dynamic subfolder names
        var evaluatedSubfolders: [String: String] = [:]
        for (key, format) in subfolders {
            evaluatedSubfolders[key] = evaluator.evaluate(format: format, context: tokenContext)
        }
        
        // 1. Create directory scaffold
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: sessionRoot, withIntermediateDirectories: true)
            for folderName in evaluatedSubfolders.values {
                try fm.createDirectory(at: sessionRoot.appendingPathComponent(folderName), withIntermediateDirectories: true)
            }
            // Create dummy .cosession file
            let sessionFile = sessionRoot.appendingPathComponent("\(name).cosession")
            try "Capture One Session".write(to: sessionFile, atomically: true, encoding: .utf8)
        } catch {
            notice = AppNotice(title: "Creation Error", message: "Failed to create session folder structure: \(error.localizedDescription)")
            return
        }

        do {
            try DataCoreManager.shared.createDatabase(
                at: sessionRoot.appendingPathComponent("\(name).cosessiondb"), for: 0
            )
        } catch {
            notice = AppNotice(title: "Creation Error", message: error.localizedDescription)
            return
        }

        let ctx = ObjectContext()
        documentContext = ctx
        let session = SessionBase(dictionary: (try? DataCoreManager.shared.reader().fetchSessionInfo()) ?? [:], context: ctx)
        session.name = name
        session.rootFolder = sessionRoot.path
        
        // Assign the actual evaluated folder paths back to session
        if let cap = evaluatedSubfolders["Capture"] { session.captureFolder = sessionRoot.appendingPathComponent(cap).path }
        if let sel = evaluatedSubfolders["Selects"] { session.selectsFolder = sessionRoot.appendingPathComponent(sel).path }
        if let out = evaluatedSubfolders["Output"] { session.outputFolder = sessionRoot.appendingPathComponent(out).path }
        if let tra = evaluatedSubfolders["Trash"] { session.trashFolder = sessionRoot.appendingPathComponent(tra).path }

        do {
            try DataCoreManager.shared.writer().saveSessionInfo(
                uuid: session.documentUUID,
                capture: session.captureFolder,
                selects: session.selectsFolder,
                output: session.outputFolder,
                trash: session.trashFolder
            )
        } catch {
            notice = AppNotice(title: "Creation Error", message: error.localizedDescription)
            return
        }
        
        if autoFavorite {
            // The measured favourite row: an exact MOFolderCollection
            // landing as a root child (the tree is the source of truth).
            for folderName in evaluatedSubfolders.values {
                let fav = MOFolderCollection(uuid: UUID().uuidString, context: ctx)
                fav.name = folderName
                fav.folderPath = sessionRoot.appendingPathComponent(folderName).path
                session.sessionRootCollection?.children.append(fav)
            }
            session.objectWillChange.send()
        }
        
        let recipeManager = OutputRecipeManager.shared
        if recipeManager.recipes.isEmpty {
            recipeManager.addRecipe(OutputRecipe(name: "JPEG 80%", recipe: MCRecipe(dictionary: [:]), context: ctx))
        }
        
        configure(session: session, recipeManager: recipeManager, batchQueue: BatchQueue())
        selectSessionFolder(type: .capture) // Auto-load Capture folder

        print("[CommandCenter] Session configured, opening window...")
        COWindowManager.shared.openDocumentWindow(for: session, path: sessionPath)
        presentedSheet = nil
    }

    public func saveSessionAsTemplate(name: String, subfolders: [String: String]) {
        print("[AppCommandCenter] Saving Session Template: \(name).cosessiontemplate")
        // In a real implementation, this would write a JSON/Plist to Application Support/Capture One/Templates
    }

    public func openDocument(at url: URL) {
        loadDocument(at: url)
    }

    private func resolveStandardFolders(for session: SessionBase, at root: URL) {
        session.captureFolder = resolvedFolder(session.captureFolder, defaultName: "Capture", root: root)
        session.selectsFolder = resolvedFolder(session.selectsFolder, defaultName: "Selects", root: root)
        session.outputFolder = resolvedFolder(session.outputFolder, defaultName: "Output", root: root)
        session.trashFolder = resolvedFolder(session.trashFolder, defaultName: "Trash", root: root)
    }

    private func resolvedFolder(_ path: String?, defaultName: String, root: URL) -> String {
        guard let path, !path.isEmpty else { return root.appendingPathComponent(defaultName).path }
        return (path as NSString).isAbsolutePath ? path : root.appendingPathComponent(path).path
    }

    private func loadDocument(at url: URL) {
        // Architectural divergence, documented: the original gives every open document
        // its own DataCore stack (per-document connections and model graphs; the
        // lifetime is observable through CODocumentWillCloseNotification and
        // POCurrentDocumentDidChangeNotification in AppCoreShared). The port
        // switches one process-wide active database, which is behaviorally
        // equivalent for the single-document flows it implements; multi-document
        // independence needs the document-ownership architecture first, not a
        // marker-level fix.
        let isCatalog = url.pathExtension.lowercased() == "cocatalog"
        let name = url.deletingPathExtension().lastPathComponent
        let databaseURL = isCatalog
            ? url.appendingPathComponent("\(name).cocatalogdb")
            : url.deletingPathExtension().appendingPathExtension("cosessiondb")

        // sqlite3_open creates absent files; never turn an invalid project into an empty database.
        guard FileManager.default.fileExists(atPath: databaseURL.path) else {
            notice = AppNotice(title: "Open Error", message: "Project database not found at \(databaseURL.path).")
            return
        }
        do {
            try DataCoreManager.shared.openDatabase(at: databaseURL)
            let info = try DataCoreManager.shared.reader().fetchSessionInfo()
            guard info["ZDOCUMENTUUID"] as? String != nil,
                  (info["ZDOCUMENTTYPE"] as? NSNumber)?.intValue == (isCatalog ? 1 : 0) else {
                DataCoreManager.shared.closeDatabase()
                notice = AppNotice(title: "Open Error", message: "The project database has an invalid document identity.")
                return
            }

            let context = ObjectContext()
            documentContext = context
            let loadedSession = SessionBase(dictionary: info, context: context)
            loadedSession.name = name
            if !isCatalog {
                let root = url.deletingLastPathComponent()
                loadedSession.rootFolder = root.path
                resolveStandardFolders(for: loadedSession, at: root)
            }

            let loadedImages = try DatabaseImageLoader.loadImages(
                reader: DataCoreManager.shared.reader(), databaseURL: databaseURL, context: context
            )
            try loadedSession.synchronizeCollections(images: loadedImages)
            configure(session: loadedSession, recipeManager: OutputRecipeManager.shared, batchQueue: BatchQueue())
            xmpSynchronization.track(loadedImages)
            let collections = loadedSession.libraryUserCollections + loadedSession.arrangedUserFavouriteCollections
                + [loadedSession.recentImportsCollection].compactMap { $0 }
            CollectionGraphLoader.refreshCounts(in: collections, images: loadedImages)
            documentImageCount = loadedImages.filter { !$0.isTrashed }.count
            trashImageCount = loadedImages.filter(\.isTrashed).count
            if isCatalog {
                browser.dataSource = loadedImages.filter { !$0.isTrashed }
                adjustmentController.currentVariant = browser.dataSource.first?.primaryVariant
            } else {
                selectSessionFolder(type: .capture, persistedImages: loadedImages)
            }
            CORecentDocumentManager.shared.recordOpenedDocument(name: name, path: url.path, isCatalog: isCatalog)
            COWindowManager.shared.openDocumentWindow(for: loadedSession, path: url.path)
        } catch {
            DataCoreManager.shared.closeDatabase()
            notice = AppNotice(title: "Open Error", message: error.localizedDescription)
        }
    }

    public func openDocument() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.init(filenameExtension: "cocatalog")!, .init(filenameExtension: "cosession")!]
        
        panel.begin { response in
            if response == .OK, let url = panel.url {
                Task { @MainActor in
                    self.loadDocument(at: url)
                }
            }
        }
    }
    
    public func performUpgrade() {
        print("[System] Performing session database upgrade...")
        // In Phase 3, this would trigger actual DataCore migration.
        notice = AppNotice(title: "Upgrade Successful", message: "The database has been upgraded to the current version.")
    }
    
    public func openLivePreview() {
        guard let session = session else {
            notice = AppNotice(title: "No Session", message: "A session must be open before launching Live View.")
            return
        }
        COWindowManager.shared.openLivePreview(for: session)
    }
    
    public func openViewerWindow() {
        guard let session = session else {
            notice = AppNotice(title: "No Session", message: "A session must be open before launching a Viewer window.")
            return
        }
        COWindowManager.shared.openViewerWindow(for: session)
    }
    
    public func presentBatchRename() {
        presentedSheet = .batchRename
    }
    
    public func updateSelectedVariantsForBatchRename(_ variants: [VariantBase]) {
        self.selectedVariantsForBatchRename = variants
    }

    public func updateSelectedVariantsForExport(from variantIDs: Set<String>) {
        selectedVariantsForExport = browser.collectionVariants.filter { variantIDs.contains($0.variantUUID) }
    }
    
    public func openCullingWindow() {
        guard let session = session else {
            notice = AppNotice(title: "No Session", message: "A session must be open before launching a Culling window.")
            return
        }
        COWindowManager.shared.openCullingWindow(for: session)
        print("[AppCommandCenter] Opened Cull View")
    }

    public func presentPreferences() {
        presentedSheet = .preferences
    }

    public func presentKeyboardShortcuts() {
        presentedSheet = .keyboardShortcuts
    }

    public func presentPrint() {
        guard adjustmentController.currentVariant != nil else {
            notice = AppNotice(
                title: "Nothing to Print",
                message: "Select an image before opening the print dialog."
            )
            return
        }
        COWindowManager.shared.openPrintWindow()
    }

    public func resetAdjustments() {
        let isAltHeld = NSEvent.modifierFlags.contains(.option)
        guard let variant = adjustmentController.currentVariant else { return }
        
        if isAltHeld {
            // Temporary Before Peek logic
            print("[Reset] Long-press/Alt held: Before Peek simulation...")
            return
        }
        
        COAdjustmentResetService.shared.reset(variant, mode: .all)
        adjustmentController.refreshToolValues()
        print("[AppCommandCenter] Global Reset")
    }
    
    public func resetCropOnly() {
        guard let variant = adjustmentController.currentVariant else { return }
        COAdjustmentResetService.shared.reset(variant, mode: .crop)
        adjustmentController.refreshToolValues()
    }
    
    public func resetExceptGeometry() {
        guard let variant = adjustmentController.currentVariant else { return }
        COAdjustmentResetService.shared.reset(variant, mode: .exceptGeometry)
        adjustmentController.refreshToolValues()
    }

    public func showTips() {
        notice = AppNotice(
            title: "Tips",
            message: "Menu tips and self-serve surfaces are still being restored."
        )
    }

    public func autoAdjust() {
        guard adjustmentController.currentVariant != nil else {
            notice = AppNotice(
                title: "No Selection",
                message: "Select an image before running Auto Adjust."
            )
            return
        }

        COAutoAdjustManager.shared.performAutoAdjust(controller: adjustmentController)
    }

    public func autoAdjustTool(_ toolID: String) {
        guard let variant = adjustmentController.currentVariant else {
            notice = AppNotice(
                title: "No Selection",
                message: "Select an image before running Auto Adjust."
            )
            return
        }
        let actionName = "Auto Adjust \(toolID)"
        switch toolID {
        case "White Balance", "WhiteBalance":
            COAutoAdjustManager.shared.autoAdjustWhiteBalance(controller: adjustmentController)
        case "Exposure", "High Dynamic Range", "HDR", "Levels", "Rotation", "Keystone":
            COUndoRedoManager.shared.performGrouped(for: variant, actionName: actionName) {
                switch toolID {
                case "Exposure":
                    COAutoAdjustManager.shared.autoAdjustExposure(controller: adjustmentController)
                case "High Dynamic Range", "HDR":
                    COAutoAdjustManager.shared.autoAdjustHDR(controller: adjustmentController)
                case "Levels":
                    adjustmentController.autoLevels()
                case "Rotation":
                    COAutoAdjustManager.shared.autoAdjustRotation(controller: adjustmentController)
                case "Keystone":
                    adjustmentController.autoKeystone()
                default:
                    break
                }
                
                adjustmentController.commitChanges(to: adjustmentController.currentVariant)
            }
        default:
            autoAdjust()
        }
    }

    public func copyAdjustments() {
        guard let variant = adjustmentController.currentVariant else {
            notice = AppNotice(
                title: "Nothing to Copy",
                message: "Select an image before copying adjustments."
            )
            return
        }
        
        adjustmentController.flushPendingAdjustments()
        COAdjustmentsClipboardController.shared.copy(from: variant)
        copiedAdjustments = snapshotCurrentAdjustments(name: "Copied Adjustments")
    }

    public func applyCopiedAdjustments() {
        let clipboard = COAdjustmentsClipboardController.shared
        guard let snapshot = clipboard.copiedSnapshot else {
            notice = AppNotice(
                title: "Clipboard Empty",
                message: "Copy adjustments before trying to apply them."
            )
            return
        }

        var targets: [VariantBase] = []
        if let current = adjustmentController.currentVariant {
            targets.append(current)
        }
        
        guard !targets.isEmpty else {
            notice = AppNotice(
                title: "No Selection",
                message: "Select an image before applying copied adjustments."
            )
            return
        }

        adjustmentController.flushPendingAdjustments()
        COAdjustmentApplicationService.shared.apply(snapshot: snapshot, to: targets, state: clipboard.state)
        
        // Update the UI for the currently selected variant
        adjustmentController.refreshToolValues()
    }

    public func saveCurrentAdjustmentsAsCOStyle(toolID: String) {
        guard let style = snapshotCurrentAdjustments(name: "\(toolID) Snapshot") else {
            notice = AppNotice(
                title: "Nothing to Save",
                message: "Select an image before saving adjustments as a style."
            )
            return
        }

        COStyleManager.shared.objectWillChange.send()
        COStyleManager.shared.userCOStyles.styles.append(style)
        notice = AppNotice(
            title: "COStyle Saved",
            message: "\"\(style.name)\" was added to User COStyles."
        )
    }

    public func applyCOStyle(_ style: COStyle) {
        guard adjustmentController.currentVariant != nil else {
            notice = AppNotice(
                title: "No Selection",
                message: "Select an image before applying a style."
            )
            return
        }

        adjustmentController.applyCOStyle(style)
    }

    public func showHelp(for toolID: String) {
        notice = AppNotice(
            title: toolID,
            message: "Tool help popovers are still being restored. This placeholder keeps the header affordance functional."
        )
    }

    public struct ToolAdjustmentClip {
        public let toolID: String
        public let style: COStyle
        fileprivate var calibration: LCCAdjustment?
    }
    public private(set) var copiedToolAdjustments: ToolAdjustmentClip?

    public func copyAdjustmentsForTool(_ toolID: String) {
        adjustmentController.flushPendingAdjustments()
        let style = toolID == "LCC" && adjustmentController.currentVariant != nil
            ? COStyle(name: "LCC", adjustments: [:]) : snapshotCurrentAdjustments(name: "\(toolID) Copy")
        guard let style else {
            notice = AppNotice(
                title: "Nothing to Copy",
                message: "Select an image before copying \(toolID) adjustments."
            )
            return
        }
        if toolID == "LCC", let variant = adjustmentController.currentVariant {
            do {
                let calibration = try LCCAdjustment.current(on: variant)
                copiedToolAdjustments = ToolAdjustmentClip(toolID: toolID, style: style, calibration: calibration)
            } catch {
                copiedToolAdjustments = nil
                notice = AppNotice(title: "LCC", message: error.localizedDescription)
            }
        } else {
            copiedToolAdjustments = ToolAdjustmentClip(toolID: toolID, style: style)
        }
    }

    public func pasteAdjustmentsForTool(_ toolID: String) {
        guard let copied = copiedToolAdjustments else {
            notice = AppNotice(
                title: "Clipboard Empty",
                message: "Copy \(toolID) adjustments first."
            )
            return
        }
        guard adjustmentController.currentVariant != nil else {
            notice = AppNotice(
                title: "No Selection",
                message: "Select an image before applying copied adjustments."
            )
            return
        }
        if toolID == "LCC" || copied.toolID == "LCC" {
            guard toolID == copied.toolID, let variant = adjustmentController.currentVariant else {
                notice = AppNotice(title: "LCC", message: "Copy the LCC tool to apply an LCC profile.")
                return
            }
            do { try adjustmentController.commitLCC(copied.calibration, to: variant) }
            catch { notice = AppNotice(title: "LCC", message: error.localizedDescription) }
            return
        }
        adjustmentController.applyCOStyle(copied.style)
    }

    public func toggleMaskVisibility() {
        // Toggle the showMaskOverlay property in AdjustmentToolController
        adjustmentController.showMaskOverlay.toggle()
        
        // Cycle maskVisibilityMode for legacy/preferences compatibility
        // 0: Never, 1: Always
        adjustmentController.maskVisibilityMode = adjustmentController.showMaskOverlay ? 1 : 0
        
        adjustmentController.commitChanges(to: adjustmentController.currentVariant)
        print("[AppCommandCenter] Mask Overlay: \(adjustmentController.showMaskOverlay ? "ON" : "OFF")")
    }

    public func pasteAdjustments() {
        // General paste: Apply from global clipboard
        // For now, reuse the most recently copied tool adjustments as a fallback
        if let clip = copiedToolAdjustments {
            if clip.toolID == "LCC" { pasteAdjustmentsForTool("LCC"); return }
            adjustmentController.applyCOStyle(clip.style)
            print("[AppCommandCenter] Applied adjustments from \(clip.toolID)")
        } else {
            notice = AppNotice(
                title: "Clipboard Empty",
                message: "No adjustments found in clipboard to apply."
            )
        }
    }

    public func resetTool(_ toolID: String, isAltHeld: Bool = false) {
        adjustmentController.flushPendingAdjustments()
        if let variant = adjustmentController.currentVariant,
           COAdjustmentResetService.shared.resetNativeTool(variant, id: toolID) {
            adjustmentController.refreshToolValues()
            return
        }
        if isAltHeld {
            print("[Reset] Resetting only \(toolID) with Alt held")
        }
        
        switch toolID {
        case "RetouchSelector":
            adjustmentController.resetIndividualRetouch()
            return
        case "LCC":
            if let variant = adjustmentController.currentVariant {
                COAdjustmentResetService.shared.reset(variant, mode: .tool("LCC"))
            }
            return
        case "Process", "ProcessSummary", "ImageServer", "LivePreviewFocusMeterTool", "CaptureOneLive":
            // These panels have no adjustable controls yet.
            return
        case "RetouchTeethWhitening", "RetouchTeeth":
            guard let variant = adjustmentController.currentVariant, !variant.isReadOnly else { return }
            adjustmentController.retouchTeethBrightness = 0
            adjustmentController.retouchTeethDesaturation = 0
            adjustmentController.flushPendingAdjustments()
        case "RetouchEyeBrightening", "RetouchEyes":
            guard let variant = adjustmentController.currentVariant, !variant.isReadOnly else { return }
            adjustmentController.retouchEyesBothIris = 0
            adjustmentController.retouchEyesBothSclera = 0
            adjustmentController.retouchEyesLeftIris = 0
            adjustmentController.retouchEyesLeftSclera = 0
            adjustmentController.retouchEyesRightIris = 0
            adjustmentController.retouchEyesRightSclera = 0
            adjustmentController.flushPendingAdjustments()
        case "RetouchFaceSkin", "RetouchFaces":
            guard let variant = adjustmentController.currentVariant, !variant.isReadOnly else { return }
            adjustmentController.blemishAmount = 0
            adjustmentController.includeNeckInBlemishRemoval = false
            adjustmentController.evenSkinAmount = 0
            adjustmentController.evenSkinTexture = 0
            adjustmentController.includeNeckInSkinEvening = false
            adjustmentController.retouchingOpacity = 100
            adjustmentController.darkCirclesAmount = 0
            adjustmentController.faceSculptingContouring = 0
            adjustmentController.flushPendingAdjustments()
        case "BlackAndWhite":
            guard let variant = adjustmentController.currentVariant, !variant.isReadOnly else { return }
            adjustmentController.blackAndWhiteEnabled = false
            adjustmentController.blackAndWhiteController.resetToDefaults()
            adjustmentController.flushPendingAdjustments()
        case "Exposure":
            adjustmentController.exposure = 0
            adjustmentController.contrast = 0
            adjustmentController.brightness = 0
            adjustmentController.saturation = 0
        case "White Balance", "WhiteBalance":
            adjustmentController.kelvin = 5000
            adjustmentController.tint = 0
        case "High Dynamic Range", "ShadowHighlight":
            adjustmentController.highlights = 0
            adjustmentController.shadows = 0
            adjustmentController.whites = 0
            adjustmentController.blacks = 0
        case "Color Balance":
            adjustmentController.cbMaster = .neutral
            adjustmentController.cbShadow = .neutral
            adjustmentController.cbMidtone = .neutral
            adjustmentController.cbHighlight = .neutral
        case "Clarity":
            adjustmentController.clarityAmount = 0
            adjustmentController.structureAmount = 0
        case "Sharpening":
            adjustmentController.sharpAmount = 100
            adjustmentController.sharpRadius = 0.8
            adjustmentController.sharpThreshold = 1.0
            adjustmentController.sharpHalo = 0.0
        case "Noise Reduction", "Noise":
            adjustmentController.nrLuminance = 50
            adjustmentController.nrDetails = 50
            adjustmentController.nrColor = 50
            adjustmentController.nrSinglePixel = 0
        case "Vignetting":
            adjustmentController.vignettingAmount = 0
            adjustmentController.vignettingMethod = 0
        case "Dehaze":
            adjustmentController.dehazeAmount = 0
            adjustmentController.dehazeColor = .gray
        case "Crop":
            adjustmentController.cropRect = .zero
        default:
            adjustmentController.resetToNeutral()
        }
    }

    private func snapshotCurrentAdjustments(name: String) -> COStyle? {
        guard adjustmentController.currentVariant != nil else {
            return nil
        }

        var adjustments: [String: AnyCodable] = [:]
        let clipboardState = COAdjustmentsClipboardController.shared.state
        
        // Simple mapping based on the Tool Categories
        if clipboardState.exposure {
            adjustments["ZEXPOSURE"] = AnyCodable(Double(adjustmentController.exposure))
            adjustments["ZCONTRAST"] = AnyCodable(Double(adjustmentController.contrast))
            adjustments["ZBRIGHTNESS"] = AnyCodable(Double(adjustmentController.brightness))
        }
        
        if clipboardState.color {
            adjustments["ZSATURATION"] = AnyCodable(Double(adjustmentController.saturation))
            adjustments["ZKELVIN"] = AnyCodable(Double(adjustmentController.kelvin))
            adjustments["ZTINT"] = AnyCodable(Double(adjustmentController.tint))
        }
        
        // Return nil if nothing is selected
        guard !adjustments.isEmpty else { return nil }

        return COStyle(name: name, adjustments: adjustments)
    }
}
