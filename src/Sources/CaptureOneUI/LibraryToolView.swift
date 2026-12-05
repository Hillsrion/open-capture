import SwiftUI
import AppCoreShared
import DataCore

/// Reconstructed high-fidelity Library Tool (GAP-402).
/// Matches Capture One 16.7.4 specifications for both Sessions and Catalogs.

public struct LibraryToolView: View {
    @ObservedObject var session: SessionBase
    @ObservedObject var commands = AppCommandCenter.shared
    @State private var selectedCollectionUUID: String? = "capture"
    
    // For inline renaming
    @State private var editingUUID: String? = nil
    @State private var editedName: String = ""
    
    // For visual drop feedback
    @State private var dropActiveUUID: String? = nil
    
    // For smart album editing
    @State private var editingSmartAlbum: CollectionBase? = nil
    @State private var creationParent: URL?
    
    // File system roots
    @StateObject private var macintoshHDRoot = FileSystemNode(path: "/")
    
    public init(session: SessionBase) {
        self.session = session
    }
    
    public var body: some View {
        VStack(spacing: 0) {
            headerView
            sessionSelector
            
            ScrollView {
                VStack(spacing: 0) {
                    if session.isCatalog {
                        catalogHierarchy
                    } else {
                        sessionHierarchy
                    }
                }
            }
            .sheet(isPresented: Binding(
                get: { editingSmartAlbum != nil },
                set: { if !$0 { editingSmartAlbum = nil } }
            )) {
                if let album = editingSmartAlbum {
                    SmartAlbumEditorView(collection: album, session: session) {
                        editingSmartAlbum = nil
                    }
                }
            }
            .sheet(isPresented: Binding(
                get: { creationParent != nil },
                set: { if !$0 { creationParent = nil } }
            )) {
                if let parent = creationParent {
                    // FavoriteItem is intentionally flat (outlineView:isItemExpandable:
                    // 0x100faca18-0x100faca38). Subfolder navigation belongs to System Folders.
                    LibraryFolderCreationSheet(parentURL: parent, onCreated: { _ in creationParent = nil })
                }
            }
        }
        .onAppear {
            if !session.isCatalog && commands.browser.dataSource.isEmpty {
                commands.selectSessionFolder(type: .capture)
            }
        }
    }
    
    private var headerView: some View {
        HStack {
            Text("Library")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.white)
            Spacer()
            Image(systemName: "questionmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.gray)
            Menu {
                Button("Sort Albums and Favorites By Name") { commands.sortLibraryCollectionsByName() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.gray)
            }
            .menuStyle(BorderlessButtonMenuStyle())
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .background(CaptureOneTheme.Colors.panelBackground)
    }
    
    private var sessionSelector: some View {
        HStack {
            HStack {
                Text("Session: \(session.name ?? "Untitled")")
                    .font(.system(size: 11))
                    .foregroundColor(.white)
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8))
                    .foregroundColor(.gray)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.1))
            .cornerRadius(4)
            
            Button(action: {}) {
                Image(systemName: "plus")
                    .font(.system(size: 12))
                    .foregroundColor(.gray)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .background(CaptureOneTheme.Colors.panelBackground)
    }
    
    // MARK: - Session Hierarchy
    private var sessionHierarchy: some View {
        VStack(spacing: 0) {
            sessionFoldersSection
            sessionAlbumsSection
            sessionFavoritesSection
            systemFoldersSection
        }
    }
    
    private var sessionFoldersSection: some View {
        COToolSection("Session Folders", toolID: "SessionFolders", showDefaultActions: false) {
            VStack(alignment: .leading, spacing: 0) {
                systemFolderRow(title: "Capture Folder", icon: "camera", type: .capture)
                systemFolderRow(title: "Selects Folder", icon: "star", type: .selects)
                systemFolderRow(title: "Output Folder", icon: "gearshape", type: .output)
                systemFolderRow(title: "Trash Folder", icon: "trash", type: .trash)
            }
        }
    }
    
    private var sessionAlbumsSection: some View {
        COToolSection("Session Albums", toolID: "SessionAlbums", showDefaultActions: false, actions: {
            HStack(spacing: 0) {
                albumAddMenu
                toolHeaderButton(systemName: "minus") {
                    guard let uuid = selectedCollectionUUID else { return }
                    do {
                        try session.removeUserAlbum(uuid: uuid)
                        selectedCollectionUUID = nil
                    } catch {
                        commands.notice = AppNotice(title: "Delete Collection Failed", message: error.localizedDescription)
                    }
                }
            }
        }) {
            VStack(alignment: .leading, spacing: 0) {
                if session.arrangedUserAlbumCollections.isEmpty {
                    Text("No albums").font(.system(size: 10)).foregroundColor(.gray).padding(.leading, 12).padding(.vertical, 4)
                } else {
                    ForEach(session.arrangedUserAlbumCollections, id: \.uuid) { album in
                        CollectionNodeView(
                            collection: album,
                            session: session,
                            selectedUUID: $selectedCollectionUUID,
                            editingUUID: $editingUUID,
                            editedName: $editedName,
                            dropActiveUUID: $dropActiveUUID,
                            editingSmartAlbum: $editingSmartAlbum,
                            onDrop: handleDrop
                        )
                    }
                }
            }
        }
    }
    
    private var albumAddMenu: some View {
        Menu {
            Button("New Album") { createCollection(type: 1, name: "New Album") }
            Button("New Smart Album") { createCollection(type: 2, name: "New Smart Album") }
            Button("New Group") { createCollection(type: 4, name: "New Group") }
            Button("New Project") { createCollection(type: 3, name: "New Project") }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(CaptureOneTheme.Colors.textSecondary)
                .frame(width: 22, height: 22)
        }
        .menuStyle(BorderlessButtonMenuStyle())
    }
    
    private var sessionFavoritesSection: some View {
        COToolSection("Session Favorites", toolID: "SessionFavorites", showDefaultActions: false, actions: {
            HStack(spacing: 0) {
                toolHeaderButton(systemName: "plus") { addFavoriteFolder() }
                toolHeaderButton(systemName: "minus") {
                    guard let uuid = selectedCollectionUUID else { return }
                    do {
                        try session.removeUserFavourite(uuid: uuid)
                        selectedCollectionUUID = nil
                    } catch {
                        commands.notice = AppNotice(title: "Remove Favorite Failed", message: error.localizedDescription)
                    }
                }
            }
        }) {
            VStack(alignment: .leading, spacing: 0) {
                if session.arrangedUserFavouriteCollections.isEmpty {
                    Text("No favorites").font(.system(size: 10)).foregroundColor(.gray).padding(.leading, 12).padding(.vertical, 4)
                } else {
                    ForEach(session.arrangedUserFavouriteCollections, id: \.uuid) { fav in
                        favoriteRow(fav)
                    }
                }
            }
        }
    }
    
    @ViewBuilder
    private func favoriteRow(_ fav: CollectionBase) -> some View {
        FavoriteLibraryRow(
            favorite: fav,
            icon: iconForFolder(path: fav.folderPath ?? ""), 
            isSelected: selectedCollectionUUID == fav.uuid,
            isEditing: editingUUID == fav.uuid,
            editedName: $editedName,
            isTargeted: dropActiveUUID == fav.uuid,
            onCommitRename: { commitRename(for: fav) }
        )
        .onTapGesture {
            selectedCollectionUUID = fav.uuid
            commands.selectFavoriteFolder(fav)
        }
        .onTapGesture(count: 2) { startEditing(fav.uuid, currentName: fav.name ?? "") }
        .onDrop(of: [.text], isTargeted: Binding(
            get: { dropActiveUUID == fav.uuid },
            set: { targeted in dropActiveUUID = targeted ? fav.uuid : nil }
        )) { providers in
            handleDrop(providers: providers, targetFavorite: fav)
        }
        .contextMenu {
            if let path = fav.folderPath {
                let url = URL(fileURLWithPath: path)
                Button("New Folder") { creationParent = url }.disabled(session.readOnly)
                FolderImportMenu(folderURL: url).disabled(session.readOnly)
                Divider()
                Button("Set as Capture Folder") { assignSystemFolder(url, type: .capture) }
                Button("Set as Selects Folder") { assignSystemFolder(url, type: .selects) }
                Button("Set as Output Folder") { assignSystemFolder(url, type: .output) }
                Button("Set as Session Trash Folder") { assignSystemFolder(url, type: .trash) }
                Divider()
                Button("Rename...") { startEditing(fav.uuid, currentName: fav.name ?? "") }
                Button("Remove from Favorites") {
                    do {
                        try session.removeUserFavourite(uuid: fav.uuid)
                        if selectedCollectionUUID == fav.uuid { selectedCollectionUUID = nil }
                    } catch {
                        commands.notice = AppNotice(title: "Remove Favorite Failed", message: error.localizedDescription)
                    }
                }
                Button("Sort Albums and Favorites By Name") { commands.sortLibraryCollectionsByName() }
                Divider()
                Button("Show in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path) }
            }
        }
    }
    
    private var systemFoldersSection: some View {
        COToolSection("System Folders", toolID: "SystemFolders", showDefaultActions: false) {
            VStack(alignment: .leading, spacing: 0) {
                SystemFolderNodeView(
                    node: macintoshHDRoot, 
                    session: session, 
                    selectedPath: $selectedCollectionUUID, 
                    dropActiveUUID: $dropActiveUUID, 
                    onDrop: handleDrop
                )
                
                ForEach(session.arrangedUserCachedFolderCollections, id: \.uuid) { cached in
                    SystemFolderNodeView(
                        node: FileSystemNode(path: cached.folderPath ?? ""),
                        session: session,
                        selectedPath: $selectedCollectionUUID,
                        dropActiveUUID: $dropActiveUUID,
                        onDrop: handleDrop
                    )
                }
            }
        }
    }
    
    // MARK: - Catalog Hierarchy
    private var catalogHierarchy: some View {
        VStack(spacing: 0) {
            COToolSection("Catalog Collections", toolID: "CatalogCollections", showDefaultActions: false) {
                VStack(alignment: .leading, spacing: 0) {
                    LibraryRow(title: "All Images", icon: "rectangle.stack.fill", count: commands.documentImageCount, isSelected: selectedCollectionUUID == "all")
                        .onTapGesture {
                            selectedCollectionUUID = "all"
                            commands.selectAllDocumentImages()
                        }
                    LibraryRow(title: "Recent Imports", icon: "clock.fill", count: session.recentImportsCollection?.itemCount ?? 0, isSelected: selectedCollectionUUID == "recent")
                        .onTapGesture {
                            guard let recent = session.recentImportsCollection else {
                                commands.notice = AppNotice(title: "Recent Imports", message: "This catalog has no saved recent-import collection.")
                                return
                            }
                            selectedCollectionUUID = "recent"
                            commands.selectCollection(recent)
                        }
                    LibraryRow(title: "Trash", icon: "trash.fill", count: commands.trashImageCount, isSelected: selectedCollectionUUID == "trash")
                        .onTapGesture {
                            selectedCollectionUUID = "trash"
                            commands.selectAllDocumentImages(includeTrash: true)
                        }
                }
            }
            
            COToolSection("User Collections", toolID: "UserCollections", showDefaultActions: false, actions: {
                albumAddMenu
            }) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(session.arrangedUserAlbumCollections, id: \.uuid) { collection in
                        CollectionNodeView(
                            collection: collection,
                            session: session,
                            selectedUUID: $selectedCollectionUUID,
                            editingUUID: $editingUUID,
                            editedName: $editedName,
                            dropActiveUUID: $dropActiveUUID,
                            editingSmartAlbum: $editingSmartAlbum,
                            onDrop: handleDrop
                        )
                    }
                }
            }
            
            COToolSection("Folders", toolID: "CatalogFolders", showDefaultActions: false) {
                VStack(alignment: .leading, spacing: 0) {
                    SystemFolderNodeView(
                        node: macintoshHDRoot, 
                        session: session, 
                        selectedPath: $selectedCollectionUUID, 
                        dropActiveUUID: $dropActiveUUID, 
                        onDrop: handleDrop
                    )
                }
            }
        }
    }
    
    // MARK: - Helpers
    
    @ViewBuilder
    private func systemFolderRow(title: String, icon: String, type: SessionFolderType) -> some View {
        let uuid = type.defaultName.lowercased()
        LibraryRow(
            title: title, 
            icon: icon, 
            count: selectedCollectionUUID == uuid ? commands.browser.dataSource.count : 0, 
            isSelected: selectedCollectionUUID == uuid,
            isTargeted: dropActiveUUID == uuid
        )
        .onTapGesture { 
            selectedCollectionUUID = uuid
            commands.selectSessionFolder(type: type)
        }
        .onDrop(of: [.text], isTargeted: Binding(
            get: { dropActiveUUID == uuid },
            set: { targeted in dropActiveUUID = targeted ? uuid : nil }
        )) { providers in
            handleDrop(providers: providers, targetFolderType: type)
        }
        .contextMenu {
            Button("New \(type.defaultName) Folder") { createNewSessionFolder(type) }.disabled(session.readOnly)
            Button("Rename...") { renameSessionFolder(type) }.disabled(session.readOnly)
            if let url = SessionFolderManager.shared.resolvePath(for: type, in: session) {
                FolderImportMenu(folderURL: url).disabled(session.readOnly)
                Divider()
                Button("Show in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path) }
            }
        }
    }

    private func createNewSessionFolder(_ type: SessionFolderType) {
        do {
            let favorite = try commands.createNewSessionFolder(type: type)
            selectedCollectionUUID = favorite.uuid
            startEditing(favorite.uuid, currentName: favorite.name ?? type.defaultName)
        } catch {
            commands.notice = AppNotice(title: "Create Folder Failed", message: error.localizedDescription)
        }
    }

    private func renameSessionFolder(_ type: SessionFolderType) {
        guard let url = SessionFolderManager.shared.resolvePath(for: type, in: session) else { return }
        do {
            try SessionFolderManager.shared.setAsSystemFolder(url: url, type: type, in: session, ensureFavorite: true)
            guard let favorite = session.arrangedUserFavouriteCollections.first(where: { $0.folderPath == url.path }) else { return }
            selectedCollectionUUID = favorite.uuid
            commands.selectFavoriteFolder(favorite)
            startEditing(favorite.uuid, currentName: url.lastPathComponent)
        } catch {
            commands.notice = AppNotice(title: "Rename Failed", message: error.localizedDescription)
        }
    }

    private func iconForFolder(path: String) -> String {
        if path == session.captureFolder { return "camera" }
        if path == session.selectsFolder { return "star" }
        if path == session.outputFolder { return "gearshape" }
        if path == session.trashFolder { return "trash" }
        return "folder"
    }
    
    private func addFavoriteFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.begin { response in
            if response == .OK, let url = panel.url {
                do {
                    try session.addUserFavourite(path: url.path)
                    commands.refreshCollectionsFromDocument()
                } catch {
                    commands.notice = AppNotice(title: "Add Favorite Failed", message: error.localizedDescription)
                }
            }
        }
    }
    
    private func startEditing(_ uuid: String, currentName: String) {
        editedName = currentName
        editingUUID = uuid
    }
    
    private func commitRename(for collection: CollectionBase) {
        if let path = collection.folderPath {
            do {
                try commands.renameFolder(at: URL(fileURLWithPath: path), to: editedName)
            } catch {
                commands.notice = AppNotice(title: "Rename Failed", message: error.localizedDescription)
            }
            editingUUID = nil
            return
        }
        if collection.databaseRowID != nil {
            do {
                try DataCoreManager.shared.writer().updateCollectionName(uuid: collection.uuid, name: editedName)
            } catch {
                commands.notice = AppNotice(title: "Rename Failed", message: error.localizedDescription)
                editingUUID = nil
                return
            }
        }
        collection.name = editedName
        editingUUID = nil
        session.isDirty = true
    }

    private func createCollection(type: Int, name: String) {
        do {
            let collection = try session.addUserCollection(name: name, type: type)
            startEditing(collection.uuid, currentName: name)
        } catch {
            commands.notice = AppNotice(title: "Create Collection Failed", message: error.localizedDescription)
        }
    }

    private func assignSystemFolder(_ url: URL, type: SessionFolderType) {
        do {
            try SessionFolderManager.shared.setAsSystemFolder(url: url, type: type, in: session)
            commands.refreshCollectionsFromDocument()
        } catch {
            commands.notice = AppNotice(title: "System Folder Failed", message: error.localizedDescription)
        }
    }
    
    private func handleDrop(providers: [NSItemProvider], targetAlbum: CollectionBase? = nil, targetFavorite: CollectionBase? = nil, targetFolderType: SessionFolderType? = nil, targetPath: String? = nil) -> Bool {
        guard let provider = providers.first else { return false }
        
        provider.loadObject(ofClass: NSString.self) { (uuid, error) in
            guard let variantUUID = uuid as? String else { return }
            
            DispatchQueue.main.async {
                guard let variant = commands.browser.dataSource
                    .flatMap(\.variants).first(where: { $0.variantUUID == variantUUID }) else { return }
                
                do {
                    if let album = targetAlbum {
                        if album.collectionType == 1 {
                            try SessionFolderManager.shared.addToAlbum(variant: variant, album: album)
                        } else {
                            print("[Library] Cannot drop images directly into a Group/Project.")
                        }
                    } else if let favorite = targetFavorite {
                        try SessionFolderManager.shared.moveToFavorite(variant: variant, favorite: favorite)
                        commands.refreshBrowserAfterMove()
                    } else if let type = targetFolderType {
                        try SessionFolderManager.shared.move(variant: variant, to: type, in: session)
                        commands.refreshBrowserAfterMove()
                    } else if let path = targetPath {
                        let favorite = CollectionBase(uuid: "temp", context: nil)
                        favorite.folderPath = path
                        try SessionFolderManager.shared.moveToFavorite(variant: variant, favorite: favorite)
                        commands.refreshBrowserAfterMove()
                    }
                } catch {
                    commands.notice = AppNotice(title: "Move Failed", message: error.localizedDescription)
                }
            }
        }
        return true
    }

    @ViewBuilder
    private func toolHeaderButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10))
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .foregroundColor(CaptureOneTheme.Colors.textSecondary)
    }
}

// MARK: - Recursive Node Views

struct CollectionNodeView: View {
    @ObservedObject var collection: CollectionBase
    var session: SessionBase
    @Binding var selectedUUID: String?
    @Binding var editingUUID: String?
    @Binding var editedName: String
    @Binding var dropActiveUUID: String?
    @Binding var editingSmartAlbum: CollectionBase?
    var onDrop: ([NSItemProvider], CollectionBase?, CollectionBase?, SessionFolderType?, String?) -> Bool
    var indentLevel: Int = 0
    
    @State private var isExpanded: Bool = true
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if !collection.children.isEmpty || isGroupOrProject(collection.collectionType) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 6))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundColor(collection.children.isEmpty ? .clear : .gray)
                        .onTapGesture { withAnimation { isExpanded.toggle() } }
                        .frame(width: 12)
                } else {
                    Spacer().frame(width: 16)
                }
                
                LibraryRow(
                    title: collection.name ?? "Untitled",
                    icon: iconForType(collection.collectionType),
                    count: collection.itemCount,
                    isSelected: selectedUUID == collection.uuid,
                    isEditing: editingUUID == collection.uuid,
                    editedName: $editedName,
                    isTargeted: dropActiveUUID == collection.uuid,
                    indentLevel: indentLevel,
                    onCommitRename: commitRename
                )
                .onTapGesture {
                    selectedUUID = collection.uuid
                    AppCommandCenter.shared.selectCollection(collection)
                }
                .onTapGesture(count: 2) { 
                    editedName = collection.name ?? ""
                    editingUUID = collection.uuid
                }
                .onDrop(of: [.text], isTargeted: Binding(
                    get: { dropActiveUUID == collection.uuid },
                    set: { targeted in dropActiveUUID = targeted ? collection.uuid : nil }
                )) { providers in
                    onDrop(providers, collection, nil, nil, nil)
                }
                .contextMenu {
                    if collection.isSmartAlbum { Button("Edit Smart Album...") { editingSmartAlbum = collection } }
                    Button("Rename...") { 
                        editedName = collection.name ?? ""
                        editingUUID = collection.uuid
                    }
                    // Measured: no collection-duplication action exists in the 16.7
                    // binary - the duplication surface covers variant layers
                    // (duplicateSelectedLayer:alertUserProvider:), import
                    // duplicate-file dialogs and duplicate checkers only, and no
                    // Duplicate command is attached to any collection or Library
                    // inspector tool. The port keeps the command absent.
                    Divider()
                    if isGroupOrProject(collection.collectionType) {
                        Button("Sort By Name") {
                            AppCommandCenter.shared.sortLibraryCollectionsByName(in: collection)
                        }
                        Button("New Album inside") { addChild(type: 1, name: "New Album") }
                        Button("New Smart Album inside") { addChild(type: 2, name: "New Smart Album") }
                        Button("New Group inside") { addChild(type: 4, name: "New Group") }
                        Button("New Project inside") { addChild(type: 3, name: "New Project") }
                        Divider()
                    }
                    // Measured NOT statically achievable (see the catalog-export family):
                    // AppCoreShared carries no catalog-export class (only
                    // OriginalFilesExportActivity for originals), the package assembly
                    // is Main-side stripped Swift, and no exported .cocatalog/.backup
                    // sample exists to diff filteredImages, the historical relation
                    // migrations, LCC/ICC resolution or mask raster/composite reload
                    // against. The command stays disabled rather than substituting
                    // the Browser selection or the rendered-image exporter.
                    Button("Export as Catalog...") { }.disabled(true)
                    Divider()
                    Button("Delete", role: .destructive) {
                        do {
                            try session.removeUserAlbum(uuid: collection.uuid)
                            if selectedUUID == collection.uuid { selectedUUID = nil }
                        } catch {
                            AppCommandCenter.shared.notice = AppNotice(
                                title: "Delete Collection Failed", message: error.localizedDescription
                            )
                        }
                    }
                }
            }
            .padding(.leading, CGFloat(indentLevel * 12))
            
            if isExpanded && !collection.children.isEmpty {
                ForEach(collection.children, id: \.uuid) { child in
                    CollectionNodeView(
                        collection: child,
                        session: session,
                        selectedUUID: $selectedUUID,
                        editingUUID: $editingUUID,
                        editedName: $editedName,
                        dropActiveUUID: $dropActiveUUID,
                        editingSmartAlbum: $editingSmartAlbum,
                        onDrop: onDrop,
                        indentLevel: indentLevel + 1
                    )
                }
            }
        }
    }
    
    private func isGroupOrProject(_ type: Int) -> Bool {
        return type == 3 || type == 4
    }
    
    private func iconForType(_ type: Int) -> String {
        switch type {
        case 0: return "folder"
        case 1: return "photo.on.rectangle" // Album
        case 2: return "gearshape" // Smart Album
        case 3: return "tray.full" // Project
        case 4: return "folder.fill.badge.plus" // Group
        default: return "photo.on.rectangle"
        }
    }
    
    private func addChild(type: Int, name: String) {
        do {
            _ = try session.addUserCollection(name: name, type: type, parent: collection)
            isExpanded = true
        } catch {
            AppCommandCenter.shared.notice = AppNotice(title: "Create Collection Failed", message: error.localizedDescription)
        }
    }

    private func commitRename() {
        do {
            try DataCoreManager.shared.writer().updateCollectionName(uuid: collection.uuid, name: editedName)
            collection.name = editedName
            editingUUID = nil
            session.isDirty = true
        } catch {
            AppCommandCenter.shared.notice = AppNotice(title: "Rename Failed", message: error.localizedDescription)
            editingUUID = nil
        }
    }
}

struct SystemFolderNodeView: View {
    @ObservedObject var node: FileSystemNode
    var session: SessionBase
    @Binding var selectedPath: String?
    @Binding var dropActiveUUID: String?
    var onDrop: ([NSItemProvider], CollectionBase?, CollectionBase?, SessionFolderType?, String?) -> Bool
    var indentLevel: Int = 0
    var outlineRootPath: String? = nil
    @State private var isEditing = false
    @State private var editedName = ""
    @State private var isCreatingFolder = false

    var persistenceID: String {
        LibraryOutlinePersistence.directoryID(rootPath: outlineRootPath ?? node.path, path: node.path)
    }

    private var persistence: LibraryOutlinePersistence {
        LibraryOutlinePersistence(documentUUID: session.documentUUID,
                                  autosaveName: LibraryOutlinePersistence.nativeAutosaveName)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "play.fill")
                    .font(.system(size: 6))
                    .rotationEffect(.degrees(node.isExpanded ? 90 : 0))
                    .foregroundColor(node.isExpandable ? .gray : .clear)
                    .onTapGesture { 
                        guard node.isExpandable else { return }
                        withAnimation { setExpanded(!node.isExpanded) }
                    }
                    .frame(width: 12)
                
                LibraryRow(
                    title: node.name, 
                    icon: node.path == "/" ? "internaldrive" : "folder", 
                    count: 0, 
                    isSelected: selectedPath == node.path,
                    isEditing: isEditing,
                    editedName: $editedName,
                    isTargeted: dropActiveUUID == node.path,
                    indentLevel: indentLevel,
                    onCommitRename: commitRename
                )
                .onTapGesture {
                    selectedPath = node.path
                    AppCommandCenter.shared.selectFileSystemFolder(at: URL(fileURLWithPath: node.path))
                }
                .onDrop(of: [.text], isTargeted: Binding(
                    get: { dropActiveUUID == node.path },
                    set: { targeted in dropActiveUUID = targeted ? node.path : nil }
                )) { providers in
                    onDrop(providers, nil, nil, nil, node.path)
                }
                .contextMenu {
                    Button("New Folder") { isCreatingFolder = true }.disabled(session.readOnly)
                    Button("Rename...") {
                        editedName = node.name
                        isEditing = true
                    }.disabled(node.path == "/" || session.readOnly)
                    Divider()
                    FolderImportMenu(folderURL: URL(fileURLWithPath: node.path)).disabled(session.readOnly)
                    // Measured NOT statically achievable (the catalog-export family):
                    // showCatalogExportSheet: itself is Main-side stripped Swift,
                    // and no exported .cocatalog sample exists to validate the
                    // source-folder synchronization, relation/profile closure or
                    // save-sheet flow against; CatalogExportPackage keeps its
                    // staged SQL/assets surface without inventing the sheet.
                    Button("Export as Catalog...") { }.disabled(true)
                    Divider()
                    let url = URL(fileURLWithPath: node.path)
                    Button("Set as Capture Folder") { assignSystemFolder(url, type: .capture) }
                    Button("Set as Selects Folder") { assignSystemFolder(url, type: .selects) }
                    Button("Set as Output Folder") { assignSystemFolder(url, type: .output) }
                    Button("Set as Session Trash Folder") { assignSystemFolder(url, type: .trash) }
                    Divider()
                    Button("Show in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: node.path) }
                }
            }
            .padding(.leading, CGFloat(indentLevel * 12))
            
            if node.isExpanded, let children = node.children {
                ForEach(children) { child in
                    SystemFolderNodeView(
                        node: child, 
                        session: session, 
                        selectedPath: $selectedPath, 
                        dropActiveUUID: $dropActiveUUID,
                        onDrop: onDrop,
                        indentLevel: indentLevel + 1,
                        outlineRootPath: outlineRootPath ?? node.path
                    )
                }
            } else if node.isExpanded && !node.isLoaded {
                ProgressView().scaleEffect(0.5)
                    .padding(.leading, CGFloat((indentLevel + 1) * 12 + 16))
                    .onAppear { node.loadChildren() }
            }
        }
        .sheet(isPresented: $isCreatingFolder) {
            LibraryFolderCreationSheet(parentURL: URL(fileURLWithPath: node.path), onCreated: node.revealCreatedFolder)
        }
        .onAppear(perform: restoreOutlineState)
        .onChange(of: node.isExpanded) { expanded in
            persistOutlineState(expanded)
        }
        .onDisappear { node.suspendMonitoring() }
        .onReceive(NotificationCenter.default.publisher(for: .COFolderPathsDidRelocate)) { notification in
            guard notification.object as? SessionBase === session,
                  let source = notification.userInfo?["source"] as? URL,
                  let destination = notification.userInfo?["destination"] as? URL else { return }
            let relocation = FolderPathRelocation(source: source, destination: destination)
            if let path = selectedPath,
               let updated = relocation.relocate(URL(fileURLWithPath: path)) { selectedPath = updated.path }
            node.relocateFolderPaths(relocation)
        }
    }

    private func commitRename() {
        do {
            try AppCommandCenter.shared.renameFolder(at: URL(fileURLWithPath: node.path), to: editedName)
        } catch {
            AppCommandCenter.shared.notice = AppNotice(title: "Rename Failed", message: error.localizedDescription)
        }
        isEditing = false
    }

    func restoreOutlineState() {
        node.observeChildren()
        if persistence.contains(persistenceID) { node.isExpanded = true }
    }

    func setExpanded(_ expanded: Bool) {
        node.isExpanded = expanded
        persistOutlineState(expanded)
    }

    private func persistOutlineState(_ expanded: Bool) {
        if expanded { persistence.persist(persistenceID) }
        else { persistence.unpersist(persistenceID) }
    }

    private func assignSystemFolder(_ url: URL, type: SessionFolderType) {
        do {
            try SessionFolderManager.shared.setAsSystemFolder(url: url, type: type, in: session)
            AppCommandCenter.shared.refreshCollectionsFromDocument()
        } catch {
            AppCommandCenter.shared.notice = AppNotice(title: "System Folder Failed", message: error.localizedDescription)
        }
    }
}

/// Native LibraryInspectorTool's Import submenu has distinct source/destination actions.
struct FolderImportMenu: View {
    let folderURL: URL

    var body: some View {
        Menu("Import") {
            Button("Import From Selected Folder") {
                AppCommandCenter.shared.presentImport(sourceURL: folderURL)
            }
            Button("Import To Selected Folder") {
                AppCommandCenter.shared.presentImport(destinationURL: folderURL)
            }
        }
    }
}

// MARK: - Base Row UI
/// Observe the favorite itself: membership refreshes update its count without replacing the row.
struct FavoriteLibraryRow: View {
    @ObservedObject var favorite: CollectionBase
    let icon: String
    let isSelected: Bool
    let isEditing: Bool
    @Binding var editedName: String
    let isTargeted: Bool
    let onCommitRename: (() -> Void)?

    var renderedRow: LibraryRow {
        LibraryRow(title: favorite.name ?? "Favorite", icon: icon, count: favorite.itemCount,
                   isSelected: isSelected, isEditing: isEditing, editedName: $editedName,
                   isTargeted: isTargeted, onCommitRename: onCommitRename)
    }

    var body: some View { renderedRow }
}

struct LibraryRow: View {
    let title: String
    let icon: String
    let count: Int
    let isSelected: Bool
    
    // Renaming support
    var isEditing: Bool
    @Binding var editedName: String
    var isTargeted: Bool
    var indentLevel: Int
    var onCommitRename: (() -> Void)?
    
    init(title: String, icon: String, count: Int, isSelected: Bool, isEditing: Bool = false, editedName: Binding<String> = .constant(""), isTargeted: Bool = false, indentLevel: Int = 0, onCommitRename: (() -> Void)? = nil) {
        self.title = title
        self.icon = icon
        self.count = count
        self.isSelected = isSelected
        self.isEditing = isEditing
        self._editedName = editedName
        self.isTargeted = isTargeted
        self.indentLevel = indentLevel
        self.onCommitRename = onCommitRename
    }
    
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundColor(isSelected || isTargeted ? CaptureOneTheme.Colors.activeHighlight : .white.opacity(0.6))
                .frame(width: 16)
            
            if isEditing {
                TextField("", text: $editedName, onCommit: {
                    onCommitRename?()
                })
                .textFieldStyle(.plain)
                .font(.system(size: 11))
                .foregroundColor(.white)
                .background(Color.blue.opacity(0.3))
            } else {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundColor(isSelected || isTargeted ? .white : .white.opacity(0.9))
            }
            
            Spacer()
            
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.gray)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(isTargeted ? CaptureOneTheme.Colors.activeHighlight.opacity(0.3) : (isSelected ? Color.white.opacity(0.1) : Color.clear))
        .contentShape(Rectangle())
    }
}
